import AppKit
import WebKit
import SwiftUI
import UniformTypeIdentifiers

/// A page being edited: its title, then its markdown, shown formatted as it is
/// typed. Marks such as "## " appear, faint, only on the line with the cursor.
struct EditorPane: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let page: Page
    let palette: Palette
    @AppStorage(NoteFont.defaultKey) private var defaultFont = NoteFont.system.rawValue
    @AppStorage(Page.defaultWideKey) private var defaultWide = false
    @AppStorage(Writing.smartQuotes) private var smartQuotes = true
    @AppStorage(Writing.spelling) private var spelling = true
    @AppStorage(Writing.correction) private var correction = Writing.systemCorrects
    @StateObject private var find = FindModel()

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    TitleRow(title: Day.shownTitle(page.title), palette: palette, rename: { window.showRename(page.path) }) {} trailing: {
                    }
                    Rectangle().fill(palette.divider.opacity(0.4)).frame(height: 1)
                }
                .frame(maxWidth: TitlePlace.column(wide: page.wide))
                .padding(.horizontal, TitlePlace.margin).padding(.top, TitlePlace.top)
                .frame(maxWidth: .infinity)
                .fontDesign(page.shownFont.design)
                if find.open {
                    FindBar(model: find, palette: palette)
                        .frame(maxWidth: TitlePlace.column(wide: page.wide), alignment: .trailing)
                        .padding(.horizontal, 40).padding(.top, 10).padding(.bottom, 10)
                        .frame(maxWidth: .infinity)
                }
                MarkdownEditor(path: page.path, source: page.body, palette: palette,
                               writing: .init(smartQuotes: smartQuotes, spelling: spelling, correction: correction),
                               find: find, store: store, window: window)
                // A Tasks note gathers its folder's open tasks; they show here
                // while it is edited, where they can still be checked off.
                if store.isTasksDocument(page) {
                    GatheredBar(groups: store.gatheredTasks(for: page), palette: palette)
                }
            }
        }
    }
}

/// The open tasks from a Tasks note's folder, under the editor.
private struct GatheredBar: View {
    let groups: [TaskGroup]
    let palette: Palette
    @AppStorage("gatheredOpen") private var open = true

    var body: some View {
        let count = groups.reduce(0) { $0 + $1.tasks.count }
        VStack(spacing: 0) {
            Rectangle().fill(palette.divider.opacity(0.6)).frame(height: 1)
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text("Open tasks from the rest of this folder").fontWeight(.semibold)
                    Text("\(count)").foregroundStyle(palette.secondary)
                    Spacer(minLength: 0)
                }
                .font(.system(size: palette.size - 2))
                .foregroundStyle(palette.text)
                .padding(.horizontal, TitlePlace.margin).padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                ScrollView {
                    GatheredTasks(groups: groups, palette: palette)
                        .frame(maxWidth: TitlePlace.column, alignment: .leading)
                        .padding(.horizontal, TitlePlace.margin).padding(.bottom, 12)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxHeight: 240)
            }
        }
        .background(palette.panel)
    }
}

/// Holds the buttons over the text, with the ordinary pointer.
private final class ArrowHost<Content: View>: NSHostingView<Content> {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

private struct MarkdownEditor: NSViewRepresentable {
    let path: String
    let source: String
    let palette: Palette
    let writing: EditorController.Choices
    let find: FindModel
    let store: NoteStore
    let window: WindowModel

    func makeCoordinator() -> EditorController { EditorController(path: path, store: store, window: window) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = context.coordinator.makeView(source: source, palette: palette)
        context.coordinator.find = find
        context.coordinator.choices = writing
        return view
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(source: source, palette: palette)
        context.coordinator.choices = writing
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: EditorController) {
        coordinator.close()
    }
}

/// Joins the text view to the page's file: styles what is typed, and saves it.
@MainActor
final class EditorController: NSObject, NSTextViewDelegate, @preconcurrency NSLayoutManagerDelegate {
    let path: String
    private let store: NoteStore
    private weak var window: WindowModel?
    private var textView: MarkdownTextView!
    private let layout = DecoratedLayoutManager()
    private var palette: Palette!
    private var began = ""              // the note as it was when editing started
    private var saved = ""              // what the file says, as far as we know
    private(set) var lines: [Markup.Line] = []
    private(set) var active: Int?       // the line showing its marks
    private var hidden = IndexSet()     // characters that take no room
    private var styled = ""             // the text the styling was made for
    private var timer: Timer?
    private var token: UUID?
    private var quitting: NSObjectProtocol?
    struct Choices: Equatable {
        var smartQuotes = true, spelling = true, correction = false
    }
    var choices = Choices() { didSet { if choices != oldValue { applyChoices() } } }
    private var scrolling: NSObjectProtocol?
    private var carrier: ScrollCarrier?
    private var menu: MenuState?
    private var menuView: ArrowHost<CursorMenu>?
    private var dismissed: Int?     // where a menu was closed with Escape
    private var hyphen: Int?        // just after a hyphen being typed
    private var bar: ArrowHost<FormatBar>?
    private var linking = false     // the menu is asking for an address
    private var barX: CGFloat?      // where the menu came up, across
    private var applying = false    // a change is part way through
    private var barDismissed: NSRange?  // a selection whose menu Escape closed
    weak var find: FindModel? { didSet { find?.editor = self } }
    private var found: [NSRange] = []   // where the words being looked for are

    /// The room left of the words for bullets, boxes and marks.
    nonisolated static let margin: CGFloat = 36
    nonisolated static let step: CGFloat = 26
    /// The room between a callout's edge and its words.
    nonisolated static let padding: CGFloat = 14

    init(path: String, store: NoteStore, window: WindowModel) {
        self.path = path
        self.store = store
        self.window = window
    }

    // MARK: Setting up

    func makeView(source: String, palette: Palette) -> NSScrollView {
        self.palette = palette
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        layout.delegate = self
        layout.controller = self
        // A picture from the web arrives after its page is shown.
        NotificationCenter.default.addObserver(forName: Pictures.arrived, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restyle() }
        }

