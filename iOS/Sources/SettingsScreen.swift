import SwiftUI

/// Settings in one column. Everything here does something in the mockup.
struct SettingsSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Nav.opensToKey) private var opensTo = Area.daily.rawValue
    @AppStorage(NoteFont.defaultKey) private var defaultFont = NoteFont.system.rawValue
    @AppStorage(Writing.weekStart) private var weekStart = 1
    @AppStorage(Writing.smartQuotes) private var smartQuotes = true
    @AppStorage(Writing.spelling) private var spelling = true
    @AppStorage(Writing.correction) private var correction = true
    @State private var survey: Downloader.Survey?

    var body: some View {
        SheetFrame(title: "Settings", confirm: nil) {
            Section("Text size") {
                Picker("Text size", selection: $look.textStep) {
                    ForEach(TextStep.allCases) { Text("\($0.points)").tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Notes read like this: \(look.textStep.points) point text, the same numbers as the Mac's slider (which starts at 15). They move up or down with the text size set on this device.")
                    .font(Typo.body).foregroundStyle(look.palette.text)
            }
            Section("Font") {
                Picker("Font for notes", selection: $defaultFont) {
                    ForEach(NoteFont.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            Section("Opens to") {
                Picker("Opens to", selection: $opensTo) {
                    ForEach([Area.daily, .tasks, .notes]) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            Section("Appearance") {
                Picker("Mode", selection: $look.appearance) {
                    ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Theme", selection: $look.themeName) {
                    ForEach(Theme.all) { Text($0.name).tag($0.name) }
                }
            }
            Section("Notifications") {
                DueSummarySettings()
            }
            Section("Writing") {
                Toggle("Smart quotes", isOn: $smartQuotes)
                Toggle("Check spelling while typing", isOn: $spelling)
                Toggle("Correct spelling automatically", isOn: $correction)
            }
            Section("Weeks") {
                Picker("Start on", selection: $weekStart) {
                    Text("Sunday").tag(1)
                    Text("Monday").tag(2)
                }
            }
            Section {
                VoiceSettingsFields(store: store)
            } header: {
                Text("Audio Notes")
            } footer: {
#if !PUBLIC
                Text("Recordings are up to 5 minutes, turned into text on this device. The audio is deleted once Transistor has it.")
#else
                Text("Recordings are up to 5 minutes, turned into text on this device. The audio is deleted once the note is written.")
#endif
            }
            Section {
                LabeledContent("Version", value: AppVersion.text)
            }
            Section {
                LabeledContent("Notes", value: session.folderName)
                if !session.invented {
                    // What the phone itself knows about this folder, to see why a change may not be travelling.
                    LabeledContent("Folder", value: Self.shortPath(store.root))
                    LabeledContent("In iCloud Drive", value: survey.map { $0.cloud ? "Yes" : "No, on this device only" } ?? "…")
                    if let survey, survey.cloud {
                        LabeledContent("Files", value: "\(survey.total), \(survey.cloudFiles) in iCloud")
                        LabeledContent("Waiting to download", value: "\(survey.down)")
                        LabeledContent("Waiting to upload", value: "\(survey.up)")
                        ForEach(survey.upNames, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                Button("Choose a Different Folder…") {
                    dismiss()
                    session.chooseAgain()
                }
                if session.invented {
                    Button("Start the Invented Notes Over", role: .destructive) {
                        Seed.reset()
                        store.reload()
                        nav.paths = [:]
                        nav.choose(.notes)
                        dismiss()
                    }
                }
            } header: {
                Text("Where your notes are")
            } footer: {
                Text(session.invented ? "These notes are made up and kept on this device only."
                     : "Changes here and on your other devices reach each other through iCloud Drive.")
            }
        }
        .task {
            let root = URL(fileURLWithPath: store.root)
            survey = await Task.detached { Downloader.survey(root) }.value
        }
    }

    /// The last parts of a path, enough to tell which folder it is.
    static func shortPath(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.suffix(3).joined(separator: "/")
    }
}


/// The version and build number, as in Settings: `0.3.0 (97)`.
enum AppVersion {
    static var text: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
