import SwiftUI
import UIKit
import WebKit

/// Editing a note's words, formatted as they are typed. The rules (what each
/// line is, what Return and the keyboard's buttons do) are the Mac editor's own.
struct NoteEditor: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let page: Page
    var typeAtOnce = false
    /// Asks the screen to rename the note.
    var rename: () -> Void = {}

    var body: some View {
        EditorText(page: page, store: store, palette: look.palette, theme: look.themeName,
                   wide: nav.wide, typeAtOnce: typeAtOnce,
                   attach: { nav.sheet = .attach(path: page.path, pictures: $0) }, rename: rename) { nav.say($0) }
            .background(look.palette.background)
    }
}

private struct EditorText: UIViewRepresentable {
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Writing.smartQuotes) private var smartQuotes = true
    @AppStorage(Writing.spelling) private var spelling = true
    @AppStorage(Writing.correction) private var correction = true
    let page: Page
    let store: NoteStore
    let palette: Palette
    let theme: String
    let wide: Bool
    let typeAtOnce: Bool
    let attach: (Bool) -> Void
    let rename: () -> Void
    let say: (String) -> Void

    func makeCoordinator() -> EditorController {
        EditorController(page: page, store: store, palette: palette, typeAtOnce: typeAtOnce, say: say)
    }

    func makeUIView(context: Context) -> EditorTextView {
        let storage = NSTextStorage()
        let layout = DecoratedLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: .zero)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = EditorTextView(frame: .zero, textContainer: container)
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.isFindInteractionEnabled = true
        view.smartDashesType = .no
        let controller = context.coordinator
        controller.attach(view, layout)
        view.laidOut = { [weak controller] in controller?.placePlayers() }
        EditorController.current = controller
        return view
    }

    func updateUIView(_ view: EditorTextView, context: Context) {
        view.side = wide ? 40 : 22
        view.smartQuotesType = smartQuotes ? .yes : .no
        view.spellCheckingType = spelling ? .yes : .no
        view.autocorrectionType = correction ? .yes : .no
        let controller = context.coordinator
        controller.say = say
        controller.attachHandler = attach
        controller.renameHandler = rename
        controller.follow()
        let look = "\(theme) \(typeSize) \(Typo.step.points)"
        if controller.look != look {
            controller.look = look
            controller.palette = palette
            // After the window's new text size has reached the view.
            DispatchQueue.main.async { controller.restyle() }
        }
    }

    static func dismantleUIView(_ view: EditorTextView, coordinator: EditorController) {
        coordinator.close()
    }
}

/// The text view, keeping to a readable column with the title at its head.
final class EditorTextView: UITextView {
    /// The title, and under it where the note lives.
    let title = UILabel()
    var side: CGFloat = 22 { didSet { setNeedsLayout() } }
    /// Told after each layout, so players can stay over their lines.
    var laidOut: (() -> Void)?

    override func layoutSubviews() {
        let margin = max(side, (bounds.width - 700) / 2)
        let width = bounds.width - 2 * margin
        if width > 0 {
            let height = title.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            title.frame = CGRect(x: margin, y: 4, width: width, height: height)
            let inset = UIEdgeInsets(top: height + 22, left: margin, bottom: 60, right: margin)
            if textContainerInset != inset { textContainerInset = inset }
        }
        super.layoutSubviews()
        laidOut?()
    }
}

