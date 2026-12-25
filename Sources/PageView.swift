import SwiftUI

/// What a page is made of, in order.
enum Item {
    case block(CraftMarkdown.Block, number: Int?, task: Int?)
    case subPage(path: String, title: String)
    case video(Media.Video, title: String?)
    case file(Media.File)
    case picture(Media.Picture)

    /// A line holding only a link into the page's own folder is a sub-page or
    /// an attached file, and one holding only a YouTube link is a player. Any
    /// other link stays an ordinary link in the text.
    static func list(for page: Page) -> [Item] { placed(for: page).items }

    /// The items, and the line of the page's body each one starts on.
    static func placed(for page: Page) -> (items: [Item], starts: [Int]) {
        var items: [Item] = []
        var starts: [Int] = []
        var textStart = 0
        var text: [String] = []
        var tasks = 0
        let folder = page.url.deletingLastPathComponent().path
        func flush() {
            let (blocks, lines) = CraftMarkdown.placed(text.joined(separator: "\n"))
            starts += lines.map { textStart + $0 }
            for (block, number) in zip(blocks, CraftMarkdown.numbering(for: blocks)) {
                var task: Int?
                if case .task = block { task = tasks; tasks += 1 }
                items.append(.block(block, number: number, task: task))
            }
            text = []
        }
        let card = try! NSRegularExpression(pattern: #"^\[(.*)\]\(([^)\s]+\.md)\)$"#)
        let lines = page.body.components(separatedBy: "\n")
        let code = TaskLines.codeLines(lines)
        for (i, line) in lines.enumerated() {
            let ns = line as NSString
            if !code.contains(i), let picture = Media.picture(line, page: page.path) {
                flush()
                items.append(.picture(picture))
                starts.append(i)
                continue
            }
            if !code.contains(i), let listed = Media.listedPicture(line, page: page.path) {
                flush()
                items.append(.picture(listed.picture))
                starts.append(i)
                continue
            }
            if !code.contains(i), let link = Media.singleLink(line) {
                if let url = URL(string: link.target), let video = Media.video(at: url) {
                    flush()
                    items.append(.video(video, title: link.title.flatMap { $0 == link.target ? nil : $0 }))
                    starts.append(i)
                    continue
                }
                if let file = Media.file(link, page: page.path) {
                    flush()
                    items.append(.file(file))
                    starts.append(i)
                    continue
                }
            }
            if !code.contains(i), let m = card.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let link = ns.substring(with: m.range(at: 2))
                let target = link.removingPercentEncoding ?? link
                if target.hasPrefix(page.baseName + "/") {
                    flush()
                    let title = ns.substring(with: m.range(at: 1))
                        .replacingOccurrences(of: "\\[", with: "[").replacingOccurrences(of: "\\]", with: "]")
                    items.append(.subPage(path: folder + "/" + target, title: title))
                    starts.append(i)
                    continue
                }
            }
            if text.isEmpty { textStart = i }
            text.append(line)
        }
        flush()
        return (items, starts)
    }

    var subPagePath: String? {
        if case .subPage(let path, _) = self { path } else { nil }
    }

    /// Whether this sits under another list item, so nothing can go above it
    /// without parting the two.
    var isNested: Bool {
        guard case .block(let block, _, _) = self else { return false }
        switch block {
        case .bullet(let l, _), .numbered(let l, _), .toggle(let l, _), .task(let l, _, _): return l > 0
        default: return false
        }
    }

    /// The text this item shows.
    var words: String {
        switch self {
        case .subPage(_, let title): return title
        case .video(let video, let title): return title ?? video.url.absoluteString
        case .file(let file): return file.name
        case .picture(let picture): return picture.name
        case .block(let block, _, _):
            switch block {
            case .paragraph(let t), .quote(let t), .code(let t), .callout(_, let t): return t
            case .heading(_, let t), .bullet(_, let t), .numbered(_, let t), .toggle(_, let t), .task(_, _, let t): return t
            case .divider: return ""
            }
        }
    }

    var isCompletedHeading: Bool {
        guard case .block(.heading(_, let text), _, _) = self else { return false }
        return text.caseInsensitiveCompare(TaskLines.completedTitle) == .orderedSame
    }

    private enum Kind { case title, text, list, heading, divider, page }

    private var kind: Kind {
        switch self {
        case .subPage: return .page
        case .video, .file, .picture: return .text
        case .block(let block, _, _):
            switch block {
            case .bullet, .numbered, .task, .toggle: return .list
            case .heading: return .heading
            case .divider: return .divider
            default: return .text
            }
        }
    }

    /// Space above this item, which depends on what comes before it.
    func gap(after previous: Item?) -> CGFloat {
        let before = previous?.kind ?? .title
        switch (before, kind) {
        case (.title, .heading): return 20
        case (.title, _): return 16
        case (.divider, .heading): return 34
        case (.divider, .page): return 25
        case (.divider, _): return 20
        case (.page, .page): return 15
        case (.page, .divider): return 25
        case (_, .divider): return 19
        case (_, .heading): return 26
        case (.heading, _): return 12
        case (.list, .list): return 4
        case (.list, .text): return 16
        default: return 12
        }
    }
}