        textView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 500), textContainer: container)
        textView.controller = self
        textView.delegate = self
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isRichText = false
        // Selected words keep their colors, so marks that are out of sight
        // stay that way.
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        textView.allowsUndo = true
        textView.isContinuousSpellCheckingEnabled = choices.spelling
        textView.isAutomaticSpellingCorrectionEnabled = choices.correction
        textView.isAutomaticQuoteSubstitutionEnabled = choices.smartQuotes
        // Long dashes would change what the markdown means.
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.setAccessibilityLabel("Note text")
        textView.string = padded(source)
        saved = source
        began = source

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = textView

        window?.editor = self
        carrier = ScrollCarrier(path: path, window: window)
        carrier?.attach(scroll)
        token = store.addEditor { [weak self] in self?.save() }
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        scrolling = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                           object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.showMenu()
                self?.updateBar()
            }
        }
        restyle()
        DispatchQueue.main.async { [weak textView] in
            guard let textView else { return }
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.window?.makeFirstResponder(textView)
        }
        return scroll
    }

    func update(source: String, palette: Palette) {
        let restyles = palette.c != self.palette.c || palette.size != self.palette.size
        self.palette = palette
        // Take a change made elsewhere, unless there are edits not yet saved.
        if Self.trimmed(source) != Self.trimmed(saved), Self.trimmed(textView.string) == Self.trimmed(saved) {
            let at = textView.selectedRange().location
            saved = source
            began = source      // Cancel must not undo what came from elsewhere.
            textView.string = padded(source)
            forgetUndo()
            textView.setSelectedRange(NSRange(location: min(at, (source as NSString).length), length: 0))
            restyle()
        } else if restyles {
            restyle()
        }
        // The wide layout may have been switched on or off.
        textView.setFrameSize(textView.frame.size)
    }

    /// The window's Undo list is shared with the text view, which leaves steps
    /// naming itself there. Once it is gone, Undo would send them to a freed view.
    private func forgetUndo() {
        guard let textView else { return }
        let lists = [textView.undoManager, window?.undoManager].compactMap { $0 }
        for list in lists {
            list.removeAllActions(withTarget: textView)
            if let storage = textView.textStorage { list.removeAllActions(withTarget: storage) }
            if let layout = textView.textLayoutManager { list.removeAllActions(withTarget: layout) }
        }
    }

    /// Whether this note is set to the wide column.
    var isWide: Bool { store.pages[path]?.wide ?? false }

    func close() {
        stopPlayers()
        timer?.invalidate()
        if let quitting { NotificationCenter.default.removeObserver(quitting) }
        if let scrolling { NotificationCenter.default.removeObserver(scrolling) }
        forgetUndo()
        // Saving tells the views to redraw, so wait until this one is gone.
        DispatchQueue.main.async { [self] in
            save()
            if let token { store.removeEditor(token) }
        }
    }

    /// A note ending in a picture gets a line to type on after it, which also
    /// keeps the cursor from stretching down beside the picture.
    private func padded(_ text: String) -> String {
        if case .picture = Markup.lines(text, page: path).last?.kind { return text + "\n" }
        return text
    }

    // MARK: Saving

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .newlines) }

    func cancelEditing() {
        timer?.invalidate()
        textView.string = padded(began)
        forgetUndo()
        save()
        window?.editing = false
    }

    func save() {
        timer?.invalidate()
        let words = textView.string
        let was = saved
        guard Self.trimmed(words) != Self.trimmed(was) else { return }
        // Noted first: saving reloads the notes, which comes back here.
        saved = words
        do {
            let result = try store.save(words, to: path, was: was)
            if result == .gone { keepAside(words, because: "This note was moved or deleted elsewhere.") }
            if case .conflict(let copy) = result {
                let name = store.pages[copy]?.title ?? "a copy"
                window?.notice = Notice(text: "This note changed elsewhere. Your edit is in “\(name)”.")
                if let disk = store.pages[path]?.body {
                    saved = disk
                    textView.string = padded(disk)
                    forgetUndo()
                    restyle()
                }
            }
        } catch {
            saved = was
            keepAside(words, because: "Not saved: \(error.localizedDescription)")
        }
    }

    /// Words that couldn't go into their note are kept with the backups, so
    /// closing it loses nothing.
    private func keepAside(_ words: String, because why: String) {
        let kept = (try? Backups.rescue(words, from: path, in: Safekeeping.unsaved)) != nil
        window?.notice = Notice(text: why + (kept ? " A copy of your words is with the backups." : ""))
    }

    private func saveSoon() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    // MARK: Changing the text

    func apply(_ edit: Typing.Edit) {
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
        // The menu waits for the new selection, so it isn't closed and
        // reopened in between.
        applying = true
        textView.textStorage?.replaceCharacters(in: edit.range, with: edit.text)
        textView.didChangeText()
        textView.setSelectedRange(edit.selection)
        textView.scrollRangeToVisible(edit.selection)
        applying = false
        updateBar()
    }

    /// Bold or slant, from the keyboard: on the selected words, or ready for
    /// the next ones typed.
    func format(_ kind: Format.Words) {
        let selection = textView.selectedRange()
        if selection.length == 0 {
            apply(Typing.wrap(textView.string, selection, mark: kind == .bold ? "**" : "*"))
        } else if let edit = Format.toggle(kind, textView.string, selection, page: path) {
            apply(edit)
        }
    }

    private func format(_ block: Format.Block) {
        let text = textView.string, selection = textView.selectedRange()
        // Plain text is chosen, never toggled back to something else.
        if block == .plain, Format.state(text, selection, page: path)?.block == .plain { return }
        if let edit = Format.set(block, text, selection, page: path) { apply(edit) }
        else { NSSound.beep() }
    }

    /// Asks for an address for the selected words, or takes their link away.
    func startLink() {
        let selection = textView.selectedRange()
        guard let state = Format.state(textView.string, selection, page: path) else { return }
        if state.linked {
            if let edit = Format.unlink(textView.string, selection, page: path) { apply(edit) }
        } else if state.canLink {
            barDismissed = nil
            linking = true
            updateBar()
        }
    }

    private func point(to address: String) {
        let edit = Format.link(address, textView.string, textView.selectedRange(), page: path)
        endLink()
        if let edit { apply(edit) }
    }

    /// Back to the text, with the selection as it was.
    private func endLink() {
        linking = false
        textView.window?.makeFirstResponder(textView)
        updateBar()
    }

    /// A click back in the text gives up on a link being typed.
    func tookFocus() { linking = false }

    /// Checks or unchecks the box on a line, moving the task as reading view does.
    func toggleTask(line index: Int) {
        // A stand-in header, so a page starting with a divider isn't read as one.
        let all = ["---", "---", ""] + textView.string.components(separatedBy: "\n")
        guard let task = TaskLines.entries(all).first(where: { $0.line == index + 3 }) else { return }
        var changed = all
        TaskLines.toggle(&changed, index: task.index, stays: store.isTemplate(path))
        var body = Array(changed.dropFirst(2))
        if body.first == "" { body.removeFirst() }
        let new = body.joined(separator: "\n")
        apply(Typing.Edit(range: NSRange(location: 0, length: (textView.string as NSString).length), text: new,
                          selection: NSRange(location: Typing.follow(textView.selectedRange().location,
                                                                     from: textView.string, to: new), length: 0)))
    }

    /// Lists a new sub-page below the line with the cursor.
    func insertRow(_ row: String) {
        let text = textView.string as NSString
        guard !lines.isEmpty else { return }
        let here = min(textView.selectedRange().location, text.length)
        var line = lines.first { here <= NSMaxRange($0.range) } ?? lines[lines.count - 1]
        // A row goes after a whole callout, not into the middle of it.
        if let box = line.callout { line = lines.last { $0.callout == box } ?? line }
        // And after a block of code.
        if let at = lines.firstIndex(of: line), line.kind == .code || line.kind == .codeFence,
           line.kind == .code || lines[...at].filter({ $0.kind == .codeFence }).count % 2 == 1 {
            line = lines[(at + 1)...].first { $0.kind == .codeFence } ?? lines[lines.count - 1]
        }
        let empty = line.kind == .blank && line.callout == nil
        let at = empty ? line.range.location : NSMaxRange(line.range)
        // The cursor ends on a blank line after the row, adding one if need be.
        let spaced = text.substring(from: at).hasPrefix("\n\n")
        let added = (empty ? "" : "\n\n") + row + (spaced ? "" : "\n")
        apply(Typing.Edit(range: NSRange(location: at, length: 0), text: added,
                          selection: NSRange(location: at + (added as NSString).length + (spaced ? 1 : 0), length: 0)))
        save()
    }

    /// Keeps dropped files with the page, ahead of the line they landed on.
    func drop(_ files: [URL], at character: Int, linking: Bool) {
        save()
        window?.dropMedia(files, to: path, option: linking, at: spot(from: character))
    }

    /// The line a file goes ahead of, counted as the saved page will read. Nil
    /// puts it at the end.
    private func spot(from character: Int) -> Attachments.Spot? {
        let all = textView.string.components(separatedBy: "\n")
        var first = 0
        while first < all.count, all[first].isEmpty { first += 1 }
        guard var index = lines.firstIndex(where: { character <= NSMaxRange($0.range) }) else { return nil }
        // Ahead of a callout rather than inside it.
        if let box = lines[index].callout { index = box }
        // On an empty line, go ahead of the next words.
        while all.indices.contains(index), all[index].isEmpty { index += 1 }
        guard index >= first, all.indices.contains(index) else { return nil }
        return Attachments.Spot(line: index - first, text: all[index])
    }

    /// Keeps pasted or dragged pictures with the page and puts them in below
    /// the cursor's line, where Undo can take them out. False if there is no
    /// picture to take, only words.
    func takePictures(from board: NSPasteboard) -> Bool {
        guard Pictures.offered(by: board) else { return false }
        do {
            var rows = try Pictures.files(on: board).map { try Attachments.keep($0, for: path, linking: false) }
            if rows.isEmpty, let picture = Pictures.data(on: board) {
                rows = [try Attachments.keep(picture.data, named: picture.name, for: path)]
            }
            guard !rows.isEmpty else { return false }
            insertRow(rows.joined(separator: "\n\n"))
        } catch {
            window?.notice = Notice(text: error.localizedDescription)
        }
        return true
    }

    /// Shows a picture larger.
    func enlarge(_ picture: Media.Picture) { window?.preview = Pictures.local(picture) }

    // MARK: Right-click menu

    /// Puts a link to the block holding `location` on the clipboard, giving the
    /// block a hidden mark in the text being edited if it has none.
    func copyBlockLink(at location: Int) {
        guard let noteID = store.pages[path]?.noteID else {
            window?.notice = Notice(text: "This note has no ID yet, so it can't be linked to.")
            return
        }
        guard let at = lines.firstIndex(where: { location <= NSMaxRange($0.range) }) else { return }
        var words = textView.string.components(separatedBy: "\n")
        guard words.count == lines.count else { return }
        let start = BlockLinks.start(of: at, in: words)
        let before = words
        guard let block = BlockLinks.ensureID(in: &words, at: start) else {
            window?.notice = Notice(text: "That can't be linked to. Try the line above or below it.")
            return
        }
        if words != before, let i = words.indices.first(where: { words[$0] != before[$0] }) {
            // The mark goes on the end of the block's last line, as typed text,
            // so the file and what is on screen stay the same.
            let added = String(words[i].dropFirst(before[i].count))
            let end = NSMaxRange(lines[i].range)
            let cursor = textView.selectedRange()
            let length = (added as NSString).length
            let place = cursor.location > end ? cursor.location + length : cursor.location
            apply(Typing.Edit(range: NSRange(location: end, length: 0), text: added,
                              selection: NSRange(location: place, length: cursor.length)))
            save()
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        // Labelled with the words selected, or else the block's own opening words.
        let selected = textView.selectedRange()
        let chosen = selected.length > 0 && location >= selected.location && location <= NSMaxRange(selected)
        let source = chosen ? (textView.string as NSString).substring(with: selected)
            : words[start...BlockLinks.lastLine(of: start, in: words)].joined(separator: "\n")
        let label = BlockLinks.label(from: source)
        pasteboard.setString(BlockLinks.link(noteID: noteID, title: label.isEmpty ? (store.pages[path]?.title ?? "") : label, block: block), forType: .string)
        window?.notice = Notice(text: "Link copied. Paste it into any note.")
    }

    /// The text menu with Copy Link to Block above it and the note's own menu below.
    func menu(adding to: NSMenu, at location: Int) -> NSMenu {
        let menu = to
        let link = ActionItem("Copy Link to Block") { [weak self] in self?.copyBlockLink(at: location) }
        menu.insertItem(link, at: 0)
        menu.insertItem(.separator(), at: 1)
        guard let window, let page = store.pages[path] else { return menu }
        let note = NSMenu(title: "Note")
        let path = self.path
        func add(_ title: String, _ run: @escaping () -> Void) { note.addItem(ActionItem(title, run)) }
        add("Open in New Tab") { window.open(path, newTab: true) }
        add("Copy Link to Note") { window.copyNoteLink(path) }
        add("Show in Finder") { window.showInFinder(path) }
        add("Earlier Versions…") { window.showVersions(path) }
        note.addItem(.separator())
        add(page.starred ? "Remove Star" : "Star") { window.toggleStar(path) }
        if store.canPin(path) { add(page.pinned ? "Unpin" : "Pin to Top") { window.togglePin(path) } }
        add("Move to…") { window.showMove(path) }
        add("Add Sub-note…") { window.showNewSubPage(path) }
        if store.dailyDay(of: path) == nil { add("Rename…") { window.showRename(path) } }
        add("Share…") { window.showShare(path) }
        note.addItem(.separator())
        add("Delete") { window.delete(path) }
        menu.addItem(.separator())
        let holder = NSMenuItem(title: "Note", action: nil, keyEquivalent: "")
        holder.submenu = note
        menu.addItem(holder)
        return menu
    }

    // MARK: Find and replace

    func showFind() {
        guard let find else { return }
        let selection = textView.selectedRange()
        closeBar()
        find.open = true
        find.asked += 1
        // Selected words are what to look for.
        if selection.length > 0 {
            let words = (textView.string as NSString).substring(with: selection)
            if !words.contains("\n") { find.query = words }
            // Let go of them, or the selection's grey would cover the shading.
            textView.setSelectedRange(NSRange(location: selection.location, length: 0))
        }
        search(from: selection.location, reveal: true)
    }

    func queryChanged() { search(from: textView.selectedRange().location, reveal: true) }

    /// Finds every place again and picks out the first at or after `location`.
    private func search(from location: Int, reveal: Bool) {
        guard let find, find.open else { return }
        found = Find.matches(textView.string, find.query, page: path)
        let current = found.isEmpty ? nil : found.firstIndex { $0.location >= location } ?? 0
        if find.count != found.count { find.count = found.count }
        if find.current != current { find.current = current }
        markFound(reveal: reveal)
    }

    /// After the text or its styling has changed, staying at the same place.
    private func searchAgain() {
        guard let find, find.open else { return }
        let here = find.current.flatMap { found.indices.contains($0) ? found[$0].location : nil }
        search(from: here ?? textView.selectedRange().location, reveal: false)
    }

    /// Shades each place found, the one picked out more strongly.
    private func markFound(reveal: Bool) {
        let length = (textView.string as NSString).length
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        guard let find, find.open else { return }
        let color = NSColor(palette.accent)
        for (i, range) in found.enumerated() where NSMaxRange(range) <= length {
            layout.addTemporaryAttribute(.backgroundColor, value: color.withAlphaComponent(i == find.current ? 0.65 : 0.25),
                                         forCharacterRange: range)
        }
        if reveal, let current = find.current, found.indices.contains(current) {
            textView.scrollRangeToVisible(found[current])
        }
    }

    func step(_ by: Int) {
        guard let find, !found.isEmpty else { return NSSound.beep() }
        find.current = ((find.current ?? 0) + by + found.count) % found.count
        markFound(reveal: true)
    }

    func replaceOne() {
        searchAgain()
        guard let find, let current = find.current, found.indices.contains(current) else { return NSSound.beep() }
        let range = found[current]
        let end = range.location + (find.replacement as NSString).length
        apply(Typing.Edit(range: range, text: find.replacement, selection: NSRange(location: end, length: 0)))
        search(from: end, reveal: true)
    }

    func replaceAll() {
        guard let find, let edit = Find.replaceAll(textView.string, find.query, with: find.replacement, page: path)
        else { return NSSound.beep() }
        apply(edit)
        search(from: 0, reveal: false)
    }

    /// Back to the text, with the place last picked out selected.
    func closeFind() {
        guard let find, find.open else { return }
        let last = find.current.flatMap { found.indices.contains($0) ? found[$0] : nil }
        find.open = false
        found = []
        markFound(reveal: false)
        textView.window?.makeFirstResponder(textView)
        guard let last else { return }
        // Selected without the formatting menu coming up over it.
        barDismissed = last
        textView.setSelectedRange(last)
        textView.scrollRangeToVisible(last)
    }

    /// A click on a row that stands for a page, file or video.
    func open(_ card: Markup.Card) {
        switch card {
        case .page(_, let path): window?.openFromClick(path)
        case .file(let file): NSWorkspace.shared.open(file.url)
        case .video(let video, _): NSWorkspace.shared.open(video.url)
        }
    }

    // MARK: Text view

    func textDidChange(_ notification: Notification) {
        restyle()
        saveSoon()
        updateMenu(typing: true)
        if let at = hyphen {
            hyphen = nil
            // Afterwards, so that Undo gives the two hyphens back.
            DispatchQueue.main.async { [weak self] in self?.joinHyphens(at) }
        }
    }

    private func joinHyphens(_ location: Int) {
        guard !textView.hasMarkedText(), textView.selectedRange() == NSRange(location: location, length: 0),
              let edit = Typing.longDash(textView.string, endingAt: location, page: path) else { return }
        textView.breakUndoCoalescing()
        // A step of its own in Undo, apart from the typing that led to it.
        if let steps = textView.undoManager, steps.groupsByEvent, steps.groupingLevel > 0 {
            steps.endUndoGrouping()
            steps.beginUndoGrouping()
        }
        apply(edit)
    }

    private func applyChoices() {
        guard let textView else { return }
        textView.isContinuousSpellCheckingEnabled = choices.spelling
        textView.isAutomaticSpellingCorrectionEnabled = choices.correction
        textView.isAutomaticQuoteSubstitutionEnabled = choices.smartQuotes
        // Turning checking on marks what is already there.
        if choices.spelling { textView.checkTextInDocument(nil) }
    }

    /// Nothing is swapped or corrected in code or a web address. This is judged
    /// where each change would land: the Mac makes it a few keys later, and
    /// counts that place from the start of the stretch it checked.
    func textView(_ view: NSTextView, didCheckTextIn range: NSRange, types: NSTextCheckingTypes,
                  options: [NSSpellChecker.OptionKey: Any] = [:], results: [NSTextCheckingResult],
                  orthography: NSOrthography, wordCount: Int) -> [NSTextCheckingResult] {
        results.filter { result in
            guard [.quote, .correction, .replacement].contains(result.resultType) else { return true }
            return !Typing.keepsStraightQuotes(view.string, at: range.location + result.range.location, page: path)
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if textView.string != styled || line(of: textView.selectedRange().location) != active { restyle() }
        updateMenu(typing: false)
        updateBar()
    }

    func textView(_ view: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
                  toCharacterRange new: NSRange) -> NSRange {
        guard new.length == 0, view.string == styled, !textView.moveFreely else { return new }
        let safe = Typing.safeCaret(new.location, in: lines)
        guard safe != new.location else { return new }
        // Moving right from before a hidden note goes on to the next line.
        if old.length == 0, old.location == safe, new.location == safe + 1,
           let line = lines.first(where: { safe >= $0.range.location && safe <= NSMaxRange($0.range) }),
           NSMaxRange(line.range) < (view.string as NSString).length {
            return NSRange(location: NSMaxRange(line.range) + 1, length: 0)
        }
        return NSRange(location: safe, length: 0)
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        if view.string == styled, replacementString != nil, Typing.breaksNote(range, in: lines) {
            NSSound.beep()
            return false
        }
        // Not when Undo or Redo is putting text back.
        let undoing = view.undoManager.map { $0.isUndoing || $0.isRedoing } ?? false
        hyphen = replacementString == "-" && !undoing ? range.location + 1 : nil
        return true
    }

    /// No spelling marks under words that aren't showing, or in code.
    func textView(_ view: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
        let unread = lines.contains { line in
            guard NSIntersectionRange(line.range, range).length > 0 else { return false }
            switch line.kind {
            case .card, .picture, .divider, .code, .codeFence: return true
            default:
                // Nor under the marks that open a callout.
                if line.callout != nil, let marker = line.marker,
                   NSIntersectionRange(marker, range).length > 0 { return true }
                return (line.comments + line.marks).contains { NSIntersectionRange($0, range).length > 0 }
            }
        }
        return unread ? 0 : value
    }

    func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
        if menu != nil, handleInMenu(command) { return true }
        // Escape puts the formatting menu away.
        if bar != nil, command == #selector(NSResponder.cancelOperation(_:))
            || command == #selector(NSStandardKeyBindingResponding.complete(_:)) {
            barDismissed = view.selectedRange()
            closeBar()
            return true
        }
        if find?.open == true, command == #selector(NSResponder.cancelOperation(_:))
            || command == #selector(NSStandardKeyBindingResponding.complete(_:)) {
            closeFind()
            return true
        }
        // With nothing else open, Escape shows the finished page.
        if command == #selector(NSResponder.cancelOperation(_:)), menu == nil {
            save()
            window?.editing = false
            return true
        }
        let text = view.string, selection = view.selectedRange()
        let edit: Typing.Edit?
        switch command {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            // Shift, Option or Control with Return keeps to the same paragraph.
            let soft = command != #selector(NSResponder.insertNewline(_:))
                || NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            // Left alone, the other two would put in a break markdown can't read.
            edit = Typing.newline(text, selection, soft: soft, page: path)
                ?? (command == #selector(NSResponder.insertNewline(_:)) ? nil
                    : Typing.Edit(range: selection, text: "\n",
                                  selection: NSRange(location: selection.location + 1, length: 0)))
        case #selector(NSResponder.deleteBackward(_:)):
            // On the empty line after a paragraph, Backspace takes the whole paragraph
            // break (the blank line too), so the cursor returns to the paragraph's end.
            let ns = text as NSString
            let at = selection.location
            guard selection.length == 0, at >= 3, ns.character(at: at - 1) == 10, ns.character(at: at - 2) == 10,
                  at == ns.length || ns.character(at: at) == 10,
                  let before = lines.last(where: { NSMaxRange($0.range) <= at - 2 }),
                  before.kind == .paragraph, !before.isEmpty(in: ns), NSMaxRange(before.range) == at - 2
            else { return false }
            edit = Typing.Edit(range: NSRange(location: at - 2, length: 2), text: "",
                               selection: NSRange(location: at - 2, length: 0))
        case #selector(NSResponder.insertTab(_:)): edit = Typing.indent(text, selection, out: false, page: path)
        case #selector(NSResponder.insertBacktab(_:)): edit = Typing.indent(text, selection, out: true, page: path)
        default: return false
        }
        guard let edit else { return false }
        apply(edit)
        return true
    }

    func textView(_ view: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
        guard let target = link as? String else { return false }
        if (view as? MarkdownTextView)?.keepsLinksShut == true { return true }
        if target.contains(":"), let url = URL(string: target) {
            NSWorkspace.shared.open(url)
        } else {
            let folder = (path as NSString).deletingLastPathComponent
            let file = PageMover.normalized(folder + "/" + (target.removingPercentEncoding ?? target))
            if store.pages[file] != nil { window?.openFromClick(file) }
            else if file.hasSuffix(".md") { window?.notice = Notice(text: "That note is missing.") }
        }
        return true
    }

    // MARK: Styling

    private func line(of location: Int) -> Int? {
        guard textView.window?.firstResponder === textView else { return nil }
        return lines.firstIndex { location <= NSMaxRange($0.range) }
    }

    private func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    func restyle() {
        guard let storage = textView.textStorage, !textView.hasMarkedText() else { return }
        let text = textView.string
        lines = Markup.lines(text, page: path)
        styled = text
        defer { placePlayers() }
        active = line(of: textView.selectedRange().location)
        hidden = IndexSet()

        let size = CGFloat(palette.size)
        let ink = NSColor(palette.text), faint = NSColor(palette.secondary).withAlphaComponent(0.7)
        textView.backgroundColor = NSColor(palette.background)
        textView.insertionPointColor = NSColor(palette.accent)
        // Each link is given its own looks below.
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        func paragraph(first: CGFloat, rest: CGFloat) -> NSMutableParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = first
            style.headIndent = rest
            style.tailIndent = -Self.margin
            style.lineSpacing = 4
            style.paragraphSpacing = 6
            return style
        }
        let base: [NSAttributedString.Key: Any] = [
            .font: font(size), .foregroundColor: ink,
            .paragraphStyle: paragraph(first: Self.margin, rest: Self.margin),
        ]
        textView.typingAttributes = base
        let length = (text as NSString).length
        storage.beginEditing()
        storage.setAttributes(base, range: NSRange(location: 0, length: length))
        for (i, line) in lines.enumerated() {
            let editing = i == active
            // The newline carries the paragraph's style too.
            let whole = NSRange(location: line.range.location,
                                length: min(line.range.length + 1, length - line.range.location))
            var own = base
            var indent = Self.margin
            if line.callout != nil { indent += Self.padding }
            let style = paragraph(first: indent, rest: indent)
            if line.callout != nil { style.tailIndent = -(Self.margin + Self.padding) }
            switch line.kind {
            case .heading(let level):
                let looks: [(CGFloat, NSFont.Weight)] = [(9, .bold), (5, .bold), (3, .semibold), (0.5, .bold)]
                let look = looks[min(level, 4) - 1]
                own[.font] = font(size + look.0, look.1)
                style.paragraphSpacingBefore = i == 0 ? 0 : 14
            case .bullet, .numbered, .toggle, .task:
                indent += CGFloat(line.level) * Self.step + Self.step
                style.paragraphSpacing = 3
                if case .task(true) = line.kind {
                    own[.foregroundColor] = ink.withAlphaComponent(0.5)
                    own[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
            case .quote:
                indent += 16
                style.paragraphSpacing = 3
            case .code, .codeFence:
                own[.font] = NSFont.monospacedSystemFont(ofSize: size - 2, weight: .regular)
                if line.kind == .codeFence { own[.foregroundColor] = faint }
                indent += 10
                style.paragraphSpacing = 0
            case .divider:
                own[.foregroundColor] = editing ? faint : .clear
                style.minimumLineHeight = 24
                style.lineBreakMode = .byClipping
                // Words right under a divider start where they would after a
                // blank line (an 8-point gap), so the two files look alike.
                if i + 1 < lines.count, lines[i + 1].kind != .blank { style.paragraphSpacing += 8 }
            case .card(.video):
                // The markdown sits above the video, which takes the room under it.
                own[.font] = NSFont.monospacedSystemFont(ofSize: size - 4, weight: .regular)
                own[.foregroundColor] = editing ? faint : .clear
                style.lineBreakMode = editing ? .byCharWrapping : .byClipping
                if !editing {
                    style.maximumLineHeight = 6
                    style.lineSpacing = 0
                }
            case .card:
                own[.font] = NSFont.monospacedSystemFont(ofSize: size - 3, weight: .regular)
                own[.foregroundColor] = editing ? faint : .clear
                style.minimumLineHeight = 42
                style.lineBreakMode = .byClipping
            case .picture:
                // The markdown sits above the picture, and takes little room
                // until the cursor is on it.
                own[.font] = NSFont.monospacedSystemFont(ofSize: size - 4, weight: .regular)
                own[.foregroundColor] = editing ? faint : .clear
                style.lineBreakMode = editing ? .byCharWrapping : .byClipping
                if !editing {
                    style.maximumLineHeight = 6
                    style.lineSpacing = 0
                }
            case .blank:
                // An empty line is only a gap, until the cursor is on it.
                if !editing {
                    style.maximumLineHeight = 8
                    style.lineSpacing = 0
                    style.paragraphSpacing = 0
                }
            case .paragraph:
                if line.continuing != nil {
                    indent += CGFloat(line.level) * Self.step + Self.step
                    style.paragraphSpacing = 3
                }
            }
            // Lines broken with Shift-Return sit close, as one paragraph.
            if i + 1 < lines.count, lines[i + 1].kind == .paragraph,
               line.kind == .paragraph || (line.kind.isListItem && lines[i + 1].continuing != nil) {
                style.paragraphSpacing = 0
            }
            if let box = line.callout {
                // Room inside the box above its first words and below its last.
                if i == box, !line.isEmpty(in: text as NSString) { style.paragraphSpacingBefore = 8 }
                if i + 1 >= lines.count || lines[i + 1].callout != box { style.paragraphSpacing = 13 }
            }
            style.headIndent = indent
            style.firstLineHeadIndent = indent
            own[.paragraphStyle] = style
            if whole.length > 0 { storage.setAttributes(own, range: whole) }

            if let marker = line.marker {
                var words = marker
                // Done tasks strike their words, not the marks before them.
                storage.removeAttribute(.strikethroughStyle, range: marker)
                if editing {
                    // A bullet's dash stays unseen: the dot is drawn there, on this line too.
                    storage.addAttribute(.foregroundColor, value: line.kind == .bullet ? NSColor.clear : faint, range: marker)
                    // Hang the marks in the margin, so the words don't jump.
                    let width = (text as NSString).substring(with: words)
                        .size(withAttributes: [.font: own[.font] as! NSFont]).width
                    let moved = style.mutableCopy() as! NSMutableParagraphStyle
                    moved.firstLineHeadIndent = max(indent - width, 0)
                    storage.addAttribute(.paragraphStyle, value: moved, range: whole)
                } else if line.isEmpty(in: text as NSString) {
                    // Hiding every mark on an empty line would lose the line.
                    storage.addAttribute(.foregroundColor, value: NSColor.clear, range: marker)
                    let moved = style.mutableCopy() as! NSMutableParagraphStyle
                    let width = (text as NSString).substring(with: words)
                        .size(withAttributes: [.font: own[.font] as! NSFont]).width
                    moved.firstLineHeadIndent = max(indent - width, 0)
                    storage.addAttribute(.paragraphStyle, value: moved, range: whole)
                } else {
                    words = marker
                    hidden.insert(integersIn: words.location..<NSMaxRange(words))
                }
            }
            var pictured: Set<Int> = []      // opening marks standing in for a page picture
            for span in line.spans {
                let current = storage.attribute(.font, at: span.range.location, effectiveRange: nil) as? NSFont ?? font(size)
                switch span.style {
                case .bold:
                    storage.addAttribute(.font, value: NSFontManager.shared.convert(current, toHaveTrait: .boldFontMask), range: span.range)
                case .italic:
                    storage.addAttribute(.font, value: NSFontManager.shared.convert(current, toHaveTrait: .italicFontMask), range: span.range)
                case .code:
                    storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: current.pointSize - 1, weight: .regular),
                                           .backgroundColor: ink.withAlphaComponent(0.08)], range: span.range)
                case .strike:
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
                case .link(let target):
                    let note = Mention.note(target, from: path)
                    let missing = note.map { store.pages[$0] == nil } ?? false
                    let color = NSColor(missing ? palette.secondary : palette.link)
                    storage.addAttribute(.foregroundColor, value: color, range: span.range)
                    // On the line being edited a click places the cursor.
                    guard !editing else { break }
                    storage.addAttributes([.link: target, .toolTip: destination(target)], range: span.range)
                    if note == nil {
                        storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
                    } else if let open = line.marks.first(where: { NSMaxRange($0) == span.range.location && $0.length == 1 }) {
                        // The "[" is kept, unseen and widened, for the picture.
                        let bracket = "[".size(withAttributes: [.font: current]).width
                        storage.addAttributes([.foregroundColor: NSColor.clear, .kern: current.pointSize * 1.15 - bracket,
                                               .link: target, .toolTip: destination(target)], range: open)
                        storage.removeAttribute(.strikethroughStyle, range: open)
                        pictured.insert(open.location)
                    }
                }
            }
            for mark in line.marks {
                // Inline marks (**, *, ~~, `, link brackets) stay unseen on the line being
                // edited too: the formatting bar and the "/" menu do the formatting.
                if !pictured.contains(mark.location) { hidden.insert(integersIn: mark.location..<NSMaxRange(mark)) }
            }
            for note in line.comments {
                hidden.insert(integersIn: note.location..<NSMaxRange(note))
            }
        }
        // A serif note: every font but code takes the serif design.
        if store.pages[path]?.shownFont == .serif {
            storage.enumerateAttribute(.font, in: NSRange(location: 0, length: length)) { value, range, _ in
                guard let f = value as? NSFont, !f.fontDescriptor.symbolicTraits.contains(.monoSpace),
                      let d = f.fontDescriptor.withDesign(.serif), let serif = NSFont(descriptor: d, size: f.pointSize) else { return }
                storage.addAttribute(.font, value: serif, range: range)
            }
        }
        storage.endEditing()
        let all = NSRange(location: 0, length: length)
        layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        textView.needsDisplay = true
        updateBar()
        // Later, since this can run while the views are being redrawn.
        if find?.open == true { DispatchQueue.main.async { [weak self] in self?.searchAgain() } }
    }

    /// Where a link goes, in words.
    private func destination(_ target: String) -> String {
        guard let note = Mention.note(target, from: path) else { return target }
        guard let page = store.pages[note] else { return "This note is missing" }
        return "\(store.context(of: page)) › \(page.title)"
    }

    /// The note a link points to, if it is one, and whether it is there.
    func linkedNote(_ target: String) -> Bool? {
        Mention.note(target, from: path).map { store.pages[$0] != nil }
    }

    // MARK: The "/" and "@" menus

    /// Opens, narrows or closes the menu to suit the cursor's line. It only
    /// opens on typing, so clicking back to an old "/" or "@" leaves it alone.
    private func updateMenu(typing: Bool) {
        guard !textView.hasMarkedText() else { return closeMenu() }
        let text = textView.string, selection = textView.selectedRange()
        let range: NSRange, offer: MenuState.Offer, first: Int?
        if let query = Slash.query(text, selection, page: path) {
            let found = Slash.matches(query.typed)
            (range, offer, first) = (query.range, .slash(found), 0)
        } else if let query = Mention.query(text, selection, page: path) {
            let found = Mention.choices(query.typed, among: linkable())
            (range, offer, first) = (query.range, .mention(found), Mention.preselected(found, typed: query.typed))
        } else {
            dismissed = nil
            return closeMenu()
        }
        guard typing || menu != nil, dismissed != range.location else { return }
        guard offer.count > 0 else { return closeMenu() }
        let same = menu?.offer == offer
        menu = MenuState(range: range, offer: offer, selected: same ? menu!.selected : first)
        showMenu()
    }

    /// The notes "@" can link to, the ones used last first.
    private func linkable() -> [Mention.Note] {
        let recent = Dictionary(store.recents.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return store.pages.values
            .filter { $0.path != path && $0.folders.first != "Templates" }
            .sorted { a, b in
                let (x, y) = (recent[a.path] ?? Int.max, recent[b.path] ?? Int.max)
                return x != y ? x < y : a.modified != b.modified ? a.modified > b.modified : a.path < b.path
            }
            .map { Mention.Note(path: $0.path, title: $0.title) }
    }

    func closeMenu() {
        menu = nil
        menuView?.removeFromSuperview()
        menuView = nil
    }

    private func handleInMenu(_ command: Selector) -> Bool {
        guard let open = menu else { return false }
        let count = open.offer.count
        switch command {
        case #selector(NSResponder.moveDown(_:)): select(open.selected.map { ($0 + 1) % count } ?? 0)
        case #selector(NSResponder.moveUp(_:)): select(((open.selected ?? 0) + count - 1) % count)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            guard let selected = open.selected else {
                closeMenu()
                return false
            }
            choose(selected)
        // Escape asks for word completion in a text view.
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSStandardKeyBindingResponding.complete(_:)):
            dismissed = open.range.location
            closeMenu()
        default: return false
        }
        return true
    }

    private func select(_ index: Int) {
        menu?.selected = index
        showMenu()
    }

    private func choose(_ index: Int) {
        guard let open = menu, index < open.offer.count else { return }
        closeMenu()
        textView.window?.makeFirstResponder(textView)
        switch open.offer {
        case .slash(let choices): take(choices[index], replacing: open.range)
        case .mention(let choices): take(choices[index], replacing: open.range)
        }
    }

    private func take(_ choice: Slash.Choice, replacing range: NSRange) {
        apply(Slash.edit(choice, replacing: range))
        switch choice.action {
        case .write: break
        case .subPage: window?.showNewSubPage(path)
        case .attach, .picture, .audio, .video:
            save()
            let kinds: [UTType]? = choice.action == .picture ? [.image] : choice.action == .audio ? [.audio]
                : choice.action == .video ? [.movie] : nil
            window?.chooseFiles(for: path, linking: false, pictures: choice.action == .picture, only: kinds,
                                askingHow: choice.action == .audio || choice.action == .video,
                                at: spot(from: textView.selectedRange().location))
        }
    }

    /// Audio or a video from the File menu or its shortcut, put where the
    /// cursor is.
    func addMedia(audio: Bool) {
        save()
        window?.chooseFiles(for: path, linking: false, only: audio ? [.audio] : [.movie], askingHow: true,
                            at: spot(from: textView.selectedRange().location))
    }

    private func take(_ choice: Mention.Choice, replacing range: NSRange) {
        func put(_ target: String, _ title: String) {
            let link = Mention.link(to: target, title: title, from: path)
            apply(Mention.edit(link, replacing: range, in: textView.string))
        }
        switch choice {
        case .note(let note): put(note.path, note.title)
        case .createSub(let title):
            // Inside this one; the link is all that goes on the page, since the
            // side panel already lists it.
            save()
            do {
                put(try store.makeSubNote(title, under: path), title)
                save()
                window?.notice = Notice(text: "Created “\(title)” inside this note")
            } catch {
                window?.notice = Notice(text: error.localizedDescription)
            }
        case .create(let title):
            // The new note goes beside this one, and this one stays on screen.
            save()
            do {
                let folder = store.folder(forNoteBeside: path)
                let made = try store.addNote(title, in: folder)
                put(made, title)
                save()
                let place = folder == store.root ? "Notes" : (folder as NSString).lastPathComponent
                window?.notice = Notice(text: "Created “\(title)” in \(place)")
            } catch {
                window?.notice = Notice(text: error.localizedDescription)
            }
        }
    }

    private func rows(_ offer: MenuState.Offer) -> [MenuRow] {
        switch offer {
        case .slash(let choices):
            choices.map { MenuRow(id: $0.id, symbol: $0.symbol, title: $0.title, detail: $0.shows, code: true) }
        case .mention(let choices):
            choices.map { choice in
                switch choice {
                case .note(let note):
                    MenuRow(id: note.path, symbol: "doc.text", title: note.title,
                            detail: store.pages[note.path].map { store.context(of: $0) } ?? "")
                case .create(let title):
                    MenuRow(id: "new", symbol: "plus", title: "Create “\(title)”", detail: "New note")
                case .createSub(let title):
                    MenuRow(id: "newsub", symbol: "doc.badge.plus", title: "Create “\(title)” as sub-note", detail: "Inside this note")
                }
            }
        }
    }

    /// Draws the menu under the cursor's row, or above it near the bottom.
    private func showMenu() {
        guard let open = menu, let scroll = textView.enclosingScrollView, let container = textView.textContainer else { return }
        var wide: CGFloat = 260
        if case .mention = open.offer { wide = 380 }
        let view = CursorMenu(rows: rows(open.offer), selected: open.selected, width: wide, palette: palette,
                              point: { [weak self] in self?.select($0) },
                              pick: { [weak self] in self?.choose($0) })
        let host: ArrowHost<CursorMenu>
        if let menuView {
            menuView.rootView = view
            host = menuView
        } else {
            host = ArrowHost(rootView: view)
            scroll.addSubview(host, positioned: .above, relativeTo: nil)
            menuView = host
        }
        let size = host.fittingSize
        layout.ensureLayout(for: container)
        let row = cursorRow()
        let origin = textView.textContainerOrigin, seen = textView.visibleRect
        var y = origin.y + row.maxY + 4
        if y + size.height > seen.maxY - 4 { y = max(origin.y + row.minY - size.height - 4, seen.minY + 4) }
        let spot = scroll.convert(NSPoint(x: origin.x + Self.margin, y: y.rounded()), from: textView)
        let top = scroll.isFlipped ? spot.y : spot.y - size.height
        host.frame = NSRect(x: spot.x, y: top, width: size.width, height: size.height)
    }

    /// The row the cursor is on, within the text.
    private func cursorRow() -> NSRect {
        var row = fullCursorRow()
        // Beside the words of a picture's line, not half way down the picture.
        let at = textView.selectedRange().location
        if let line = lines.first(where: { at <= NSMaxRange($0.range) }), let size = mediaSize(line) {
            let room = size.height + 2 * Self.around
            if row.height > room { row.size.height -= room }
        }
        return row
    }

    private func fullCursorRow() -> NSRect {
        let length = (textView.string as NSString).length
        let at = min(textView.selectedRange().location, length)
        let end = layout.extraLineFragmentRect
        guard at < length || end.height == 0, length > 0 else { return end }
        let glyph = layout.glyphIndexForCharacter(at: min(at, length - 1))
        return layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
    }

    // MARK: The menu over selected text

    /// Opens, moves or closes it to suit the selection.
    func updateBar() {
        guard let textView, textView.window != nil, !applying else { return }
        let selection = textView.selectedRange()
        if selection != barDismissed { barDismissed = nil }
        // Not while the mouse is still choosing the words.
        guard selection.length > 0, barDismissed == nil, !textView.hasMarkedText(), !textView.choosing,
              linking || textView.window?.firstResponder === textView,
              let state = Format.state(textView.string, selection, page: path),
              let scroll = textView.enclosingScrollView, let container = textView.textContainer
        else { return closeBar() }
        let view = FormatBar(state: state, linking: linking, palette: palette,
                             mark: { [weak self] in self?.format($0) },
                             line: { [weak self] in self?.format($0) },
                             link: { [weak self] in self?.startLink() },
                             point: { [weak self] in self?.point(to: $0) },
                             cancel: { [weak self] in self?.endLink() })
        let host: ArrowHost<FormatBar>
        if let bar {
            bar.rootView = view
            host = bar
        } else {
            host = ArrowHost(rootView: view)
            scroll.addSubview(host, positioned: .above, relativeTo: nil)
            bar = host
        }
        let size = host.fittingSize
        layout.ensureLayout(for: container)

        // Over where the selection starts, or under its end if there's no room.
        let glyphs = layout.glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return closeBar() }
        var row = NSRange()
        let first = layout.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: &row)
        let start = layout.boundingRect(forGlyphRange: NSIntersectionRange(row, glyphs), in: container)
        let last = layout.lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
        let origin = textView.textContainerOrigin, seen = textView.visibleRect
        // Gone with the words when they are scrolled out of sight.
        host.isHidden = origin.y + last.maxY < seen.minY || origin.y + first.minY > seen.maxY
        var y = origin.y + first.minY - size.height
        if y < seen.minY + 2 { y = min(origin.y + last.maxY, seen.maxY - size.height - 2) }
        // It stays put across, so the next button is still under the pointer
        // when marks come and go.
        let wanted = barX ?? origin.x + start.minX - 10
        barX = wanted
        let x = min(max(wanted, seen.minX + 2), max(seen.maxX - size.width - 2, seen.minX + 2))
        let spot = scroll.convert(NSPoint(x: x.rounded(), y: max(y, seen.minY + 2).rounded()), from: textView)
        let top = scroll.isFlipped ? spot.y : spot.y - size.height
        host.frame = NSRect(x: spot.x, y: top, width: size.width, height: size.height)
    }

    private func closeBar() {
        linking = false
        bar?.removeFromSuperview()
        bar = nil
        barX = nil
    }

    /// After the view has finished resizing or being set up.
    func placeToolsSoon() {
        DispatchQueue.main.async { [weak self] in self?.updateBar() }
    }

    /// Gives hidden characters no glyph, so they take no room.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: NSFont,
                       forGlyphRange range: NSRange) -> Int {
        var changed = Array(UnsafeBufferPointer(start: properties, count: range.length))
        var any = false
        for i in 0..<range.length where hidden.contains(characterIndexes[i]) {
            changed[i] = .null
            any = true
        }
        guard any else { return 0 }
        changed.withUnsafeBufferPointer {
            layoutManager.setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: characterIndexes,
                                    font: font, forGlyphRange: range)
        }
        return range.length
    }

    // MARK: Pictures

    /// The space above and below a picture.
    nonisolated static let around: CGFloat = 5

    /// How large the picture on a line is shown, or the room for saying it is
    /// missing.
    func pictureSize(_ picture: Media.Picture, in line: Markup.Line) -> CGSize {
        guard let container = textView.textContainer else { return .zero }
        let width = container.size.width - 2 * Self.margin - pictureInset(line)
            - (line.callout != nil ? Self.padding : 0)
        guard let loaded = Pictures.load(picture.url) else { return CGSize(width: width, height: 38) }
        return Media.fit(loaded.size, width: width)
    }

    /// The room a line's picture or video takes under it, if it has one. A
    /// video is as wide as the text up to 560, in the shape of a screen.
    func mediaSize(_ line: Markup.Line) -> CGSize? {
        switch line.kind {
        case .picture(let picture):
            return pictureSize(picture, in: line)
        case .card(.video):
            guard let container = textView.textContainer else { return nil }
            let width = min(560, container.size.width - 2 * Self.margin - pictureInset(line))
            return CGSize(width: width, height: (width * 9 / 16).rounded())
        default:
            return nil
        }
    }

    // MARK: Videos

    private var players: [String: WKWebView] = [:]      // playing, by video
    private let failure = PlayerFailure()

    func isPlaying(_ video: Media.Video) -> Bool { players[video.id] != nil }

    /// Plays a video where it stands, until the note is left or the line goes.
    func play(_ video: Media.Video) {
        guard players[video.id] == nil else { return }
        let web = YouTubeWeb.make(video, handler: failure)
        web.wantsLayer = true
        web.layer?.cornerRadius = 10
        web.layer?.masksToBounds = true
        failure.failed = { [weak self] in
            // Its owner doesn't allow it to play elsewhere.
            self?.stopPlayers()
            NSWorkspace.shared.open(URL(string: "https://www.youtube.com/watch?v=\(video.id)")!)
        }
        textView.addSubview(web)
        players[video.id] = web
        placePlayers()
        textView.needsDisplay = true
    }

    /// Keeps each player over its line, and lets go of those whose line is gone.
    func placePlayers() {
        guard !players.isEmpty, let layout = textView.layoutManager as? DecoratedLayoutManager else { return }
        for (id, web) in players {
            let line = lines.first { if case .card(.video(let v, _)) = $0.kind { v.id == id } else { false } }
            guard let line, let rect = layout.picture(line, origin: textView.textContainerOrigin) else {
                YouTubeWeb.stop(web)
                web.removeFromSuperview()
                players[id] = nil
                continue
            }
            if web.frame != rect { web.frame = rect }
        }
    }

    func stopPlayers() {
        for web in players.values {
            YouTubeWeb.stop(web)
            web.removeFromSuperview()
        }
        players = [:]
        textView.needsDisplay = true
    }

    /// How far in from the text's edge a line's picture starts: inside a
    /// callout's padding, or under a list item's marker.
    func pictureInset(_ line: Markup.Line) -> CGFloat {
        (line.callout != nil ? Self.padding : 0) + (line.listed ? CGFloat(line.level + 1) * Self.step : 0)
    }

    /// The room a picture needs under the line whose last row holds these
    /// characters.
    private func room(under characters: NSRange) -> (height: CGFloat, last: Bool)? {
        for line in lines {
            guard let size = mediaSize(line), characters.location >= line.range.location,
                  characters.location < NSMaxRange(line.range), NSMaxRange(characters) >= NSMaxRange(line.range)
            else { continue }
            return (size.height + 2 * Self.around,
                    NSMaxRange(line.range) == (textView.string as NSString).length)
        }
        return nil
    }

    /// Room for a picture is left after its line, where the cursor doesn't
    /// stretch to fill it.
    func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyph: Int,
                       withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        let at = layoutManager.characterIndexForGlyph(at: glyph)
        let usual = (textView.textStorage?.attribute(.paragraphStyle, at: at, effectiveRange: nil)
                     as? NSParagraphStyle)?.paragraphSpacing ?? 0
        for line in lines {
            guard let size = mediaSize(line), at >= line.range.location, at <= NSMaxRange(line.range)
            else { continue }
            return usual + size.height + 2 * Self.around
        }
        return usual
    }

    /// Nothing is left after the last line of a note, so a picture there needs
    /// the line itself made taller.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer,
                       forGlyphRange glyphs: NSRange) -> Bool {
        let shown = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard let room = room(under: shown), room.last else { return false }
        rect.pointee.size.height += room.height
        used.pointee.size.height += room.height
        return true
    }

    // MARK: Drawing

    var look: Palette { palette }

    var selection: NSRange { textView.selectedRange() }

    /// The first character of a line that takes any room. Hidden ones before
    /// it are counted as part of the row above.
    func firstShown(_ line: Markup.Line) -> Int {
        var at = line.range.location
        while at < NSMaxRange(line.range), hidden.contains(at) { at += 1 }
        return at
    }

    /// The title and second line of a row standing for a page, file or video.
    func describe(_ card: Markup.Card) -> (title: String, detail: String, symbol: String) {
        switch card {
        case .page(let title, let path):
            let preview = store.pages[path].map { $0.locked ? "Locked" : NoteStore.plain($0.body) } ?? ""
            return (title, preview.isEmpty ? "Empty note" : preview, "doc.text")
        case .file(let file):
            let there = FileManager.default.fileExists(atPath: file.url.path)
            return (file.name, !there ? (file.linked ? "The original is missing" : "The file is missing")
                    : file.linked ? "Linked to the original" : "Attached file",
                    there ? "paperclip" : "exclamationmark.triangle.fill")
        case .video(let video, let title):
            return (title ?? video.url.absoluteString, "YouTube video · plays in reading view", "play.rectangle")
        }
    }
}

