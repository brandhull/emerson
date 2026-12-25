import AppIntents
import SwiftUI
import UniformTypeIdentifiers

// Shortcuts actions and `emerson://` links. Both go through `Quick`, which
// waits for the notes to be ready (the app may have been started just for this).

enum Quick {
    struct NotReady: LocalizedError {
        var errorDescription: String? { "Emerson has no notes folder yet. Open the app and choose one." }
    }

    /// The store, once the notes folder is open. Waits for iCloud downloads.
    @MainActor
    static func store() async throws -> NoteStore {
        for _ in 0..<120 {
            if let store = Session.shared.store, Session.shared.stage == .ready { return store }
            if Session.shared.stage == .choosing, Session.shared.store == nil, Session.shared.problem != nil { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        throw NotReady()
    }

    /// Adds a task: due on `due`, or in today's note with no date.
    @MainActor
    static func addTask(_ text: String, due: String?) async throws {
        let store = try await store()
        if let due { try store.addTask(text, on: due) }
        else { try store.addTask(text, due: nil, to: try store.makeDailyNote(Day.today)) }
    }

    /// Makes a note named `title` (or from the first line of the words) in
    /// `folder` (the Inbox when none), with words, a link and pictures.
    @MainActor
    @discardableResult
    static func addNote(title: String?, text: String?, link: URL?, pictures: [Data], folder: String?) async throws -> String {
        let store = try await store()
        var target = folder ?? store.inbox
        if folder == nil { try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true) }
        if !FileManager.default.fileExists(atPath: target) { target = store.inbox }
        var body = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if body == [""] { body = [] }
        var name = (title ?? "").trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            name = link.map { $0.host() ?? $0.absoluteString }
                ?? body.first.map { String($0.prefix(60)) } ?? "Note \(Day.today)"
            if link == nil, let first = body.first, first.count <= 60 { body.removeFirst() }
        }
        let path = try store.addNote(name, in: target)
        var lines = body
        if let link { lines.append("[\(link.absoluteString)](\(link.absoluteString))") }
        do {
            try add(lines, pictures: pictures, to: path, in: store)
        } catch {
            // No half-made note is left behind: whoever asked tries again.
            try? Coordinated.remove(path)
            try? Coordinated.remove(String(path.dropLast(3)))
            store.reload()
            throw error
        }
        return path
    }

    /// Adds words and pictures to a note in one write, so it gets all or none.
    @MainActor
    private static func add(_ words: [String], pictures: [Data], to path: String, in store: NoteStore) throws {
        var lines = words, copied: [String] = []
        let own = String(path.dropLast(3)) + "/" + Attachments.folderName
        let list = { Set((try? FileManager.default.contentsOfDirectory(atPath: own)) ?? []) }
        let had = list()
        do {
            for (i, data) in pictures.enumerated() {
                let kept = try Attachments.keep(data, named: "Picture \(Day.today) \(i + 1).jpg", for: path)
                lines += (lines.isEmpty ? [] : [""]) + ["![Picture](\(kept))"]
            }
            if !lines.isEmpty { try store.append(lines, to: path) }
        } catch {
            copied = list().subtracting(had).map { own + "/" + $0 }
            copied.forEach { try? FileManager.default.removeItem(atPath: $0) }
            throw error
        }
    }
}

extension Quick {
    /// Puts a share-sheet capture where it was sent.
    @MainActor
    static func file(_ item: Captures.Item, pictures: [Data]) async throws {
        let link = item.url.flatMap(URL.init(string:))
        let kind = item.destination ?? "inbox"
        let title = Captures.ownTitle(item.title, text: item.text)
        if kind == "today" || kind.hasPrefix("note:") {
            let store = try await store()
            let path: String
            if kind == "today" { path = try store.makeDailyNote(Day.today) }
            else if let page = store.page(withID: String(kind.dropFirst(5))) { path = page.path }
            else { _ = try await addNote(title: title, text: item.text, link: link, pictures: pictures, folder: nil); return }
            // A closed private note takes nothing, so it goes to the Inbox.
            if let text = Change.read(path), Vault.isSealed(text) {
                _ = try await addNote(title: title, text: item.text, link: link, pictures: pictures, folder: nil)
                return
            }
            var lines = [title, item.text].compactMap { $0 }.filter { !$0.isEmpty }
            if let link { lines.append("[\(link.absoluteString)](\(link.absoluteString))") }
            try add(lines, pictures: pictures, to: path, in: store)
            return
        }
        let folder = kind.hasPrefix("folder:") ? String(kind.dropFirst(7)) : nil
        _ = try await addNote(title: title, text: item.text, link: link, pictures: pictures, folder: folder)
    }

    /// Writes the folders and recent notes the share sheet can offer.
    @MainActor
    static func publishDestinations(_ store: NoteStore) {
        let folders = store.noteFolders.map { Captures.Index.Place(name: $0.name, key: "folder:" + $0.path) }
        let notes = store.pages.values
            .filter { $0.noteID != nil && !$0.locked && !$0.unreadable && $0.folders.first != "Templates"
                      && $0.folders.first != "Daily" && $0.folders.first != "Recently Deleted" }
            .sorted { $0.modified > $1.modified }.prefix(30)
            .map { Captures.Index.Place(name: $0.title, key: "note:" + $0.noteID!) }
        Captures.publish(Captures.Index(folders: folders, notes: Array(notes)))
    }
}

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a task to Emerson, in today's note or due on a day.")

    @Parameter(title: "Task") var text: String
    @Parameter(title: "Due Date") var due: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add task \(\.$text) due \(\.$due)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await Quick.addTask(text, due: due.map { Day.string($0) })
        return .result(dialog: "Added")
    }
}