extension AttributedString {
    /// Gives every occurrence of the words a highlight, matching as search
    /// does: any case or accent, and either kind of apostrophe.
    func marking(_ words: [String], with color: Color) -> AttributedString {
        var result = self
        for word in words.flatMap({ [$0, $0.replacingOccurrences(of: "'", with: "\u{2019}")] }) where !word.isEmpty {
            var from = result.startIndex
            while let found = result[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]),
                  !found.isEmpty {
                result[found].backgroundColor = color
                from = found.upperBound
            }
        }
        return result
    }
}

enum Inline {
    static func parse(_ s: String, base: URL? = nil) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options, baseURL: base)) ?? AttributedString(s)
    }

    /// A link into the notes folder, as against a web address or other file.
    static func isNote(_ url: URL) -> Bool { url.isFileURL && url.pathExtension.lowercased() == "md" }

    private static func isMissing(_ url: URL) -> Bool { !FileManager.default.fileExists(atPath: url.path) }

    /// Web links are underlined; links to notes are not, and gray if the note
    /// is gone.
    static func styled(_ s: String, _ palette: Palette, base: URL) -> AttributedString {
        var result = parse(s, base: base)
        for run in result.runs {
            guard let url = run.link else { continue }
            if isNote(url) {
                result[run.range].foregroundColor = isMissing(url) ? palette.secondary : palette.link
            } else {
                result[run.range].foregroundColor = palette.link
                result[run.range].underlineStyle = Text.LineStyle(pattern: .solid, color: palette.link.opacity(0.45))
            }
        }
        return result
    }

    /// The text with a small page ahead of each link to a note, and each link
    /// marked so its place on screen can be found.
    static func text(_ words: AttributedString, size: CGFloat, palette: Palette) -> Text {
        var result = Text("")
        var from = words.startIndex
        for (link, range) in words.runs[\.link] {
            guard let link else { continue }
            var piece = Text(AttributedString(words[range]))
            if isNote(link) {
                let picture = Text("\(Image(systemName: "doc.text"))\u{00A0}")
                    .font(.system(size: size - 3))
                    .foregroundColor(isMissing(link) ? palette.secondary : palette.link)
                piece = marked(picture, link) + marked(piece, link)
            } else {
                piece = marked(piece, link)
            }
            result = result + Text(AttributedString(words[from..<range.lowerBound])) + piece
            from = range.upperBound
        }
        return result + Text(AttributedString(words[from...]))
    }

    private static func marked(_ text: Text, _ link: URL) -> Text {
        guard #available(macOS 15, *) else { return text }
        return text.customAttribute(LinkPlace(url: link))
    }

    /// Where a link goes, in words.
    @MainActor static func destination(_ link: URL, _ store: NoteStore) -> String {
        guard isNote(link) else { return link.absoluteString }
        guard let page = store.pages[NoteStore.path(followed: link, in: store.root)] else { return "This note is missing" }
        return "\(store.context(of: page)) › \(page.title)"
    }
}

/// Carried by the words of a link through the laying out of text.
@available(macOS 15, *)
struct LinkPlace: TextAttribute {
    let url: URL
}

/// Over each link in a piece of text: the hand pointer, where it goes, and the
/// click. Before macOS 15 the text is left to itself.
struct LinkAreas: ViewModifier {
    @EnvironmentObject var store: NoteStore
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.overlayPreferenceValue(Text.LayoutKey.self) { texts in
                GeometryReader { space in
                    ForEach(Array(areas(texts, space).enumerated()), id: \.offset) { _, area in
                        Color.clear
                            .frame(width: area.rect.width, height: area.rect.height)
                            .contentShape(Rectangle())
                            .pointerStyle(.link)
                            .help(Inline.destination(area.url, store))
                            .onTapGesture { openURL(area.url) }
                            .position(x: area.rect.midX, y: area.rect.midY)
                            .accessibilityHidden(true)
                    }
                }
            }
        } else {
            content
        }
    }

    /// One rectangle for the stretch of each link on each line.
    @available(macOS 15, *)
    private func areas(_ texts: Text.LayoutKey.Value, _ space: GeometryProxy) -> [(url: URL, rect: CGRect)] {
        var result: [(url: URL, rect: CGRect)] = []
        for text in texts {
            let origin = space[text.origin]
            for line in text.layout {
                var current: (url: URL, rect: CGRect)?
                for run in line {
                    let rect = run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)
                    let url = run[LinkPlace.self]?.url
                    if let url, url == current?.url {
                        current!.rect = current!.rect.union(rect)
                    } else {
                        if let current { result.append(current) }
                        current = url.map { ($0, rect) }
                    }
                }
                if let current { result.append(current) }
            }
        }
        return result
    }
}

/// A stand-in picture of a written page: the same for every page.
struct Thumbnail: View {
    let palette: Palette