/// Draws what stands in for hidden marks: bullets, boxes, bars, rules, rows and
/// due dates.
final class DecoratedLayoutManager: NSLayoutManager {
    weak var controller: EditorController?

    /// Where a line sits: its whole rectangle, its first row, the baseline of
    /// that row and where its last words end, in the view's coordinates.
    func place(_ line: Markup.Line, origin: NSPoint) -> (all: NSRect, first: NSRect, baseline: CGFloat, end: NSPoint)? {
        guard let storage = textStorage else { return nil }
        let length = storage.length
        if line.range.location >= length {
            let rect = extraLineFragmentRect.offsetBy(dx: origin.x, dy: origin.y)
            return rect.height > 0 ? (rect, rect, rect.maxY - 6, rect.origin) : nil
        }
        let start = MainActor.assumeIsolated { controller?.firstShown(line) } ?? line.range.location
        guard start < length else { return nil }
        let characters = NSRange(location: start,
                                 length: max(min(NSMaxRange(line.range) + 1, length) - start, 1))
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        guard glyphs.length > 0, NSMaxRange(glyphs) <= numberOfGlyphs else { return nil }
        var all = NSRect.zero, first = NSRect.zero, used = NSRect.zero
        var baseline: CGFloat = 0
        enumerateLineFragments(forGlyphRange: glyphs) { rect, usedRect, _, _, _ in
            if all == .zero {
                all = rect
                first = usedRect
                // Hidden glyphs report no position, so the font says where
                // the words of this row sit.
                if let font = storage.attribute(.font, at: NSMaxRange(characters) - 1, effectiveRange: nil) as? NSFont {
                    baseline = usedRect.minY + self.defaultBaselineOffset(for: font)
                }
            } else {
                all = all.union(rect)
            }
            used = usedRect
        }
        return (all.offsetBy(dx: origin.x, dy: origin.y), first.offsetBy(dx: origin.x, dy: origin.y),
                baseline + origin.y, NSPoint(x: used.maxX + origin.x, y: used.minY + origin.y))
    }

