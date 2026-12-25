import Combine
import Foundation

/// One markdown file. `path` is its identity within the mockup.
struct Page: Identifiable, Hashable {
    let path: String
    var id: String { path }
    var title: String
    var starred: Bool
    var pinned = false           // kept at the top of its folder; at most two there
    var parent: String?          // the page this is a sub-page of
    var folders: [String]        // real folders above its document
    var body: String
    var modified: Date
    var created: Date
    var noteID: String?          // stays with the note wherever it moves
    var unreadable = false       // its file is there but can't be read as text
    var locked = false           // a private note, its words encrypted in the file
    var font: NoteFont?          // its own font; none means the Settings default
    var shownFont: NoteFont { font ?? NoteFont.preferred }
    var open = false             // a locked note that has been unlocked, its words readable
    var wideChoice: Bool?        // `width: wide` or `width: usual` in its header; none follows Settings
    static let defaultWideKey = "defaultWide"
    /// Whether this note is drawn in the wide column on the Mac.
    var wide: Bool { wideChoice ?? UserDefaults.standard.bool(forKey: Self.defaultWideKey) }

    var url: URL { URL(fileURLWithPath: path) }
    /// The folder that holds this page's sub-pages shares its file name.
    var baseName: String { url.deletingPathExtension().lastPathComponent }
}

struct Folder: Identifiable {
    let path: String
    var id: String { path }
    var name: String
    var folders: [Folder]
    var pages: [String]
}

/// The open tasks on one page, as gathered by a folder's Tasks document.
struct TaskGroup: Identifiable {
    var page: Page
    var tasks: [TaskLines.Entry]
    var id: String { page.path }
}

struct SearchResult: Identifiable {
    var page: Page
    var snippet: String?
    var id: String { page.path }
}

