import SwiftUI
import Combine

/// The record screen, drawn the same on the Mac (in a panel) and on the
/// iPhone and iPad (in a sheet). The owner passes its colors and what to do
/// with the finished note.
struct VoiceRecordView: View {
    @ObservedObject var flow: VoiceFlow
    @ObservedObject var recorder: VoiceRecorder
    let accent: Color
    let text: Color
    let secondary: Color
    var open: (String) -> Void
    var close: () -> Void
    /// A sheet that goes away ends its recording; the Mac's panel doesn't,
    /// since shortcuts can pause and stop a recording with the panel shut.
    var cancelsOnClose = true

    init(flow: VoiceFlow, accent: Color, text: Color, secondary: Color,
         cancelsOnClose: Bool = true, open: @escaping (String) -> Void, close: @escaping () -> Void) {
        self.cancelsOnClose = cancelsOnClose
        self.flow = flow
        self.recorder = flow.recorder
        self.accent = accent
        self.text = text
        self.secondary = secondary
        self.open = open
        self.close = close
    }

    var body: some View {
        VStack(spacing: 18) {
            clock
            switch flow.stage {
            case .ready: ready
            case .recording: recording
            case .working(let step): working(step)
            case .done(let path, let title, let sent): done(path, title, sent)
            case .failed(let why): failed(why)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .onDisappear { if cancelsOnClose, flow.stage == .recording { flow.cancel() } }
    }

    // MARK: Pieces

    private var clock: some View {
        let seen = flow.stage == .recording
        let left = max(0, VoiceNote.longest - recorder.elapsed)
        return VStack(spacing: 6) {
            Text(seen ? VoiceNote.clock(recorder.elapsed) : "0:00")
                .font(.system(size: 52, weight: .light, design: .rounded).monospacedDigit())
                .foregroundStyle(seen && recorder.elapsed >= VoiceNote.warnAt ? Color.red : text)
            Text(seen ? "\(VoiceNote.clock(left.rounded(.up))) left" : "Up to \(VoiceNote.clock(VoiceNote.longest))")
                .font(.footnote).foregroundStyle(secondary)
            if seen, !recorder.inputName.isEmpty {
                Label(recorder.inputName, systemImage: "mic").font(.footnote).foregroundStyle(secondary).lineLimit(1)
            }
            Capsule().fill(secondary.opacity(0.2)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { box in
                        Capsule().fill(accent).frame(width: box.size.width * CGFloat(seen && !recorder.isPaused ? recorder.level : 0))
                            .animation(.linear(duration: 0.1), value: recorder.level)
                    }
                }
                .frame(maxWidth: 260)
        }
    }

    private var ready: some View {
        VStack(spacing: 16) {
            big("Record", "mic.fill") { flow.start() }
            destination
            Text("Saved as a note in \(VoiceSettings.folder).").font(.footnote).foregroundStyle(secondary)
        }
    }

    private var recording: some View {
        VStack(spacing: 14) {
            big("Stop and Save", "stop.fill") { flow.finish() }
            pill(recorder.isPaused ? "Resume" : "Pause", recorder.isPaused ? "play.fill" : "pause.fill") {
                if recorder.isPaused { recorder.resume() } else { recorder.pause() }
            }
            Button("Cancel", role: .destructive) { flow.cancel(); close() }.buttonStyle(.plain).foregroundStyle(.red)
            if recorder.isPaused { Text("Paused. Time isn't counting.").font(.footnote).foregroundStyle(secondary) }
        }
    }

    private func working(_ step: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(step).font(.callout).foregroundStyle(secondary)
        }
        .padding(.vertical, 8)
    }

    private func done(_ path: String, _ title: String, _ sent: Bool) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(accent)
            Text("Saved “\(title)”").font(.headline).foregroundStyle(text).multilineTextAlignment(.center)
            if sent { Text("Audio uploaded to Transistor.").font(.footnote).foregroundStyle(secondary) }
            if let note = flow.lastNotice { Text(note).font(.footnote).foregroundStyle(secondary).multilineTextAlignment(.center) }
            big("Open Note", "doc.text") { open(path) }
            pill("Record Another", "mic") { flow.reset() }
            Button("Done") { close() }.buttonStyle(.plain).foregroundStyle(secondary)
        }
    }

    private func failed(_ why: String) -> some View {
        VStack(spacing: 14) {
            Text(why).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            big("Try Again", "arrow.clockwise") { flow.reset() }
            Button("Close") { close() }.buttonStyle(.plain).foregroundStyle(secondary)
        }
    }

    /// Whether the audio goes to Transistor, and which show.
    @ViewBuilder private var destination: some View {
        if flow.canSend {
            VStack(spacing: 8) {
                Toggle("Transistor", isOn: $flow.sendToTransistor).toggleStyle(.switch).foregroundStyle(text)
                if flow.sendToTransistor {
                    Picker("Show", selection: $flow.showID) {
                        ForEach(VoiceSettings.shows) { Text($0.title).tag($0.id) }
                    }
                    .foregroundStyle(text)
                    Text(VoiceSettings.publishNow ? "Published right away." : "Kept as a draft in Transistor.")
                        .font(.footnote).foregroundStyle(secondary)
                }
            }
            .frame(maxWidth: 320)
        } else {
            Text("To send audio to Transistor, add your key and choose a show in Settings.")
                .font(.footnote).foregroundStyle(secondary).multilineTextAlignment(.center)
        }
    }

    private func big(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().fill(accent))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 320)
    }

    private func pill(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(accent)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().strokeBorder(accent, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 320)
    }
}