    var body: some View {
        Canvas { context, _ in
            func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: Color) {
                context.fill(Path(CGRect(x: x, y: y, width: width, height: 1)), with: .color(color))
            }
            line(4, 5, 14, palette.text.opacity(0.75))
            line(4, 9, 20, palette.thumbLine)
            line(4, 12, 17, palette.thumbLine)
            for (y, width) in [(16.0, 13.0), (19, 16), (22, 11)] {
                line(4, y, 2, palette.text.opacity(0.6))
                line(8, y, width, palette.thumbLine)
            }
            line(4, 26, 20, palette.thumbLine)
            line(4, 29, 12, palette.thumbLine)
        }
        .frame(width: 28, height: 36)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.thumb))
    }
}

/// A note as listed on its parent page, or in its folder.
struct PageRow<Trailing: View>: View {
    @EnvironmentObject var store: NoteStore
    let path: String
    let title: String
    let palette: Palette
    var pins = false            // show the pin where this row can have one
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        let body = store.pages[path]?.body ?? ""
        let preview = store.pages[path]?.unreadable == true ? "This note can't be read."
            : store.pages[path]?.locked == true ? "Locked" : NoteStore.plain(body)
        HStack(spacing: 9) {
            Thumbnail(palette: palette)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: palette.size - 0.5, weight: .semibold)).foregroundStyle(palette.text)
                    if pins { PinButton(path: path, palette: palette, hovering: hovering) }
                }
                Text(preview.isEmpty ? "Preview of the note will be displayed here." : preview)
                    .font(.system(size: palette.size - 2))
                    .foregroundStyle(palette.secondary.opacity(preview.isEmpty ? 0.75 : 1))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(hovering ? palette.faint : .clear).padding(-6))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .modifier(HandPointer())
    }
}

extension PageRow where Trailing == EmptyView {
    init(path: String, title: String, palette: Palette, pins: Bool = false) {
        self.init(path: path, title: title, palette: palette, pins: pins) { EmptyView() }
    }
}

/// The pushpin beside a note's title: blue and always there when pinned, a
/// faint one while the pointer is over the row when it could be.
struct PinButton: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let path: String
    let palette: Palette
    let hovering: Bool

    var body: some View {
        if let page = store.pages[path], store.canPin(path) {
            let shown = page.pinned || hovering
            // Always laid out, only faded in, and a fixed size shorter than the
            // title's line, so a row never changes height as the pointer passes.
            // A tap, not a Button: this sits inside the row's own button.
            Image(systemName: page.pinned ? "pin.fill" : "pin")
                .font(.system(size: palette.size - 4))
                .foregroundStyle(page.pinned ? palette.accent : palette.secondary.opacity(0.55))
                .frame(width: 16, height: 14)
                .contentShape(Rectangle())
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
                .onTapGesture { window.togglePin(path) }
                .help(page.pinned ? "Unpin" : "Pin to the top")
        }
    }
}

struct BlockView: View {
    let block: CraftMarkdown.Block
    let number: Int?
    let palette: Palette
    let base: URL
    var words: [String] = []        // to highlight, after a search
    var due: String? = nil          // for a task whose text no longer carries it
    var dayShown: String? = nil     // a due date that goes without saying here
    var source: String? = nil       // the page a gathered task lives on
    var openSource: () -> Void = {}
    var setDue: ((String?) -> Void)? = nil
    var schedule: ((String) -> Void)? = nil     // a task, onto the calendar
    let toggle: () -> Void

    private func styled(_ s: String) -> AttributedString {
        Inline.styled(s, palette, base: base).marking(words, with: palette.accent.opacity(0.4))
    }

    private func body(_ s: String) -> some View {
        let words = styled(s)
        return Inline.text(words, size: palette.size, palette: palette).font(.system(size: palette.size)).lineSpacing(5)
            .foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            .modifier(LinkAreas())
            .padding(.vertical, 3)
    }

    private func marked(_ marker: some View, _ level: Int, _ text: some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            marker.frame(width: 14, height: palette.size + 9)
            text
        }
        .padding(.leading, CGFloat(level) * 26)
    }

    /// A shaded box holding its own blocks.
    private func callout(_ source: String) -> some View {
        let blocks = CraftMarkdown.inside(callout: source)
        let numbers = CraftMarkdown.numbering(for: blocks)
        let items = zip(blocks, numbers).map { Item.block($0, number: $1, task: nil) }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks.indices, id: \.self) { i in
                // Type-erased because a block here may be another callout.
                Group {
                    if case .paragraph(let text) = blocks[i],
                       let picture = Media.picture(text, page: base.path + "/note.md") {
                        PictureView(picture: picture, page: "", palette: palette)
                    } else {
                        AnyView(BlockView(block: blocks[i], number: numbers[i], palette: palette, base: base,
                                          words: words) {})
                    }
                }
                .padding(.top, i == 0 ? 0 : items[i].gap(after: items[i - 1]))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: palette.size + 18, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.accent.opacity(0.1)))
    }

    var body: some View {
        switch block {
        case .paragraph(let t): body(t)
        case .heading(let level, let t):
            let styles: [(CGFloat, Font.Weight)] = [(9, .bold), (5, .bold), (3, .semibold), (0.5, .bold)]
            let style = styles[min(level, 4) - 1]
            let words = styled(t)
            Inline.text(words, size: palette.size + style.0, palette: palette)
                .font(.system(size: palette.size + style.0, weight: style.1))
                .foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                .modifier(LinkAreas())
        case .bullet(let l, let t):
            marked(Circle().fill(palette.text.opacity(0.8)).frame(width: 6, height: 6), l, body(t))
        case .numbered(let l, let t):
            marked(Text("\(number ?? 1).").font(.system(size: palette.size)).foregroundStyle(palette.secondary).fixedSize(), l, body(t))
        case .toggle(let l, let t):
            marked(Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary), l, body(t))
        case .task(let l, let done, let t):
            TaskRow(level: l, done: done, text: t, palette: palette, base: base, words: words, due: due,
                    dayShown: dayShown, source: source, openSource: openSource, setDue: setDue,
                    schedule: schedule, toggle: toggle)
        case .quote(let t):
            body(t).padding(.leading, 14)
                .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(palette.accent).frame(width: 3) }
        case .callout(_, let t):
            callout(t)
        case .divider:
            Rectangle().fill(palette.divider).frame(height: 1).padding(.horizontal, 2)
        case .code(let c):
            Text(AttributedString(c).marking(words, with: palette.accent.opacity(0.4)))
                .font(.system(size: palette.size - 2, design: .monospaced)).foregroundStyle(palette.text)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(palette.faint))
        }
    }
}

