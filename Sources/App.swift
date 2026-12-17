import SwiftUI
import AppKit
import Combine
import QuickLook
import UniformTypeIdentifiers

/// One tab: the pages visited in it, and where we are among them.
struct Tab: Identifiable, Equatable {
    let id = UUID()
    var history: [String]
    var index = 0
    var path: String { history[index] }
}

/// Words to pick out on a page just opened from search.
struct Found: Equatable {
    let id = UUID()
    var path: String
    var words: [String]
    /// A paragraph or item picked out by a block link instead of by words.
    var block: String? = nil
}

/// A day the Daily Notes view has been asked to show.
struct DayRequest: Equatable {
    let id = UUID()
    var day: String
}

/// The tabs and panels of one window.
@MainActor
final class WindowModel: ObservableObject {
    /// Stands for the Daily Notes view wherever a tab holds a page's path.
    static let daily = "@daily"
    /// And for the Tasks view.
    static let tasks = "@tasks"
    @Published var dayRequest: DayRequest?
    /// The folder the sort buttons work on: the one last clicked, or holding
    /// the note last opened.
    @Published var sortFolder: String?
    @Published var tabs: [Tab] = [] { didSet { saveTabs() } }
    @Published var selected: UUID? { didSet { saveTabs() } }
    /// The panel over the window, if any.
    @Published var panel: Panel?
    @Published var found: Found?
    /// Whether the page on screen is open for editing.
    @Published var editing = false {
        willSet {
            // Reading and editing keep the same place in the note.
            guard newValue != editing else { return }
            carry = lastScroll
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.carry = nil }
        }
    }
    var lastScroll: Carried?
    var carry: Carried?
    weak var editor: EditorController?
    @Published var notice: Notice?
    /// A picture being shown larger.
    @Published var preview: URL?
    /// The day picked in Daily Notes.
    var dailyFocus = Day.today
    weak var undoManager: UndoManager?
    private var relocations: AnyCancellable?
    private var removals: AnyCancellable?
    @Published var columns: NavigationSplitViewVisibility =
        UserDefaults.standard.bool(forKey: "sidebarHidden") ? .detailOnly : .all {
        didSet {
            // Only what was chosen by hand is remembered.
            guard !fitting, columns != oldValue else { return }
            madeRoom = false
            UserDefaults.standard.set(columns == .detailOnly, forKey: "sidebarHidden")
        }
    }

    func toggleSidebar() { withAnimation { columns = columns == .detailOnly ? .all : .detailOnly } }

    /// Narrower than this, the window hasn't room for the side panel and a note.
    static let roomForPanel: CGFloat = 820
    private var narrow = false
    private var madeRoom = false    // the panel was put away for a narrow window
    private var fitting = false

    /// Puts the side panel away as the window becomes narrow, and brings it
    /// back as it widens. Opened by hand, it stays.
    func fit(width: CGFloat) {
        guard width > 0, narrow != (width < Self.roomForPanel) else { return }
        narrow.toggle()
        fitting = true
        defer { fitting = false }
        if narrow, columns != .detailOnly {
            madeRoom = true
            columns = .detailOnly
        } else if !narrow, madeRoom {
            madeRoom = false
            columns = .all
        }
    }
    private var remembersTabs = false
    private weak var store: NoteStore?

    var currentIndex: Int? { tabs.firstIndex { $0.id == selected } }
    var current: String? { currentIndex.map { tabs[$0].path } }

    /// Whether a window has already come up since the app started.
    private static var launched = false

    /// The first window brings its tabs back; windows opened for one page don't.
    /// At app start it shows Daily Notes, unless that is turned off.
    func start(_ store: NoteStore, page: String?) {
        guard tabs.isEmpty else { return }
        self.store = store
        relocations = store.relocated.sink { [weak self] move in
            MainActor.assumeIsolated { self?.follow(move) }
        }
        removals = store.removed.sink { [weak self] base in
            MainActor.assumeIsolated { self?.drop(base) }
        }
        let d = UserDefaults.standard
        if let page {
            open(page)
            return
        }
        let saved = (d.stringArray(forKey: "tabs") ?? []).filter(exists)
        let chosen = d.integer(forKey: "selectedTab")
        remembersTabs = true
        if !saved.isEmpty {
            let restored = saved.map { Tab(history: [$0]) }
            tabs = restored
            selected = restored[min(max(chosen, 0), restored.count - 1)].id
        }
        // A window brought back later returns to where it was.
        let launching = !Self.launched
        Self.launched = true
        if launching, store.dailyEnabled {
            // A tab already on Daily Notes will do. Otherwise the chosen tab
            // goes there, and Back returns to its note.
            if let tab = tabs.first(where: { $0.path == Self.daily }) { selected = tab.id }
            open(Self.daily)
        } else if saved.isEmpty {
            let weeks = store.pages.values.filter { $0.parent == nil && $0.folders.last == "Weekly" }
            if let first = weeks.map(\.path).sorted().last ?? store.pages.keys.sorted().first { open(first) }
        }
    }

    private func saveTabs() {
        guard remembersTabs, let currentIndex else { return }
        UserDefaults.standard.set(tabs.map(\.path), forKey: "tabs")
        UserDefaults.standard.set(currentIndex, forKey: "selectedTab")
    }

    /// A tab shows a note, a folder's notes or Daily Notes.
    private func exists(_ path: String) -> Bool {
        path == Self.tasks ? store != nil
            : path == Self.daily ? store?.dailyEnabled == true
            : store?.pages[path] != nil || store?.folder(at: path) != nil
    }

    /// Takes Daily Notes out of the tabs and their history once it is off.
    func removeDaily() {
        dayRequest = nil
        leave { $0 == Self.daily }
    }

    /// Leaves anything deleted, by its path less any ".md".
    private func drop(_ base: String) {
        let gone = { (path: String) in path == base || path == base + ".md" || path.hasPrefix(base + "/") }
        if let folder = sortFolder, gone(folder) { sortFolder = nil }
        leave(where: gone)
    }

    /// Takes pages out of every tab and its history, closing emptied tabs.
    private func leave(where gone: (String) -> Bool) {
        guard tabs.contains(where: { $0.history.contains(where: gone) }) else { return }
        let kept = tabs.compactMap { tab -> Tab? in
            var tab = tab
            let before = tab.history.prefix(tab.index + 1).filter { !gone($0) }.count
            tab.history.removeAll(where: gone)
            tab.index = max(before - 1, 0)
            return tab.history.isEmpty ? nil : tab
        }
        let current = selected
        tabs = kept
        if !kept.contains(where: { $0.id == current }) { selected = kept.first?.id }
        guard kept.isEmpty else { return }
        if store?.dailyEnabled == true { open(Self.daily) }
        else if let first = store?.recentPages.first(where: { !gone($0.path) }) { open(first.path) }
    }

    func openTasks(newTab: Bool = false) { open(Self.tasks, newTab: newTab) }

    func openDaily(on day: String? = nil, newTab: Bool = false) {
        guard store?.dailyEnabled == true else { return }
        dayRequest = DayRequest(day: day ?? Day.today)
        open(Self.daily, newTab: newTab)
    }

    func open(_ path: String, newTab: Bool = false, finding words: [String] = [], block: String? = nil) {
        guard exists(path) else { return }
        if store?.pages[path] != nil { store?.noteOpened(path) }
        found = words.isEmpty && block == nil ? nil : Found(path: path, words: words, block: block)
        if !newTab, let i = currentIndex {
            guard tabs[i].path != path else { return }
            tabs[i].history = Array(tabs[i].history.prefix(tabs[i].index + 1)) + [path]
            tabs[i].index += 1
        } else {
            let tab = Tab(history: [path])
            tabs.insert(tab, at: currentIndex.map { $0 + 1 } ?? tabs.count)
            selected = tab.id
        }
        // Notes open ready for typing, unless that is turned off.
        if UserDefaults.standard.object(forKey: Writing.opensEditing) as? Bool ?? true {
            editing = store?.pages[path].map { !$0.unreadable && (!$0.locked || $0.open) } ?? false
        }
    }

    /// A click opens here; Command-click opens a new tab.
    func openFromClick(_ path: String) {
        open(path, newTab: NSEvent.modifierFlags.contains(.command))
    }

    var canGoBack: Bool { currentIndex.map { tabs[$0].index > 0 } ?? false }
    var canGoForward: Bool { currentIndex.map { tabs[$0].index < tabs[$0].history.count - 1 } ?? false }
    func back() { if canGoBack, let i = currentIndex { tabs[i].index -= 1 } }
    func forward() { if canGoForward, let i = currentIndex { tabs[i].index += 1 } }

    /// Closes a tab; the last one closes the window.
    func close(_ id: UUID? = nil) {
        guard let i = tabs.firstIndex(where: { $0.id == (id ?? selected) }), tabs.count > 1 else {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        let wasSelected = tabs[i].id == selected
        tabs.remove(at: i)
        if wasSelected { selected = tabs[min(i, tabs.count - 1)].id }
    }

    func step(_ by: Int) {
        guard let i = currentIndex else { return }
        selected = tabs[(i + by + tabs.count) % tabs.count].id
    }

    func showQuickOpen(newTab: Bool = false) { panel = .quickOpen(newTab: newTab) }
    func showVoice() { panel = .voice }

    func showSearch(in folder: String? = nil) { panel = .search(folder: folder) }

    func showNewNote(in folder: String? = nil) {
        guard let store else { return }
        panel = .newNote(folder: folder ?? folderOnScreen ?? store.root, template: nil)
    }

    /// A new note from a template goes in the folder last worked in, which
    /// the panel lets you change.
    func showNewNote(from template: String) {
        guard let store else { return }
        let last = sortFolder.flatMap { store.folder(at: $0)?.path }
        panel = .newNote(folder: last ?? store.root, template: template)
    }

    /// The folder being listed, or holding the note on screen: where something
    /// new goes unless told otherwise. The daily folder holds days only.
    private var folderOnScreen: String? {
        guard let store, let current else { return nil }
        let here = store.folder(at: current)?.path
            ?? store.pages[current].map { ([store.root] + $0.folders).joined(separator: "/") }
        return here == store.dailyFolder ? nil : here
    }

    func addNote(_ title: String, in folder: String, from template: String? = nil) {
        do {
            if let path = try store?.addNote(title, in: folder, from: template) {
                open(path)
                // A new note is for writing in.
                editing = true
            }
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    private func follow(_ move: Relocation) {
        // A renamed folder may be the very one listed.
        let carried = { (path: String) in path == move.from ? move.to : move.map(path) }
        sortFolder = sortFolder.map(carried)
        tabs = tabs.map { tab in
            var tab = tab
            tab.history = tab.history.map(carried)
            return tab
        }
    }

    /// The first conflict waiting, or the first for one note.
    func showConflicts(for path: String? = nil) {
        guard let store else { return }
        store.saveOpenEditors()
        if let conflict = store.conflicts.first(where: { path == nil || $0.path == path }) {
            notice = nil        // it would sit over the buttons
            panel = .conflict(conflict.id)
        }
    }

    func resolve(_ conflict: Conflict, _ choice: Resolution) {
        guard let store else { return }
        panel = nil
        do {
            try store.resolve(conflict, choice)
            let left = store.conflicts.filter { $0.id != conflict.id }.count
            notice = Notice(text: (choice == .keepBoth ? "Kept both." : "Done. The other version is in Earlier Versions.")
                            + (left > 0 ? " \(left) more to go." : ""))
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func showVersions(_ path: String?) {
        guard let path, store?.pages[path] != nil else { return }
        // What is being typed counts as the newest.
        store?.saveOpenEditors()
        panel = .versions(path)
    }

    func restoreVersion(_ body: String, to path: String, from date: Date) {
        panel = nil
        make("Restore Version", saying: "Restored the version from \(Day.string(date)), \(date.formatted(date: .omitted, time: .shortened))") {
            try $0.restoreVersion(body, to: path)
        }
    }

    func showShare(_ path: String?) {
        if let path, store?.pages[path] != nil { panel = .share(path) }
    }

    /// Time for a note, or for a task on it.
    func showCalendar(_ path: String?, title: String? = nil) {
        guard let path, let page = store?.pages[path] else { return }
        panel = .calendar(path: path, title: title ?? page.title)
    }

    /// Asks for files to keep with a note, or to link to.
    func chooseFiles(for path: String?, linking: Bool, pictures: Bool = false, only kinds: [UTType]? = nil,
                     askingHow: Bool = false, at spot: Attachments.Spot? = nil) {
        guard let path, store?.pages[path] != nil else { return }
        let chooser = NSOpenPanel()
        chooser.allowsMultipleSelection = true
        chooser.canChooseDirectories = false
        if let kinds { chooser.allowedContentTypes = kinds } else if pictures { chooser.allowedContentTypes = [.image] }
        chooser.prompt = linking ? "Link" : pictures ? "Add" : "Attach"
        chooser.message = linking ? "Link to the original. The link works on this Mac only."
            : askingHow ? (Writing.mediaPlacementNow == "copy" ? "A copy is kept with the note. Hold Option while pressing Open to link instead."
                           : Writing.mediaPlacementNow == "ask" ? "You will be asked whether to copy or link."
                           : "Linked to the original; it plays on this Mac only. Hold Option while pressing Open to copy it into the note instead.")
            : "A copy is kept with the note."
        chooser.begin { [weak self] answer in
            guard answer == .OK else { return }
            MainActor.assumeIsolated {
                if askingHow {
                    // Hold Option while pressing Open for the other choice.
                    self?.dropMedia(chooser.urls, to: path, option: NSEvent.modifierFlags.contains(.option), at: spot)
                } else {
                    self?.attach(chooser.urls, to: path, linking: linking, at: spot)
                }
            }
        }
    }

    /// Asks whether a chosen recording or video is copied into the note or linked
    /// to where it is. Nil if cancelled. Big files default to linking.
    private func askCopyOrLink(_ urls: [URL]) -> Bool? {
        let bytes = urls.reduce(Int64(0)) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        let big = bytes > Self.bigFile
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let alert = NSAlert()
        alert.messageText = urls.count == 1 ? "Copy “\(urls[0].lastPathComponent)” into the note, or link to it?" : "Copy these \(urls.count) files into the note, or link to them?"
        alert.informativeText = "\(size). A copy is kept with the note, syncs to your other devices and uses iCloud space. "
            + "A link uses no space and plays on this Mac only. If you move or delete the original, the note shows it as missing."
        let copy = alert.addButton(withTitle: "Copy into Note")
        let link = alert.addButton(withTitle: "Link to Original")
        alert.addButton(withTitle: "Cancel")
        // The one that suits the size is what Return chooses.
        (big ? link : copy).keyEquivalent = "\r"
        (big ? copy : link).keyEquivalent = ""
        switch alert.runModal() {
        case .alertFirstButtonReturn: return false
        case .alertSecondButtonReturn: return true
        default: return nil
        }
    }

    /// Larger than this, linking is suggested over copying.
    static let bigFile: Int64 = 100_000_000

    /// Puts a link to a folder on the clipboard. The folder is given an ID
    /// (a hidden file inside it) the first time.
    func copyFolderLink(_ path: String) {
        guard !Library.isFixed(path, root: store?.root ?? "") else {
            notice = Notice(text: "This folder can't be linked to.")
            return
        }
        do {
            let id = try Library.ensureFolderID(path)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString("emerson://folder/\(id)", forType: .string)
            notice = Notice(text: "Link copied.")
        } catch {
            notice = Notice(text: "Couldn't link to this folder: \(error.localizedDescription)")
        }
    }

    /// Puts a link to a whole note on the clipboard.
    func copyNoteLink(_ path: String) {
        guard let store, let page = store.pages[path] else { return }
        guard let noteID = page.noteID else {
            notice = Notice(text: "This note has no ID yet, so it can't be linked to.")
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("emerson://note/\(noteID)", forType: .string)
        notice = Notice(text: "Link copied.")
    }

    /// Puts a link to one block of a note on the clipboard, giving the block a
    /// hidden mark in its file if it has none.
    func copyBlockLink(_ path: String, line: Int) {
        guard let store, let page = store.pages[path] else { return }
        guard let noteID = page.noteID else {
            notice = Notice(text: "This note has no ID yet, so it can't be linked to.")
            return
        }
        do {
            guard let block = try store.blockID(in: path, bodyLine: line) else {
                notice = Notice(text: "A code block can't be linked to. Link to the line above it.")
                return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            // Labelled with the block's own opening words, not the note's name.
            let body = page.body.components(separatedBy: "\n")
            let words = body.indices.contains(line)
                ? BlockLinks.label(from: body[line...BlockLinks.lastLine(of: line, in: body)].joined(separator: "\n")) : ""
            pasteboard.setString(BlockLinks.link(noteID: noteID, title: words.isEmpty ? page.title : words, block: block), forType: .string)
            notice = Notice(text: "Link copied. Paste it into any note.")
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    /// Files dropped or chosen by "/": audio and video follow the setting (link
    /// by default; Option does the other one), anything else is copied, or
    /// linked with Option.
    func dropMedia(_ files: [URL], to path: String, option: Bool, at spot: Attachments.Spot? = nil) {
        var copies: [URL] = [], links: [URL] = []
        let media = files.filter { Media.playable($0) != nil }
        var mediaLinks: Bool?
        if !media.isEmpty {
            switch Writing.mediaPlacementNow {
            case "copy": mediaLinks = option
            case "ask":
                guard let how = askCopyOrLink(media) else { return }
                mediaLinks = how
            default: mediaLinks = !option
            }
        }
        for file in files {
            if Media.playable(file) != nil { if mediaLinks == true { links.append(file) } else { copies.append(file) } }
            else if option { links.append(file) } else { copies.append(file) }
        }
        if !copies.isEmpty, !links.isEmpty {
            // Two steps, so Undo takes them back one at a time.
            attach(copies, to: path, linking: false, at: spot)
            attach(links, to: path, linking: true, at: spot)
        } else {
            attach(files, to: path, linking: !links.isEmpty, at: spot)
        }
    }

    func attach(_ files: [URL], to path: String, linking: Bool, at spot: Attachments.Spot? = nil) {
        make(files.count == 1 ? "Add File" : "Add Files") { try $0.attach(files, to: path, linking: linking, at: spot) }
    }

    /// What `emerson://` links do, the same as on iPhone and iPad:
    ///
    ///     emerson://note/<note id>            open that note
    ///     emerson://folder/<folder id>        open that folder
    ///     emerson://daily[/2026-12-01]        Daily Notes, on today or a day
    ///     emerson://tasks                     Daily Notes on today (tasks due)
    ///     emerson://notes                     Quick Open
    ///     emerson://search?q=words            Search (the words are not filled in)
    ///     emerson://task?text=Buy milk&due=2026-12-03    add a task (due optional)
    ///     emerson://new?title=T&text=words&url=https://…&folder=Name    make a note
    func openLink(_ url: URL) {
        guard url.scheme == "emerson", let action = url.host(), let store else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        let rest = url.pathComponents.dropFirst().first
        switch action {
        case "note":
            if let page = store.page(withID: url.lastPathComponent) { open(page.path, block: BlockLinks.block(in: url)) }
        case "folder":
            if let folder = Library.folder(withID: url.lastPathComponent, root: store.root) { open(folder) }
            else { notice = Notice(text: "That folder isn't here.") }
        case "daily":
            openDaily(on: rest.flatMap { Day.date($0) != nil ? $0 : nil })
        case "tasks": openTasks()
        case "notes": showQuickOpen()
        case "search": showSearch()
        case "task":
            guard let text = value("text") else { return }
            let day = value("due").flatMap { Day.date($0) != nil ? $0 : nil } ?? Day.today
            make("Add Task", saying: "Task added") { try $0.addTask(text, on: day) }
        case "new":
            let folder = value("folder").flatMap { name in
                store.noteFolders.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.path
            } ?? store.root
            do {
                let path = try store.addNote(value("title") ?? "Untitled", in: folder)
                let body = [value("text"), value("url").map { "[\($0)](\($0))" }].compactMap { $0 }.joined(separator: "\n\n")
                if !body.isEmpty, let old = try? String(contentsOfFile: path, encoding: .utf8) {
                    try Library.write(old.trimmingCharacters(in: .newlines) + "\n\n" + body + "\n", to: path)
                    store.reload()
                }
                open(path)
            } catch { notice = Notice(text: error.localizedDescription) }
        default: break
        }
    }

    /// Opens a Finder window with the note's file picked out, wherever the
    /// notes folder is kept.
    func showInFinder(_ path: String?) {
        guard let path, store?.pages[path] != nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Writes the note as one self-contained web page (pictures inside, sub-notes
    /// below it) wherever the person says, and opens it in the browser.
    func saveAsWebPage(_ path: String?) {
        guard let store, let path, let page = store.pages[path] else { return }
        guard !page.locked || page.open else { notice = Notice(text: "Unlock this private note first."); return }
        store.saveOpenEditors()
        func source(_ p: String) -> Export.Source? {
            store.pages[p].flatMap { $0.locked && !$0.open ? nil : Export.Source(path: $0.path, title: $0.title, body: $0.body) }
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = page.title.replacingOccurrences(of: "/", with: "-") + ".html"
        panel.message = "Saves the note as one web page that opens in any browser."
        // How the page's web links open, remembered for next time.
        let choice = NSPopUpButton(frame: .zero, pullsDown: false)
        choice.addItems(withTitles: ["The same tab", "A new tab"])
        choice.selectItem(at: UserDefaults.standard.bool(forKey: "webLinksNewTab") ? 1 : 0)
        let label = NSTextField(labelWithString: "Links open in:")
        let accessory = NSStackView(views: [label, choice])
        accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let newTab = choice.indexOfSelectedItem == 1
        UserDefaults.standard.set(newTab, forKey: "webLinksNewTab")
        let html = WebPage.html(Export.Source(path: page.path, title: page.title, body: page.body),
                                includeSubNotes: true, picture: { WebShare.picture($0) }, subPage: source,
                                serif: page.shownFont == .serif, theme: WebShare.theme, linksInNewTab: newTab)
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(url)
        } catch {
            notice = Notice(text: "The web page wasn't saved: \(error.localizedDescription)")
        }
    }

    // MARK: Editing

    func toggleEditing() {
        guard let current, let page = store?.pages[current] else { return }
        // Editing an unreadable file could only lose what is in it.
        if page.unreadable, !editing {
            notice = Notice(text: SafetyError.unreadable(page.title).localizedDescription)
            return
        }
        editing.toggle()
    }

    /// Opens a note and starts editing it (the Edit choice in menus and Daily Notes).
    func edit(_ path: String) {
        open(path)
        guard current == path, store?.pages[path] != nil, !editing else { return }
        toggleEditing()
    }

    func showNewSubPage(_ path: String?) {
        guard let path, store?.pages[path] != nil else { return }
        editing = true
        panel = .newSubPage(path)
    }

    /// Makes a sub-page and lists it where the cursor is.
    func addSubPage(_ title: String, under path: String) throws {
        guard let editor, editor.path == path, let store else { return }
        editor.save()
        editor.insertRow(try store.newSubPage(title, under: path))
    }

    /// Audio or a video into the note on screen: at the cursor while writing,
    /// otherwise at the end.
    func addMedia(audio: Bool) {
        guard let path = current, store?.pages[path] != nil else { return }
        if editing, let editor { editor.addMedia(audio: audio); return }
        chooseFiles(for: path, linking: false, only: audio ? [.audio] : [.movie], askingHow: true)
    }

    func findInNote() {
        // In Daily Notes it means the note of the day picked there.
        if current == Self.daily {
            guard let note = store?.dailyNote(dailyFocus) else {
                notice = Notice(text: "There's no note for \(Day.format(dailyFocus, "MMM d")). Click the date of a day that has one.")
                return
            }
            open(note.path)
            editing = false
        }
        guard current.flatMap({ store?.pages[$0] }) != nil else { return }
        if editing { editor?.showFind(); return }
        editing = true
        // The editor has to appear before it can show its find bar.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.editor?.showFind() }
    }

    func showMove(_ path: String?) {
        if let path, store?.pages[path] != nil { panel = .move(path) }
    }

    func move(_ path: String, to destination: Destination) {
        guard let store, let title = store.pages[path]?.title else { return }
        do {
            let record = try store.move(path, to: destination)
            let place: String = switch destination {
            case .page(let parent): store.pages[parent]?.title ?? ""
            case .folder(let folder): (folder as NSString).lastPathComponent
            }
            moved(record, saying: "Moved “\(title)” to \(place)")
        } catch MoveError.alreadyThere {
            // Dropping a page where it already is changes nothing.
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func showChangeDate(_ path: String?) {
        if let path, store?.dailyDay(of: path) != nil { panel = .changeDate(path) }
    }

    /// File > Change Note Date. In Daily Notes it means the day picked there.
    func changeShownDate() {
        guard let store else { return }
        if current == Self.daily {
            if let note = store.dailyNote(dailyFocus) { return showChangeDate(note.path) }
            notice = Notice(text: "There's no note for \(Day.format(dailyFocus, "MMM d")). Click the date of a day that has one.")
        } else if let current, store.dailyDay(of: current) != nil {
            showChangeDate(current)
        } else {
            notice = Notice(text: "Only daily notes have a date to change.")
        }
    }

    func changeDate(_ path: String, to day: String) {
        guard let store else { return }
        do {
            let record = try store.redate(path, to: day)
            if current == Self.daily { dayRequest = DayRequest(day: day) }
            moved(record, saying: "Moved the note to \(Day.format(day, "MMM d"))")
        } catch MoveError.alreadyThere {
            // Picking the day it already has changes nothing.
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    // MARK: Changes in place

    /// Makes a change to a note that Undo can take back and Redo make again.
    /// With `saying`, a message offers Undo as well.
    func make(_ name: String, saying text: String? = nil, _ work: (NoteStore) throws -> Change) {
        guard let store else { return }
        do {
            let change = try work(store)
            guard !change.isEmpty else { return }
            let step = remember(change, named: name)
            if let text {
                notice = Notice(text: text, undo: { [weak self] in
                    // Taken back here, it leaves the Undo menu.
                    self?.undoManager?.removeAllActions(withTarget: step)
                    self?.reverse(change, named: name)
                    self?.notice = nil
                })
            }
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    /// One step on the Undo list, apart from the rest so it can be taken off.
    private final class Step {}

    @discardableResult
    private func remember(_ change: Change, named name: String) -> Step {
        let step = Step()
        undoManager?.registerUndo(withTarget: step) { [weak self, step] _ in
            _ = step    // kept for as long as it is listed
            MainActor.assumeIsolated { self?.reverse(change, named: name) }
        }
        undoManager?.setActionName(name)
        return step
    }

    /// Called while undoing, what this remembers becomes the Redo.
    private func reverse(_ change: Change, named name: String) {
        guard let store else { return }
        do { remember(try store.takeBack(change), named: name) }
        catch { notice = Notice(text: error.localizedDescription) }
    }

    /// The task on screen at `index`, by which it is found again in the file.
    private func shownTask(_ path: String, _ index: Int) -> TaskLines.Entry? {
        let lines = store?.pages[path]?.body.components(separatedBy: "\n") ?? []
        let tasks = TaskLines.entries(lines)
        return tasks.indices.contains(index) ? tasks[index] : nil
    }

    func toggleTask(_ path: String, index: Int) {
        guard let task = shownTask(path, index) else { return }
        make(task.done ? "Uncheck Task" : "Check Task") { try $0.toggleTask(path, index: index, text: task.text) }
    }

    func setDue(_ path: String, index: Int, to day: String?) {
        guard let task = shownTask(path, index) else { return }
        make(day == nil ? "Remove Due Date" : "Set Due Date") {
            try $0.setDue(path, index: index, text: task.text, to: day)
        }
    }

    /// Moves a sub-note's row to where another's is (dragged in a note's page).
    func moveSubNoteRow(in path: String, row: String, beside other: String, below: Bool) {
        make("Move Sub-note") { try $0.moveSubNoteRow(path, row: row, beside: other, below: below) }
    }

    func togglePin(_ path: String) {
        make(store?.pages[path]?.pinned == true ? "Unpin" : "Pin to Top") { try $0.togglePin(path) }
    }

    func toggleStar(_ path: String) {
        make(store?.pages[path]?.starred == true ? "Remove Star" : "Star") { try $0.toggleStar(path) }
    }

    /// Reports a change and makes it undoable. With `countdown`, the Undo
    /// button shows how long it has left.
    private func report(_ text: String, named action: String, countdown: Double? = nil,
                        undo: @escaping @MainActor (WindowModel) throws -> Void) {
        notice = Notice(text: text, undo: { [weak self] in self?.takeBack(undo) }, countdown: countdown)
        undoManager?.registerUndo(withTarget: self) { window in
            MainActor.assumeIsolated { window.takeBack(undo) }
        }
        undoManager?.setActionName(action)
    }

    private func takeBack(_ undo: @MainActor (WindowModel) throws -> Void) {
        undoManager?.removeAllActions(withTarget: self)
        do { try undo(self) }
        catch { notice = Notice(text: error.localizedDescription) }
    }

    private func moved(_ record: MoveRecord, saying text: String) {
        report(text, named: "Move") { window in
            try window.store?.undoMove(record)
            window.notice = Notice(text: "Move undone")
            // Follow a daily note back to the day it came from.
            if window.current == Self.daily, let day = window.store?.dailyDay(of: record.relocation.from + ".md") {
                window.dayRequest = DayRequest(day: day)
            }
        }
    }

    // MARK: Renaming, folders and deleting

    /// A daily note is named by its date, so it changes date instead.
    func showRename(_ path: String?) {
        if let path, store?.pages[path] != nil, store?.dailyDay(of: path) == nil { panel = .rename(path) }
    }

    func showRenameFolder(_ folder: String) { panel = .renameFolder(folder) }

    /// Unasked, a folder goes beside the note on screen.
    func showNewFolder(in parent: String? = nil) {
        guard let store else { return }
        panel = .newFolder(parent ?? folderOnScreen ?? store.root)
    }

    func showDeleted() { panel = .deleted }

    /// Renaming throws, so the panel can say what is wrong and stay open.
    func rename(_ path: String, to title: String) throws {
        do {
            guard let record = try store?.rename(path, to: title) else { return }
            report("Renamed to “\(title.trimmingCharacters(in: .whitespacesAndNewlines))”", named: "Rename") { window in
                try window.store?.undoMove(record)
                window.notice = Notice(text: "Rename undone")
            }
        } catch MoveError.alreadyThere {}
    }

    func renameFolder(_ folder: String, to name: String) throws {
        do {
            guard let records = try store?.renameFolder(folder, to: name) else { return }
            report("Renamed the folder to “\((records[0].relocation.to as NSString).lastPathComponent)”",
                   named: "Rename") { window in
                for record in records.reversed() { try window.store?.undoMove(record) }
                window.notice = Notice(text: "Rename undone")
            }
        } catch MoveError.alreadyThere {}
    }

    func newFolder(_ name: String, in parent: String) throws {
        try store?.newFolder(name, in: parent)
    }

    func showMoveFolder(_ folder: String) { panel = .move(folder) }

    func setFont(_ path: String, _ font: NoteFont?) {
        make("Change Font") { try $0.setFont(path, font) }
    }

    func setWide(_ path: String, _ wide: Bool?) {
        make("Change Width") { try $0.setWide(path, wide) }
    }

    // MARK: Finished tasks

    /// Takes finished tasks off a note, or off every note a Tasks note gathers
    /// from. Archived, they go in an "Archived Tasks" note beside it.
    func clearCompleted(_ paths: [String], archive: Bool, folder: String) {
        guard let store else { return }
        let count = paths.reduce(0) { total, path in
            total + TaskLines.completedCount((store.pages[path]?.body ?? "").components(separatedBy: "\n"))
        }
        guard count > 0 else { return notice = Notice(text: "No completed tasks there.") }
        editing = false
        let words = count == 1 ? "1 completed task" : "\(count) completed tasks"
        make(archive ? "Archive Completed Tasks" : "Delete Completed Tasks",
             saying: (archive ? "Archived " : "Deleted ") + words) {
            try $0.clearCompleted(on: paths, archive: archive, into: folder).change
        }
    }

    /// Moves finished tasks lying out on these notes under their Completed sections.
    func sweepFinished(_ paths: [String]) {
        guard let store else { return }
        let count = paths.reduce(0) { total, path in
            total + TaskLines.unsweptCount((store.pages[path]?.body ?? "").components(separatedBy: "\n"))
        }
        guard count > 0 else { return notice = Notice(text: "No finished tasks out of place there.") }
        editing = false
        let words = count == 1 ? "1 finished task" : "\(count) finished tasks"
        make("Move Finished Tasks", saying: "Moved \(words) to Completed") {
            try $0.sweepFinished(on: paths).change
        }
    }

    /// The same for every note, after asking, since it touches so many.
    func sweepFinishedEverywhere() {
        guard let store else { return }
        let paths = store.pagesWithUnswept().map(\.path)
        guard !paths.isEmpty else { return notice = Notice(text: "No finished tasks out of place.") }
        let alert = NSAlert()
        alert.messageText = "Move finished tasks to Completed in \(paths.count) notes?"
        alert.informativeText = "Each finished task that is still out in a note moves under that note's Completed section. Undo puts every note back."
        alert.addButton(withTitle: "Move Them")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        sweepFinished(paths)
    }

    /// Deletes archived tasks: one day's, those older than some days, or all.
    func deleteArchived(_ path: String, day: String? = nil, olderThan days: Int? = nil) {
        guard let store, let page = store.pages[path] else { return }
        let cutoff = days.map { Day.adding(-$0, to: Day.today) }
        let suits = { (d: String) in day.map { d == $0 } ?? cutoff.map { d < $0 } ?? true }
        let count = store.archivedCount(page, where: suits)
        guard count > 0 else { return notice = Notice(text: "No archived tasks there.") }
        editing = false
        make("Delete Archived Tasks", saying: "Deleted " + (count == 1 ? "1 archived task" : "\(count) archived tasks")) {
            try $0.deleteArchived(path, where: suits).change
        }
    }

    // MARK: Private notes

    func showLock(_ path: String?) {
        if let path, let page = store?.pages[path], !page.locked { panel = .lock(path) }
    }

    func showUnlock(_ path: String?) {
        if let path, store?.pages[path]?.locked == true { panel = .unlock(path) }
    }

    func lock(_ path: String, passphrase: String) {
        editing = false
        do {
            try store?.lock(path, passphrase: passphrase)
            panel = nil
            notice = Notice(text: "The note is private. Anyone with the passphrase can read it.")
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func didUnlock(_ path: String) {
        store?.reload()
        panel = nil
    }

    func lockAgain(_ path: String?) {
        editing = false
        store?.lockAgain(path)
    }

    func removeLock(_ path: String) {
        editing = false
        do {
            try store?.removeLock(path)
            notice = Notice(text: "The lock is off. The note is readable in its file again.")
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func moveFolder(_ folder: String, into target: String) {
        guard let store else { return }
        do {
            let record = try store.moveFolder(folder, into: target)
            let name = (folder as NSString).lastPathComponent
            moved(record, saying: "Moved the folder “\(name)” to \(target == store.root ? "the top level" : (target as NSString).lastPathComponent)")
        } catch MoveError.alreadyThere {
            // Dropping a folder where it already is changes nothing.
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func delete(_ path: String?) {
        guard let store, let path, store.pages[path] != nil else { return }
        do { deletedNote(try store.delete(path)) }
        catch { notice = Notice(text: error.localizedDescription) }
    }

    /// A folder with notes in it is asked about first.
    func askToDeleteFolder(_ folder: String) {
        if store?.noteCount(in: folder) == 0 { deleteFolder(folder) }
        else { panel = .deleteFolder(folder) }
    }

    func deleteFolder(_ folder: String) {
        do {
            if let record = try store?.deleteFolder(folder) { deletedNote(record) }
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    private func deletedNote(_ record: DeleteRecord) {
        report("Deleted “\(record.entry.title)”", named: "Delete", countdown: Notice.deleteSeconds) { window in
            guard let path = try window.store?.undoDelete(record) else { return }
            if !record.entry.isFolder { window.open(path) }
            window.notice = Notice(text: "Restored “\(record.entry.title)”")
        }
    }

    func restore(_ entry: Deleted) {
        do {
            guard let path = try store?.restore(entry) else { return }
            // An earlier undo would now point at something already back.
            undoManager?.removeAllActions(withTarget: self)
            panel = nil
            if !entry.isFolder { open(path) }
            notice = Notice(text: "Restored “\(entry.title)”")
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func discard(_ entry: Deleted) {
        do {
            try store?.discard(entry)
            // There is no longer anything for an earlier Undo to bring back.
            undoManager?.removeAllActions(withTarget: self)
            notice = nil
        } catch {
            notice = Notice(text: error.localizedDescription)
        }
    }

    func newWeek() {
        if let path = store?.weekFromTemplate() { open(path) }
        else { notice = Notice(text: "No weekly note made: check the weekly template in Settings.") }
    }
}

enum Panel: Hashable {
    case quickOpen(newTab: Bool)
    case search(folder: String?)
    case move(String)
    case newNote(folder: String, template: String?)
    case changeDate(String)
    case share(String)
    case calendar(path: String, title: String)
    case claude
    case rename(String)
    case lock(String)
    case unlock(String)
    case renameFolder(String)
    case newFolder(String)    // the folder it goes in
    case deleteFolder(String)
    case deleted
    case newSubPage(String)   // the page it goes under
    case versions(String)
    case conflict(String)
    case voice
}

/// A short message at the bottom of the window, after a move.
struct Notice: Identifiable {
    let id = UUID()
    var text: String
    var undo: (() -> Void)?
    /// Seconds the Undo button stays, counted down where it can be seen.
    var countdown: Double? = nil
    static let deleteSeconds: Double = 5
}

struct NoticeView: View {
    @EnvironmentObject var window: WindowModel
    let notice: Notice
    let palette: Palette
    @State private var left: Double = 1     // of the countdown

    var body: some View {
        HStack(spacing: 16) {
            Text(notice.text).foregroundStyle(palette.text).lineLimit(1)
            if let undo = notice.undo {
                if notice.countdown != nil {
                    Button("Undo", action: undo).buttonStyle(.borderedProminent)
                } else {
                    Button("Undo", action: undo)
                        .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(palette.accent)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.panel))
        // A bar along the foot that runs out as the time does.
        .overlay(alignment: .bottomLeading) {
            if notice.countdown != nil {
                GeometryReader { space in
                    Rectangle().fill(palette.accent).frame(width: space.size.width * left, height: 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .padding(.bottom, 20)
        .onAppear {
            guard let seconds = notice.countdown else { return }
            withAnimation(.linear(duration: seconds)) { left = 0 }
        }
        .task {
            try? await Task.sleep(for: .seconds(notice.countdown ?? 10))
            if !Task.isCancelled { window.notice = nil }
        }
    }
}

/// One button for light and dark, as sun or moon: whichever it would switch
/// to. Following the Mac is chosen in Settings.
struct AppearanceButton: View {
    @EnvironmentObject var look: Look
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let name = dark ? "Light Mode" : "Dark Mode"
        Button { look.appearance = dark ? .light : .dark } label: {
            Label(name, systemImage: dark ? "sun.max.fill" : "moon.fill")
        }
        .help(name)
    }
}

/// Reports how wide the window is. The views inside it won't do: they grow
/// past its edge while the side panel slides in.
private struct WindowWidth: NSViewRepresentable {
    let changed: (CGFloat) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) { view.changed = changed }

    final class Watcher: NSView {
        var changed: ((CGFloat) -> Void)?
        private var watching: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watching { NotificationCenter.default.removeObserver(watching) }
            watching = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window,
                                                       queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            report()
        }

        // Afterwards, since the panel can't change in the middle of a layout.
        private func report() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.changed?(window.frame.width)
            }
        }

        deinit { if let watching { NotificationCenter.default.removeObserver(watching) } }
    }
}

struct RootView: View {
    @AppStorage(NoteFont.defaultKey) private var defaultFont = NoteFont.system.rawValue   // redraws when Settings changes it
    @AppStorage(Page.defaultWideKey) private var defaultWide = false
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @Environment(\.colorScheme) private var scheme
    @Environment(\.undoManager) private var undoManager
    @EnvironmentObject var claude: ApprovalCenter
    @StateObject private var window = WindowModel()
    let initial: String?

    var body: some View {
        let palette = look.palette(scheme)
        let page = window.current.flatMap { store.pages[$0] }
        NavigationSplitView(columnVisibility: $window.columns) {
            Sidebar(palette: palette)
                .navigationSplitViewColumnWidth(min: 200 * max(palette.scale, 1), ideal: 240 * max(palette.scale, 1), max: 340 * max(palette.scale, 1))
        } detail: {
            VStack(spacing: 0) {
                if window.tabs.count > 1 { tabBar(palette) }
                if let page, store.conflicts.contains(where: { $0.path == page.path }) {
                    ConflictBanner(palette: palette, path: page.path)
                }
                if window.current == WindowModel.tasks {
                    TasksView(palette: palette).id(window.selected)
                } else if window.current == WindowModel.daily {
                    DailyView(palette: palette).id(window.selected)
                } else if let page, window.editing, !page.unreadable, !page.locked || page.open {
                    EditorPane(page: page, palette: palette)
                        .id("edit\(window.selected?.uuidString ?? "")\(page.path)")
                } else if let page {
                    SteadyScroll(menu: { AnyView(Group {
                        // Anywhere on the note, blank space included (rows and
                        // tasks keep their own menus).
                        Button("Edit") { window.edit(page.path) }
                        Button("Copy Link to Note") { window.copyNoteLink(page.path) }
                        Button("Move to…") { window.showMove(page.path) }
                        Button("Delete", role: .destructive) { window.delete(page.path) }
                        Button("Add Sub-note…") { window.showNewSubPage(page.path) }
                    }) }) { scroll in
                        PageContent(page: page, palette: palette, scroll: scroll)
                            .fontDesign(page.shownFont.design)
                            .background(ScrollCarry(path: page.path, window: window))
                    }
                    // Files dragged from Finder are kept with the note;
                    // holding Option links to the originals instead.
                    .modifier(FileDrop(palette: palette) { files, spot, linking in
                        window.dropMedia(files, to: page.path, option: linking, at: spot)
                    })
                    .id("\(window.selected?.uuidString ?? "")\(page.path)")
                } else if let folder = window.current.flatMap({ store.folder(at: $0) }) {
                    FolderView(folder: folder, palette: palette)
                        .id("\(window.selected?.uuidString ?? "")\(folder.path)")
                } else {
                    // Gone while open: moved or deleted by something else.
                    Text(window.current == nil ? "Choose a note." : "This was moved or deleted.").foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)
            .navigationTitle("")
            .toolbarBackground(palette.background, for: .windowToolbar)
            .toolbar { toolbar(page, palette) }
        }
        .overlay {
            if let panel = window.panel {
                Group {
                    switch panel {
                    case .quickOpen(let newTab): QuickOpen(palette: palette, inNewTab: newTab)
                    case .search(let folder): SearchPanel(palette: palette, scope: folder)
                    case .move(let path): MoveList(path: path, palette: palette)
                    case .newNote(let folder, let template):
                        NewNotePanel(palette: palette, folder: folder, template: template)
                    case .changeDate(let path): ChangeDatePanel(palette: palette, path: path)
                    case .share(let path): SharePanel(palette: palette, path: path)
                    case .calendar(let path, let title): CalendarPanel(palette: palette, path: path, title: title)
                    case .rename(let path): RenamePanel(palette: palette, path: path)
                    case .claude: ClaudeAccessPanel(palette: palette)
                    case .lock(let path): LockPanel(palette: palette, path: path)
                    case .unlock(let path): UnlockPanel(palette: palette, path: path)
                    case .renameFolder(let folder): RenameFolderPanel(palette: palette, folder: folder)
                    case .newFolder(let parent): NewFolderPanel(palette: palette, parent: parent)
                    case .deleteFolder(let folder): DeleteFolderPanel(palette: palette, folder: folder)
                    case .deleted: DeletedPanel(palette: palette)
                    case .newSubPage(let path): NewSubPagePanel(palette: palette, path: path)
                    case .versions(let path): VersionsPanel(palette: palette, path: path)
                    case .conflict(let id): ConflictPanel(palette: palette, id: id)
                    case .voice: VoicePanel(palette: palette, store: store)
                    }
                }
                .id(panel)
            }
        }
        .overlay {
            if store.missing { MissingFolder(palette: palette) }
        }
        .overlay(alignment: .bottom) {
            if let first = claude.pending.first {
                ApprovalPanel(item: first, palette: palette).id(first.id)
            }
            if let notice = window.notice {
                NoticeView(notice: notice, palette: palette).id(notice.id)
            }
        }
        .background(WindowWidth { window.fit(width: $0) })
        .tint(palette.accent)
        .quickLookPreview($window.preview)
        .environmentObject(window)
        .focusedSceneObject(window)
        .environment(\.openURL, OpenURLAction { url in
            // Notes open here; any other file opens in its own app.
            guard url.isFileURL else { return .systemAction }
            let path = url.standardizedFileURL.path
            if store.pages[path] != nil {
                window.openFromClick(path)
            } else if Inline.isNote(url), path.hasPrefix(store.root + "/"), !FileManager.default.fileExists(atPath: path) {
                window.notice = Notice(text: "That note is missing.")
            } else {
                return .systemAction
            }
            return .handled
        })
        .onOpenURL { window.openLink($0) }
        // A link into Emerson comes to a window already open.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onChange(of: store.dailyEnabled) { _, on in if !on { window.removeDaily() } }
        .onAppear {
            look.apply()
            window.undoManager = undoManager
            window.start(store, page: initial)
            Task { await VoiceUploads.run(store: store) }
        }
        .onChange(of: undoManager) { _, new in window.undoManager = new }
    }

    @ToolbarContentBuilder
    private func toolbar(_ page: Page?, _ palette: Palette) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { window.back() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!window.canGoBack).help("Back")
            Button { window.forward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!window.canGoForward).help("Forward")
        }
        // No shared pill behind the title on newer macOS.
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) { title(page, palette) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) { title(page, palette) }
        }
        // What matters most comes first: a narrow window moves buttons from
        // the end into a menu, where they go by name.
        ToolbarItemGroup(placement: .primaryAction) {
            if page != nil {
                let name = window.editing ? "Finish Editing" : "Edit Note"
                Button { window.toggleEditing() } label: {
                    Label(name, systemImage: window.editing ? "pencil.circle.fill" : "pencil")
                }
                .help(window.editing ? "Finish editing (⌘E)" : "Edit this note (⌘E)")
            }
            Button { window.showNewNote() } label: { Label("New Note", systemImage: "plus") }
                .help("New note (⌘N)")
            Button { window.showVoice() } label: { Label("Voicenote", systemImage: "water.waves") }
                .help("Record a voicenote (⌥⌘R)")
            Button { window.showSearch() } label: { Label("Search Notes", systemImage: "magnifyingglass") }
                .help("Search notes (⌘F)")
            if let page {
                let name = page.starred ? "Remove Star" : "Star Note"
                Button { window.toggleStar(page.path) } label: {
                    Label(name, systemImage: page.starred ? "star.fill" : "star")
                }
                .help(name)
                Button { window.showShare(page.path) } label: { Label("Share Note", systemImage: "square.and.arrow.up") }
                    .help("Share this note")
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            AppearanceButton().environmentObject(look)
        }
    }

    @ViewBuilder
    private func title(_ page: Page?, _ palette: Palette) -> some View {
        if window.current == WindowModel.tasks {
            Text("Tasks").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text).fixedSize()
                .id(WindowModel.tasks)
        } else if window.current == WindowModel.daily {
            VStack(alignment: .leading, spacing: 1) {
                Text("Daily Notes").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                Text(Day.format(Day.today, "EEEE, MMMM d")).font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            .fixedSize()
            .id(WindowModel.daily)
        } else if let folder = window.current.flatMap({ store.folder(at: $0) }) {
            // The folders it is in, each a click away.
            let above = store.folders(above: folder.path)
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                HStack(spacing: 4) {
                    if above.isEmpty { Text("Folder") }
                    ForEach(above) { parent in
                        if parent.id != above.first?.id { Image(systemName: "chevron.right").font(.system(size: 7)) }
                        Button(parent.name) { window.openFromClick(parent.path) }.buttonStyle(.plain)
                    }
                }
                .font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: 420, alignment: .leading)
            .fixedSize()
            .id(folder.path)
        } else if let page {
            VStack(alignment: .leading, spacing: 1) {
                Text(page.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                HStack(spacing: 4) {
                    if let day = store.dailyDay(of: page.path) {
                        Button("Daily Notes") { window.openDaily(on: day) }.buttonStyle(.plain)
                    } else {
                        Text(page.folders.joined(separator: " › "))
                    }
                    ForEach(store.ancestors(of: page)) { parent in
                        Image(systemName: "chevron.right").font(.system(size: 7))
                        Button(parent.title) { window.openFromClick(parent.path) }.buttonStyle(.plain)
                    }
                }
                .font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: 420, alignment: .leading)
            .fixedSize()
            // The toolbar keeps a title's first width, so each page needs its
            // own view or a longer title slides under the back button.
            .id(page.path)
        }
    }

    private func tabBar(_ palette: Palette) -> some View {
        HStack(spacing: 4) {
            ForEach(window.tabs) { tab in
                let selected = tab.id == window.selected
                HStack(spacing: 4) {
                    Button { window.selected = tab.id } label: {
                        Text(tab.path == WindowModel.tasks ? "Tasks" : tab.path == WindowModel.daily ? "Daily Notes"
                             : store.pages[tab.path]?.title ?? store.folder(at: tab.path)?.name ?? "")
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? palette.text : palette.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.pages[tab.path].map { "\($0.title) · \(store.context(of: $0))" } ?? "")
                    Button { window.close(tab.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.secondary).frame(width: 18, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close tab")
                }
                .padding(.leading, 18).padding(.trailing, 4)
                .frame(maxWidth: 220)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? palette.panel : .clear))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? palette.border : .clear, lineWidth: 0.5))
            }
            Button { window.showQuickOpen(newTab: true) } label: {
                Image(systemName: "plus").foregroundStyle(palette.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New tab (⌘T)")
            .accessibilityLabel("New tab")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border).frame(height: 0.5) }
    }
}

/// Edit > Spelling and Grammar, for whatever text has the cursor.
private struct SpellingMenu: View {
    @AppStorage(Writing.spelling) private var spelling = true
    @AppStorage(Writing.correction) private var correction = Writing.systemCorrects

    var body: some View {
        Menu("Spelling and Grammar") {
            Button("Show Spelling and Grammar") {
                NSApp.sendAction(#selector(NSText.showGuessPanel(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(":")
            Button("Check Document Now") {
                NSApp.sendAction(#selector(NSText.checkSpelling(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(";")
            Divider()
            Toggle("Check Spelling While Typing", isOn: $spelling)
            Toggle("Correct Spelling Automatically", isOn: $correction)
        }
    }
}

struct EmersonCommands: Commands {
    @ObservedObject var store: NoteStore
    @FocusedObject private var window: WindowModel?

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Quick Open…") { window?.showQuickOpen() }.keyboardShortcut("o")
            Button("Search Notes…") { window?.showSearch() }.keyboardShortcut("f")
            if store.dailyEnabled {
                Button("Daily Notes") { window?.openDaily() }.keyboardShortcut("d", modifiers: [.command, .shift])
            }
            Button("New Tab…") { window?.showQuickOpen(newTab: true) }.keyboardShortcut("t")
            Button("Add Note…") { window?.showNewNote() }.keyboardShortcut("n")
            Button("Edit Note") { window?.toggleEditing() }.keyboardShortcut("e")
            Button("New Sub-note…") { window?.showNewSubPage(window?.current) }
            Button("Find in Note…") { window?.findInNote() }.keyboardShortcut("f", modifiers: [.command, .option])
            Button("This Week from Template") { window?.newWeek() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Move Note to…") { window?.showMove(window?.current) }.keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Rename Note…") { window?.showRename(window?.current) }
            // No shortcut: Command-Delete also clears a line while typing.
            Button("Delete Note") { window?.delete(window?.current) }
            Button("New Folder…") { window?.showNewFolder() }.keyboardShortcut("n", modifiers: [.command, .option])
            Button("Recently Deleted…") { window?.showDeleted() }
            Button("Move Finished Tasks to Completed in All Notes…") { window?.sweepFinishedEverywhere() }
            Button("Show in Finder") { window?.showInFinder(window?.current) }
            Button("Earlier Versions…") { window?.showVersions(window?.current) }
            if store.dailyEnabled {
                Button("Change Note Date…") { window?.changeShownDate() }
            }
            Divider()
            Button("Share Note…") { window?.showShare(window?.current) }
            Button("Save as Web Page…") { window?.saveAsWebPage(window?.current) }
            Button("Claude Access…") { window?.panel = .claude }
            Button("Add to Calendar…") { window?.showCalendar(window?.current) }
            Button("Attach File…") { window?.chooseFiles(for: window?.current, linking: false) }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Button("Record Audio Note…") { window?.showVoice() }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Button("Add Audio…") { window?.addMedia(audio: true) }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Button("Add Video…") { window?.addMedia(audio: false) }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Button("Link to Original File…") { window?.chooseFiles(for: window?.current, linking: true) }
        }
        CommandGroup(after: .appSettings) {
            Button("Quick Capture Settings…") { QuickCapture.shared.showSettings() }
            Button("Voicenote Settings…") { QuickCapture.shared.showVoiceSettings() }
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            SpellingMenu()
        }
        CommandGroup(replacing: .saveItem) {
            // With no note window in front (Settings), close whatever is.
            Button("Close Tab") {
                if let window { window.close() } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
        }
        CommandGroup(after: .sidebar) {
            Button("Show or Hide Side Panel") { window?.toggleSidebar() }.keyboardShortcut("/")
            Button("Back") { window?.back() }.keyboardShortcut("[")
            Button("Forward") { window?.forward() }.keyboardShortcut("]")
            Button("Next Tab") { window?.step(1) }.keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { window?.step(-1) }.keyboardShortcut("[", modifiers: [.command, .shift])
        }
    }
}

@main
struct EmersonApp: App {
    @StateObject private var store: NoteStore
    @StateObject private var look: Look
    @StateObject private var safekeeping: Safekeeping
    @StateObject private var claude = ApprovalCenter()

    init() {
        // Unless Settings says otherwise, the `Notes` folder beside the app (or
        // in the current folder).
        let bundle = Bundle.main.bundleURL
        let base = bundle.pathExtension == "app" ? bundle.deletingLastPathComponent()
            : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let usual = base.appendingPathComponent("Notes").standardizedFileURL.path
        let notes = NoteStore(root: Safekeeping.notesFolder(usual: usual))
        _store = StateObject(wrappedValue: notes)
        _safekeeping = StateObject(wrappedValue: Safekeeping(store: notes, usual: usual))
        let looks = Look()
        _look = StateObject(wrappedValue: looks)
        NSWindow.allowsAutomaticWindowTabbing = false
        // The menu bar item and the shortcuts that work from any app.
        DispatchQueue.main.async { QuickCapture.shared.start(store: notes, look: looks) }
    }

    var body: some Scene {
        WindowGroup(id: "page", for: String.self) { $path in
            RootView(initial: path)
                .environmentObject(store)
                .environmentObject(look)
                .environmentObject(safekeeping)
                .environmentObject(claude)
                .onAppear { claude.start() }
                .frame(minWidth: 640, minHeight: 520)
        }
        .defaultSize(width: 1200, height: 860)
        .commands { EmersonCommands(store: store) }

        Settings {
            SettingsView().environmentObject(look).environmentObject(store).environmentObject(safekeeping)
        }
    }
}