@MainActor
final class EditorController: NSObject, UITextViewDelegate, @preconcurrency NSLayoutManagerDelegate,
                              UIGestureRecognizerDelegate {
    static let step: CGFloat = 30

    let path: String
    private let store: NoteStore
    var palette: Palette
    var say: (String) -> Void
    var look = ""
    private weak var view: EditorTextView!
    private weak var bar: KeyboardBar?
    private weak var layout: DecoratedLayoutManager!
    private(set) var lines: [Markup.Line] = []
    /// The number of the line being typed on, whose marks show faintly.
    private(set) var active = -1
    private var hidden = IndexSet()
    private var was: String
    /// The note as it was when editing started, for Cancel.
    private var began: String
    private let wasPrivate: Bool
    private var title: String
    private var trail: String?
    private let typeAtOnce: Bool
    private var registration: UUID?
    private var pending: Task<Void, Never>?
    private var focused = false

    init(page: Page, store: NoteStore, palette: Palette, typeAtOnce: Bool, say: @escaping (String) -> Void) {
        path = page.path
        self.store = store
        self.palette = palette
        self.say = say
        was = page.body
        began = page.body
        wasPrivate = page.locked
        title = Day.shownTitle(page.title)
        trail = store.trail(of: page)
        self.typeAtOnce = typeAtOnce
        super.init()
    }

    func attach(_ view: EditorTextView, _ layout: DecoratedLayoutManager) {
        self.view = view
        self.layout = layout
        layout.controller = self
        layout.delegate = self
        view.delegate = self
        let shown = padded(was)
        view.text = shown
        view.title.numberOfLines = 0
        view.title.isUserInteractionEnabled = true
        view.title.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(titleTapped)))
        view.addSubview(view.title)
        let keys = KeyboardBar(controller: self)
        view.inputAccessoryView = keys
        bar = keys
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        view.selectedRange = NSRange(location: (shown as NSString).length, length: 0)
        // Styled at once, so the raw markdown is never seen.
        restyle()
        registration = store.addEditor { [weak self] in self?.save() }
        DispatchQueue.main.async { [weak self] in
            guard let self, let view = self.view else { return }
            self.restyle()
            // A new note is ready to type in. Otherwise a tap places the cursor.
            guard self.typeAtOnce else { return }
            view.becomeFirstResponder()
            view.scrollRangeToVisible(view.selectedRange)
        }
    }

    func close() {
        stopPlayers()
        pending?.cancel()
        if let registration { store.removeEditor(registration) }
        registration = nil
        save()
    }

    /// Puts the note back as it was when editing started.
    func cancel() {
        pending?.cancel()
        guard let view else { return }
        view.text = began
        save()
    }

    /// A note ending in a row for a sub-note or picture gets a fresh line to
    /// type on. Saving trims it again, so the file doesn't change.
    private func padded(_ text: String) -> String {
        switch Markup.lines(text, page: path).last?.kind {
        case .card, .picture, .divider: text + "\n\n"
        default: text
        }
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .newlines) }

    /// Takes a change made elsewhere, unless there are words not yet saved.
    func follow() {
        // Asked of the store, so an out-of-date copy of the page is never shown.
        guard let view, view.markedTextRange == nil, let page = store.pages[path],
              !page.unreadable, !page.locked || page.open,
              Self.trimmed(page.body) != Self.trimmed(was),
              Self.trimmed(view.text) == Self.trimmed(was) else { return }
        show(page.body)
    }

    /// Puts what the file says on screen. Cancel goes back to this, not to
    /// words the change replaced.
    private func show(_ source: String) {
        guard let view else { return }
        let at = view.selectedRange.location
        was = source
        began = source
        view.text = padded(source)
        view.undoManager?.removeAllActions()
        view.selectedRange = NSRange(location: min(at, (view.text as NSString).length), length: 0)
        restyle()
    }

    func save() {
        guard let view, let text = view.text, Self.trimmed(text) != Self.trimmed(was) else { return }
        let before = was
        was = text
        guard store.pages[path] != nil else { return keepAside(text, "This note was moved or deleted elsewhere.") }
        do {
            switch try store.save(text, to: path, was: before) {
            case .conflict:
                say("This note changed elsewhere. Your version was saved beside it.")
                // Carry on from what the note says now, or every pause would make another copy.
                if let disk = store.pages[path]?.body { show(disk) }
            case .gone: keepAside(text, "This note was moved or deleted elsewhere.")
            case .written, .unchanged: break
            }
        } catch {
            was = before
            say(error.localizedDescription)
        }
    }

    /// Words that can't go into their note become a note in the Inbox. A
    /// private note's words are kept only on this device.
    private func keepAside(_ words: String, _ why: String) {
        if !wasPrivate, (try? store.addNote(title + " (my edit)", in: store.inbox, text: words)) != nil {
            return say(why + " Your words are in the Inbox.")
        }
        let folder = URL.applicationSupportDirectory.appendingPathComponent("Unsaved").path
        let kept = (try? Backups.rescue(words, from: path, in: folder)) != nil
        say(why + (kept ? " A copy of your words is kept on this device." : ""))
    }

    // MARK: Typing

    func textViewDidChange(_ textView: UITextView) {
        restyle()
        offerSlash()
        // Once the new layout is in place.
        DispatchQueue.main.async { [weak self] in self?.showCursor() }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.save() }
        }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        offerSlash()
        guard !lines.isEmpty, activeLine() != active, textView.markedTextRange == nil else { return }
        restyle()
    }

    func textViewDidBeginEditing(_ textView: UITextView) { focused = true; restyle() }
    func textViewDidEndEditing(_ textView: UITextView) { focused = false; restyle(); save() }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // On the empty line after a paragraph, Backspace takes the whole paragraph break, so the
        // cursor returns to the paragraph's end (as on the Mac).
        if text.isEmpty, range.length == 1, range.location >= 2, textView.markedTextRange == nil {
            let ns = textView.text as NSString
            let at = range.location + 1
            if ns.character(at: range.location) == 10, ns.character(at: range.location - 1) == 10,
               at == ns.length || ns.character(at: at) == 10,
               let before = Markup.lines(textView.text, page: path).last(where: { NSMaxRange($0.range) <= range.location - 1 }),
               before.kind == .paragraph, !before.isEmpty(in: ns), NSMaxRange(before.range) == range.location - 1 {
                apply(Typing.Edit(range: NSRange(location: range.location - 1, length: 2), text: "",
                                  selection: NSRange(location: range.location - 1, length: 0)))
                return false
            }
        }
        guard text == "\n", textView.markedTextRange == nil else { return true }
        // With the "/" choices showing, Return takes the first.
        if let first = slashChoices().first {
            // Several words after an "@" with no note to match: Return ends the line.
            var plainReturn = false
            if case .mention(.create) = first, let q = Mention.query(textView.text, textView.selectedRange, page: path),
               q.typed.contains(" ") { plainReturn = true }
            if !plainReturn {
                pick(first)
                return false
            }
        }
        guard let edit = Typing.newline(textView.text, range, page: path) else { return true }
        apply(edit)
        return false
    }

    /// Makes a change so that Undo takes it back.
    func apply(_ edit: Typing.Edit) {
        guard let view, let start = view.position(from: view.beginningOfDocument, offset: edit.range.location),
              let end = view.position(from: start, offset: edit.range.length),
              let range = view.textRange(from: start, to: end) else { return }
        view.replace(range, withText: edit.text)
        view.selectedRange = edit.selection
        textViewDidChange(view)
    }

    /// Keeps the cursor above the keyboard, with a little room under it.
    private func showCursor() {
        guard let view, view.isFirstResponder, let selection = view.selectedTextRange else { return }
        view.layoutIfNeeded()
        let caret = view.caretRect(for: selection.end)
        guard caret.minY.isFinite else { return }
        view.scrollRectToVisible(caret.insetBy(dx: 0, dy: -28), animated: false)
    }

    // MARK: The keyboard's buttons

    func undo() { view.undoManager?.undo(); restyle() }

    func indent(out: Bool) {
        if let edit = Typing.indent(view.text, view.selectedRange, out: out, page: path) { apply(edit) }
    }

    func toggle(_ words: Format.Words) {
        let selection = view.selectedRange
        if selection.length > 0 {
            if let edit = Format.toggle(words, view.text, selection, page: path) { apply(edit) }
        } else {
            apply(Typing.wrap(view.text, selection, mark: words == .bold ? "**" : "*"))
        }
    }

    /// The line the cursor is on, with or without a selection.
    private var cursorLine: Markup.Line? {
        let at = view.selectedRange.location
        return Markup.lines(view.text, page: path).first { at <= NSMaxRange($0.range) }
    }

    func set(_ block: Format.Block) {
        guard let line = cursorLine else { return }
        var selection = view.selectedRange
        if selection.length == 0 {
            // An empty line gets the marks to type after.
            if line.isEmpty(in: view.text as NSString) {
                let marks = switch block {
                case .heading(let level): String(repeating: "#", count: level) + " "
                case .bullet: "- "
                case .numbered: "1. "
                case .task: "- [ ] "
                case .quote: "> "
                case .callout: "> [!note]\n> "
                case .plain: ""
                }
                apply(Typing.Edit(range: line.range, text: marks, selection: NSRange(
                    location: line.range.location + (marks as NSString).length, length: 0)))
                return
            }
            selection = line.range
        }
        guard let edit = Format.set(block, view.text, selection, page: path) else { return }
        let cursor = view.selectedRange
        if cursor.length == 0 {
            // The cursor stays among the same words.
            let old = view.text as NSString
            let new = old.replacingCharacters(in: edit.range, with: edit.text)
            let at = Typing.follow(cursor.location, from: view.text, to: new)
            apply(Typing.Edit(range: edit.range, text: edit.text, selection: NSRange(location: at, length: 0)))
        } else {
            apply(edit)
        }
    }

    /// What the editor can do from "/", typed or from its button.
    static func offered(_ choices: [Slash.Choice]) -> [Slash.Choice] { choices }

    /// The notes "@" can link to: those used lately first, then the rest by name.
    private func linkable() -> [Mention.Note] {
        let recent = store.recentPages
        let rest = store.pages.values.filter { page in !recent.contains(where: { $0.path == page.path }) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return (recent + rest).filter { !store.isTemplate($0.path) && !$0.locked && $0.path != path }
            .map { Mention.Note(path: $0.path, title: $0.title) }
    }

    /// What is on offer for what is being typed after a "/" or an "@".
    private func slashChoices() -> [Offered] {
        guard let view, view.isFirstResponder, view.markedTextRange == nil else { return [] }
        if let query = Slash.query(view.text, view.selectedRange, page: path) {
            return Self.offered(Slash.matches(query.typed)).map(Offered.slash)
        }
        if let query = Mention.query(view.text, view.selectedRange, page: path) {
            let found = Mention.choices(query.typed, among: linkable())
            // With several words and no note to match, Return just ends the line.
            guard Mention.preselected(found, typed: query.typed) != nil || !found.isEmpty else { return [] }
            return found.map(Offered.mention)
        }
        return []
    }

    private func offerSlash() {
        let choices = slashChoices()
        bar?.offer(choices)
        // The bar grows with the list, so the cursor's line needs a second look.
        if !choices.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showCursor() }
        }
    }

    /// Puts a choice in place of the typed "/" or "@".
    func pick(_ offered: Offered) {
        switch offered {
        case .slash(let choice):
            guard let query = Slash.query(view.text, view.selectedRange, page: path) else { return }
            switch choice.action {
            case .picture, .attach, .audio, .video:
                // The line is cleared, and a chooser opens for what to add.
                apply(Slash.edit(choice, replacing: query.range))
                attachHandler?(choice.action == .picture)
            case .subPage:
                apply(Slash.edit(choice, replacing: query.range))
                askSubNote()
            default:
                apply(Slash.edit(choice, replacing: query.range))
            }
        case .mention(let choice):
            guard let query = Mention.query(view.text, view.selectedRange, page: path) else { return }
            var target: (path: String, title: String)?
            switch choice {
            case .note(let note): target = (note.path, note.title)
            case .createSub(let name):
                // Inside this one; only the link goes on the page.
                do {
                    let made = try store.makeSubNote(name, under: path)
                    target = (made, store.pages[made]?.title ?? name)
                } catch { return say(error.localizedDescription) }
            case .create(let name):
                // A new note goes beside this one, and you stay here.
                do {
                    let made = try store.addNote(name, in: store.folder(forNoteBeside: path))
                    target = (made, store.pages[made]?.title ?? name)
                } catch { return say(error.localizedDescription) }
            }
            guard let target else { return }
            apply(Mention.edit(Mention.link(to: target.path, title: target.title, from: path),
                               replacing: query.range, in: view.text))
        }
    }

    /// Asks the screen for a chooser of pictures or files.
    var attachHandler: ((Bool) -> Void)?
    /// Tapping the title renames the note.
    var renameHandler: (() -> Void)?
    @objc private func titleTapped() { renameHandler?() }
    /// The editor on screen, for what is added from a sheet.
    nonisolated(unsafe) static weak var current: EditorController?

    /// Puts rows (pictures, files) on lines of their own below the cursor's line.
    func insert(rows: [String]) {
        guard let line = cursorLine, !rows.isEmpty else { return }
        let at = NSMaxRange(line.range)
        let blank = line.isEmpty(in: view.text as NSString)
        let added = (blank ? "" : "\n\n") + rows.joined(separator: "\n\n") + "\n"
        apply(Typing.Edit(range: NSRange(location: at, length: 0), text: added,
                          selection: NSRange(location: at + (added as NSString).length, length: 0)))
    }

    /// The system's find bar, with Replace.
    func showFind() {
        view?.becomeFirstResponder()
        view?.findInteraction?.presentFindNavigator(showingReplace: true)
    }

    /// What the "/" button offers.
    func choose(_ choice: Slash.Choice) {
        if choice.action == .subPage { return askSubNote() }
        if [.picture, .attach, .audio, .video].contains(choice.action) { return attachHandler?(choice.action == .picture) ?? () }
        guard let line = cursorLine else { return }
        if line.isEmpty(in: view.text as NSString) {
            apply(Slash.edit(choice, replacing: line.range))
        } else {
            // On a line with words, the new thing starts below it.
            let gap = line.kind.isListItem ? "\n" : "\n\n"
            var edit = Slash.edit(choice, replacing: NSRange(location: NSMaxRange(line.range), length: 0))
            edit.text = gap + edit.text
            edit.selection.location += (gap as NSString).length
            apply(edit)
        }
    }

    private func askSubNote() {
        ask("New Sub-note", placeholder: "Name") { [weak self] name in
            guard let self, let line = self.cursorLine else { return }
            do {
                let row = try self.store.newSubPage(name, under: self.path)
                let at = NSMaxRange(line.range)
                let added = (line.isEmpty(in: self.view.text as NSString) ? "" : "\n\n") + row + "\n"
                self.apply(Typing.Edit(range: NSRange(location: at, length: 0), text: added,
                                       selection: NSRange(location: at + (added as NSString).length, length: 0)))
            } catch {
                self.say(error.localizedDescription)
            }
        }
    }

    func link() {
        let selection = view.selectedRange
        guard selection.length > 0 else { return say("Select the words to link first.") }
        ask("Link", placeholder: "Web address") { [weak self] address in
            guard let self, !address.isEmpty,
                  let edit = Format.link(address, self.view.text, selection, page: self.path) else { return }
            self.apply(edit)
        }
    }

    func hideKeyboard() { view.resignFirstResponder() }

    private func ask(_ title: String, placeholder: String, then: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = placeholder }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Add", style: .default) { [weak alert] _ in
            then(alert?.textFields?.first?.text ?? "")
        })
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(alert, animated: true)
    }

    // MARK: Checkboxes

    private func box(at point: CGPoint) -> Int? {
        let inset = view.textContainerInset
        for (i, line) in lines.enumerated() where i != active {
            guard case .task = line.kind,
                  let rect = layout.box(line, origin: CGPoint(x: inset.left, y: inset.top)),
                  rect.insetBy(dx: -12, dy: -10).contains(point) else { continue }
            return lines[..<i].filter { if case .task = $0.kind { $0.callout == nil } else { false } }.count
        }
        return nil
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture.view === view else { return true }
        let point = gesture.location(in: view)
        return box(at: point) != nil || video(at: point).map { !isPlaying($0) } == true
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UITapGestureRecognizer
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        if let video = video(at: gesture.location(in: view)) { return play(video) }
        guard let index = box(at: gesture.location(in: view)) else { return }
        var new = view.text.components(separatedBy: "\n")
        TaskLines.toggle(&new, index: index, stays: store.isTemplate(path))
        let text = new.joined(separator: "\n")
        let at = Typing.follow(view.selectedRange.location, from: view.text, to: text)
        apply(Typing.Edit(range: NSRange(location: 0, length: (view.text as NSString).length), text: text,
                          selection: NSRange(location: at, length: 0)))
    }

    // MARK: Styling

    private func activeLine() -> Int {
        guard focused else { return -1 }
        let at = view.selectedRange.location
        return lines.firstIndex { at <= NSMaxRange($0.range) } ?? lines.count - 1
    }

    var body: UIFont { .systemFont(ofSize: Typo.size(.body)) }

    func restyle() {
        guard let view, view.markedTextRange == nil else { return }
        let storage = view.textStorage
        let text = view.text as NSString
        lines = Markup.lines(view.text, page: path)
        active = activeLine()
        hidden = IndexSet()
        let base = body, size = base.pointSize
        let ink = palette.ui(\.text), quiet = palette.ui(\.secondary), link = palette.ui(\.link)
        let faint = quiet.withAlphaComponent(0.65)

        let heading = NSMutableAttributedString(string: title, attributes: [
            .font: UIFont.systemFont(ofSize: Typo.size(.screenTitle), weight: .semibold), .foregroundColor: ink, .kern: -0.25])
        if let trail {
            let gap = NSMutableParagraphStyle()
            gap.paragraphSpacingBefore = 4
            heading.append(NSAttributedString(string: "\n" + trail, attributes: [
                .font: UIFont.systemFont(ofSize: Typo.size(.subheadline)),
                .foregroundColor: quiet, .paragraphStyle: gap]))
        }
        view.title.attributedText = heading
        view.tintColor = palette.ui(\.accent)

        let plain = NSMutableParagraphStyle()
        plain.lineSpacing = 3
        view.typingAttributes = [.font: base, .foregroundColor: ink, .paragraphStyle: plain]
        storage.beginEditing()
        storage.setAttributes(view.typingAttributes, range: NSRange(location: 0, length: text.length))

        func hide(_ range: NSRange) {
            if range.length > 0 { hidden.insert(integersIn: range.location..<NSMaxRange(range)) }
        }

        for (i, line) in lines.enumerated() {
            guard NSMaxRange(line.range) <= text.length else { continue }
            let editing = i == active
            let whole = NSRange(location: line.range.location,
                                length: min(line.range.length + 1, text.length - line.range.location))
            let style = plain.mutableCopy() as! NSMutableParagraphStyle
            var font = base
            var indent: CGFloat = line.callout == nil ? 0 : 14
            var color = ink
            switch line.kind {
            case .blank where !editing:
                style.maximumLineHeight = 10
                style.lineSpacing = 0
            case .heading(let level):
                let scale: CGFloat = [1.4, 1.25, 1.1, 1][min(max(level, 1), 4) - 1]
                font = .systemFont(ofSize: (size * scale).rounded(), weight: .bold)
                style.paragraphSpacingBefore = 8
            case .bullet, .toggle, .numbered, .task:
                indent += CGFloat(line.level) * Self.step
                style.headIndent = indent + Self.step
                if !editing { indent += Self.step }
                style.paragraphSpacing = 4
                if case .task(true) = line.kind { color = quiet }
            case .quote:
                indent += 16
            case .code, .codeFence:
                font = .monospacedSystemFont(ofSize: size - 2, weight: .regular)
                indent += 12
                if line.kind == .codeFence { color = faint }
            case .card(.video):
                // The address sits above the video, taking little room until
                // the cursor is on it; the video takes the room under it.
                font = .monospacedSystemFont(ofSize: size - 4, weight: .regular)
                color = editing ? faint : .clear
                if !editing {
                    style.maximumLineHeight = 6
                    style.lineSpacing = 0
                }
            case .card(let card) where !editing:
                if case .video = card {} else { font = .systemFont(ofSize: size, weight: .semibold) }
                indent += 40
                style.minimumLineHeight = size * 2.4
            case .picture:
                font = .systemFont(ofSize: size - 3)
                color = quiet
                indent += 30
            default:
                break
            }
            if line.continuing != nil { indent = CGFloat(line.level + 1) * Self.step }
            style.firstLineHeadIndent = indent
            if style.headIndent < indent { style.headIndent = indent }
            if line.callout != nil { style.tailIndent = -14 }
            storage.addAttributes([.font: font, .foregroundColor: color, .paragraphStyle: style], range: whole)
            if case .task(true) = line.kind, let marker = line.marker {
                let end = line.comments.first?.location ?? NSMaxRange(line.range)
                if end > NSMaxRange(marker) {
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                                         range: NSRange(location: NSMaxRange(marker), length: end - NSMaxRange(marker)))
                }
            }

            for span in line.spans where NSMaxRange(span.range) <= text.length {
                switch span.style {
                case .bold: trait(.traitBold, span.range, storage)
                case .italic: trait(.traitItalic, span.range, storage)
                case .code:
                    storage.addAttributes([.font: UIFont.monospacedSystemFont(ofSize: size - 2, weight: .regular),
                                           .backgroundColor: ink.withAlphaComponent(0.08)], range: span.range)
                case .strike:
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
                case .link:
                    storage.addAttribute(.foregroundColor, value: link, range: span.range)
                }
            }

            // Marks show faintly on the line being typed, and nowhere else.
            for comment in line.comments { hide(comment) }
            var marks = line.marks
            if let marker = line.marker { marks.append(marker) }
            if case .card(let card) = line.kind, case .video = card {} else if case .card = line.kind {
                // "[" and "](address)" around a row's title.
                let words = text.substring(with: line.range) as NSString
                let open = words.range(of: "[")
                let close = words.range(of: "](", options: .backwards)
                if open.location != NSNotFound, close.location != NSNotFound {
                    marks.append(NSRange(location: line.range.location + open.location, length: 1))
                    marks.append(NSRange(location: line.range.location + close.location,
                                         length: words.length - close.location))
                }
            }
            if line.kind == .divider { marks.append(line.range) }
            for mark in marks where NSMaxRange(mark) <= text.length {
                if editing && (mark == line.marker || line.kind == .divider || { if case .card = line.kind { return true }; return false }()) {
                    // A bullet's dash stays unseen: the dot is drawn there, on this line too.
                    let dot = mark == line.marker && line.kind == .bullet
                    storage.addAttribute(.foregroundColor, value: dot ? UIColor.clear : faint, range: mark)
                    // Leading spaces would indent the line twice.
                    let spaces = text.substring(with: mark).prefix { $0 == " " || $0 == "\t" }.utf16.count
                    if mark == line.marker { hide(NSRange(location: mark.location, length: spaces)) }
                    if dot, mark.length > spaces {
                        // Stretch the unseen dash to the room a bullet takes, so the words don't move.
                        let shown = NSRange(location: mark.location + spaces, length: mark.length - spaces)
                        let width = text.substring(with: shown).size(withAttributes: [.font: font]).width
                        storage.addAttribute(.kern, value: max(Self.step - width, 0),
                                             range: NSRange(location: NSMaxRange(mark) - 1, length: 1))
                    }
                } else {
                    hide(mark)
                }
            }
        }
        if store.pages[path]?.shownFont == .serif {
            storage.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard let f = value as? UIFont, !f.fontDescriptor.symbolicTraits.contains(.traitMonoSpace),
                      let d = f.fontDescriptor.withDesign(.serif) else { return }
                storage.addAttribute(.font, value: UIFont(descriptor: d, size: f.pointSize), range: range)
            }
        }
        storage.endEditing()
        let all = NSRange(location: 0, length: text.length)
        layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        view.setNeedsDisplay()
        view.setNeedsLayout()
        placePlayers()
    }

    private func trait(_ trait: UIFontDescriptor.SymbolicTraits, _ range: NSRange, _ storage: NSTextStorage) {
        storage.enumerateAttribute(.font, in: range) { value, part, _ in
            guard let font = value as? UIFont,
                  let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait))
            else { return }
            storage.addAttribute(.font, value: UIFont(descriptor: descriptor, size: font.pointSize), range: part)
        }
    }

    /// Gives hidden characters no glyph, so they take no room.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: UIFont, forGlyphRange range: NSRange) -> Int {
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

    func firstShown(_ line: Markup.Line) -> Int {
        var at = line.range.location
        while at < NSMaxRange(line.range), hidden.contains(at) { at += 1 }
        return at
    }

    func isNote(_ path: String) -> Bool { store.pages[path] != nil }

    var textInset: UIEdgeInsets { view.textContainerInset }

    // MARK: Videos

    private var players: [String: WKWebView] = [:]      // playing, by video
    private let failure = PlayerFailure()

    func isPlaying(_ video: Media.Video) -> Bool { players[video.id] != nil }

    /// The room a line's video takes under it: as wide as the text up to 560,
    /// in the shape of a screen.
    func mediaSize(_ line: Markup.Line) -> CGSize? {
        guard case .card(.video) = line.kind, let view else { return nil }
        let width = min(560, view.bounds.width - view.textContainerInset.left - view.textContainerInset.right)
        guard width > 40 else { return nil }
        return CGSize(width: width, height: (width * 9 / 16).rounded())
    }

    static let around: CGFloat = 5

    /// Room is left after a video's line, where the cursor doesn't stretch to fill it.
    func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyph: Int,
                       withProposedLineFragmentRect rect: CGRect) -> CGFloat {
        let at = layoutManager.characterIndexForGlyph(at: glyph)
        let usual = (view.textStorage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        for line in lines {
            guard let size = mediaSize(line), at >= line.range.location, at <= NSMaxRange(line.range) else { continue }
            return usual + size.height + 2 * Self.around
        }
        return usual
    }

    /// Where a video is drawn, under its address.
    func mediaRect(_ line: Markup.Line) -> CGRect? {
        guard let size = mediaSize(line), line.range.length > 0, NSMaxRange(line.range) <= view.textStorage.length else { return nil }
        let last = layout.glyphIndexForCharacter(at: NSMaxRange(line.range) - 1)
        guard last < layout.numberOfGlyphs else { return nil }
        let row = layout.lineFragmentRect(forGlyphAt: last, effectiveRange: nil)
        let inset = view.textContainerInset
        return CGRect(x: inset.left, y: inset.top + row.maxY - size.height - Self.around, width: size.width, height: size.height)
    }

    /// The video line a point falls on, if any.
    private func video(at point: CGPoint) -> Media.Video? {
        for line in lines {
            guard case .card(.video(let video, _)) = line.kind, mediaRect(line)?.contains(point) == true else { continue }
            return video
        }
        return nil
    }

    /// Plays a video where it stands, until the note is left or the line goes.
    func play(_ video: Media.Video) {
        guard players[video.id] == nil else { return }
        let web = YouTubeWeb.make(video, handler: failure)
        web.layer.cornerRadius = 10
        web.layer.masksToBounds = true
        failure.failed = { [weak self] in
            // Its owner doesn't allow it to play elsewhere.
            self?.stopPlayers()
            UIApplication.shared.open(URL(string: "https://www.youtube.com/watch?v=\(video.id)")!)
        }
        view.addSubview(web)
        players[video.id] = web
        placePlayers()
        view.setNeedsDisplay()
    }

    /// Keeps each player over its line, and lets go of those whose line is gone.
    func placePlayers() {
        guard !players.isEmpty else { return }
        for (id, web) in players {
            let line = lines.first { if case .card(.video(let v, _)) = $0.kind { v.id == id } else { false } }
            guard let line, let rect = mediaRect(line) else {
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
        view?.setNeedsDisplay()
    }

    // MARK: Video stills

    private static var stills: [String: UIImage] = [:]
    private static var fetching = Set<String>()

    /// A video's still picture, fetched once; the editor is restyled when it lands.
    func still(_ video: Media.Video) -> UIImage? {
        if let kept = Self.stills[video.id] { return kept }
        guard !Self.fetching.contains(video.id), let url = URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg") else { return nil }
        Self.fetching.insert(video.id)
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let image = data.flatMap(UIImage.init(data:))
            Task { @MainActor in
                if let image { Self.stills[video.id] = image }
                self?.view?.setNeedsDisplay()
            }
        }.resume()
        return nil
    }
}

/// Draws what stands in for hidden marks: bullets, boxes, bars, rules, rows and
/// due dates.
final class DecoratedLayoutManager: NSLayoutManager {
    weak var controller: EditorController?

    /// Where a line sits: its whole rectangle, its first row's, and where its
    /// last words end, in the view's coordinates.
    @MainActor private func place(_ line: Markup.Line, origin: CGPoint) -> (all: CGRect, first: CGRect, end: CGPoint)? {
        guard let storage = textStorage, let controller else { return nil }
        let length = storage.length
        if line.range.location >= length {
            let rect = extraLineFragmentRect.offsetBy(dx: origin.x, dy: origin.y)
            return rect.height > 0 ? (rect, rect, rect.origin) : nil
        }
        let start = controller.firstShown(line)
        guard start < length else { return nil }
        let characters = NSRange(location: start, length: max(min(NSMaxRange(line.range) + 1, length) - start, 1))
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        guard glyphs.length > 0, NSMaxRange(glyphs) <= numberOfGlyphs else { return nil }
        var all = CGRect.null, first = CGRect.null, used = CGRect.zero
        enumerateLineFragments(forGlyphRange: glyphs) { rect, usedRect, _, _, _ in
            if all.isNull {
                all = rect
                first = usedRect
            } else {
                all = all.union(rect)
            }
            used = usedRect
        }
        guard !all.isNull else { return nil }
        return (all.offsetBy(dx: origin.x, dy: origin.y), first.offsetBy(dx: origin.x, dy: origin.y),
                CGPoint(x: used.maxX + origin.x, y: used.minY + origin.y))
    }

    /// The box drawn for a task on a line that isn't being edited.
    @MainActor func box(_ line: Markup.Line, origin: CGPoint) -> CGRect? {
        guard let controller, let place = place(line, origin: origin) else { return nil }
        let size = (controller.body.pointSize * 1.15).rounded()
        let x = origin.x + CGFloat(line.level) * EditorController.step + (line.callout == nil ? 0 : 14)
        return CGRect(x: x, y: place.first.minY + (controller.body.lineHeight - size) / 2, width: size, height: size)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        MainActor.assumeIsolated { shade(origin) }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        MainActor.assumeIsolated { decorate(glyphsToShow, origin) }
    }

    /// The box behind each callout.
    @MainActor private func shade(_ origin: CGPoint) {
        guard let controller, let container = textContainers.first else { return }
        var boxes: [Int: CGRect] = [:]
        for line in controller.lines {
            guard let start = line.callout, let here = place(line, origin: origin) else { continue }
            boxes[start] = boxes[start].map { $0.union(here.all) } ?? here.all
        }
        controller.palette.ui(\.accent).withAlphaComponent(0.1).setFill()
        for rect in boxes.values {
            UIBezierPath(roundedRect: CGRect(x: origin.x, y: rect.minY, width: container.size.width,
                                             height: rect.height + 6), cornerRadius: 12).fill()
        }
    }

    @MainActor private func decorate(_ glyphsToShow: NSRange, _ origin: CGPoint) {
        guard let controller, let container = textContainers.first, let storage = textStorage else { return }
        let palette = controller.palette
        let ink = palette.ui(\.text), accent = palette.ui(\.accent), quiet = palette.ui(\.secondary)
        let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let body = controller.body
        let right = origin.x + container.size.width

        for (i, line) in controller.lines.enumerated() {
            guard NSMaxRange(line.range) >= shown.location, line.range.location <= NSMaxRange(shown),
                  NSMaxRange(line.range) <= storage.length, let place = place(line, origin: origin) else { continue }
            let editing = i == controller.active
            let x = origin.x + CGFloat(line.level) * EditorController.step + (line.callout == nil ? 0 : 14)
            let middle = place.first.minY + body.lineHeight / 2
            switch line.kind {
            case .quote:
                accent.setFill()
                UIBezierPath(roundedRect: CGRect(x: origin.x + 1, y: place.first.minY, width: 3,
                                                 height: place.all.maxY - place.first.minY - 3), cornerRadius: 1.5).fill()
            case .code, .codeFence:
                ink.withAlphaComponent(0.06).setFill()
                UIRectFillUsingBlendMode(CGRect(x: origin.x, y: place.all.minY, width: container.size.width,
                                                height: place.all.height), .normal)
            case .divider where !editing:
                palette.ui(\.divider).setFill()
                UIRectFill(CGRect(x: origin.x, y: place.all.midY - 0.5, width: container.size.width, height: 1))
            case .bullet:
                ink.withAlphaComponent(0.75).setFill()
                UIBezierPath(ovalIn: CGRect(x: x + 5, y: middle - 3, width: 6, height: 6)).fill()
            case .toggle where !editing:
                symbol("chevron.right", at: CGRect(x: x + 3, y: middle - 7, width: 10, height: 14), color: quiet)
            case .numbered(let number) where !editing:
                ("\(number)." as NSString).draw(at: CGPoint(x: x + 2, y: place.first.minY),
                                                 withAttributes: [.font: body, .foregroundColor: quiet])
            case .task(let done) where !editing:
                if let rect = box(line, origin: origin) {
                    symbol(done ? "checkmark.square.fill" : "square", at: rect, color: done ? accent : quiet)
                }
            case .card(.video(let video, _)):
                guard let rect = controller.mediaRect(line), !controller.isPlaying(video) else { break }
                // The rect is in the view's coordinates; drawing is relative to the text container.
                let r = rect.offsetBy(dx: -controller.textInset.left + origin.x, dy: -controller.textInset.top + origin.y)
                let shape = UIBezierPath(roundedRect: r, cornerRadius: 10)
                UIColor.black.setFill()
                shape.fill()
                if let still = controller.still(video) {
                    let ratio = max(r.width / still.size.width, r.height / still.size.height)
                    let drawn = CGSize(width: still.size.width * ratio, height: still.size.height * ratio)
                    UIGraphicsGetCurrentContext()?.saveGState()
                    shape.addClip()
                    still.draw(in: CGRect(x: r.midX - drawn.width / 2, y: r.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
                    UIGraphicsGetCurrentContext()?.restoreGState()
                }
                let badge = CGRect(x: r.midX - 32, y: r.midY - 23, width: 64, height: 46)
                UIColor.black.withAlphaComponent(0.7).setFill()
                UIBezierPath(roundedRect: badge, cornerRadius: 12).fill()
                symbol("play.fill", at: badge.insetBy(dx: 21, dy: 13), color: .white)
            case .card(let card) where !editing:
                let name = switch card {
                case .page: "doc.text"
                case .file: "paperclip"
                case .video: "play.rectangle"
                }
                // The extra line height sits above the words, so the tile is
                // centered on the words' own line, not the whole row.
                let words = place.first.maxY - body.lineHeight / 2
                let tile = CGRect(x: x, y: words - body.pointSize, width: 28, height: body.pointSize * 2)
                ink.withAlphaComponent(0.08).setFill()
                UIBezierPath(roundedRect: tile, cornerRadius: 5).fill()
                symbol(name, at: tile.insetBy(dx: 6, dy: 6), color: quiet)
            case .picture:
                symbol("photo", at: CGRect(x: x, y: place.first.minY + 1, width: 20, height: 18), color: quiet)
            default:
                break
            }
            if let due = line.due {
                var done = false
                if case .task(let d) = line.kind { done = d }
                let late = !done && due < Day.today
                let font = UIFont.systemFont(ofSize: body.pointSize - 4, weight: .regular)
                let label = Day.label(due, today: Day.today) as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: font,
                                                                 .foregroundColor: late ? UIColor.systemRed : quiet]
                let width = label.size(withAttributes: attributes).width
                // After the words if there is room, else under their end.
                var at = CGPoint(x: place.end.x + 10, y: place.end.y + (body.lineHeight - font.lineHeight) / 2)
                if at.x + width > right { at = CGPoint(x: right - width, y: place.all.maxY - 4) }
                label.draw(at: at, withAttributes: attributes)
            }
        }
    }

    private func symbol(_ name: String, at rect: CGRect, color: UIColor) {
        guard let image = UIImage(systemName: name)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height))
    }
}