/// A checkbox, its words, where they came from and when they are due.
struct TaskRow: View {
    @EnvironmentObject var store: NoteStore
    let level: Int
    let done: Bool
    let text: String
    let palette: Palette
    let base: URL
    let words: [String]
    let due: String?
    let dayShown: String?
    let source: String?
    let openSource: () -> Void
    let setDue: ((String?) -> Void)?
    let schedule: ((String) -> Void)?
    let toggle: () -> Void
    @State private var hovering = false
    @State private var picking = false

    /// The words as shown, with the heading it was finished under noted after
    /// them (except plain "Tasks", which says nothing), and its due date.
    private var parts: (text: AttributedString, due: String?) {
        let lines = text.components(separatedBy: "\n")
        let (rest, origin) = TaskLines.splitOrigin(lines[0])
        let (first, written) = TaskLines.splitDue(rest)
        var shown = Inline.styled(([first] + lines.dropFirst()).joined(separator: "\n"), palette, base: base)
            .marking(words, with: palette.accent.opacity(0.4))
        if done { shown.strikethroughStyle = .single }
        if let origin, !origin.isEmpty, origin != "Tasks" {
            var note = AttributedString("   " + String(Inline.parse(origin).characters))
            note.font = .system(size: palette.size - 3)
            note.foregroundColor = palette.secondary
            shown.append(note)
        }
        return (shown, written ?? due)
    }

    var body: some View {
        let parts = parts
        HStack(alignment: .top, spacing: 12) {
            checkbox.frame(width: 14, height: palette.size + 9)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Inline.text(parts.text, size: palette.size, palette: palette)
                    .font(.system(size: palette.size)).lineSpacing(5)
                    .foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                    .modifier(LinkAreas())
                    .padding(.vertical, 3)
                    .opacity(done ? 0.5 : 1)
                if let source { sourceTag(source) }
                if let setDue, !done || parts.due != nil {
                    dueButton(parts.due, setDue)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, CGFloat(level) * 26)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let setDue {
                Button("Due Today") { setDue(Day.today) }
                Button("Due Tomorrow") { setDue(Day.adding(1, to: Day.today)) }
                Button("Due Next Week") { setDue(Day.nextMonday(after: Day.today)) }
                Button("Pick a Due Date…") { picking = true }
                if parts.due != nil { Button("Remove Due Date") { setDue(nil) } }
            }
            if let schedule {
                Divider()
                Button("Add to Calendar…") {
                    schedule(SearchIndex.plainLines(text).first ?? text)
                }
            }
        }
    }

    private var checkbox: some View {
        Button(action: toggle) {
            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(done ? palette.accent : palette.faint)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                } else {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(palette.text.opacity(0.3))
                }
            }
            .frame(width: 14, height: 14)
            .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Mark not done" : "Mark done")
    }

    private func sourceTag(_ title: String) -> some View {
        Button(action: openSource) {
            Text(title).font(.system(size: palette.size - 4)).foregroundStyle(palette.secondary).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.faint))
        }
        .buttonStyle(.plain)
        .help("Open \(title)")
    }

    /// The date, red once it has passed. With no date to show, a calendar that
    /// appears under the pointer.
    private func dueButton(_ day: String?, _ set: @escaping (String?) -> Void) -> some View {
        let today = Day.today
        let shown = day == dayShown ? nil : day
        let late = !done && (day.map { $0 < today } ?? false)
        return Button { picking = true } label: {
            if let shown {
                HStack(spacing: 4) {
                    Image(systemName: late ? "flag.fill" : "calendar")
                    Text(Day.label(shown, today: today))
                }
                .font(.system(size: palette.size - 4))
                .foregroundStyle(late ? Color.red : palette.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(late ? Color.red.opacity(0.14) : palette.faint))
            } else {
                Image(systemName: "calendar").font(.system(size: palette.size - 3))
                    .foregroundStyle(palette.secondary)
                    .opacity(hovering || picking ? 1 : 0.001)
                    .padding(.horizontal, 4)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(day == nil ? "Set a due date" : "Change the due date")
        .accessibilityLabel(day.map { "Due \(Day.label($0, today: today))" } ?? "Set due date")
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            DuePicker(day: day, palette: palette) { new in
                picking = false
                set(new)
            }
        }
    }
}

