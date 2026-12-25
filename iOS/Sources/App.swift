import SwiftUI

@main
struct EmersonApp: App {
    @StateObject private var session: Session
    @StateObject private var look = Look()

    init() {
        // The Mac makes the weekly note by itself. Two devices doing it would
        // make two of the same note, so this one only does it by hand.
        UserDefaults.standard.register(defaults: [Weekly.autoKey: false])
        DueNotifier.shared.listen()
        _session = StateObject(wrappedValue: Session.shared)
    }

    var body: some Scene {
        WindowGroup {
            Gate()
                .environmentObject(session)
                .environmentObject(look)
                .tint(look.palette.accent)
                .onAppear { look.apply() }
        }
    }
}

/// Notes, once there are some to show; otherwise the welcome screen.
struct Gate: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var look: Look

    var body: some View {
        if let store = session.store, let nav = session.nav, session.stage == .ready {
            Root()
                .environmentObject(store)
                .environmentObject(nav)
        } else {
            Welcome()
        }
    }
}

/// The invented notes: packed into the app, copied out on first launch.
enum Seed {
    static var folder: String { URL.documentsDirectory.path + "/Notes" }

    static func prepare() -> String {
        if !FileManager.default.fileExists(atPath: folder) { reset() }
        return folder
    }

    static func reset() {
        let files = FileManager.default
        try? files.removeItem(atPath: folder)
        if let packed = Bundle.main.url(forResource: "SeedNotes", withExtension: nil) {
            try? files.copyItem(atPath: packed.path, toPath: folder)
        }
    }
}

struct Root: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var session: Session
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    @State private var started = false
    @AppStorage(NoteFont.defaultKey) private var defaultFont = NoteFont.system.rawValue

    var body: some View {
        Group {
            if nav.wide { PadRoot() } else { PhoneRoot() }
        }
        .id(defaultFont)
        .onOpenURL { EmersonLink.open($0, store: store, nav: nav) }
        .onReceive(NotificationCenter.default.publisher(for: .emersonRecord)) { _ in startRecordingIfAsked() }
        .onReceive(NotificationCenter.default.publisher(for: .emersonTasks)) { _ in showTasksIfAsked() }
        .overlay(alignment: .bottom) { ToastView() }
        .overlay(alignment: .top) { SyncBanner() }
        .tint(look.palette.accent)
        .sheet(item: $nav.sheet) { sheet in
            SheetContent(sheet: sheet)
                .environmentObject(store).environmentObject(look).environmentObject(nav)
                .environmentObject(session)
                .tint(look.palette.accent)
        }
        // Links to notes open here; other links go to whatever handles them.
        .environment(\.openURL, OpenURLAction { url in
            guard url.isFileURL, url.pathExtension.lowercased() == "md" else { return .systemAction }
            let path = NoteStore.path(followed: url, in: store.root)
            if store.pages[path] != nil { nav.open(.note(path)) }
            else { nav.say("That note is missing.") }
            return .handled
        })
        .onChange(of: width, initial: true) { nav.adapt(wide: width == .regular) }
        .onChange(of: phase) { if phase == .active { look.apply(); store.lookAgain(); fileCaptures(); startRecordingIfAsked(); showTasksIfAsked() } }
        .onAppear {
            look.apply()
            guard !started else { return }
            started = true
            nav.adapt(wide: width == .regular)
            fileCaptures()
            startRecordingIfAsked()
            showTasksIfAsked()
        }
    }

    /// The Action Button or a Shortcut asked for a recording: open the sheet and begin.
    private func startRecordingIfAsked() {
        guard Quick.wantsRecording else { return }
        Quick.wantsRecording = false
        if case .recordNow = nav.sheet { return }
        nav.sheet = .recordNow
    }


    /// A tap on the morning summary.
    private func showTasksIfAsked() {
        guard Quick.wantsTasks else { return }
        Quick.wantsTasks = false
        nav.sheet = nil
        nav.show(.tasks)
    }

    @MainActor private static var filing = false

    /// Files what other apps' share sheets left: as notes in the Inbox, or
    /// where each one was sent. Also tells the share sheet what it may offer.
    private func fileCaptures() {
        Task { @MainActor in
            // Opening asks twice at once; two passes would file a capture twice.
            guard !Self.filing else { return }
            Self.filing = true
            defer { Self.filing = false }
            guard let store = try? await Quick.store() else { return }
            Quick.publishDestinations(store)
#if !PUBLIC
            Task { await VoiceUploads.run(store: store) }
#endif
            var made = 0, failed = 0
            for (dir, item) in Captures.waiting() {
                let pictures = item.pictures.compactMap { try? Data(contentsOf: dir.appendingPathComponent($0)) }
                do {
                    try await Quick.file(item, pictures: pictures)
                    try? FileManager.default.removeItem(at: dir)
                    made += 1
                } catch { failed += 1 }      // kept for next time; the rest still go
            }
            if failed > 0 { nav.say(failed == 1 ? "A share couldn't be added yet" : "\(failed) shares couldn't be added yet") }
            else if made > 0 { nav.say(made == 1 ? "Added to Emerson" : "Added \(made) captures to Emerson") }
            Quick.publishDestinations(store)
        }
    }
}

/// Opens at a chosen screen, for looking at the mockup from a script:
/// `-screen notes`, `-screen note:Church/Church Tasks`, and so on.
enum LaunchScreen {
    @MainActor static func show(store: NoteStore, nav: Nav) {
        guard let asked = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["screen"] as? String
        else { return }
        let parts = asked.split(separator: ":", maxSplits: 1).map(String.init)
        let name = parts.first ?? "", rest = parts.count > 1 ? parts[1] : ""
        func go(_ area: Area, _ route: Route? = nil) {
            nav.show(area)
            if let route { nav.open(route) }
        }
        switch name {
        case "daily": go(.daily)
        case "tasks": go(.tasks)
        case "notes": go(.notes)
        case "search": go(.search)
        case "folder": go(.notes, .folder(store.root + "/" + rest))
        case "note": go(.notes, .note(store.root + "/" + rest + ".md"))
        case "edit": go(.notes, .note(store.root + "/" + rest + ".md", edit: true))
        case "day": go(.daily, .note(store.root + "/Daily/" + (rest.isEmpty ? Day.today : rest) + ".md"))
        case "capture": nav.sheet = .capture
        case "record": nav.sheet = .recordNow
        case "new": nav.sheet = .newNote(folder: nil, template: nil)
        case "task": go(.tasks); nav.sheet = .addTask
        case "settings": go(.notes); nav.sheet = .settings
        default: break
        }
    }
}