/// The Voice choices, as plain form rows: the Mac's Settings and the iPhone's
/// Settings screen each put them in a section of their own.
struct VoiceSettingsFields: View {
    @State private var key = VoiceSettings.apiKey
    @State private var folder = VoiceSettings.folder
    @State private var instructions = VoiceSettings.cleanInstructions
    @State private var keep = VoiceSettings.keepTranscript
    @State private var actions = VoiceSettings.actionItems
    @State private var publish = VoiceSettings.publishNow
    @State private var send = VoiceSettings.sendToTransistor
    @State private var shows = VoiceSettings.shows
    @State private var show = VoiceSettings.showID
    @State private var loading = false
    @State private var problem: String?
    @State private var waiting = VoiceQueue.standard.load().count
    var retry: () async -> Int = { 0 }

    var body: some View {
        Group {
            LabeledContent("Notes folder") {
                TextField("Voicenotes", text: $folder).multilineTextAlignment(.trailing)
                    .onSubmit { VoiceSettings.folder = folder }
                    .onChange(of: folder) { _, new in VoiceSettings.folder = new }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Clean-up instructions")
                TextField("Clean-up instructions", text: $instructions, axis: .vertical)
                    .labelsHidden().lineLimit(3...8).multilineTextAlignment(.leading)
                    .onChange(of: instructions) { _, new in VoiceSettings.cleanInstructions = new }
                if instructions != VoiceNote.standardInstructions {
                    Button("Use the Standard Instructions") { instructions = VoiceNote.standardInstructions }
                        .font(.footnote)
                }
            }
            Toggle("Keep the transcript too", isOn: $keep).onChange(of: keep) { _, new in VoiceSettings.keepTranscript = new }
            Toggle("List action items as tasks", isOn: $actions).onChange(of: actions) { _, new in VoiceSettings.actionItems = new }
            Toggle("Send audio to Transistor", isOn: $send).onChange(of: send) { _, new in VoiceSettings.sendToTransistor = new }
            SecureField("Transistor API key", text: $key)
                .onChange(of: key) { _, new in VoiceSettings.apiKey = new }
            Button {
                Task { await loadShows() }
            } label: {
                HStack { Text("Load Shows"); if loading { ProgressView().controlSize(.small) } }
            }
            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || loading)
            if !shows.isEmpty {
                Picker("Show", selection: $show) {
                    if !shows.contains(where: { $0.id == show }) { Text("Choose a show").tag("") }
                    ForEach(shows) { Text($0.title).tag($0.id) }
                }
                .onChange(of: show) { _, new in VoiceSettings.showID = new }
            }
            Toggle("Publish right away (otherwise a draft)", isOn: $publish).onChange(of: publish) { _, new in VoiceSettings.publishNow = new }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            if waiting > 0 {
                Button("Retry \(waiting) waiting upload\(waiting == 1 ? "" : "s")") { Task { waiting = await retry() } }
            }
        }
    }

    private func loadShows() async {
        loading = true
        defer { loading = false }
        do {
            let found = try await TransistorAPI(apiKey: VoiceSettings.apiKey).listShows()
            VoiceSettings.shows = found
            shows = found
            if !found.contains(where: { $0.id == show }) { show = found.first?.id ?? ""; VoiceSettings.showID = show }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// The Mac's Voicenotes settings window.
struct VoiceSettingsWindow: View {
    var retry: () async -> Int
    var body: some View {
        Form {
            Section {
                VoiceSettingsFields(retry: retry)
            } header: {
                Text("Voicenotes")
            } footer: {
                Text("Find your API key at dashboard.transistor.fm under Account > API. Recordings are up to 5 minutes. They are turned into text on this device, and the audio is deleted once Transistor has it.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 660)
    }
}

#if os(macOS)
/// The Mac's record panel, over the window.
struct VoicePanel: View {
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let flow: VoiceFlow

    init(palette: Palette, store: NoteStore) {
        self.palette = palette
        flow = VoiceDesk.shared.flow(store)
    }

    var body: some View {
        PanelCard(palette: palette, width: 440) {
            PanelHeading(title: "Audio Note", palette: palette)
            VoiceRecordView(flow: flow, accent: palette.accent, text: palette.text, secondary: palette.secondary,
                            cancelsOnClose: false,
                            open: { path in window.panel = nil; window.open(path) },
                            close: { window.panel = nil })
            HStack {
                Spacer()
                Button("Voicenote Settings…") { QuickCapture.shared.showVoiceSettings() }.buttonStyle(.link)
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
        }
    }
}

/// The one recording on the Mac, kept here so shortcuts work with the panel
/// shut: start, pause and stop from any app, and the menu bar mark follows.
@MainActor
final class VoiceDesk {
    enum Mark { case idle, recording, paused }
    static let shared = VoiceDesk()
    private(set) var flow: VoiceFlow?
    private var watching: [AnyCancellable] = []
    private weak var store: NoteStore?
    private var saved: String?     // the note the bar is showing as done

    func flow(_ store: NoteStore) -> VoiceFlow {
        self.store = store
        if let flow { return flow }
        let made = VoiceFlow(store: store)
        flow = made
        watching = [
            made.$stage.sink { stage in
                DispatchQueue.main.async { VoiceDesk.shared.changed(stage, paused: made.recorder.isPaused) }
            },
            made.recorder.$isPaused.sink { paused in
                DispatchQueue.main.async { VoiceDesk.shared.changed(made.stage, paused: paused) }
            },
        ]
        return made
    }

    private func changed(_ stage: VoiceFlow.Stage, paused: Bool) {
        switch stage {
        case .recording:
            saved = nil
            QuickCapture.shared.showRecording(paused ? .paused : .recording)
            if let flow, let look = QuickCapture.shared.look { RecordingBar.shared.show(flow, look: look) }
        case .working: QuickCapture.shared.showRecording(.idle)
        case .done(let path, _, _):
            QuickCapture.shared.showRecording(.idle)
            guard saved != path else { return }
            saved = path
            // The bar says it's saved, then leaves; longer if there's something to read.
            let wait = flow?.lastNotice == nil ? 6.0 : 12.0
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                if self?.saved == path { RecordingBar.shared.hide() }
            }
        case .failed(let why):
            QuickCapture.shared.showRecording(.idle)
            RecordingBar.shared.hide()
            QuickCapture.shared.say(why, error: true)
        case .ready:
            QuickCapture.shared.showRecording(.idle)
            RecordingBar.shared.hide()
        }
    }

    func open(_ path: String) {
        guard let id = store?.pages[path]?.noteID, let url = URL(string: "emerson://note/\(id)") else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSWorkspace.shared.open(url)
    }

    /// Starts a recording (from the shortcut or the menu), unless one is under way.
    func begin(_ store: NoteStore) {
        let flow = flow(store)
        switch flow.stage {
        case .recording, .working: return
        case .done, .failed: flow.reset()
        case .ready: break
        }
        flow.start()
    }

    func togglePause() {
        guard let flow, flow.stage == .recording else { return }
        if flow.recorder.isPaused { flow.recorder.resume() } else { flow.recorder.pause() }
    }

    func stop() { flow?.finish() }
}
#endif