/// The large title over a note, a folder's list or Daily Notes. All of them use
/// this, so it sits in one place: the row is one height whatever is beside it,
/// and a button there can't push the words down.
struct TitleRow<Beside: View, Trailing: View>: View {
    let title: String
    let palette: Palette
    var rename: (() -> Void)?               // clicking the title renames
    @ViewBuilder var beside: Beside         // on the title's own line
    @ViewBuilder var trailing: Trailing     // at the far end, no taller than the row

    var body: some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(.system(size: palette.size + 6, weight: .bold)).foregroundStyle(palette.text)
                    .contentShape(Rectangle())
                    .onTapGesture { rename?() }
                    .help(rename == nil ? "" : "Click to rename")
                beside
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 28)
    }
}

/// Where a title and the column under it begin: this far down, and in from the
/// left of a pane so wide.
enum TitlePlace {
    static let top: CGFloat = 28
    static let column: CGFloat = 690
    /// A note set to the wide layout.
    static let wideColumn: CGFloat = 1040
    static func column(wide: Bool) -> CGFloat { wide ? wideColumn : column }
    static let margin: CGFloat = 40
    static func leading(in width: CGFloat) -> CGFloat { max(margin, (width - column) / 2) }
}

/// A scrolling page whose column stays where it is whether or not there is a
/// scroll bar. A bar that takes room beside the page would otherwise move the
/// middle, and the title with it, from a long note to a short one.
struct PageMenuArea: ViewModifier {
    let menu: (() -> AnyView)?

    func body(content: Content) -> some View {
        if let menu {
            content.contentShape(Rectangle()).contextMenu { menu() }
        } else {
            content
        }
    }
}

struct SteadyScroll<Content: View>: View {
    /// A right-click menu for the whole page. It goes on the page inside the
    /// scroll view: on the scroll view itself it covered the scroll bar.
    var menu: (() -> AnyView)? = nil
    @ViewBuilder let content: (ScrollViewProxy) -> Content
    @State private var open: CGFloat = 0     // the width left beside a scroll bar

    /// The room a scroll bar takes beside the page: none for the overlay kind.
    private var bar: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    var body: some View {
        GeometryReader { pane in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        GeometryReader { room in
                            Color.clear.onChange(of: room.size.width, initial: true) { _, width in open = width }
                        }
                        .frame(height: 0)
                        // Laid out across the whole pane; a bar covers only margin.
                        content(scroll)
                            .frame(width: pane.size.width - bar)
                            .frame(width: open > 0 ? min(open, pane.size.width - bar) : pane.size.width - bar, alignment: .leading)
                            .frame(minHeight: pane.size.height, alignment: .top)
                            .modifier(PageMenuArea(menu: menu))
                    }
                }
                // With a scroll bar that takes room, a ScrollView holding a fixed-width
                // page grows by the bar's width and the bar lands outside the window.
                .frame(width: pane.size.width, height: pane.size.height)
            }
        }
    }
}

