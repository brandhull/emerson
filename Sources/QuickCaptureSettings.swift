import SwiftUI
import ServiceManagement
import ApplicationServices

/// Settings for the menu bar item, its shortcuts and clips.
struct QuickCaptureSettings: View {
    @EnvironmentObject var store: NoteStore
    @State private var keys: [QuickKey: UInt32] = Dictionary(uniqueKeysWithValues: QuickKey.allCases.map { ($0, $0.keyCode) })
    @State private var taken = QuickCapture.shared.taken
    @State private var clipID = ClipStore.pageID
    @State private var addsSource = ClipStore.addsSource
    @State private var choosing = false
    @State private var query = ""
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var accessibility = AXIsProcessTrusted()
    @State private var recording = CGPreflightScreenCaptureAccess()
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Shortcuts") {
                ForEach(QuickKey.allCases) { key in
                    LabeledContent(key.title) {
                        HStack(spacing: 8) {
                            Text("⌃⌥⇧⌘").foregroundStyle(.secondary)
                            Picker(key.title, selection: Binding(
                                get: { keys[key] ?? key.usual },
                                set: { new in
                                    keys[key] = new
                                    key.keyCode = new
                                    QuickCapture.shared.registerKeys()
                                    taken = QuickCapture.shared.taken
                                })) {
                                ForEach(QuickKey.choices, id: \.code) { Text($0.label).tag($0.code) }
                            }
                            .labelsHidden().frame(width: 64)
                        }
                    }
                    if taken.contains(key) {
                        Text("Another app already has this one. Pick a different key.")
                            .font(.caption).foregroundStyle(.red)
                    } else if Set(QuickKey.allCases.filter { keys[$0] == keys[key] }).count > 1 {
                        Text("Two shortcuts share this key. Only one will work.")
                            .font(.caption).foregroundStyle(.red)
                    }
                }
                Text("All four use the hyper key (⌃⌥⇧⌘) so they never clash with Emerson’s own shortcuts, and a Stream Deck button can press them. They work from any app while Emerson is running.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Clips") {
                LabeledContent("Clip note") {
                    Button(clipTitle) { choosing = true }
                        .popover(isPresented: $choosing, arrowEdge: .bottom) { chooser }
                }
                Toggle("Add where each clip came from", isOn: $addsSource)
                    .onChange(of: addsSource) { ClipStore.addsSource = addsSource }
                Text("Under a clip comes a line with the app, and the page title and address when the app says them (Safari does).")
                    .font(.caption).foregroundStyle(.secondary)
                permission("Accessibility", ok: accessibility,
                           why: "to read the text selected in other apps",
                           ask: { SelectionGrabber.requestPermission(); ScreenCapture.openAccessibilitySettings() })
                permission("Screen Recording", ok: recording,
                           why: "to take a screenshot of an area",
                           ask: { ScreenCapture.requestPermission(); ScreenCapture.openSettings() })
            }
            Section("Start") {
                Toggle("Open Emerson when I log in", isOn: Binding(
                    get: { atLogin },
                    set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            atLogin = SMAppService.mainApp.status == .enabled
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                    }))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Text("The shortcuts need Emerson running. Closing every window leaves it running in the menu bar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 700)
        .onAppear {
            accessibility = AXIsProcessTrusted()
            recording = CGPreflightScreenCaptureAccess()
            atLogin = SMAppService.mainApp.status == .enabled
            taken = QuickCapture.shared.taken
        }
    }

    private var clipTitle: String {
        clipID.flatMap { store.page(withID: $0)?.title } ?? "Choose a note…"
    }

    private func permission(_ name: String, ok: Bool, why: String, ask: @escaping () -> Void) -> some View {
        LabeledContent(name) {
            if ok {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…", action: ask)
            }
        }
        .help("Needed \(why)")
    }

    /// A short list of notes to pick the clip note from.
    private var chooser: some View {
        let words = query.trimmingCharacters(in: .whitespaces)
        let notes: [Page] = words.isEmpty ? store.recentPages : store.search(words).titles.prefix(8).map(\.page)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Find a note", text: $query).textFieldStyle(.roundedBorder)
            ForEach(notes) { page in
                Button {
                    guard let id = page.noteID else { return }
                    ClipStore.pageID = id
                    clipID = id
                    choosing = false
                } label: {
                    HStack {
                        Text(page.title).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(store.context(of: page)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if notes.isEmpty { Text("Nothing matches.").foregroundStyle(.secondary) }
        }
        .padding(14).frame(width: 340)
    }
}
