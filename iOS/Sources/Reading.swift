import QuickLook
import SwiftUI

/// Words with their markdown styling and links.
enum Inline {
    static func styled(_ words: String, _ palette: Palette, folder: String) -> AttributedString {
        let plain = words.replacingOccurrences(of: #"[ \t]*<!--.*?-->"#, with: "", options: .regularExpression)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var result = (try? AttributedString(markdown: plain, options: options,
                                            baseURL: URL(fileURLWithPath: folder, isDirectory: true)))
            ?? AttributedString(plain)
        for run in result.runs {
            guard let url = run.link else { continue }
            let note = url.isFileURL && url.pathExtension.lowercased() == "md"
            let missing = note && !FileManager.default.fileExists(atPath: url.path)
            result[run.range].foregroundColor = missing ? palette.secondary : palette.link
            // Web links are underlined; links to notes are not.
            if !note { result[run.range].underlineStyle = .single }
        }
        return result
    }
}

/// What a note is made of, in order (as the Mac's page view splits it).
enum Piece {
    case block(CraftMarkdown.Block, number: Int?, task: Int?)
    case subNote(path: String, title: String)
    case video(Media.Video, title: String?)
    case file(Media.File)
    case picture(Media.Picture)

    static func list(for page: Page) -> [Piece] {
        var pieces: [Piece] = []
        var text: [String] = []
        var tasks = 0
        let folder = PageMover.parent(page.path)
        func flush() {
            let blocks = CraftMarkdown.parse(text.joined(separator: "\n"))
            for (block, number) in zip(blocks, CraftMarkdown.numbering(for: blocks)) {
                var task: Int?
                if case .task = block { task = tasks; tasks += 1 }
                pieces.append(.block(block, number: number, task: task))
            }
            text = []
        }
        let card = try! NSRegularExpression(pattern: #"^\[(.*)\]\(([^)\s]+\.md)\)$"#)
        let lines = page.body.components(separatedBy: "\n")
        let code = TaskLines.codeLines(lines)
        for (i, line) in lines.enumerated() {
            let ns = line as NSString
            if !code.contains(i) {
                if let picture = Media.picture(line, page: page.path) {
                    flush()
                    pieces.append(.picture(picture))
                    continue
                }
                if let link = Media.singleLink(line) {
                    if let url = URL(string: link.target), let video = Media.video(at: url) {
                        flush()
                        pieces.append(.video(video, title: link.title.flatMap { $0 == link.target ? nil : $0 }))
                        continue
                    }
                    if let file = Media.file(link, page: page.path) {
                        flush()
                        pieces.append(.file(file))
                        continue
                    }
                }
                if let m = card.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let link = ns.substring(with: m.range(at: 2))
                    let target = link.removingPercentEncoding ?? link
                    if target.hasPrefix(page.baseName + "/") {
                        flush()
                        let title = ns.substring(with: m.range(at: 1))
                            .replacingOccurrences(of: "\\[", with: "[").replacingOccurrences(of: "\\]", with: "]")
                        pieces.append(.subNote(path: folder + "/" + target, title: title))
                        continue
                    }
                }
            }
            text.append(line)
        }
        flush()
        return pieces
    }