struct AddNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Note"
    static let description = IntentDescription("Makes a note in Emerson from words, a link or pictures. It goes in the Inbox unless you choose a folder.")

    @Parameter(title: "Title") var name: String?
    @Parameter(title: "Text") var text: String?
    @Parameter(title: "Link") var link: URL?
    @Parameter(title: "Photos", supportedContentTypes: [.image]) var photos: [IntentFile]?
    @Parameter(title: "Folder Name", description: "A folder at the top level of your notes. Left empty, the Inbox.") var folder: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add note \(\.$name) with \(\.$text), \(\.$link) and \(\.$photos)") {
            \.$folder
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = try await Quick.store()
        var target: String?
        if let folder, !folder.isEmpty {
            target = store.noteFolders.first { $0.name.caseInsensitiveCompare(folder) == .orderedSame }?.path
        }
        let pictures = (photos ?? []).compactMap { file -> Data? in
            UIImage(data: file.data).flatMap { $0.jpegData(compressionQuality: 0.85) }
        }
        try await Quick.addNote(title: name, text: text, link: link, pictures: pictures, folder: target)
        return .result(dialog: "Saved")
    }
}

/// Starts an audio note. Shows up in Shortcuts and can be given to the Action Button
/// (Settings > Action Button > Shortcut > Emerson > Record an Audio Note).
struct RecordVoicenoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Record an Audio Note"
    static let description = IntentDescription("Opens Emerson and starts recording an audio note of up to five minutes.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Quick.wantsRecording = true
        NotificationCenter.default.post(name: .emersonRecord, object: nil)
        return .result()
    }
}

extension Notification.Name {
    static let emersonRecord = Notification.Name("emerson.record")
    static let emersonTasks = Notification.Name("emerson.tasks")
}

extension Quick {
    /// Set by the intent; Root opens the record sheet when it sees it (the app
    /// may still be starting, so the flag outlives the notification).
    @MainActor static var wantsRecording = false
    @MainActor static var wantsTasks = false
}

struct EmersonShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordVoicenoteIntent(), phrases: ["Record an audio note in \(.applicationName)"],
                    shortTitle: "Record Audio Note", systemImageName: "water.waves")
        AppShortcut(intent: AddTaskIntent(), phrases: ["Add a task in \(.applicationName)"],
                    shortTitle: "Add Task", systemImageName: "checkmark.square")
        AppShortcut(intent: AddNoteIntent(), phrases: ["Add a note in \(.applicationName)"],
                    shortTitle: "Add Note", systemImageName: "doc.badge.plus")
    }
}

// MARK: Links

/// What `emerson://` links do. Written for Shortcuts' "Open URLs" action and
/// for linking to a note from anywhere.
///
///     emerson://note/<note id>            open that note
///     emerson://folder/<folder id>        open that folder
///     emerson://daily                     Daily; emerson://daily/2026-12-01 a day
///     emerson://tasks   emerson://notes   those tabs
///     emerson://search?q=words            search for words
///     emerson://task?text=Buy milk&due=2026-12-03     add a task (due optional)
///     emerson://record                    start recording an audio note
///     emerson://new?title=T&text=words&url=https://…&folder=Name   make a note
enum EmersonLink {
    @MainActor
    static func open(_ url: URL, store: NoteStore, nav: Nav) {
        guard url.scheme == "emerson", let action = url.host() else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        let rest = url.pathComponents.dropFirst().first
        switch action {
        case "note":
            if let rest, let page = store.page(withID: rest) { nav.open(.note(page.path)) }
            else { nav.say("That note isn't here.") }
        case "folder":
            if let rest, let folder = Library.folder(withID: rest, root: store.root) { nav.show(.notes); nav.open(.folder(folder)) }
            else { nav.say("That folder isn't here.") }
        case "daily":
            nav.show(.daily)
            if let rest, Day.date(rest) != nil { nav.day = rest }
        case "tasks": nav.show(.tasks)
        case "notes": nav.show(.notes)
        case "search": nav.show(.search)
        case "task":
            guard let text = value("text") else { return }
            let due = value("due").flatMap { Day.date($0) != nil ? $0 : nil }
            nav.attempt {
                if let due { try store.addTask(text, on: due) }
                else { try store.addTask(text, due: nil, to: try store.makeDailyNote(Day.today)) }
            }
            nav.say("Task added")
        case "new":
            let folder = value("folder").flatMap { name in
                store.noteFolders.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.path
            }
            Task {
                do {
                    let path = try await Quick.addNote(title: value("title"), text: value("text"),
                                                       link: value("url").flatMap(URL.init(string:)), pictures: [], folder: folder)
                    nav.show(.notes)
                    nav.open(.note(path))
                } catch { nav.say(error.localizedDescription) }
            }
        default: break
        }
    }
}
