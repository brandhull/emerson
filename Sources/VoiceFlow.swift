import Foundation
import SwiftUI

/// One voice note from record button to note on the page: record, transcribe,
/// title, summarize, write the note, and (when asked) hand the audio to the
/// upload queue. The Mac panel and the iPhone/iPad sheet both draw this.
@MainActor
final class VoiceFlow: ObservableObject {
    enum Stage: Equatable {
        case ready
        case recording
        case working(String)
        case done(path: String, title: String, sent: Bool)
        case failed(String)
    }

    @Published private(set) var stage = Stage.ready
    @Published var sendToTransistor = VoiceSettings.sendToTransistor && VoiceSettings.canSend
    @Published var showID = VoiceSettings.showID
    let recorder = VoiceRecorder()
    private let store: NoteStore
    private let queue = VoiceQueue.standard

    init(store: NoteStore) {
        self.store = store
        recorder.onLimit = { [weak self] in self?.finish() }
    }

    var canSend: Bool { VoiceSettings.canSend }

    func start() {
        guard stage == .ready || isFailed else { return }
        Task {
            guard await VoiceRecorder.askPermission() else { stage = .failed(VoiceError.microphoneDenied.localizedDescription); return }
            do {
                try recorder.start(to: try queue.newAudioURL())
                stage = .recording
            } catch {
                stage = .failed(error.localizedDescription)
            }
        }
    }

    /// Stop recording and make the note.
    func finish() {
        guard stage == .recording, let taken = recorder.stop() else { return }
        stage = .working("Transcribing…")
        let send = sendToTransistor && canSend
        let show = showID.isEmpty ? VoiceSettings.showID : showID
        Task { await process(taken.url, duration: taken.duration, send: send, show: show) }
    }

    /// Throw the recording away.
    func cancel() {
        if stage == .recording { recorder.cancel() }
        stage = .ready
    }

    private var isFailed: Bool { if case .failed = stage { return true } else { return false } }

    func process(_ audio: URL, duration: TimeInterval, send: Bool, show: String) async {
        let when = Date().addingTimeInterval(-duration)
        var written: String?
        do {
            guard await VoiceTranscriber.requestAuthorization() else { throw VoiceError.permissionDenied }
            let heard = try await VoiceTranscriber.transcribe(audio) { [weak self] in self?.stage = .working($0) }
            let transcript = VoiceNote.removeFillers(heard)

            stage = .working("Choosing a title…")
            let title = await VoiceSummarizer.title(transcript)
                ?? VoiceNote.openingTitle(transcript) ?? VoiceNote.defaultTitle(when)

            stage = .working("Cleaning up…")
            let writeUp = await VoiceSummarizer.cleanUp(transcript, instructions: VoiceSettings.cleanInstructions)
            var items: [String] = []
            if VoiceSettings.actionItems {
                stage = .working("Finding action items…")
                items = await VoiceSummarizer.actionItems(transcript)
            }

            stage = .working("Writing the note…")
            let folder = store.root + "/" + VoiceSettings.folder
            let body = VoiceNote.body(recordedAt: when, duration: duration, writeUp: writeUp, transcript: transcript,
                                      keepTranscript: VoiceSettings.keepTranscript, actionItems: items)
            let path = try store.addNote(title, in: folder, text: body)
            written = path
            let name = store.pages[path]?.title ?? title

            if send {
                var waiting = queue.load()
                waiting.append(PendingUpload(id: UUID().uuidString, audio: audio.lastPathComponent, title: name,
                                             summary: VoiceNote.episodeSummary(summary: writeUp, transcript: transcript),
                                             showID: show, publish: VoiceSettings.publishNow,
                                             noteID: store.pages[path]?.noteID, error: nil))
                try queue.save(waiting)
                stage = .working("Uploading to Transistor…")
                let failed = await VoiceUploads.run(store: store)
                stage = .done(path: path, title: name, sent: failed == 0)
                if failed > 0 { lastNotice = "The note is saved. The upload didn't finish; it will retry." }
            } else {
                try? FileManager.default.removeItem(at: audio)
                stage = .done(path: path, title: name, sent: false)
            }
        } catch {
            stage = .failed(error.localizedDescription + " " + keep(audio, when: when, on: written))
        }
    }

    /// A recording is never thrown away because something went wrong: it goes
    /// on its note (or one made for it), and failing that stays where it is.
    private func keep(_ audio: URL, when: Date, on note: String?) -> String {
        do {
            let path = try note ?? store.addNote(VoiceNote.defaultTitle(when),
                                                 in: store.root + "/" + VoiceSettings.folder, text: "")
            let row = try Attachments.keep(Data(contentsOf: audio), named: "Recording \(Day.today).m4a", for: path)
            try store.appendText(row, to: path, separator: false)
            try? FileManager.default.removeItem(at: audio)
            return "Your recording is in the note “\(store.pages[path]?.title ?? "")”."
        } catch {
            return "The recording is still kept on this device."
        }
    }

    @Published var lastNotice: String?

    func reset() { stage = .ready; lastNotice = nil }
}

/// Uploads waiting for Transistor. Runs after each recording, when the app
/// opens, and from Settings.
@MainActor
enum VoiceUploads {
    private static var running = false

    /// Tries every waiting upload; returns how many are still waiting.
    @discardableResult
    static func run(store: NoteStore) async -> Int {
        guard !running else { return VoiceQueue.standard.load().count }
        running = true
        defer { running = false }
        let queue = VoiceQueue.standard
        let key = VoiceSettings.apiKey
        guard !key.isEmpty else { return queue.load().count }
        let api = TransistorAPI(apiKey: key)

        for var item in queue.load() {
            do {
                let file = queue.audioURL(item.audio)
                guard FileManager.default.fileExists(atPath: file.path) else { remove(item.id, queue); continue }
                if item.episodeID == nil {
                    let upload = try await api.authorizeUpload(fileName: item.audio)
                    try await api.uploadAudio(fileURL: file, to: upload)
                    let episode = try await api.createEpisode(showID: item.showID, title: item.title, summary: item.summary,
                                                              description: item.summary, audioURL: upload.audioURL)
                    item.episodeID = episode.id
                    item.link = episode.shareURL
                    // Noted at once: if publishing fails, the retry must not make another.
                    try queue.save(queue.load().map { $0.id == item.id ? item : $0 })
                }
                if item.publish, let id = item.episodeID { try await api.setStatus(episodeID: id, "published") }
                if let link = item.link, let id = item.noteID, let path = store.page(withID: id)?.path {
                    _ = try? store.appendText(VoiceNote.listenLine(link), to: path, separator: false)
                }
                try? FileManager.default.removeItem(at: file)
                remove(item.id, queue)
            } catch {
                var all = queue.load()
                if let at = all.firstIndex(where: { $0.id == item.id }) {
                    all[at].error = error.localizedDescription
                    try? queue.save(all)
                }
            }
        }
        return queue.load().count
    }

    private static func remove(_ id: String, _ queue: VoiceQueue) {
        try? queue.save(queue.load().filter { $0.id != id })
    }
}