struct PageContent: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let page: Page
    let palette: Palette
    let scroll: ScrollViewProxy

    /// What search is pointing at on this page, if anything.
    private var found: Found? { window.found.flatMap { $0.path == page.path ? $0 : nil } }

    /// The item holding the line search points at.
    private func target(in items: [Item], starts: [Int]) -> Int? {
        guard let found else { return nil }
        // A block link names its line by a hidden mark.
        if let block = found.block {
            guard let line = BlockLinks.line(of: block, in: page.body.components(separatedBy: "\n")) else { return nil }
            return starts.lastIndex { $0 <= line }
        }
        let lines = items.enumerated().flatMap { i, item in
            SearchIndex.plainLines(item.words).map { (item: i, text: $0) }
        }
        return SearchIndex.bestLine(in: lines.map(\.text), for: found.words).map { lines[$0].item }
    }

    var body: some View {
        let (items, starts) = Item.placed(for: page)
        let base = Self.base(page)
        let gathers = store.isTasksDocument(page)
        // Gathered tasks sit below the page's own, above what it has completed.
        let split = gathers ? items.lastIndex(where: \.isCompletedHeading) ?? items.count : items.count
        // A note of nothing but sub-notes lists them as a folder does.
        let listed = store.listedSubNotes(of: page.path)
        let subFolder = String(page.path.dropLast(3))
        VStack(alignment: .leading, spacing: 0) {
            TitleRow(title: Day.shownTitle(page.title), palette: palette,
                     rename: { window.showRename(page.path) }) {
                if store.dailyDay(of: page.path) != nil {
                    Button("Change Date") { window.showChangeDate(page.path) }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.link)
                }
                if page.parent == nil, store.isTemplate(page.path) {
                    Button("New Note from This") { window.showNewNote(from: page.path) }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.link)
                        .modifier(HandPointer())
                }
                if store.isArchive(page) { ArchiveButton(page: page, palette: palette) }
            } trailing: {
                if listed != nil { SortControl(folder: subFolder, palette: palette, named: false) }
            }
            .padding(.bottom, 12)
            Rectangle().fill(palette.divider.opacity(0.4)).frame(height: 1)
            if page.locked, !page.open {
                LockedNote(path: page.path, palette: palette)
            } else if page.unreadable {
                VStack(alignment: .leading, spacing: 10) {
                    Label("This note's file can't be read as text. Emerson leaves it untouched.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: palette.size)).foregroundStyle(palette.text)
                    PillButton(title: "Show in Finder", symbol: "folder", palette: palette) { window.showInFinder(page.path) }
                }
                .padding(.top, 16)
            }
            let target = target(in: items, starts: starts)
            if let listed {
                NoteList(key: subFolder, notes: listed, palette: palette,
                         marked: target.flatMap { items[$0].subPagePath }) {}
                    // A dropped file goes after the whole list.
                    .background(GeometryReader { area in
                        Color.clear.preference(key: DropFrames.self,
                                               value: [items.count - 1: area.frame(in: .named(FileDrop.space))])
                    })
            } else {
                rows(items, 0..<split, starts: starts, base: base, target: target)
            }
            if gathers {
                let groups = store.gatheredTasks(for: page)
                if !groups.isEmpty { GatheredTasks(groups: groups, palette: palette) }
                // Finished ones stay on the notes they were checked off on.
                FinishedButton(page: page, palette: palette, folderWide: true).padding(.top, 10)
            }
            if listed == nil { rows(items, split..<items.count, starts: starts, base: base, target: target) }
        }
        .frame(maxWidth: TitlePlace.column(wide: page.wide), alignment: .leading)
        .padding(.horizontal, TitlePlace.margin)
        .padding(.top, TitlePlace.top)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity)
        .textSelection(.enabled)
        .preference(key: DropGaps.self,
                    value: listed == nil ? gaps(items, starts)
                        : [DropGap(item: items.count, below: true, space: 12, spot: nil)])
        .task(id: found?.id) {
            guard let id = found?.id, let target = target(in: items, starts: starts) else { return }
            // Let the page lay itself out before scrolling it.
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let place = listed == nil ? "item-\(target)" : items[target].subPagePath ?? ""
            withAnimation { scroll.scrollTo(place, anchor: .center) }
            // The highlight is there to catch the eye, then gets out of the way.
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, window.found?.id == id { window.found = nil }
        }
    }

    static func base(_ page: Page) -> URL {
        URL(fileURLWithPath: page.url.deletingLastPathComponent().path, isDirectory: true)
    }

    /// Where a dropped file may go: above any item that isn't nested, as far
    /// as the Completed heading, or at the end of a page that has none.
    private func gaps(_ items: [Item], _ starts: [Int]) -> [DropGap] {
        let lines = page.body.components(separatedBy: "\n")
        let completed = items.lastIndex(where: \.isCompletedHeading)
        var result = items.indices
            .filter { $0 <= completed ?? $0 && !items[$0].isNested }
            .map { i in
                DropGap(item: i, below: i > 0, space: items[i].gap(after: i > 0 ? items[i - 1] : nil),
                        spot: Attachments.Spot(line: starts[i], text: lines[starts[i]]))
            }
        if completed == nil, !items.isEmpty {
            result.append(DropGap(item: items.count, below: true, space: 12, spot: nil))
        }
        return result
    }

    private func rows(_ items: [Item], _ range: Range<Int>, starts: [Int], base: URL, target: Int?) -> some View {
        ForEach(range, id: \.self) { i in
            view(for: items[i], base: base)
                // The row runs the full width, so the menu sits at its right end.
                .frame(maxWidth: .infinity, alignment: .leading)
                // Finished tasks can be cleared right from their heading.
                .overlay(alignment: .trailing) {
                    if items[i].isCompletedHeading { FinishedButton(page: page, palette: palette) }
                    if store.isArchive(page), case .block(.heading(_, let words), _, _) = items[i],
                       let day = TaskLines.archiveDay("#### " + words) {
                        ArchivedDayButton(page: page, day: day, palette: palette)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(i == target ? palette.accent.opacity(0.14) : .clear)
                    .padding(.horizontal, -10).padding(.vertical, -3))
                .id("item-\(i)")
                .contextMenu {
                    if case .block = items[i], starts.indices.contains(i) {
                        Button("Copy Link to Block") { window.copyBlockLink(page.path, line: starts[i]) }
                        Divider()
                    }
                    PageMenu(path: page.path)
                }
                .background(GeometryReader { area in
                    Color.clear.preference(key: DropFrames.self,
                                           value: [i: area.frame(in: .named(FileDrop.space))])
                })
                .padding(.top, items[i].gap(after: i > 0 ? items[i - 1] : nil))
        }
    }

    @ViewBuilder private func view(for item: Item, base: URL) -> some View {
        switch item {
        case .block(let block, let number, let task):
            BlockView(block: block, number: number, palette: palette, base: base, words: found?.words ?? [],
                      setDue: task.map { index in { window.setDue(page.path, index: index, to: $0) } },
                      schedule: { window.showCalendar(page.path, title: $0) }) {
                if let task { window.toggleTask(page.path, index: task) }
            }
        case .subPage(let path, let title):
            Button { window.openFromClick(path) } label: { PageRow(path: path, title: title, palette: palette, pins: true) }
                .buttonStyle(.plain)
                .contextMenu { PageMenu(path: path) }
                // Drag a row above or below another to change the order.
                .modifier(RowReorder(path: path, accent: palette.accent) { moved, below in
                    window.moveSubNoteRow(in: page.path, row: moved, beside: path, below: below)
                })
        case .video(let video, let title):
            VideoBlock(video: video, title: title, palette: palette)
        case .file(let file):
            PlayableFile(file: file, page: page.path, palette: palette)
        case .picture(let picture):
            PictureView(picture: picture, page: page.path, palette: palette)
        }
    }
}