    var words: String {
        switch self {
        case .subNote(_, let title): return title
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

    private enum Kind { case text, list, heading, divider, page }

    private var kind: Kind {
        switch self {
        case .subNote: .page
        case .video, .file, .picture: .text
        case .block(let block, _, _):
            switch block {
            case .bullet, .numbered, .task, .toggle: .list
            case .heading: .heading
            case .divider: .divider
            default: .text
            }
        }
    }

    /// Space above this piece, which depends on what comes before it.
    func gap(after previous: Piece?) -> CGFloat {
        guard let before = previous?.kind else { return 0 }
        switch (before, kind) {
        case (.page, .page): return 6
        case (_, .divider), (.divider, _): return 22
        case (_, .heading): return 26
        case (.heading, _): return 10
        case (.list, .list): return 2
        default: return 14
        }
    }
}

/// A note's words and rows, as read.
struct PageBody: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let page: Page
    /// The piece search is pointing at.
    var marked: Int?
    @State private var preview: URL?

    static func id(_ path: String, _ piece: Int) -> String { "\(path)#\(piece)" }

    /// The piece holding the line that best matches these words.
    static func target(_ words: String, in page: Page) -> Int? {
        let lines = Piece.list(for: page).enumerated().flatMap { i, piece in
            SearchIndex.plainLines(piece.words).map { (piece: i, text: $0) }
        }
        return SearchIndex.bestLine(in: lines.map(\.text), for: SearchIndex.words(words)).map { lines[$0].piece }
    }

    var body: some View {
        let palette = look.palette
        // A note of nothing but sub-notes lists them as a folder does.
        let listed = store.listedSubNotes(of: page.path)
        VStack(alignment: .leading, spacing: 0) {
            if let listed {
                let folder = String(page.path.dropLast(3))
                SortControl(folder: folder).padding(.leading, -12).padding(.bottom, 6)
                let order = store.order(in: folder)
                ForEach(listed) { NoteRow(page: $0, date: NoteRow.date($0, order)) }
            } else {
                let pieces = Piece.list(for: page)
                ForEach(Array(pieces.enumerated()), id: \.offset) { i, piece in
                    view(piece)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.accent.opacity(marked == i ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .padding(.top, piece.gap(after: i > 0 ? pieces[i - 1] : nil))
                        .id(Self.id(page.path, i))
                }
            }
            if store.isTasksDocument(page) { gathered }
        }
        .fontDesign(page.shownFont.design)
        .quickLookPreview($preview)
    }

    /// The open tasks from the rest of a Tasks note's folder.
    @ViewBuilder private var gathered: some View {
        ForEach(store.gatheredTasks(for: page)) { group in
            GroupLabel(words: group.page.title)
            ForEach(group.tasks, id: \.index) { task in
                TaskRow(path: group.page.path, index: task.index, text: task.text, due: task.due)
            }
        }
    }

    @ViewBuilder private func view(_ piece: Piece) -> some View {
        let palette = look.palette
        switch piece {
        case .subNote(let path, let title):
            if let sub = store.pages[path] {
                NoteRow(page: sub, title: title)
                    .padding(.vertical, -4)
                    // Hold a row and drop it above or below another to change the order.
                    .modifier(RowReorder(path: path, accent: palette.accent) { moved, below in
                        nav.attempt { try store.moveSubNoteRow(page.path, row: moved, beside: path, below: below) }
                    })
            } else {
                Label("\(title) (missing)", systemImage: "doc").foregroundStyle(palette.secondary)
            }
        case .video(let video, let title):
            VideoPlayerBlock(video: video, title: title)
        case .file(let file):
            Button { preview = file.url } label: {
                HStack(spacing: 14) {
                    PageIcon(symbol: "paperclip")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name).font(Typo.body.weight(.semibold)).foregroundStyle(palette.text)
                        Text(file.linked ? "Linked to the original" : "Attached file")
                            .font(Typo.subheadline).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case .picture(let picture):
            if let image = UIImage(contentsOfFile: picture.url.path) {
                Button { preview = picture.url } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .frame(maxWidth: image.size.width, maxHeight: CGFloat(Media.tallest), alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(picture.name)
            } else {
                Label("The picture “\(picture.name)” is missing", systemImage: "photo").foregroundStyle(palette.secondary)
            }
        case .block(let block, let number, let task):
            BlockView(block: block, number: number, task: task, path: page.path)
        }
    }
}

struct BlockView: View {
    @EnvironmentObject var look: Look
    let block: CraftMarkdown.Block
    var number: Int?
    var task: Int?
    let path: String
    @ScaledMetric(relativeTo: .body) private var step = 24.0

    var body: some View {
        let palette = look.palette
        switch block {
        case .paragraph(let text):
            words(text)
        case .heading(let level, let text):
            words(text)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : level == 3 ? .headline : .subheadline.bold())
                .accessibilityAddTraits(.isHeader)
        case .bullet(let level, let text):
            item(level, text) { Circle().fill(palette.text.opacity(0.75)).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 } }
        case .toggle(let level, let text):
            item(level, text) { Image(systemName: "chevron.right").font(Typo.footnote).foregroundStyle(palette.secondary) }
        case .numbered(let level, let text):
            item(level, text) { Text("\(number ?? 1).").font(Typo.body.monospacedDigit()).foregroundStyle(palette.secondary) }
        case .task(let level, let done, let text):
            let lines = text.components(separatedBy: "\n")
            let (rest, origin) = TaskLines.splitOrigin(lines[0])
            let (words, due) = TaskLines.splitDue(rest)
            TaskRow(path: path, index: task ?? 0, text: words,
                    more: lines.dropFirst().map { "\n" + $0 }.joined(), origin: origin,
                    done: done, due: due, source: false)
                .padding(.vertical, -4)
                .padding(.leading, CGFloat(level) * step)
        case .quote(let text):
            words(text)
                .padding(.leading, 16)
                .overlay(alignment: .leading) { Capsule().fill(palette.accent).frame(width: 3) }
        case .callout(_, let text):
            let inner = CraftMarkdown.inside(callout: text)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(zip(inner, CraftMarkdown.numbering(for: inner)).enumerated()), id: \.offset) { i, pair in
                    // Items of one list sit close; anything else gets air.
                    AnyView(BlockView(block: pair.0, number: pair.1, path: path))
                        .padding(.top, i == 0 || Self.isItem(pair.0) && Self.isItem(inner[i - 1]) ? 0 : 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(palette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        case .divider:
            Rectangle().fill(palette.divider).frame(height: 1)
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(Typo.callout.monospaced()).foregroundStyle(palette.text).padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.faint, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private static func isItem(_ block: CraftMarkdown.Block) -> Bool {
        switch block {
        case .bullet, .numbered, .task, .toggle: true
        default: false
        }
    }

    private func words(_ text: String) -> some View {
        Text(Inline.styled(text, look.palette, folder: PageMover.parent(path)))
            .foregroundStyle(look.palette.text)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func item<Mark: View>(_ level: Int, _ text: String, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            mark().frame(width: step + 1, alignment: .leading).padding(.leading, 5)
            words(text)
        }
        .padding(.leading, CGFloat(level) * step)
        .padding(.vertical, 3)
    }
}