    /// The box drawn for a task on a line that isn't being edited.
    func box(_ line: Markup.Line, origin: NSPoint) -> NSRect? {
        guard let place = place(line, origin: origin) else { return nil }
        let x = origin.x + EditorController.margin + CGFloat(line.level) * EditorController.step + 3
        return NSRect(x: x, y: place.baseline - 12.5, width: 14, height: 14)
    }

    /// Where a line's picture is drawn, under its markdown.
    @MainActor func picture(_ line: Markup.Line, origin: NSPoint) -> NSRect? {
        guard let controller, let size = controller.mediaSize(line), let storage = textStorage,
              NSMaxRange(line.range) <= storage.length, line.range.length > 0 else { return nil }
        let last = glyphIndexForCharacter(at: NSMaxRange(line.range) - 1)
        guard last < numberOfGlyphs else { return nil }
        let row = lineFragmentRect(forGlyphAt: last, effectiveRange: nil)
        return NSRect(x: origin.x + EditorController.margin + controller.pictureInset(line),
                      y: origin.y + row.maxY - size.height - EditorController.around,
                      width: size.width, height: size.height)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        // Callouts go underneath, so a selection still shows over them.
        MainActor.assumeIsolated { shade(glyphsToShow, origin) }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        MainActor.assumeIsolated { decorate(glyphsToShow, origin) }
    }