/// The row above the keyboard: the editing buttons, or while "/" is being
/// typed, the things it offers.
/// A plain view on purpose: making a `UIInputView` here corrupted memory and
/// crashed the app on iOS 27.3 when a note was opened to edit.
private final class KeyboardBar: UIView {
    private weak var controller: EditorController?
    private let row = UIStackView()
    private let choices = UIScrollView()
    private let offered = UIStackView()
    private var showing: [Offered] = []

    init(controller: EditorController) {
        self.controller = controller
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        // Takes its height from intrinsicContentSize, which grows with "/".
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Solid, so nothing behind shows between the buttons.
        backgroundColor = controller.palette.ui(\.background)
        let style = UIMenu(children: [
            UIMenu(options: .displayInline, children: [1, 2, 3].map { level in
                action("Heading \(level)", "textformat.size") { $0.set(.heading(level)) }
            } + [action("Body", "text.alignleft") { $0.set(.plain) }]),
            UIMenu(options: .displayInline, children: [
                action("Bulleted List", "list.bullet") { $0.set(.bullet) },
                action("Numbered List", "list.number") { $0.set(.numbered) },
                action("Task", "checkmark.square") { $0.set(.task) },
                action("Quote", "text.quote") { $0.set(.quote) },
                action("Callout", "text.bubble") { $0.set(.callout) },
            ]),
        ])
        let slash = UIMenu(children: EditorController.offered(Slash.choices).map { choice in
            action(choice.title, choice.symbol) { $0.choose(choice) }
        })
        let buttons = [
            button("arrow.uturn.backward", "Undo") { $0.undo() },
            button("decrease.indent", "Outdent") { $0.indent(out: true) },
            button("increase.indent", "Indent") { $0.indent(out: false) },
            menu(nil, "/", "Insert", slash),
            button("bold", "Bold") { $0.toggle(.bold) },
            button("italic", "Italic") { $0.toggle(.italic) },
            menu("textformat", nil, "Text Style", style),
            button("link", "Link") { $0.link() },
            button("keyboard.chevron.compact.down", "Hide Keyboard") { $0.hideKeyboard() },
        ]
        buttons.forEach(row.addArrangedSubview)
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let wide = row.widthAnchor.constraint(equalTo: safeAreaLayoutGuide.widthAnchor, constant: -8)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            row.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            wide,
        ])

        // The "/" choices, one to a row like the Mac's menu, over the buttons.
        choices.isHidden = true
        choices.showsVerticalScrollIndicator = false
        choices.translatesAutoresizingMaskIntoConstraints = false
        offered.axis = .vertical
        offered.translatesAutoresizingMaskIntoConstraints = false
        choices.addSubview(offered)
        addSubview(choices)
        let content = choices.contentLayoutGuide, frame = choices.frameLayoutGuide
        NSLayoutConstraint.activate([
            choices.topAnchor.constraint(equalTo: topAnchor),
            choices.bottomAnchor.constraint(equalTo: bottomAnchor),
            choices.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            choices.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            offered.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
            offered.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
            offered.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            offered.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            offered.widthAnchor.constraint(equalTo: frame.widthAnchor),
        ])
    }

    private static let rowHeight: CGFloat = 46

    /// Tall enough for the buttons, or for the rows being offered.
    private var height: CGFloat = 48

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: height) }

    /// Shows these in place of the buttons; with none, the buttons come back.
    func offer(_ new: [Offered]) {
        row.isHidden = !new.isEmpty
        choices.isHidden = new.isEmpty
        guard new != showing else { return }
        showing = new
        height = new.isEmpty ? 48 : CGFloat(min(new.count, 5)) * Self.rowHeight + 8
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        superview?.layoutIfNeeded()
        offered.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for choice in new {
            var look = UIButton.Configuration.plain()
            look.title = choice.title
            look.image = UIImage(systemName: choice.symbol)
            look.imagePadding = 14
            look.baseForegroundColor = .label
            look.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
            let button = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in
                self?.controller?.pick(choice)
            })
            button.contentHorizontalAlignment = .leading
            button.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
            offered.addArrangedSubview(button)
        }
        choices.contentOffset = .zero
    }

    required init?(coder: NSCoder) { fatalError() }

    private func action(_ title: String, _ symbol: String, _ run: @escaping (EditorController) -> Void) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
            if let controller = self?.controller { run(controller) }
        }
    }

    private func look(_ symbol: String?, _ words: String?) -> UIButton.Configuration {
        var look = UIButton.Configuration.plain()
        look.baseForegroundColor = .label
        look.contentInsets = .zero
        if let symbol {
            look.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
        }
        if let words {
            look.attributedTitle = AttributedString(words, attributes: AttributeContainer([
                .font: UIFont.systemFont(ofSize: 22, weight: .medium)]))
        }
        return look
    }

    private func button(_ symbol: String, _ label: String, _ run: @escaping (EditorController) -> Void) -> UIButton {
        let button = UIButton(configuration: look(symbol, nil), primaryAction: UIAction { [weak self] _ in
            if let controller = self?.controller { run(controller) }
        })
        button.accessibilityLabel = label
        return button
    }

    private func menu(_ symbol: String?, _ words: String?, _ label: String, _ menu: UIMenu) -> UIButton {
        let button = UIButton(configuration: look(symbol, words))
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.accessibilityLabel = label
        return button
    }
}


/// A row offered above the keyboard: something "/" or "@" can put in.
enum Offered: Equatable {
    case slash(Slash.Choice)
    case mention(Mention.Choice)

    var title: String {
        switch self {
        case .slash(let choice): choice.title
        case .mention(.note(let note)): note.title
        case .mention(.create(let name)): "Create “\(name)”"
        case .mention(.createSub(let name)): "Create “\(name)” as sub-note"
        }
    }

    var symbol: String {
        switch self {
        case .slash(let choice): choice.symbol
        case .mention(.note): "doc.text"
        case .mention(.create): "plus"
        case .mention(.createSub): "doc.badge.plus"
        }
    }
}