/// The rest of a folder's open tasks, under the pages they live on. Checking
/// one here checks it there.
struct GatheredTasks: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let groups: [TaskGroup]
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(palette.divider).frame(height: 1).padding(.top, 22)
            Text("From other notes").font(.system(size: palette.size + 0.5, weight: .bold))
                .foregroundStyle(palette.text).padding(.top, 22)
            ForEach(groups) { group in
                source(group.page).padding(.top, 18).padding(.bottom, 6)
                let base = PageContent.base(group.page)
                let outermost = group.tasks.map(\.indent).min() ?? 0
                ForEach(group.tasks, id: \.index) { task in
                    BlockView(block: .task(level: (task.indent - outermost) / 2, done: false, text: task.text),
                              number: nil, palette: palette, base: base, due: task.due,
                              setDue: { window.setDue(group.page.path, index: task.index, to: $0) },
                              schedule: { window.showCalendar(group.page.path, title: $0) }) {
                        window.toggleTask(group.page.path, index: task.index)
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func source(_ page: Page) -> some View {
        Button { window.openFromClick(page.path) } label: {
            HStack(spacing: 8) {
                Text(page.title).fontWeight(.semibold).foregroundStyle(palette.link)
                Text(store.context(of: page)).foregroundStyle(palette.secondary)
            }
            .font(.system(size: palette.size - 2))
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { PageMenu(path: page.path) }
    }
}

/// Archive or delete the finished tasks on a note, or on every note a Tasks
/// note gathers from. Each is undone with ⌘Z.
struct FinishedMenu: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let page: Page

    /// Where the tasks are taken from, and the folder an archive goes in.
    private var places: (paths: [String], folder: String, where: String) {
        if store.isTasksDocument(page) {
            return (store.pagesWithCompleted(in: page).map(\.path), PageMover.parent(page.path), "in This Folder")
        }
        return ([page.path], PageMover.parent(page.path), "")
    }

    var body: some View {
        if store.isArchive(page) {
            ArchiveMenu(page: page)
        } else {
            clearing
        }
    }

    @ViewBuilder private var clearing: some View {
        let places = places
        let count = places.paths.reduce(0) { $0 + TaskLines.completedCount((store.pages[$1]?.body ?? "").components(separatedBy: "\n")) }
        let tail = places.where.isEmpty ? "" : " " + places.where
        Button("Archive Completed Tasks\(tail)") { window.clearCompleted(places.paths, archive: true, folder: places.folder) }
            .disabled(count == 0)
        Button("Delete Completed Tasks\(tail)") { window.clearCompleted(places.paths, archive: false, folder: places.folder) }
            .disabled(count == 0)
        let sweeping = store.isTasksDocument(page)
            ? store.pagesWithUnswept().filter { $0.path.hasPrefix(places.folder + "/") }.map(\.path) : [page.path]
        let strays = sweeping.reduce(0) { $0 + TaskLines.unsweptCount((store.pages[$1]?.body ?? "").components(separatedBy: "\n")) }
        Button("Move Finished Tasks to Completed\(tail)") { window.sweepFinished(sweeping) }
            .disabled(strays == 0)
    }
}

/// Deleting archived tasks from the Archived Tasks note, by age or all.
struct ArchiveMenu: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let page: Page

    var body: some View {
        let old = { (days: Int) in
            let cutoff = Day.adding(-days, to: Day.today)
            return store.archivedCount(page) { $0 < cutoff }
        }
        Button("Delete Archived Tasks Older Than 30 Days") { window.deleteArchived(page.path, olderThan: 30) }
            .disabled(old(30) == 0)
        Button("Delete Archived Tasks Older Than 90 Days") { window.deleteArchived(page.path, olderThan: 90) }
            .disabled(old(90) == 0)
        Button("Delete All Archived Tasks") { window.deleteArchived(page.path) }
            .disabled(store.archivedCount(page) == 0)
    }
}

/// A small menu at the top of the Archived Tasks note, and by each day's
/// heading in it.
struct ArchiveButton: View {
    @EnvironmentObject var store: NoteStore
    let page: Page
    let palette: Palette

    var body: some View {
        let count = store.archivedCount(page)
        if count > 0 {
            Menu {
                ArchiveMenu(page: page)
            } label: {
                Text("Clear Archive\u{2026}").font(.system(size: 12, weight: .medium)).foregroundStyle(palette.link)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }
}

/// Beside one archived day's heading: delete that day's tasks.
struct ArchivedDayButton: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let page: Page
    let day: String
    let palette: Palette

    var body: some View {
        let count = store.archivedCount(page) { $0 == day }
        if count > 0 {
            Button("Delete \(count == 1 ? "It" : "These \(count)")\u{2026}") { window.deleteArchived(page.path, day: day) }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.link)
        }
    }
}

/// A small menu by a Completed heading, or under a Tasks note's gathered
/// tasks: how many are waiting, and archive or delete them.
struct FinishedButton: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let page: Page
    let palette: Palette
    var folderWide = false

    var body: some View {
        let paths = folderWide ? store.pagesWithCompleted(in: page).map(\.path) : [page.path]
        let count = paths.reduce(0) { $0 + TaskLines.completedCount((store.pages[$1]?.body ?? "").components(separatedBy: "\n")) }
        if count > 0 {
            Menu {
                Button("Archive \(count == 1 ? "It" : "Them")") {
                    window.clearCompleted(paths, archive: true, folder: PageMover.parent(page.path))
                }
                Button("Delete \(count == 1 ? "It" : "Them")") {
                    window.clearCompleted(paths, archive: false, folder: PageMover.parent(page.path))
                }
            } label: {
                Text(folderWide ? "\(count) completed in this folder\u{2026}" : "Clear \(count) completed\u{2026}")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.link)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }
}

/// The right-click choices for a page, wherever it is listed.
struct PageMenu: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    @Environment(\.openWindow) private var openWindow
    let path: String

    var body: some View {
        Button("Open") { window.open(path) }
        Button("Edit") { window.edit(path) }
        Button("Open in New Tab") { window.open(path, newTab: true) }
        Button("Open in New Window") { openWindow(id: "page", value: path) }
        Button("Copy Link to Note") { window.copyNoteLink(path) }
        Button("Show in Finder") { window.showInFinder(path) }
        Button("Earlier Versions…") { window.open(path); window.showVersions(path) }
        if store.pages[path]?.parent == nil, store.isTemplate(path) {
            Button("New Note from This Template…") { window.showNewNote(from: path) }
        }
        Divider()
        Button(store.pages[path]?.starred == true ? "Remove Star" : "Star") { window.toggleStar(path) }
        if store.canPin(path) { Button(store.pages[path]?.pinned == true ? "Unpin" : "Pin to Top") { window.togglePin(path) } }
        Button("Move to…") { window.showMove(path) }
        Button("Add Sub-note…") { window.open(path); window.showNewSubPage(path) }
        if let page = store.pages[path] {
            Menu("Font") {
                Button { window.setFont(path, nil) } label: {
                    if page.font == nil { Label("Default (\(NoteFont.preferred.label))", systemImage: "checkmark") } else { Text("Default (\(NoteFont.preferred.label))") }
                }
                ForEach(NoteFont.allCases) { font in
                    Button { window.setFont(path, font) } label: {
                        if page.font == font { Label(font.label, systemImage: "checkmark") } else { Text(font.label) }
                    }
                }
            }
            Menu("Width") {
                let preferred = UserDefaults.standard.bool(forKey: Page.defaultWideKey)
                Button { window.setWide(path, nil) } label: {
                    let name = "Default (\(preferred ? "Wide" : "Usual"))"
                    if page.wideChoice == nil { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
                Button { window.setWide(path, false) } label: {
                    if page.wideChoice == false { Label("Usual", systemImage: "checkmark") } else { Text("Usual") }
                }
                Button { window.setWide(path, true) } label: {
                    if page.wideChoice == true { Label("Wide", systemImage: "checkmark") } else { Text("Wide") }
                }
            }
            FinishedMenu(page: page)
        }
        if let page = store.pages[path] {
            if !page.locked {
                Button("Make Private…") { window.showLock(path) }
            } else if page.open {
                Button("Lock Now") { window.lockAgain(path) }
                Button("Remove the Lock") { window.removeLock(path) }
            } else {
                Button("Unlock…") { window.showUnlock(path) }
            }
        }
        if store.dailyDay(of: path) == nil {
            Button("Rename…") { window.showRename(path) }
        }
        Divider()
        Button("Share…") { window.open(path); window.showShare(path) }
        Button("Add to Calendar…") { window.showCalendar(path) }
        Button("Attach File…") { window.chooseFiles(for: path, linking: false) }
        Button("Link to Original File…") { window.chooseFiles(for: path, linking: true) }
        if store.dailyDay(of: path) != nil {
            Button("Change Date…") { window.showChangeDate(path) }
        }
        Divider()
        Button("Delete", role: .destructive) { window.delete(path) }
    }
}