    /// The room inside a callout under its last words.
    static let below: CGFloat = 8

    /// The box behind each callout, drawn a line at a time: one rounded
    /// rectangle, cut to the strip each line covers.
    @MainActor private func shade(_ glyphsToShow: NSRange, _ origin: NSPoint) {
        guard let controller, let container = textContainers.first, let storage = textStorage else { return }
        let color = NSColor(controller.look.accent).withAlphaComponent(0.1)
        let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let left = origin.x + EditorController.margin
        let width = container.size.width - 2 * EditorController.margin
        let lines = controller.lines
        for (i, line) in lines.enumerated() {
            guard let box = line.callout, NSMaxRange(line.range) >= shown.location,
                  line.range.location <= NSMaxRange(shown), NSMaxRange(line.range) <= storage.length,
                  let here = place(line, origin: origin) else { continue }
            let first = i == box, last = i + 1 >= lines.count || lines[i + 1].callout != box
            let top = here.all.minY.rounded(.down)
            // Measured from the words of the last row: a page's final line has
            // no spacing after it to measure by.
            let at = min(max(NSMaxRange(line.range) - 1, line.range.location), max(storage.length - 1, 0))
            let font = storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont
            let gap = line.kind == .blank && i != controller.active
            let row = gap ? 8 : font.map { defaultLineHeight(for: $0) } ?? 18
            var bottom = (here.end.y + row + Self.below).rounded(.down)
            if !last, let next = place(lines[i + 1], origin: origin) { bottom = next.all.minY.rounded(.down) }
            guard bottom > top else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(x: left, y: top, width: width, height: bottom - top)).addClip()
            // Reaching past the strip squares off the corners between lines.
            let above: CGFloat = first ? 0 : 12, below: CGFloat = last ? 0 : 12
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: top - above, width: width, height: bottom - top + above + below),
                         xRadius: 9, yRadius: 9).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    @MainActor private func decorate(_ glyphsToShow: NSRange, _ origin: NSPoint) {
        guard let controller, let container = textContainers.first, let storage = textStorage else { return }
        let palette = controller.look
        let ink = NSColor(palette.text), accent = NSColor(palette.accent), quiet = NSColor(palette.secondary)
        let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let margin = EditorController.margin
        let right = origin.x + container.size.width - margin
        let size = CGFloat(palette.size)

        for (i, line) in controller.lines.enumerated() {
            guard NSMaxRange(line.range) >= shown.location, line.range.location <= NSMaxRange(shown),
                  NSMaxRange(line.range) <= storage.length, let place = place(line, origin: origin) else { continue }
            let editing = i == controller.active
            let pad = line.callout == nil ? 0 : EditorController.padding
            let x = origin.x + margin + pad + CGFloat(line.level) * EditorController.step
            switch line.kind {
            case .quote:
                accent.setFill()
                NSBezierPath(roundedRect: NSRect(x: origin.x + margin + pad + 2, y: place.first.minY, width: 3,
                                                 height: place.all.maxY - place.first.minY - 3),
                             xRadius: 1, yRadius: 1).fill()
            case .code, .codeFence:
                ink.withAlphaComponent(0.06).setFill()
                NSRect(x: origin.x + margin, y: place.all.minY, width: right - origin.x - margin, height: place.all.height).fill()
            case .divider where !editing:
                NSColor(palette.divider).setFill()
                NSRect(x: origin.x + margin + pad, y: place.all.midY - 0.5,
                       width: right - origin.x - margin - 2 * pad, height: 1).fill()
            case .bullet:
                ink.withAlphaComponent(0.8).setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 6, y: place.baseline - size * 0.27 - 3, width: 6, height: 6)).fill()
            case .toggle where !editing:
                symbol("chevron.right", in: NSRect(x: x + 5, y: place.baseline - 11, width: 8, height: 11), color: quiet)
            case .numbered(let number) where !editing:
                let label = "\(number)." as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: quiet]
                let width = label.size(withAttributes: attributes).width
                label.draw(at: NSPoint(x: x + EditorController.step - width - 7,
                                       y: place.baseline - NSFont.systemFont(ofSize: size).ascender),
                           withAttributes: attributes)
            case .task(let done) where !editing:
                guard let rect = box(line, origin: origin) else { break }
                let path = NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5)
                (done ? accent : ink.withAlphaComponent(0.08)).setFill()
                path.fill()
                if done {
                    symbol("checkmark", in: rect.insetBy(dx: 3, dy: 3.5), color: .white)
                } else {
                    ink.withAlphaComponent(0.3).setStroke()
                    path.stroke()
                }
            case .picture(let picture):
                guard let rect = self.picture(line, origin: origin) else { break }
                let shape = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
                if let loaded = Pictures.load(picture.url) {
                    NSGraphicsContext.saveGraphicsState()
                    shape.addClip()
                    loaded.image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                                      hints: [.interpolation: NSImageInterpolation.high.rawValue])
                    NSGraphicsContext.restoreGraphicsState()
                } else {
                    ink.withAlphaComponent(0.07).setFill()
                    shape.fill()
                    symbol("photo", in: NSRect(x: rect.minX + 11, y: rect.midY - 9, width: 20, height: 18), color: quiet)
                    let words = !picture.isRemote ? "The picture “\(picture.name)” is missing"
                        : Pictures.isLoading(picture.url) ? "Loading the picture “\(picture.name)”…"
                        : "The picture “\(picture.name)” couldn't be loaded from the web"
                    (words as NSString).draw(
                        at: NSPoint(x: rect.minX + 40, y: rect.midY - size * 0.6),
                        withAttributes: [.font: NSFont.systemFont(ofSize: size - 1), .foregroundColor: quiet])
                }
                // A selection runs under the picture, so show it on top too.
                if NSIntersectionRange(controller.selection, line.range).length > 0 {
                    accent.withAlphaComponent(0.3).setFill()
                    shape.fill()
                }
            case .card(.video(let video, _)):
                guard let rect = self.picture(line, origin: origin), !controller.isPlaying(video) else { break }
                let shape = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
                NSColor.black.setFill()
                shape.fill()
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                if let still = URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg"), let loaded = Pictures.load(still) {
                    // Filled to the shape, cut where it overruns.
                    let ratio = max(rect.width / loaded.size.width, rect.height / loaded.size.height)
                    let drawn = NSSize(width: loaded.size.width * ratio, height: loaded.size.height * ratio)
                    loaded.image.draw(in: NSRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
                                                 width: drawn.width, height: drawn.height),
                                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                NSGraphicsContext.restoreGraphicsState()
                let badge = NSRect(x: rect.midX - 32, y: rect.midY - 23, width: 64, height: 46)
                NSColor.black.withAlphaComponent(0.7).setFill()
                NSBezierPath(roundedRect: badge, xRadius: 12, yRadius: 12).fill()
                symbol("play.fill", in: badge.insetBy(dx: 21, dy: 13), color: .white)
            case .card(let card) where !editing:
                let about = controller.describe(card)
                let rect = NSRect(x: origin.x + margin, y: place.all.minY + 2, width: right - origin.x - margin, height: 38)
                let picture = NSRect(x: rect.minX, y: rect.minY + 1, width: 28, height: 36)
                let gone = about.symbol == "exclamationmark.triangle.fill"
                var isPage = false
                if case .page = card { isPage = true }
                if isPage {
                    // The same little page of lines the reading view draws.
                    let look = controller.look
                    NSColor(look.thumb).setFill()
                    NSBezierPath(roundedRect: picture, xRadius: 4, yRadius: 4).fill()
                    func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: Color) {
                        NSColor(color).setFill()
                        NSRect(x: picture.minX + x, y: picture.minY + y, width: width, height: 1).fill()
                    }
                    line(4, 5, 14, look.text.opacity(0.75))
                    line(4, 9, 20, look.thumbLine)
                    line(4, 12, 17, look.thumbLine)
                    for (y, width) in [(16.0, 13.0), (19, 16), (22, 11)] {
                        line(4, y, 2, look.text.opacity(0.6))
                        line(8, y, width, look.thumbLine)
                    }
                    line(4, 26, 20, look.thumbLine)
                    line(4, 29, 12, look.thumbLine)
                } else {
                    (gone ? NSColor.systemRed.withAlphaComponent(0.14) : ink.withAlphaComponent(0.1)).setFill()
                    NSBezierPath(roundedRect: picture, xRadius: 4, yRadius: 4).fill()
                    symbol(about.symbol, in: picture.insetBy(dx: gone ? 5 : 7, dy: gone ? 9 : 10), color: gone ? .systemRed : quiet)
                }
                let clip = NSMutableParagraphStyle()
                clip.lineBreakMode = .byTruncatingTail
                (about.title as NSString).draw(
                    in: NSRect(x: picture.maxX + 9, y: rect.minY + 1, width: rect.width - 40, height: size + 5),
                    withAttributes: [.font: NSFont.systemFont(ofSize: size - 0.5, weight: .semibold),
                                     .foregroundColor: ink, .paragraphStyle: clip])
                (about.detail as NSString).draw(
                    in: NSRect(x: picture.maxX + 9, y: rect.minY + size + 7, width: rect.width - 40, height: size + 3),
                    withAttributes: [.font: NSFont.systemFont(ofSize: size - 2), .foregroundColor: gone ? NSColor.systemRed : quiet,
                                     .paragraphStyle: clip])
            default:
                break
            }
            // A small page ahead of each link to a note, centred on the words.
            if !editing {
                for span in line.spans {
                    guard case .link(let target) = span.style, let there = controller.linkedNote(target),
                          span.range.location > line.range.location, NSMaxRange(span.range) <= storage.length,
                          let font = storage.attribute(.font, at: span.range.location, effectiveRange: nil) as? NSFont
                    else { continue }
                    let glyph = glyphIndexForCharacter(at: span.range.location - 1)
                    let row = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                    let at = location(forGlyphAt: glyph)
                    let height = font.capHeight + 3
                    let middle = origin.y + row.minY + at.y - font.capHeight / 2
                    symbol("doc.text", in: NSRect(x: origin.x + row.minX + at.x, y: middle - height / 2,
                                                  width: font.pointSize * 0.9, height: height),
                           color: there ? NSColor(palette.link) : quiet)
                }
            }
            if let due = line.due {
                var done = false
                if case .task(let d) = line.kind { done = d }
                let late = !done && due < Day.today
                let color = late ? NSColor.systemRed : quiet
                let label = Day.label(due, today: Day.today) as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size - 4), .foregroundColor: color]
                let width = label.size(withAttributes: attributes).width
                let chip = NSRect(x: place.end.x + 8, y: place.end.y + 1, width: width + 12, height: size + 1)
                (late ? NSColor.systemRed.withAlphaComponent(0.14) : ink.withAlphaComponent(0.08)).setFill()
                NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5).fill()
                label.draw(at: NSPoint(x: chip.minX + 6, y: chip.minY + 1), withAttributes: attributes)
            }
        }
    }

    private func symbol(_ name: String, in rect: NSRect, color: NSColor) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [color])) else { return }
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// The text view: keeps to the page's column, and handles clicks on what is
/// drawn, formatting keys and dropped files.
final class MarkdownTextView: NSTextView {
    weak var controller: EditorController?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // Lines up with the title: a 690-point column with 40 each side.
        // Measured on the whole scroll view, as the title is.
        let width = enclosingScrollView?.frame.width ?? newSize.width
        let column = TitlePlace.column(wide: controller?.isWide ?? false)
        let side = max((width - (column + 80)) / 2 + 40 - EditorController.margin, 4)
        if abs(textContainerInset.width - side) > 0.5 { textContainerInset = NSSize(width: side, height: 14) }
        controller?.placeToolsSoon()
        controller?.placePlayers()
    }

    override func becomeFirstResponder() -> Bool {
        let did = super.becomeFirstResponder()
        DispatchQueue.main.async { [weak self] in
            self?.controller?.tookFocus()
            self?.controller?.restyle()
        }
        return did
    }

    override func resignFirstResponder() -> Bool {
        let did = super.resignFirstResponder()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.controller?.restyle()
        }
        return did
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let controller, let layout = layoutManager as? DecoratedLayoutManager,
           !event.modifierFlags.contains(.shift) {
            // A click on a picture puts the cursor after its markdown; a second
            // shows it larger.
            for line in controller.lines {
                if case .card(.video(let video, _)) = line.kind,
                   layout.picture(line, origin: textContainerOrigin)?.contains(point) == true {
                    controller.play(video)
                    return
                }
                guard case .picture(let picture) = line.kind,
                      layout.picture(line, origin: textContainerOrigin)?.contains(point) == true else { continue }
                if event.clickCount > 1 { return controller.enlarge(picture) }
                window?.makeFirstResponder(self)
                setSelectedRange(NSRange(location: NSMaxRange(line.range), length: 0))
                return
            }
        }
        if let controller, let layout = layoutManager as? DecoratedLayoutManager {
            for (i, line) in controller.lines.enumerated() where i != controller.active {
                if case .task = line.kind, let box = layout.box(line, origin: textContainerOrigin),
                   box.insetBy(dx: -5, dy: -5).contains(point) {
                    controller.toggleTask(line: i)
                    return
                }
                if case .card(let card) = line.kind, let place = layout.place(line, origin: textContainerOrigin),
                   place.all.contains(point) {
                    controller.open(card)
                    return
                }
            }
        }
        // Writing, a click puts the cursor on a link's line, as anywhere else;
        // Command-click follows it. Left to itself a text view follows the link and
        // leaves the cursor where it was, so the line being edited changes under it.
        let overLink = !event.modifierFlags.contains(.command) && isOnLink(event)
        if overLink {
            window?.makeFirstResponder(self)
            setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
        }
        keepsLinksShut = overLink
        // This returns once the button is up and the selection is settled.
        choosing = true
        super.mouseDown(with: event)
        choosing = false
        keepsLinksShut = false
        controller?.updateBar()
    }

    /// Set while the mouse is selecting.
    private(set) var choosing = false

    /// Set during a click that only places the cursor, so a link under it isn't opened.
    var keepsLinksShut = false

    /// Text with new lines going in before a line's hidden note goes after it
    /// instead, so the note stays with its line.
    private func stepPastNote(_ text: String?) {
        guard text?.contains("\n") == true, selectedRange().length == 0, let lines = controller?.lines else { return }
        let at = selectedRange().location
        if let line = lines.first(where: { $0.comments.last?.location == at }),
           NSMaxRange(line.comments.last!) == NSMaxRange(line.range), NSMaxRange(line.range) <= (string as NSString).length {
            setSelectedRange(NSRange(location: NSMaxRange(line.range), length: 0))
        }
    }

    /// Whether the pointer is on the words of a link, or its page picture.
    private func isOnLink(_ event: NSEvent) -> Bool {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return false }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = layout.glyphIndex(for: point, in: container)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(point)
        else { return false }
        let at = layout.characterIndexForGlyph(at: glyph)
        return at < storage.length && storage.attribute(.link, at: at, effectiveRange: nil) != nil
    }

    // The hand over a link, which a text view doesn't always give by itself.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let base = super.menu(for: event), let controller else { return super.menu(for: event) }
        let at = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        return controller.menu(adding: base, at: at)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if isOnLink(event) { (event.modifierFlags.contains(.command) ? NSCursor.pointingHand : NSCursor.iBeam).set() }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isOnLink(event) { (event.modifierFlags.contains(.command) ? NSCursor.pointingHand : NSCursor.iBeam).set() }
        else { super.cursorUpdate(with: event) }
    }

    override func paste(_ sender: Any?) {
        if controller?.takePictures(from: .general) == true { return }
        if let text = NSPasteboard.general.string(forType: .string), text.contains("\n") {
            // The cursor is kept out of notes, so move it with the check off.
            moveFreely = true
            stepPastNote(text)
            moveFreely = false
        }
        super.paste(sender)
    }

    /// Paste is offered for a picture too, which a text view would turn down.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable, Pictures.offered(by: .general) { return true }
        return super.validateUserInterfaceItem(item)
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.png, .tiff]
    }

    /// Set while the cursor may rest after a hidden note.
    var moveFreely = false

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            switch event.charactersIgnoringModifiers {
            case "b": controller?.format(.bold); return true
            case "i": controller?.format(.italic); return true
            case "k": controller?.startLink(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func files(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let dropped = files(sender)
        let at = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        // A picture dragged from another app that is not yet a file.
        if dropped.isEmpty, sender.draggingSource as? NSTextView !== self,
           Pictures.offered(by: sender.draggingPasteboard) {
            setSelectedRange(NSRange(location: at, length: 0))
            if controller?.takePictures(from: sender.draggingPasteboard) == true { return true }
        }
        guard !dropped.isEmpty, let controller else { return super.performDragOperation(sender) }
        controller.drop(dropped, at: at, linking: NSEvent.modifierFlags.contains(.option))
        return true
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