/// Reads the notes folder and makes the few changes the mockup allows:
/// stars, checkboxes, moving pages and a new week from the template.
@MainActor
final class NoteStore: ObservableObject {
    let root: String
    private var watcher: FolderWatcher?
    private var settingsKeeper: SettingsKeeper?
    /// Earlier versions, kept in Emerson's Library folder for this notes folder.
    private lazy var history = HistoryKeeper(root: Safekeeping.history + "/" + Backups.folderName(for: root))
    private var historyKeys: [String: String] = [:]     // by note path
    private var lastBodies: [String: String] = [:]      // as last handed over, by key
    private var sweptHistory = false
    /// Notes edited in two places, waiting for a choice.
    @Published private(set) var conflicts: [Conflict] = []
    private var twins: [Conflict] = []      // second files holding a note
    private var setAside: [Conflict] = []   // versions iCloud holds back
    private var cloudTimer: Timer?
    private var weekTimer: Timer?
    private var lookingAtCloud = false, lookAtCloudAgain = false
    private var seen: [String] = []     // the folder as last read
    /// The notes folder isn't there: moved, renamed or on a drive not attached.
    @Published private(set) var missing = false
    private var children: [String: [String]] = [:]   // sub-pages, in order
    /// Notes holding nothing but sub-notes, each with the ones it lists.
    private var listings: [String: Set<String>] = [:]
    private(set) var index = SearchIndex()
    /// What was last read of each note, by path, so that a reload only reads
    /// the files that have changed since.
    private var reads: [String: Read] = [:]
    private var dates: [String: String] = [:]
    private(set) var dueTasks: [DueTask] = []       // open ones, outside templates
    /// Told the due tasks each time the notes are read.
    var dueWatch: (([DueTask]) -> Void)?
    private(set) var dailyDays: Set<String> = []    // days that have a note
    var dailyFolder: String { root + "/Daily" }
    var templatesFolder: String { root + "/Templates" }
    /// Turned off in Settings, the daily folder is just another folder.
    @Published var dailyEnabled = UserDefaults.standard.object(forKey: "dailyNotes") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(dailyEnabled, forKey: "dailyNotes")
            reload()
        }
    }
    /// The sort orders picked by hand, by folder below the root.
    private var orders = UserDefaults.standard.dictionary(forKey: "sortOrders") as? [String: String] ?? [:]
    /// Sent when pages move, before the new listing is published.
    let relocated = PassthroughSubject<Relocation, Never>()
    /// Sent when something is deleted, with its path less any ".md".
    let removed = PassthroughSubject<String, Never>()
    @Published private(set) var deleted: [Deleted] = []
    /// Where weekly notes are made, below the root (empty for the top level),
    /// and the template they are made from. Both follow if renamed or moved.
    @Published var weeklyFolder = UserDefaults.standard.string(forKey: "weeklyFolder") ?? "Weekly" {
        didSet { UserDefaults.standard.set(weeklyFolder, forKey: "weeklyFolder") }
    }
    @Published var weeklyTemplate = UserDefaults.standard.string(forKey: "weeklyTemplate") ?? "Templates/Weekly Template" {
        didSet { UserDefaults.standard.set(weeklyTemplate, forKey: "weeklyTemplate") }
    }
    @Published private(set) var tree = Folder(path: "", name: "", folders: [], pages: [])
    /// How many notes each folder holds, counting those in its sub-folders and
    /// sub-notes. A folder with none is missing.
    @Published private(set) var folderCounts: [String: Int] = [:]
    @Published private(set) var pages: [String: Page] = [:]
    @Published private(set) var recents: [String] = UserDefaults.standard.stringArray(forKey: "recents") ?? []

    /// The path, as `pages` is keyed, of the note a link leads to. Following a
    /// link drops the "/private" an iPhone or iPad puts ahead of the notes
    /// folder, so it is put back as `root` has it.
    nonisolated static func path(followed url: URL, in root: String) -> String {
        let path = url.standardizedFileURL.path
        let plain = URL(fileURLWithPath: root).standardizedFileURL.path
        return path.hasPrefix(plain + "/") ? root + path.dropFirst(plain.count) : path
    }

    init(root: String) {
        self.root = root
        reload()
        settingsKeeper = SettingsKeeper(root: root)
        NotificationCenter.default.addObserver(forName: SettingsSync.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeSyncedSettings() }
        }
        watcher = FolderWatcher(folder: root) { [weak self] in self?.lookAgain() }
        // iCloud can set a version aside without changing any file here.
        cloudTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookForSetAside() }
        }
        weekTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.makeWeekAutomatically() }
        }
    }

    /// Reads the notes again if anything in the folder differs from last time:
    /// another app, a sync, or Finder.
    /// Settings another device changed: the ones held in this store.
    private func takeSyncedSettings() {
        let d = UserDefaults.standard
        if let v = d.object(forKey: "dailyNotes") as? Bool, v != dailyEnabled { dailyEnabled = v }
        if let v = d.string(forKey: "weeklyFolder"), v != weeklyFolder { weeklyFolder = v }
        if let v = d.string(forKey: "weeklyTemplate"), v != weeklyTemplate { weeklyTemplate = v }
    }

    func lookAgain() {
        settingsKeeper?.reconcile()
        if Fingerprint.of(root) != seen || missing == FileManager.default.fileExists(atPath: root) { reload() }
    }

    private func checkFolder() throws {
        guard FileManager.default.fileExists(atPath: root) else { throw SafetyError.folderMissing }
    }

    // MARK: Editing

    /// Open editors, each asked to save before the notes are changed any other way.
    private var editors: [UUID: () -> Void] = [:]

    func addEditor(_ save: @escaping () -> Void) -> UUID {
        let id = UUID()
        editors[id] = save
        return id
    }

    func removeEditor(_ id: UUID) { editors[id] = nil }

    private func flushEditors() { editors.values.forEach { $0() } }

    /// Has every open editor save, before the folder is copied.
    func saveOpenEditors() { flushEditors() }

    func save(_ body: String, to path: String, was: String) throws -> Library.Saved {
        defer { reload() }
        return try Library.save(body, to: path, was: was)
    }

    func newSubPage(_ title: String, under path: String) throws -> String {
        defer { reload() }
        return try Library.newSubPage(title, under: path)
    }

    /// A sub-note with nothing listed on its parent's page. Returns its file.
    func makeSubNote(_ title: String, under path: String) throws -> String {
        defer { reload() }
        return try Library.makeSubPage(title, under: path).file
    }

    // MARK: Reading

    func reload() {
        // Noted first, so a change made while reading is looked at again.
        seen = Fingerprint.of(root)
        let gone = !FileManager.default.fileExists(atPath: root)
        if gone != missing { missing = gone }
        var found: [String: Page] = [:]
        var now: [String: Read] = [:]
        var listing = scanFolder(root, name: "Notes", folders: [], into: &found, reading: &now)
        reads = now     // notes that have gone are forgotten
        // Daily notes are reached through Daily Notes, not the folder list.
        if dailyEnabled { listing.folders.removeAll { $0.path == dailyFolder } }
        tree = listing
        folderCounts = Library.folderCounts(of: found.keys, root: root)
        // A private note's tasks stay out of the lists, even while it is open.
        dueTasks = found.values.filter { $0.folders.first != "Templates" && !$0.locked }.flatMap { page in
            reads[page.path]?.due ?? Self.due(page)
        }
        dueWatch?(dueTasks)
        dailyDays = Set(found.keys.compactMap { dailyDay(of: $0) })
        children = Self.childLists(found)
        sortListings(found)
        dates = found.mapValues { sortKey($0, in: found) }
        index.update(found.values.map { page in
            SearchNote(path: page.path, title: page.title, context: context(of: page, in: found),
                       body: page.locked ? "" : page.body,
                       date: dates[page.path] ?? "", isTemplate: page.folders.first == "Templates")
        })
        pages = found
        deleted = Library.deleted(root)
        keepVersions(found)
        twins = Conflicts.copies(found.values.filter { !$0.unreadable }.map { (path: $0.path, id: $0.noteID) })
        publishConflicts()
        lookForSetAside()
    }

    // MARK: Edited in two places

    private func publishConflicts() {
        let all = twins + setAside.filter { pages[$0.path] != nil }
        if all != conflicts { conflicts = all }
    }

    /// Asks iCloud, away from the window, for versions it has set aside.
    func lookForSetAside() {
        // One look at a time; asked meanwhile, it looks once more after.
        guard !lookingAtCloud else { return lookAtCloudAgain = true }
        lookingAtCloud = true
        let paths = Array(pages.keys), folder = root
        Task.detached(priority: .utility) {
            let cloud = FileManager.default.isUbiquitousItem(at: URL(fileURLWithPath: folder))
            let found = cloud ? CloudVersions.conflicts(among: paths) : []
            await MainActor.run {
                self.setAside = found
                self.publishConflicts()
                self.lookingAtCloud = false
                if self.lookAtCloudAgain {
                    self.lookAtCloudAgain = false
                    self.lookForSetAside()
                }
            }
        }
    }

    /// One side of a conflict, to show and to choose between.
    struct Side {
        var name: String        // a device, or a file
        var date: Date
        var text: String        // the whole file
    }

    /// The note as it reads, and the other version of it.
    func sides(of conflict: Conflict) -> (note: Side, other: Side)? {
        func side(_ path: String, _ name: String) -> Side? {
            guard let text = Change.read(path) else { return nil }
            let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
            return Side(name: name, date: date, text: text)
        }
        let file = { (path: String) in "“\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)”" }
        switch conflict.other {
        case .copy(let twin):
            guard let a = side(conflict.path, file(conflict.path)), let b = side(twin, file(twin)) else { return nil }
            return (a, b)
        case .version(let held):
            guard let version = CloudVersions.version(of: conflict.path, at: held),
                  let a = side(conflict.path, CloudVersions.device(of: conflict.path) ?? "This Mac"),
                  var b = side(held, version.localizedNameOfSavingComputer ?? "Other device") else { return nil }
            b.date = version.modificationDate ?? b.date
            return (a, b)
        }
    }

    /// Does what was chosen. Whatever isn't kept stays to be found again: in
    /// Earlier Versions, and a second file also in Recently Deleted.
    func resolve(_ conflict: Conflict, _ choice: Resolution) throws {
        flushEditors()
        defer { reload() }
        guard let sides = sides(of: conflict) else { throw SafetyError.unreadable(pages[conflict.path]?.title ?? "This note") }
        if let key = historyKeys[conflict.path] {
            // Both sets of words go on record before either is let go.
            history.record([(key, Self.split(sides.other.text).body), (key, Self.split(sides.note.text).body)])
            lastBodies[key] = nil
        }
        let from: String = if case .copy = conflict.other { "other version" } else { sides.other.name }
        try Conflicts.resolve(conflict, choice, other: sides.other.text, from: from, root: root)
        if case .version(let held) = conflict.other, let version = CloudVersions.version(of: conflict.path, at: held) {
            try CloudVersions.settle(version)
            setAside.removeAll { $0 == conflict }
        }
    }

    // MARK: Fonts

    /// Gives a note one of the two fonts. A style, not an edit.
    @discardableResult
    func setFont(_ path: String, _ font: NoteFont?) throws -> Change {
        try rewrite(path, touching: false) { lines in
            guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return }
            var head = Array(lines[1..<end]).filter { NoteFont.from(header: $0) == nil }
            if let font { head.append("font: \(font.rawValue)") }
            lines.replaceSubrange(1..<end, with: head)
        }
    }

    // MARK: Width

    /// Gives a note the wide column (or the usual one). A style, not an edit.
    @discardableResult
    func setWide(_ path: String, _ wide: Bool?) throws -> Change {
        try rewrite(path, touching: false) { lines in
            guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return }
            var head = Array(lines[1..<end]).filter { $0 != "width: wide" && $0 != "width: usual" }
            if let wide { head.append(wide ? "width: wide" : "width: usual") }
            lines.replaceSubrange(1..<end, with: head)
        }
    }

    // MARK: Private notes

    /// Makes a note private: its words are encrypted in its file, and any
    /// earlier versions kept of it are deleted (they would be readable).
    func lock(_ path: String, passphrase: String) throws {
        flushEditors()
        defer { reload() }
        guard let page = pages[path], !page.locked else { throw VaultError.notLocked }
        guard let text = Vault.read(path) else { throw SafetyError.unreadable(page.title) }
        let (sealed, _) = try Vault.lock(text, passphrase: passphrase)
        try Library.write(sealed, to: path)
        if let key = historyKeys[path] {
            history.forget(key: key)
            lastBodies[key] = nil
        }
    }

    /// Opens a private note for reading and writing until it is locked again.
    func unlock(_ path: String, passphrase: String) throws {
        defer { reload() }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw SafetyError.unreadable(pages[path]?.title ?? "This note")
        }
        try Vault.unlock(text, passphrase: passphrase)
    }

    /// Locks an open note again (every one, with no path).
    func lockAgain(_ path: String? = nil) {
        flushEditors()
        if let path, let id = pages[path]?.noteID { Vault.lockAgain(id: id) } else { Vault.lockAgain() }
        reload()
    }

    /// Takes the lock off an open note for good: its words go back in the
    /// file in the clear.
    func removeLock(_ path: String) throws {
        flushEditors()
        defer { reload() }
        guard let page = pages[path], page.locked else { throw VaultError.notLocked }
        guard page.open, let text = Vault.read(path), let plain = Vault.unlocked(text) else { throw VaultError.locked }
        try Library.write(plain, to: path)
        if let id = page.noteID { Vault.lockAgain(id: id) }
    }

    // MARK: Earlier versions

    /// Hands over whatever notes say something new, whoever changed them.
    private func keepVersions(_ found: [String: Page]) {
        // Earlier versions are kept as plain words, so never of a private note.
        let notes = found.values.filter { !$0.unreadable && !$0.locked }
        historyKeys = History.keys(notes.map { (path: $0.path, id: $0.noteID) })
        var changed: [(key: String, body: String)] = []
        for note in notes {
            guard let key = historyKeys[note.path], lastBodies[key] != note.body else { continue }
            lastBodies[key] = note.body
            changed.append((key, note.body))
        }
        history.record(changed)
        // Old ones are cleared once a run. Never while the notes can't be seen.
        if !sweptHistory, !notes.isEmpty {
            sweptHistory = true
            history.sweep(present: Set(historyKeys.values))
        }
    }

    /// A note's earlier versions, newest first: those that differ from it now.
    func versions(of path: String) -> [(date: Date, body: String)] {
        guard let key = historyKeys[path], let now = pages[path]?.body else { return [] }
        return history.versions(of: key).filter { $0.body != now }
    }

    /// Puts an earlier version's words back. The note keeps its title and star.
    @discardableResult
    func restoreVersion(_ body: String, to path: String) throws -> Change {
        try rewrite(path) { lines in
            let head = Array(lines[..<TaskLines.bodyStart(lines)])
            lines = head + (head.isEmpty ? [] : [""]) + body.components(separatedBy: "\n") + [""]
        }
    }

    /// On iPhone and iPad a note iCloud hasn't sent yet is left out of the
    /// list, because reading it would wait on the network: it appears when it
    /// lands. (Reading a note that has no words yet is what made opening wait.)
    static var skipsUndownloaded = false

    static func notDownloaded(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return values?.isUbiquitousItem == true && values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// A file as it stood when read. Any write changes it: a new file takes its
    /// place, and the time of that can't be put back the way an edit date can.
    private struct FileStamp: Equatable {
        var file: UInt64, size: Int64
        var edited: Int, editedNanos: Int, changed: Int, changedNanos: Int, birth: Int, birthNanos: Int

        var modified: Date { Date(timeIntervalSince1970: Double(edited) + Double(editedNanos) / 1e9) }
        var born: Date { Date(timeIntervalSince1970: Double(birth) + Double(birthNanos) / 1e9) }

        init(_ s: stat) {
            file = s.st_ino
            size = s.st_size
            (edited, editedNanos) = (s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec)
            (changed, changedNanos) = (s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec)
            (birth, birthNanos) = (s.st_birthtimespec.tv_sec, s.st_birthtimespec.tv_nsec)
        }
    }

    /// A note as read from its file, with what is worked out from its words.
    private struct Read {
        var stamp: FileStamp
        var page: Page          // without its place: parent and folders
        var due: [DueTask]
        var rows: [String]?     // its sub-notes, if it holds nothing else
        var date: String?       // a day in its title
        var edited: String
    }

    private static func due(_ page: Page) -> [DueTask] {
        TaskLines.entries(page.body.components(separatedBy: "\n")).compactMap { task in
            guard !task.done, !task.inCompleted, let due = task.due else { return nil }
            return DueTask(path: page.path, index: task.index, text: task.text, due: due)
        }
    }

    private static func day(in title: String) -> String? {
        title.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression).map { String(title[$0]) }
    }

    private typealias Listed = (name: String, stamp: FileStamp?)

    private func list(_ dir: String) -> (files: [Listed], dirs: [String]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        var files: [Listed] = [], dirs: [String] = []
        for name in names where !name.hasPrefix(".") {
            let path = dir + "/" + name
            var info = stat()
            let there = stat(path, &info) == 0
            if there, info.st_mode & S_IFMT == S_IFDIR { dirs.append(name); continue }
            guard name.hasSuffix(".md") else { continue }
            let stamp = there ? FileStamp(info) : nil
            // Asking iCloud is slow, and a file unchanged since it was read is here.
            if Self.skipsUndownloaded, stamp == nil || reads[path]?.stamp != stamp, Self.notDownloaded(path) { continue }
            files.append((name, stamp))
        }
        return (files, dirs)
    }

    private func scanFolder(_ dir: String, name: String, folders: [String], into found: inout [String: Page],
                            reading: inout [String: Read]) -> Folder {
        let (files, dirs) = list(dir)
        var documents: [String] = []
        var pageFolders = Set<String>()
        let inside = Set(dirs)
        for file in files {
            let base = String(file.name.dropLast(3))
            documents.append(scanPage(dir + "/" + file.name, file.stamp, parent: nil, folders: folders,
                                      hasSubNotes: inside.contains(base), into: &found, reading: &reading))
            if inside.contains(base) { pageFolders.insert(base) }
        }
        let subfolders = dirs.filter { !pageFolders.contains($0) && dir + "/" + $0 != Library.bin(root) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { scanFolder(dir + "/" + $0, name: $0, folders: folders + [$0], into: &found, reading: &reading) }
        Self.limitPins(documents, in: &found)
        documents = order(for: dir, titles: documents.map { found[$0]!.title })
            .sorted(documents, title: { found[$0]!.title }, made: { found[$0]!.created },
                    edited: { found[$0]!.modified })
        documents = Self.pinnedFirst(documents, in: found)
        return Folder(path: dir, name: name, folders: subfolders, pages: documents)
    }

    @discardableResult
    private func scanPage(_ path: String, _ stamp: FileStamp?, parent: String?, folders: [String], hasSubNotes: Bool,
                          into found: inout [String: Page], reading: inout [String: Read]) -> String {
        var page: Page
        if let stamp, let last = reads[path], last.stamp == stamp {
            page = last.page
            reading[path] = last
        } else {
            let parsed = parse(path, stamp)
            page = parsed.page
            // A private note's words depend on whether it is open, so it is read every time.
            if let stamp, parsed.keep {
                reading[path] = Read(stamp: stamp, page: page, due: Self.due(page),
                                     rows: PageMover.onlySubNotes(page.body, of: path),
                                     date: Self.day(in: page.title), edited: Self.stamp.string(from: page.modified))
            }
        }
        page.parent = parent
        page.folders = folders
        found[path] = page
        guard hasSubNotes else { return path }
        let subfolder = String(path.dropLast(3))
        let listed = list(subfolder)
        let inside = Set(listed.dirs)
        var subs: [String] = []
        for file in listed.files {
            subs.append(scanPage(subfolder + "/" + file.name, file.stamp, parent: path, folders: folders,
                                 hasSubNotes: inside.contains(String(file.name.dropLast(3))), into: &found, reading: &reading))
        }
        Self.limitPins(subs, in: &found)
        return path
    }

    private func parse(_ path: String, _ stamp: FileStamp?) -> (page: Page, keep: Bool) {
        let raw = try? String(contentsOfFile: path, encoding: .utf8)
        // A locked note shows no words until it is opened with its passphrase.
        let locked = raw.map(Vault.isLocked) ?? false
        let opened = raw.flatMap(Vault.opening)
        let read = locked ? (opened ?? raw.map { Self.split($0).front.isEmpty ? "" : "---\n" + Self.split($0).front.joined(separator: "\n") + "\n---\n" }) : raw
        let (front, body) = Self.split(read ?? "")
        var title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        var starred = false
        var pinned = false
        var noteID: String?
        var created: Date?
        var font: NoteFont?
        var wide: Bool?
        for line in front {
            if line == "width: wide" { wide = true }
            if line == "width: usual" { wide = false }
            if let named = NoteFont.from(header: line) { font = named }
            if line.hasPrefix("id: ") { noteID = String(line.dropFirst(4)) }
            if line.hasPrefix("created: ") { created = Self.stamp.date(from: String(line.dropFirst(9))) }
            if line.hasPrefix("title: ") {
                let raw = String(line.dropFirst(7))
                title = (try? JSONDecoder().decode(String.self, from: Data(raw.utf8))) ?? raw
            }
            if line == "starred: true" { starred = true }
            if line == "pinned: true" { pinned = true }
        }
        let modified = stamp?.modified ?? .distantPast
        // A note saying nothing of when it was made goes by its file.
        created = created ?? stamp?.born ?? modified
        var page = Page(path: path, title: title, starred: starred, parent: nil,
                           folders: [], body: body, modified: modified, created: created!, noteID: noteID,
                           unreadable: read == nil, locked: locked, font: font, 
                           open: opened != nil, wideChoice: wide)
        page.pinned = pinned
        return (page, read != nil && !locked)
    }

    static func split(_ text: String) -> (front: [String], body: String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            return ([], text.trimmingCharacters(in: .newlines))
        }
        let body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
        return (Array(lines[1..<end]), body)
    }

    // MARK: Pins

    /// The most notes that can be pinned in one folder, or under one note.
    static let pinLimit = 2

    /// Of the notes pinned in one place, only the first two by title count; a
    /// third, from a move or another device, is simply not pinned.
    private static func limitPins(_ paths: [String], in found: inout [String: Page]) {
        let pinned = paths.filter { found[$0]?.pinned == true }
            .sorted { found[$0]!.title.localizedStandardCompare(found[$1]!.title) == .orderedAscending }
        for path in pinned.dropFirst(pinLimit) { found[path]?.pinned = false }
    }

    /// Pinned notes first, by title, then the rest in their order.
    static func pinnedFirst(_ paths: [String], in found: [String: Page]) -> [String] {
        let pinned = paths.filter { found[$0]?.pinned == true }
            .sorted { found[$0]!.title.localizedStandardCompare(found[$1]!.title) == .orderedAscending }
        return pinned + paths.filter { found[$0]?.pinned != true }
    }

    /// Whether a note can be pinned: not a daily note, not in Templates.
    func canPin(_ path: String) -> Bool {
        guard let page = pages[path] else { return false }
        return dailyDay(of: path) == nil && page.folders.first != "Templates"
    }

    // MARK: Sorting

    /// A note holding only sub-notes lists them in an order picked like a
    /// folder's, here and in the side panel. Any other keeps its own.
    private func sortListings(_ found: [String: Page]) {
        listings = [:]
        for page in found.values {
            let kept = reads[page.path]
            guard let rows = kept == nil ? PageMover.onlySubNotes(page.body, of: page.path) : kept?.rows,
                  rows.allSatisfy({ found[$0] != nil }) else { continue }
            listings[page.path] = Set(rows)
            let subs = children[page.path] ?? []
            children[page.path] = order(for: String(page.path.dropLast(3)), titles: subs.map { found[$0]!.title })
                .sorted(subs, title: { found[$0]!.title }, made: { found[$0]!.created },
                        edited: { found[$0]!.modified })
            children[page.path] = Self.pinnedFirst(children[page.path] ?? [], in: found)
        }
    }

    /// The sub-notes to list on the note at `path`, in order, if it holds
    /// nothing else.
    func listedSubNotes(of path: String) -> [Page]? {
        listings[path].map { rows in subPages(of: path).filter { rows.contains($0.path) } }
    }

    private func order(for folder: String, titles: [String]) -> NoteOrder {
        orders[String(folder.dropFirst(root.count))].flatMap(NoteOrder.init(saved:)) ?? .starting(for: titles)
    }

    /// How a folder's notes are listed now, or a note's sub-notes, which share
    /// a folder of its name.
    func order(in folder: String) -> NoteOrder {
        let listed = find(folder, in: tree)?.pages ?? children[folder + ".md"] ?? []
        return order(for: folder, titles: listed.compactMap { pages[$0]?.title })
    }

    /// Picks a folder's order; picking the one it has turns it round.
    func chooseOrder(_ key: NoteOrder.Key, in folder: String) {
        changeOrder(in: folder) { $0.choose(key) }
    }

    /// Sorts a folder by the day its notes were made or last edited.
    func chooseDating(_ column: NoteOrder.Dating, in folder: String) {
        changeOrder(in: folder) { $0.choose(column) }
    }

    private func changeOrder(in folder: String, _ change: (inout NoteOrder) -> Void) {
        var new = order(in: folder)
        change(&new)
        orders[String(folder.dropFirst(root.count))] = new.saved
        UserDefaults.standard.set(orders, forKey: "sortOrders")
        reload()
    }

    // MARK: Relationships

    /// Parent pages from the document down to the immediate parent.
    func ancestors(of page: Page) -> [Page] { ancestors(of: page, in: pages) }

    private func ancestors(of page: Page, in pages: [String: Page]) -> [Page] {
        var result: [Page] = []
        var next = page.parent
        while let path = next, let parent = pages[path] {
            result.insert(parent, at: 0)
            next = parent.parent
        }
        return result
    }

    /// What tells same-named pages apart: the parent page, or else the folder.
    func context(of page: Page) -> String { context(of: page, in: pages) }

    private func context(of page: Page, in pages: [String: Page]) -> String {
        if let parent = ancestors(of: page, in: pages).last {
            let above = ancestors(of: parent, in: pages).last
            return above.map { "\($0.title) › \(parent.title)" } ?? parent.title
        }
        return page.folders.isEmpty ? "Notes" : page.folders.joined(separator: " › ")
    }

    /// Where a folder sits, for a search result: the folders above it, with
    /// how many notes it holds.
    func folderContext(of folder: Folder) -> String {
        let above = folders(above: folder.path).map(\.name)
        let place = above.isEmpty ? "Folder" : above.joined(separator: " › ")
        return shownCount(folder).map { "\(place) · \($0) notes" } ?? place
    }

    /// The folder for a new note made from the page at `path`: the one that
    /// page's document is in. Days and templates hold only their own.
    func folder(forNoteBeside path: String) -> String {
        guard let folders = pages[path]?.folders, folders.first != "Templates" else { return root }
        let folder = ([root] + folders).joined(separator: "/")
        return folder == dailyFolder ? root : folder
    }

    /// A page's sub-pages, in the order its text lists them.
    func subPages(of path: String) -> [Page] {
        (children[path] ?? []).compactMap { pages[$0] }
    }

    private static func childLists(_ pages: [String: Page]) -> [String: [String]] {
        Dictionary(grouping: pages.values.filter { $0.parent != nil }) { $0.parent! }
            .reduce(into: [:]) { result, entry in
                let folder = PageMover.parent(entry.key)
                let listed = (pages[entry.key]?.body ?? "").components(separatedBy: "\n")
                    .compactMap(PageMover.cardTarget).map { PageMover.normalized(folder + "/" + $0) }
                let place = { (page: Page) in listed.firstIndex(of: page.path) ?? listed.count }
                result[entry.key] = entry.value.sorted { (place($0), $0.title) < (place($1), $1.title) }.map(\.path)
            }
    }

    // MARK: Tasks

    /// A folder's Tasks document is the one named after it: "Church Tasks".
    func isTasksDocument(_ page: Page) -> Bool {
        guard page.parent == nil, let folder = page.folders.last else { return false }
        return page.title == folder + " Tasks"
    }

    /// The open tasks from every other page in a Tasks document's folder, in
    /// side panel order. A deeper folder with its own Tasks document keeps its
    /// own, and templates are left out.
    func gatheredTasks(for document: Page) -> [TaskGroup] {
        let home = PageMover.parent(document.path)
        guard let folder = find(home, in: tree) else { return [] }
        var groups: [TaskGroup] = []

        func add(_ path: String) {
            guard let page = pages[path] else { return }
            if path != document.path {
                let open = page.locked ? [] : TaskLines.entries(page.body.components(separatedBy: "\n"))
                    .filter { !$0.done && !$0.inCompleted && !$0.text.isEmpty }
                if !open.isEmpty { groups.append(TaskGroup(page: page, tasks: open)) }
            }
            for child in subPages(of: path) { add(child.path) }
        }
        func walk(_ folder: Folder) {
            for sub in folder.folders where !sub.pages.contains(where: { pages[$0].map(isTasksDocument) == true }) {
                walk(sub)
            }
            folder.pages.forEach(add)
        }
        walk(folder)
        return groups.filter { $0.page.folders.first != "Templates" }
    }

    /// The folder at `path`, if it is one that is listed.
    func folder(at path: String) -> Folder? { find(path, in: tree) }

    /// The listed folders holding `path`, outermost first, short of the top.
    /// A folder's name with how many notes it holds: "Personal (26)".
    func shownName(_ folder: Folder) -> String {
        guard let count = folderCounts[folder.path], count > 0 else { return folder.name }
        return "\(folder.name) (\(count))"
    }

    /// How many notes a folder holds, for showing apart from its name; nil when none.
    func shownCount(_ folder: Folder) -> Int? {
        guard let count = folderCounts[folder.path], count > 0 else { return nil }
        return count
    }

    func folders(above path: String) -> [Folder] {
        var result: [Folder] = []
        var next = PageMover.parent(path)
        while next.hasPrefix(root + "/"), let parent = folder(at: next) {
            result.insert(parent, at: 0)
            next = PageMover.parent(next)
        }
        return result
    }

    private func find(_ path: String, in folder: Folder) -> Folder? {
        if folder.path == path { return folder }
        return folder.folders.lazy.compactMap { self.find(path, in: $0) }.first
    }

    var starred: [Page] {
        pages.values.filter(\.starred).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: Finding

    func noteOpened(_ path: String) {
        recents = Array(([path] + recents.filter { $0 != path }).prefix(20))
        UserDefaults.standard.set(recents, forKey: "recents")
    }

    var recentPages: [Page] {
        let seen = recents.compactMap { pages[$0] }
        let others = pages.values.filter { $0.parent == nil && !recents.contains($0.path) && $0.folders.first != "Templates" }
            .sorted { dates[$0.path, default: ""] > dates[$1.path, default: ""] }
        return Array((seen + others).prefix(8))
    }

    /// A date in the title (its own or a parent's) wins over the file's date,
    /// so repeated sub-pages list the newest week first.
    private func sortKey(_ page: Page, in pages: [String: Page]) -> String {
        for candidate in [page] + ancestors(of: page, in: pages).reversed() {
            let kept = reads[candidate.path]
            if let day = kept == nil ? Self.day(in: candidate.title) : kept?.date { return day }
        }
        return reads[page.path]?.edited ?? Self.stamp.string(from: page.modified)
    }

    private static let stamp = ISO8601DateFormatter()

    /// Quick Open's matches: titles, then text.
    func search(_ query: String) -> (titles: [SearchResult], text: [SearchResult]) {
        let found = index.quickOpen(query)
        return (found.titles.compactMap { pages[$0].map { SearchResult(page: $0, snippet: nil) } },
                found.text.compactMap { hit in pages[hit.path].map { SearchResult(page: $0, snippet: hit.snippet) } })
    }

    /// Folders whose names hold every word typed, names starting with the
    /// first word ahead of the rest. Templates stay out.
    func matchingFolders(_ query: String, limit: Int = 8) -> [Folder] {
        func fold(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        }
        let words = SearchIndex.words(query).map(fold)
        guard !words.isEmpty else { return [] }
        var found: [Folder] = []
        func walk(_ folder: Folder) {
            for sub in folder.folders {
                let name = fold(sub.name)
                if sub.name != "Templates",
                   words.allSatisfy({ name.contains($0) }) { found.append(sub) }
                walk(sub)
            }
        }
        walk(tree)
        let first = words[0]
        found.sort {
            let a = fold($0.name).hasPrefix(first), b = fold($1.name).hasPrefix(first)
            return a != b ? a : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return Array(found.prefix(limit))
    }

    /// Body text without markdown marks or link addresses, on one line.
    static func plain(_ body: String) -> String {
        SearchIndex.plainLines(body).joined(separator: " · ")
    }

    // MARK: Changing

    /// Every change to notes made where they are goes through here: open
    /// editors save first, and what's shown is read again afterwards.
    private func changing<Result>(_ work: () throws -> Result) rethrows -> Result {
        flushEditors()
        defer { reload() }
        return try work()
    }

    /// Changes one note's lines (see `NoteFile`), kept so it can be undone.
    @discardableResult
    private func rewrite(_ path: String, touching: Bool = true,
                         _ change: (inout [String]) throws -> Void) throws -> Change {
        try changing {
            try Change.recording(path, touching: touching) {
                try NoteFile.edit(path, touching: touching, change)
                return []
            }
        }
    }

    /// Adds lines as a paragraph of their own at the end of a note.
    @discardableResult
    func append(_ new: [String], to path: String) throws -> Change {
        try rewrite(path) { TaskLines.appendParagraph(new, to: &$0) }
    }

    /// Adds a task to a chosen note.
    @discardableResult
    func addTask(_ task: String, due: String?, to path: String) throws -> Change {
        try rewrite(path) { TaskLines.add(&$0, text: task, due: due) }
    }

    /// Puts back what a change did, answering with the change that redoes it.
    func takeBack(_ change: Change) throws -> Change {
        flushEditors()
        defer { reload() }
        return try change.takeBack()
    }

    @discardableResult
    func toggleStar(_ path: String) throws -> Change {
        // A star isn't an edit.
        try rewrite(path, touching: false) { lines in
            guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return }
            if let i = lines[..<end].firstIndex(of: "starred: true") { lines.remove(at: i) }
            else { lines.insert("starred: true", at: end) }
        }
    }

    /// Pins a note to the top of its folder (or its parent note's sub-notes),
    /// or lets it go. Two at most in one place.
    @discardableResult
    func togglePin(_ path: String) throws -> Change {
        guard let page = pages[path] else { return Change() }
        if !page.pinned {
            guard canPin(path) else { throw PinError.notHere }
            let here = pages.values.filter { $0.pinned && PageMover.parent($0.path) == PageMover.parent(path) }
            if here.count >= Self.pinLimit { throw PinError.full }
        }
        // A pin isn't an edit.
        return try rewrite(path, touching: false) { lines in
            guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return }
            if let i = lines[..<end].firstIndex(of: "pinned: true") { lines.remove(at: i) }
            else { lines.insert("pinned: true", at: end) }
        }
    }

    /// Gives the `index`th task in the file a due date, or takes it away.
    /// `text` is what the task said where it was clicked.
    @discardableResult
    func setDue(_ path: String, index: Int, text: String, to day: String?) throws -> Change {
        try rewrite(path) { lines in
            guard let now = TaskLines.find(lines, index: index, text: text) else { throw SafetyError.taskChanged }
            TaskLines.setDue(&lines, index: now, to: day)
        }
    }

    /// Moves an open task, with anything under it and its due date, into another
    /// note. It is added there first, so a failure leaves a copy, not a loss.
    @discardableResult
    func moveTask(_ path: String, index: Int, text: String, to destination: String) throws -> Change {
        guard destination != path, let target = pages[destination], !target.locked || target.open else { return Change() }
        guard let source = Change.read(path),
              let carried = TaskLines.carry(source.components(separatedBy: "\n"), index: index, text: text)
        else { throw SafetyError.taskChanged }
        let arrived = try rewrite(destination) { TaskLines.insertTask(carried.lines, into: &$0) }
        let left = try rewrite(path) { lines in
            guard let again = TaskLines.carry(lines, index: index, text: text) else { throw SafetyError.taskChanged }
            TaskLines.take(again.range, from: &lines)
        }
        return Change(words: arrived.words + left.words, files: [])
    }

    /// Moves the sub-note row for `row` (a note's path) above the row for
    /// `other`, or below it.
    @discardableResult
    func moveSubNoteRow(_ path: String, row: String, beside other: String, below: Bool) throws -> Change {
        try rewrite(path) { lines in
            let folder = PageMover.parent(path)
            let code = TaskLines.codeLines(lines)
            func find(_ target: String) -> Int? {
                lines.indices.first { i in
                    guard !code.contains(i), let found = PageMover.cardTarget(lines[i]) else { return false }
                    return PageMover.normalized(folder + "/" + found) == target
                }
            }
            guard let from = find(row), find(other) != nil, row != other else { return }
            let line = lines.remove(at: from)
            guard let to = find(other) else { lines.insert(line, at: from); return }
            lines.insert(line, at: below ? to + 1 : to)
        }
    }

    /// Changes what the `index`th task says.
    @discardableResult
    func setTaskText(_ path: String, index: Int, text: String, to words: String) throws -> Change {
        try rewrite(path) { lines in
            guard let now = TaskLines.find(lines, index: index, text: text) else { throw SafetyError.taskChanged }
            TaskLines.setText(&lines, index: now, to: words)
        }
    }

    // MARK: Files

    @discardableResult
    func attach(_ files: [URL], to path: String, linking: Bool, at spot: Attachments.Spot? = nil) throws -> Change {
        try changing {
            // All or none: a folder among them stops it before any is added.
            for file in files { try Attachments.check(file) }
            return try Change.recording(path) {
                var spot = spot
                for file in files { spot = try Attachments.add(file, to: path, linking: linking, at: spot) }
                return []
            }
        }
    }

    @discardableResult
    func removeFile(_ file: Media.File, from path: String) throws -> Change {
        try changing { try Change.recording(path) { try Attachments.remove(file, from: path) } }
    }

    @discardableResult
    func removePicture(_ picture: Media.Picture, from path: String) throws -> Change {
        try changing { try Change.recording(path) { try Attachments.remove(picture, from: path) } }
    }

    /// The mark of the block that starts at `bodyLine` of the note's body,
    /// written into the file if the block has none. Nil for a block that can't
    /// carry one (a code block).
    func blockID(in path: String, bodyLine: Int) throws -> String? {
        try changing {
            try Vault.refuseSealed(path)
            return try NoteFile.edit(path) { lines in
                var first = TaskLines.bodyStart(lines)
                while first < lines.count, lines[first].isEmpty { first += 1 }
                return BlockLinks.ensureID(in: &lines, at: first + bodyLine)
            }.result
        }
    }

    /// The page a link into Emerson points at.
    func page(withID id: String) -> Page? { pages.values.first { $0.noteID == id } }

    // MARK: Daily notes

    /// The day a daily note is for.
    func dailyDay(of path: String) -> String? {
        guard dailyEnabled, PageMover.parent(path) == dailyFolder else { return nil }
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return Day.date(name) == nil ? nil : name
    }

    private func dailyPath(_ day: String) -> String { "\(dailyFolder)/\(day).md" }

    func dailyNote(_ day: String) -> Page? { pages[dailyPath(day)] }

    /// The day's note, made empty if there isn't one yet.
    @discardableResult
    func makeDailyNote(_ day: String) throws -> String {
        try checkFolder()
        let path = dailyPath(day)
        if FileManager.default.fileExists(atPath: path) { return path }
        // Not here yet, not missing: iCloud is still sending it.
        if Library.isComingFromICloud(path) { throw ICloudError.stillComing }
        try FileManager.default.createDirectory(atPath: dailyFolder, withIntermediateDirectories: true)
        try Library.write(Library.blank(titled: day), to: path)
        reload()
        return path
    }

    /// Makes the day's note, as asked for rather than on the way to something.
    func createDailyNote(_ day: String) throws -> Change {
        try Change.recording(dailyPath(day)) {
            try makeDailyNote(day)
            return []
        }
    }

    /// Writes a task due on `day` into that day's note.
    @discardableResult
    func addTask(_ text: String, on day: String) throws -> Change {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return Change() }
        // Recorded from before the note was there, if this makes it.
        let path = dailyPath(day), before = Change.read(path)
        try makeDailyNote(day)
        var change = try rewrite(path) { TaskLines.add(&$0, text: text, due: day) }
        if !change.words.isEmpty { change.words[0].before = before }
        return change
    }

    /// Adds words to the end of a note as a paragraph of their own, ahead of its
    /// Completed section, with a divider ahead of them if asked.
    @discardableResult
    func appendText(_ text: String, to path: String, separator: Bool) throws -> Change {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return Change() }
        return try rewrite(path) { lines in
            if separator { TaskLines.appendParagraph(["*****"], to: &lines) }
            TaskLines.appendParagraph(words.components(separatedBy: "\n"), to: &lines)
        }
    }

    /// Adds a picture to the end of a note as a paragraph of its own, with a
    /// line under it if given.
    @discardableResult
    func appendPicture(_ data: Data, named name: String, to path: String, under line: String? = nil) throws -> Change {
        try rewrite(path) { lines in
            let row = try Attachments.keep(data, named: name, for: path)
            TaskLines.appendParagraph([row] + (line.map { ["", $0] } ?? []), to: &lines)
        }
    }

    /// Makes a note holding `text` in `folder` (made if it is missing, as the
    /// Inbox is) and returns its path.
    func addNote(_ title: String, in folder: String, text: String) throws -> String {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = try addNote(title, in: folder)
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { try append(words.components(separatedBy: "\n"), to: path) }
        return path
    }

    /// Checks or unchecks the `index`th task in the file.
    @discardableResult
    func toggleTask(_ path: String, index: Int, text: String) throws -> Change {
        try rewrite(path) { lines in
            guard let now = TaskLines.find(lines, index: index, text: text) else { throw SafetyError.taskChanged }
            TaskLines.toggle(&lines, index: now, stays: isTemplate(path))
        }
    }

    // MARK: Templates

    func isTemplate(_ path: String) -> Bool { path.hasPrefix(templatesFolder + "/") }

    /// The notes others can be made from: those in Templates, short of their
    /// sub-notes.
    var templates: [Page] {
        pages.values.filter { $0.parent == nil && isTemplate($0.path) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The folders a note can be put in, the top one first, each named with
    /// those above it. Templates are kept apart.
    var noteFolders: [(path: String, name: String)] {
        func walk(_ folder: Folder, _ above: String) -> [(path: String, name: String)] {
            folder.folders.filter { $0.path != templatesFolder }.flatMap { sub in
                [(path: sub.path, name: above + sub.name)] + walk(sub, above + sub.name + " › ")
            }
        }
        return [(path: root, name: "Top level")] + walk(tree, "")
    }

    // MARK: Adding

    /// Makes a note in `folder`, empty or from a template, and returns its path.
    func addNote(_ title: String, in folder: String, from template: String? = nil) throws -> String {
        try checkFolder()
        if let template {
            flushEditors()
            let path = try Library.copy(template: template, titled: title, in: folder)
            reveal(folder)
            reload()
            return path
        }
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = typed.isEmpty ? "Untitled" : typed
        let name = Library.fileName(title)
        let fm = FileManager.default
        var unique = name, number = 1
        while fm.fileExists(atPath: "\(folder)/\(unique).md") || fm.fileExists(atPath: "\(folder)/\(unique)") {
            number += 1
            unique = "\(name) \(number)"
        }
        let path = "\(folder)/\(unique).md"
        try Library.write(Library.blank(titled: title), to: path)
        reveal(folder)
        reload()
        return path
    }

    /// Opens a folder, and those above it, in the side panel.
    private func reveal(_ folder: String) {
        let d = UserDefaults.standard
        var open = Set((d.string(forKey: "expanded") ?? "").components(separatedBy: "\n"))
        var next = folder
        while next.hasPrefix(root + "/") {
            open.insert(next)
            next = PageMover.parent(next)
        }
        d.set(open.sorted().joined(separator: "\n"), forKey: "expanded")
    }

    // MARK: Finished tasks

    static let archiveTitle = "Archived Tasks"

    /// The pages in a Tasks note's folder (and its deeper folders without a Tasks
    /// note of their own) that have finished tasks waiting, the Tasks note too.
    func pagesWithCompleted(in document: Page) -> [Page] {
        let home = PageMover.parent(document.path)
        guard let folder = find(home, in: tree) else { return [] }
        var found: [Page] = []
        func add(_ path: String) {
            guard let page = pages[path] else { return }
            if !page.locked || page.open,
               TaskLines.completedCount(page.body.components(separatedBy: "\n")) > 0 { found.append(page) }
            for child in subPages(of: path) { add(child.path) }
        }
        func walk(_ folder: Folder) {
            for sub in folder.folders where !sub.pages.contains(where: { pages[$0].map(isTasksDocument) == true }) {
                walk(sub)
            }
            folder.pages.forEach(add)
        }
        walk(folder)
        return found.filter { $0.folders.first != "Templates" }
    }

    /// Notes (not templates or private notes) with finished tasks still out in the
    /// body rather than under Completed. `scope` limits them to a note and its folder.
    func pagesWithUnswept() -> [Page] {
        pages.values.filter { page in
            (!page.locked || page.open) && page.folders.first != "Templates"
                && TaskLines.unsweptCount(page.body.components(separatedBy: "\n")) > 0
        }.sorted { $0.path < $1.path }
    }

    /// Moves the finished tasks lying out on these notes under their Completed
    /// sections. Undo puts every note back as it was.
    func sweepFinished(on paths: [String]) throws -> (change: Change, count: Int) {
        try changing {
            var change = Change()
            var count = 0
            for path in paths {
                guard let page = pages[path], !page.locked || page.open, Change.read(path) != nil else { continue }
                let edit = try NoteFile.edit(path) { TaskLines.sweepFinished(&$0) }
                guard edit.result > 0 else { continue }
                change.words.append(edit.words)
                count += edit.result
            }
            return (change, count)
        }
    }

    /// Takes the finished tasks off these pages. Deleted, they are gone (Undo
    /// brings them back); archived, they are kept under today's date in an
    /// "Archived Tasks" note in `folder`, each marked with the note it came from.
    func clearCompleted(on paths: [String], archive: Bool, into folder: String) throws -> (change: Change, count: Int) {
        try changing {
            // First find what would go, so it can be kept before it is taken.
            var found: [String] = []
            var kept: [String] = []
            var count = 0
            for path in paths {
                guard let page = pages[path], !page.locked || page.open, let text = Change.read(path) else { continue }
                var lines = text.components(separatedBy: "\n")
                let number = TaskLines.completedCount(lines)
                let removed = TaskLines.removeCompleted(&lines)
                guard !removed.isEmpty else { continue }
                found.append(path)
                count += number
                if archive { kept += Self.archived(removed, from: page.title) }
            }
            var change = Change()
            // If the archive can't be written, the tasks stay where they are.
            if !kept.isEmpty { change.words.append(try keepArchived(kept, in: folder)) }
            for path in found {
                change.words.append(try NoteFile.edit(path) { _ = TaskLines.removeCompleted(&$0) }.words)
            }
            return (change, count)
        }
    }

    /// Writes finished tasks into the archive note of `folder`, making it if needed.
    private func keepArchived(_ kept: [String], in folder: String) throws -> Change.Words {
        let place = folder == dailyFolder || folder == templatesFolder || folder.hasPrefix(Library.bin(root)) ? root : folder
        let path = "\(place)/\(Self.archiveTitle).md"
        let new = !FileManager.default.fileExists(atPath: path)
        if new {
            if Library.isComingFromICloud(path) { throw ICloudError.stillComing }
            try Library.write(Library.blank(titled: Self.archiveTitle), to: path)
        }
        var words = try NoteFile.edit(path) { lines in
            let heading = "#### Archived \(Day.today)"
            if !lines.contains(heading) { TaskLines.appendParagraph([heading], to: &lines) }
            if let at = lines.firstIndex(of: heading) {
                var end = at + 1
                while end < lines.count, !lines[end].hasPrefix("#### ") { end += 1 }
                while end > at + 1, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
                if end == at + 1 { lines.insert("", at: end); end += 1 }
                lines.insert(contentsOf: kept, at: end)
            }
        }.words
        if new { words.before = nil }
        return words
    }

    /// Whether a page is the note archived tasks are kept in.
    func isArchive(_ page: Page) -> Bool { page.title == Self.archiveTitle && page.parent == nil }

    /// How many archived tasks a page holds, optionally only those the day suits.
    func archivedCount(_ page: Page, where suits: (String) -> Bool = { _ in true }) -> Int {
        let lines = page.body.components(separatedBy: "\n")
        return TaskLines.archiveSections(lines).filter { suits($0.day) }
            .reduce(0) { $0 + TaskLines.archivedCount(lines, in: $1.range) }
    }

    /// Deletes archived tasks from the Archived Tasks note: those of the days
    /// `suits` says yes to. Undo brings them back.
    func deleteArchived(_ path: String, where suits: (String) -> Bool) throws -> (change: Change, count: Int) {
        try changing {
            let edit = try NoteFile.edit(path) { TaskLines.removeArchived(&$0, where: suits) }
            guard edit.result > 0 else { return (Change(), 0) }
            return (Change(words: [edit.words]), edit.result)
        }
    }

    /// Finished tasks as they are kept: no note of where they were finished
    /// under, and the page they came from named after the first line.
    private static func archived(_ lines: [String], from title: String) -> [String] {
        lines.map { line in
            var text = line.replacingOccurrences(of: #"\s*<!--.*?-->"#, with: "", options: .regularExpression)
            // Each finished task, not its sub-tasks, says where it came from.
            if TaskLines.checkbox(text) != nil, !text.hasPrefix(" "), !text.hasPrefix("\t") { text += " (from \(title))" }
            return text
        }
    }

    // MARK: Moving

    func move(_ path: String, to destination: Destination) throws -> MoveRecord {
        flushEditors()
        let record = try PageMover.move(path, title: pages[path]?.title ?? "", to: destination, root: root)
        follow(record.relocation)
        return record
    }

    /// Moves a daily note to another day.
    func redate(_ path: String, to day: String) throws -> MoveRecord {
        flushEditors()
        let record = try PageMover.redate(path, to: day, root: root)
        follow(record.relocation)
        return record
    }

    func undoMove(_ record: MoveRecord) throws {
        flushEditors()
        try PageMover.undo(record)
        follow(record.relocation.reversed)
    }

    // MARK: Renaming, folders and deleting

    func rename(_ path: String, to title: String) throws -> MoveRecord {
        flushEditors()
        let record = try Library.rename(path, to: title, root: root)
        follow(record.relocation)
        return record
    }

    func renameFolder(_ folder: String, to name: String) throws -> [MoveRecord] {
        flushEditors()
        let records = try Library.renameFolder(folder, to: name, root: root)
        records.forEach { follow($0.relocation) }
        return records
    }

    /// Moves a folder into another; the first is the one that moved.
    func moveFolder(_ folder: String, into target: String) throws -> MoveRecord {
        flushEditors()
        let record = try Library.moveFolder(folder, into: target, root: root)
        follow(record.relocation)
        reveal(target)
        return record
    }

    func newFolder(_ name: String, in parent: String) throws {
        let folder = try Library.newFolder(name, in: parent, root: root)
        reveal(folder)
        reload()
    }

    func delete(_ path: String) throws -> DeleteRecord {
        flushEditors()
        let record = try Library.delete(path, root: root)
        forget(String(path.dropLast(3)))
        return record
    }

    func deleteFolder(_ folder: String) throws -> DeleteRecord {
        flushEditors()
        let record = try Library.deleteFolder(folder, root: root)
        forget(folder)
        return record
    }

    /// Drops remembered paths to something deleted.
    private func forget(_ base: String) {
        recents.removeAll { $0 == base + ".md" || $0.hasPrefix(base + "/") }
        UserDefaults.standard.set(recents, forKey: "recents")
        removed.send(base)
        reload()
    }

    /// Both return the path of what came back.
    func restore(_ entry: Deleted) throws -> String {
        flushEditors()
        defer { reload() }
        let path = try Library.restore(entry, root: root)
        reveal(PageMover.parent(path))
        return path
    }

    func undoDelete(_ record: DeleteRecord) throws -> String {
        flushEditors()
        defer { reload() }
        return try Library.undo(record, root: root)
    }

    func discard(_ entry: Deleted) throws {
        defer { reload() }
        try Library.discard(entry, root: root)
    }

    /// How many notes a folder holds, sub-pages included.
    func noteCount(in folder: String) -> Int {
        pages.keys.filter { $0.hasPrefix(folder + "/") }.count
    }

    /// Carries remembered paths over to a page's new place.
    private func follow(_ move: Relocation) {
        recents = recents.map(move.map)
        let d = UserDefaults.standard
        d.set(recents, forKey: "recents")
        // Which pages are open in the side panel.
        if let open = d.string(forKey: "expanded") {
            let moved = open.components(separatedBy: "\n").map { path in
                path == move.from ? move.to : path.hasPrefix(move.from + "/") ? move.to + path.dropFirst(move.from.count) : path
            }
            d.set(moved.joined(separator: "\n"), forKey: "expanded")
        }
        // Folders keep their sort order and the weekly folder is still found.
        let from = String(move.from.dropFirst(root.count)), to = String(move.to.dropFirst(root.count))
        let carried = { (path: String) in
            path == from ? to : path.hasPrefix(from + "/") ? to + path.dropFirst(from.count) : path
        }
        orders = Dictionary(orders.map { (carried($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        d.set(orders, forKey: "sortOrders")
        weeklyFolder = String(carried("/" + weeklyFolder).dropFirst())
        weeklyTemplate = String(carried("/" + weeklyTemplate).dropFirst())
        try? Library.follow(move, root: root)
        relocated.send(move)
        reload()
    }

    /// Makes this week's document at the time set in Settings, once, while
    /// Emerson is running. A note deleted afterwards is not made again.
    func makeWeekAutomatically(now: Date = Date()) {
        let d = UserDefaults.standard
        guard d.object(forKey: Weekly.autoKey) as? Bool ?? true else { return }
        let start = d.object(forKey: Writing.weekStart) as? Int ?? 1
        let minutes = d.object(forKey: Weekly.minutesKey) as? Int ?? Weekly.usualMinutes
        guard let day = Weekly.dueDay(now: now, weekStart: start, minutes: minutes),
              d.string(forKey: "lastAutoWeek") != day else { return }
        // Marked done only once the note is there, so a note still on its way
        // from iCloud isn't made a second time, and is looked for again later.
        if weekFromTemplate(today: now) != nil { d.set(day, forKey: "lastAutoWeek") }
    }

    /// This week's document, dated the day weeks start on (Sunday unless
    /// Settings says Monday). Made from the template if needed.
    func weekFromTemplate(today: Date = Date()) -> String? {
        guard !missing else { return nil }
        flushEditors()
        let weekday = UserDefaults.standard.object(forKey: Writing.weekStart) as? Int ?? 1
        let title = "Week of " + Day.weekStart(Day.string(today), on: weekday)

        let folder = weeklyFolder.isEmpty ? root : root + "/" + weeklyFolder
        let target = folder + "/" + title + ".md"
        if FileManager.default.fileExists(atPath: target) { return target }
        if Library.isComingFromICloud(target) { return nil }
        guard let path = try? Library.copy(template: root + "/" + weeklyTemplate + ".md", titled: title, in: folder)
        else { return nil }
        reload()
        return path
    }
}
