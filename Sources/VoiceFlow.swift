import Foundation
import SwiftUI

/// One voice note from record button to note on the page: record, transcribe,
/// title, summarize, write the note. The Mac panel and the iPhone/iPad sheet both draw this.
@MainActor
final class VoiceFlow: ObservableObject {
    enum Stage: Equatable {
        case ready
        case recording
        case working(String)
        case done(path: String, title: String)
        case failed(String)
    }

    @Published private(set) var stage = Stage.ready
#if !PUBLIC
    @Published var sendToTransistor = VoiceSettings.sendToTransistor && VoiceSettings.canSend
    @Published var showID = VoiceSettings.showID
    /// The show this recording goes to, fixed when it is stopped; nil keeps it off.
    private var uploadTo: String?
    /// Whether the last recording's audio reached Transistor.
    private(set) var uploaded = false
    var canSend: Bool { VoiceSettings.canSend }
#endif
    let recorder = VoiceRecorder()
    private let store: NoteStore
    private let queue = VoiceQueue.standard

    init(store: NoteStore) {
        self.store = store
        recorder.onLimit = { [weak self] in self?.finish() }
    }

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
#if !PUBLIC
        uploadTo = sendToTransistor && canSend ? (showID.isEmpty ? VoiceSettings.showID : showID) : nil
        uploaded = false
#endif
        Task { await process(taken.url, duration: taken.duration) }
    }

    /// Throw the recording away.
    func cancel() {
        if stage == .recording { recorder.cancel() }
        stage = .ready
    }

    private var isFailed: Bool { if case .failed = stage { return true } else { return false } }

    func process(_ audio: URL, duration: TimeInterval) async {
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

#if !PUBLIC
            if let show = uploadTo {
                var waiting = queue.load()
                waiting.append(PendingUpload(id: UUID().uuidString, audio: audio.lastPathComponent, title: name,
                                             summary: VoiceNote.episodeSummary(summary: writeUp, transcript: transcript),
                                             showID: show, publish: VoiceSettings.publishNow,
                                             noteID: store.pages[path]?.noteID, error: nil))
                try queue.save(waiting)
                stage = .working("Uploading to Transistor…")
                let failed = await VoiceUploads.run(store: store)
                uploaded = failed == 0
                stage = .done(path: path, title: name)
                if failed > 0 { lastNotice = "The note is saved. The upload didn't finish; it will retry." }
                return
            }
#endif
            try? FileManager.default.removeItem(at: audio)
            stage = .done(path: path, title: name)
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
