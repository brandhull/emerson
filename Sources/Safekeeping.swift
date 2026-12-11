import AppKit
import SwiftUI

/// Where the notes are kept on this Mac, and the daily backup of them.
@MainActor
final class Safekeeping: ObservableObject {
    static let folderKey = "notesFolder"
    static let backupKey = "backups"

    /// Emerson's own corner of the Library, apart from the notes.
    nonisolated static var support: String {
        let library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Emerson").path
    }
    nonisolated static var backups: String { support + "/Backups" }
    /// Earlier versions of notes, apart from the backups.
    nonisolated static var history: String { support + "/History" }
    /// Words that couldn't be saved to their note.
    nonisolated static var unsaved: String { backups + "/Unsaved" }

    /// The folder chosen in Settings, or the usual one.
    static func notesFolder(usual: String) -> String {
        UserDefaults.standard.string(forKey: folderKey) ?? usual
    }

    @Published private(set) var last: Date?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    /// Room the backups really take, and what Finder would add up. Nil until measured.
    @Published private(set) var room: (real: Int64, listed: Int64)?
    private let store: NoteStore
    private let usual: String
    private var timer: Timer?

    private var folder: String { Self.backups + "/" + Backups.folderName(for: store.root) }

    init(store: NoteStore, usual: String) {
        self.store = store
        self.usual = usual
        last = Backups.list(in: folder).last?.date
        // Looked at hourly, so an app left open still backs up each day.
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.backUp(onlyIfDue: true) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.backUp(onlyIfDue: true) }
    }

    func backUp(onlyIfDue: Bool = false) {
        let on = UserDefaults.standard.object(forKey: Self.backupKey) as? Bool ?? true
        guard !working, !onlyIfDue || on else { return }
        store.saveOpenEditors()
        working = true
        let root = store.root, folder = folder
        // Away from the window, which a large folder would otherwise hold up.
        Task.detached(priority: .utility) {
            var failure: String?
            do {
                if !onlyIfDue || Backups.due(of: root, in: folder) { try Backups.make(of: root, in: folder) }
            } catch {
                failure = error.localizedDescription
            }
            await MainActor.run { [failure] in
                self.working = false
                self.problem = failure
                self.last = Backups.list(in: folder).last?.date
                self.measure()
            }
        }
    }

    /// Measures the backups away from the window.
    func measure() {
        let folder = folder
        Task.detached(priority: .utility) {
            let found = Backups.room(in: folder)
            await MainActor.run { self.room = found }
        }
    }

    func showBackups() {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true))
    }

    // MARK: The notes folder

    /// Asks for another folder to keep notes in, then reopens Emerson on it.
    /// Nothing is moved or deleted.
    /// Emerson's own iCloud folder: iCloud Drive > Emerson, the same one the iPhone and
    /// iPad use. Needs the app signed with the iCloud container (see Mac/profile.sh).
    func useICloudFolder() {
        Task {
            let container = await Task.detached {
                FileManager.default.url(forUbiquityContainerIdentifier: "iCloud.com.brandonhull.emerson")
            }.value
            guard let container else {
                return tell("Emerson's iCloud folder isn't available",
                            "Check that you are signed in to iCloud and iCloud Drive is on, and that this build was signed with the iCloud container.")
            }
            let notes = container.appendingPathComponent("Documents", isDirectory: true)
            try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            chooseNotesFolder(preset: notes.standardizedFileURL.path)
        }
    }

    func chooseNotesFolder(preset: String? = nil) {
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.directoryURL = URL(fileURLWithPath: store.root).deletingLastPathComponent()
        chooser.prompt = "Choose"
        chooser.message = "Pick the folder to keep your notes in."
        guard let chosen = preset ?? (chooser.runModal() == .OK ? chooser.url?.standardizedFileURL.path : nil),
              chosen != store.root else { return }
        guard !Backups.within(chosen, store.root), !Backups.within(store.root, chosen),
              !Backups.within(chosen, Self.support), !Backups.within(Self.support, chosen) else {
            tell("That folder can't hold your notes", SafetyError.folderInside.localizedDescription)
            return
        }
        let name = (chosen as NSString).lastPathComponent
        let items = (try? FileManager.default.contentsOfDirectory(atPath: chosen))?.filter { !$0.hasPrefix(".") }
        guard let items else { return tell("“\(name)” can't be read", "Pick another folder.") }
        if items.isEmpty, !store.missing {
            switch ask("Copy your notes to “\(name)”?", "It is empty. Your current notes stay where they are either way.",
                       ["Copy My Notes", "Start Empty", "Cancel"]) {
            case 0:
                store.saveOpenEditors()
                do { try Backups.copyNotes(from: store.root, to: chosen) }
                catch { return tell("The notes weren't all copied", error.localizedDescription) }
            case 1: break
            default: return
            }
        } else {
            let notes = Fingerprint.of(chosen).filter { $0.contains(".md|") }.count
            let found = notes == 0 ? "It has no notes yet." : "It has \(notes == 1 ? "1 note" : "\(notes) notes")."
            guard ask("Use “\(name)” for your notes?", found + " Your current notes stay where they are.",
                      ["Use It", "Cancel"]) == 0 else { return }
        }
        if chosen == usual { UserDefaults.standard.removeObject(forKey: Self.folderKey) }
        else { UserDefaults.standard.set(chosen, forKey: Self.folderKey) }
        reopen()
    }

    private func reopen() {
        let fresh = NSWorkspace.OpenConfiguration()
        fresh.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: fresh) { _, error in
            Task { @MainActor in
                if error == nil { NSApp.terminate(nil) }
                else { self.tell("Quit and reopen Emerson", "It will use the new folder then.") }
            }
        }
    }

    /// Which button was pressed, counting from 0.
    private func ask(_ question: String, _ detail: String, _ buttons: [String]) -> Int {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = detail
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    private func tell(_ what: String, _ detail: String) { _ = ask(what, detail, ["OK"]) }
}

/// Settings for the notes folder and its backups.
struct SafekeepingSettings: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var safekeeping: Safekeeping
    @AppStorage(Safekeeping.backupKey) private var daily = true

    var body: some View {
        content.onAppear { safekeeping.measure() }
    }

    @ViewBuilder private var content: some View {
        Section("Notes folder") {
            Text((store.root as NSString).abbreviatingWithTildeInPath)
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button("Use Emerson’s iCloud Folder") { safekeeping.useICloudFolder() }
                Button("Choose…") { safekeeping.chooseNotesFolder() }
                Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: store.root, isDirectory: true)) }
                    .disabled(store.missing)
            }
            Text("Emerson reopens to use another folder. Nothing is moved or deleted.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Backups") {
            Toggle("Back up daily", isOn: $daily)
                .onChange(of: daily) { _, on in if on { safekeeping.backUp(onlyIfDue: true) } }
            LabeledContent("Last backup") {
                Text(safekeeping.working ? "Backing up…"
                     : safekeeping.last.map { "\(Day.string($0)), \($0.formatted(date: .omitted, time: .shortened))" } ?? "None yet")
            }
            HStack {
                Button("Back Up Now") { safekeeping.backUp() }.disabled(safekeeping.working || store.missing)
                Button("Show Backups") { safekeeping.showBackups() }
            }
            if let problem = safekeeping.problem {
                Text("The last backup failed: \(problem)").font(.caption).foregroundStyle(.red)
            }
            LabeledContent("Room they take, at most") {
                if let room = safekeeping.room {
                    Text("\(ByteCountFormatter.string(fromByteCount: room.real, countStyle: .file)) (Finder shows \(ByteCountFormatter.string(fromByteCount: room.listed, countStyle: .file)))")
                } else { Text("Measuring…") }
            }
            Text("Once a day when something changed; the last \(Backups.keep) are kept on this Mac. Keep an off-Mac backup too.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Shown over the window while the notes folder can't be found.
struct MissingFolder: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var safekeeping: Safekeeping
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Your notes folder can't be found", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.text)
            Text("\((store.root as NSString).abbreviatingWithTildeInPath)\nIt may have been moved or renamed, or be on a drive that isn't connected. Nothing is saved until it is back.")
                .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Try Again") { store.reload() }.buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
                Button("Choose Folder…") { safekeeping.chooseNotesFolder() }
                    .buttonStyle(PanelButtonStyle(palette: palette))
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.panel)
            .shadow(color: .black.opacity(0.32), radius: 32, y: 16))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
    }
}
