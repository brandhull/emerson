import Foundation

/// What the editor needs to know about each line of a page's markdown: what it
/// is, which characters are markdown marks, and which words they style. All
/// ranges count UTF-16 units, as the text view does.
enum Markup {
    enum Card: Equatable {
        case page(title: String, path: String)
        case file(Media.File)
        case video(Media.Video, title: String?)
    }

    enum Kind: Equatable {
        case blank, paragraph, quote, divider, codeFence, code
        case heading(Int)
        case bullet, toggle
        case numbered(Int)
        case task(done: Bool)
        case card(Card)
        case picture(Media.Picture)

        var isListItem: Bool {
            switch self {
            case .bullet, .toggle, .numbered, .task: true
            default: false
            }
        }
    }

    enum Style: Equatable { case bold, italic, code, strike, link(String) }

    struct Span: Equatable {
        var range: NSRange
        var style: Style
    }

    struct Line: Equatable {
        var range: NSRange              // without its newline
        var kind: Kind
        var level = 0                   // list indent, 0 to 5
        var marker: NSRange?            // leading marks, shown only while editing the line
        var marks: [NSRange] = []       // marks inside the line, likewise
        var comments: [NSRange] = []    // hidden notes, never shown
        var spans: [Span] = []
        var due: String?
        var continuing: Kind?           // the list item this indented line belongs to
        var callout: Int?               // in a callout: the number of its first line
        var listed = false              // a picture that is a list item's whole content

        /// Whether anything is there to read after the leading marks.
        func isEmpty(in text: NSString) -> Bool {
            var start = marker.map(NSMaxRange) ?? range.location
            while start < NSMaxRange(range) {
                if let comment = comments.first(where: { NSLocationInRange(start, $0) }) {
                    start = NSMaxRange(comment)
                } else if text.substring(with: NSRange(location: start, length: 1))
                            .trimmingCharacters(in: .whitespaces).isEmpty {
                    start += 1
                } else {
                    return false
                }
            }
            return true
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static let comment = regex(#"[ \t]*<!--.*?-->"#)
    private static let heading = regex(#"^[ \t]*(#{1,4})[ \t]+"#)
    private static let divider = regex(#"^[ \t]*(\*{3,}|-{3,}|_{3,})[ \t]*$"#)
    private static let task = regex(#"^([ \t]*)[-*][ \t]+\[([ xX])\][ \t]"#)
    private static let bullet = regex(#"^([ \t]*)[-*][ \t]+"#)
    private static let toggle = regex(#"^([ \t]*)\+[ \t]+"#)
    private static let numbered = regex(#"^([ \t]*)(\d{1,6})[.)][ \t]+"#)
    private static let quote = regex(#"^[ \t]*>[ \t]?"#)
    private static let calloutTag = regex(CraftMarkdown.calloutTag)
    private static let codeSpan = regex(#"`([^`\n]+)`"#)
    private static let link = regex(#"\[((?:\\.|[^\]\\\n])*)\]\(([^)\s]+)\)"#)
    private static let bold = regex(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = regex(#"(?<![\*\w\\])(\*)(?=[^\s\*])(.+?)(?<=[^\s\*\\])\*(?![\*\w])|(?<![\w\\])(_)(?=[^\s_])(.+?)(?<=[^\s_\\])_(?!\w)"#)
    private static let strike = regex(#"(~~)(?=\S)(.+?)(?<=\S)~~"#)

    /// The lines of `source`, the body of the page at `path`.
    static func lines(_ source: String, page path: String) -> [Line] {
        let text = source as NSString
        let folder = (path as NSString).deletingLastPathComponent
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var result: [Line] = []
        var inCode = false
        var callout: Int?
        var start = 0
        repeat {
            let end = text.range(of: "\n", range: NSRange(location: start, length: text.length - start))
            let stop = end.location == NSNotFound ? text.length : end.location
            let range = NSRange(location: start, length: stop - start)
            let words = text.substring(with: range)
            if words.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                result.append(Line(range: range, kind: .codeFence))
                inCode.toggle()
                callout = nil
            } else if inCode {
                result.append(Line(range: range, kind: .code))
            } else {
                // How many characters mark this line as part of a callout.
                var lead = 0
                let whole = NSRange(location: 0, length: range.length)
                if let mark = quote.firstMatch(in: words, range: whole) {
                    if callout != nil {
                        lead = mark.range.length
                    } else if result.last?.kind != .quote,
                              let tag = calloutTag.firstMatch(in: words, range: whole) {
                        callout = result.count
                        lead = tag.range.length
                    }
                } else {
                    callout = nil
                }
                let inner = (words as NSString).substring(from: lead)
                let place = NSRange(location: range.location + lead, length: range.length - lead)
                var next = line(inner, at: place, folder: folder, base: base, path: path, boxed: callout != nil)
                // An indented plain line under a list item is more of that item.
                let space = inner.prefix { $0 == " " || $0 == "\t" }.utf16.count
                if space > 0, next.kind == .paragraph || next.kind == .blank, let above = result.last,
                   above.callout == callout,
                   let item = above.continuing ?? (above.kind.isListItem ? above.kind : nil) {
                    next.kind = .paragraph
                    next.continuing = item
                    next.level = above.level
                    next.marker = NSRange(location: place.location, length: space)
                }
                if callout != nil {
                    // The callout's marks and the line's own are hidden together.
                    next.range = range
                    next.callout = callout
                    next.marker = NSRange(location: range.location,
                                          length: next.marker.map { NSMaxRange($0) - range.location } ?? lead)
                }
                result.append(next)
            }
            if end.location == NSNotFound { break }
            start = stop + 1
        } while true
        return result
    }

    /// `boxed` is for a line inside a callout, where a link stays a link and a
    /// task box is only words.
    private static func line(_ words: String, at range: NSRange, folder: String, base: String, path: String,
                             boxed: Bool) -> Line {
        let text = words as NSString
        let whole = NSRange(location: 0, length: text.length)
        let shift = { (r: NSRange) in NSRange(location: r.location + range.location, length: r.length) }
        var result = Line(range: range, kind: .paragraph)
        result.comments = comment.matches(in: words, range: whole).map { shift($0.range) }
        result.due = TaskLines.splitDue(words).due
        if words.trimmingCharacters(in: .whitespaces).isEmpty {
            result.kind = .blank
            return result
        }
        if let picture = Media.picture(words, page: path) {
            result.kind = .picture(picture)
            return result
        }
        // A list item holding only a picture: its marks hide, the picture stands in.
        if let listed = Media.listedPicture(words, page: path) {
            result.kind = .picture(listed.picture)
            result.listed = true
            result.level = listed.picture.indent - 1
            result.marker = shift(NSRange(location: 0, length: listed.marker))
            return result
        }
        if !boxed, let link = Media.singleLink(words) {
            if let url = URL(string: link.target), let video = Media.video(at: url) {
                result.kind = .card(.video(video, title: link.title.flatMap { $0 == link.target ? nil : $0 }))
                return result
            }
            if let file = Media.file(link, page: path) {
                result.kind = .card(.file(file))
                return result
            }
            if let title = link.title, let target = PageMover.cardTarget(words), target.hasPrefix(base + "/") {
                result.kind = .card(.page(title: title, path: PageMover.normalized(folder + "/" + target)))
                return result
            }
        }

        var content = 0     // where the words begin
        func match(_ pattern: NSRegularExpression) -> NSTextCheckingResult? {
            pattern.firstMatch(in: words, range: whole)
        }
        func marked(_ m: NSTextCheckingResult, _ kind: Kind, indented: Bool = false) {
            result.kind = kind
            result.marker = shift(m.range)
            content = NSMaxRange(m.range)
            if indented {
                let space = text.substring(with: m.range(at: 1))
                result.level = min(5, space.filter { $0 == " " }.count / 2 + space.filter { $0 == "\t" }.count)
            }
        }
        if match(divider) != nil {
            result.kind = .divider
            return result
        }
        if let m = match(heading) { marked(m, .heading(m.range(at: 1).length)) }
        else if !boxed, let m = match(task) { marked(m, .task(done: text.substring(with: m.range(at: 2)) != " "), indented: true) }
        else if let m = match(bullet) { marked(m, .bullet, indented: true) }
        else if let m = match(toggle) { marked(m, .toggle, indented: true) }
        else if let m = match(numbered) { marked(m, .numbered(Int(text.substring(with: m.range(at: 2))) ?? 1), indented: true) }
        else if let m = match(quote) { marked(m, .quote) }

        // Styles inside the line. Code and comments are taken first, and what
        // they cover is blanked so nothing inside them counts as a mark.
        let blanked = NSMutableString(string: words)
        func blank(_ r: NSRange) {
            blanked.replaceCharacters(in: r, with: String(repeating: "\u{1}", count: r.length))
        }
        if content > 0 { blank(NSRange(location: 0, length: content)) }
        for c in comment.matches(in: words, range: whole) { blank(c.range) }
        func each(_ pattern: NSRegularExpression, _ body: (NSTextCheckingResult) -> Void) {
            pattern.matches(in: blanked as String, range: whole).forEach(body)
        }
        /// A pair of marks around words: hide the marks, style the words.
        func paired(_ whole: NSRange, _ inner: NSRange, _ style: Style) {
            result.marks.append(shift(NSRange(location: whole.location, length: inner.location - whole.location)))
            result.marks.append(shift(NSRange(location: NSMaxRange(inner), length: NSMaxRange(whole) - NSMaxRange(inner))))
            result.spans.append(Span(range: shift(inner), style: style))
        }
        each(codeSpan) { m in
            paired(m.range, m.range(at: 1), .code)
            blank(m.range)
        }
        each(link) { m in
            paired(m.range, m.range(at: 1), .link(text.substring(with: m.range(at: 2))))
            // The address is not words; the label still is.
            blank(NSRange(location: NSMaxRange(m.range(at: 1)), length: NSMaxRange(m.range) - NSMaxRange(m.range(at: 1))))
            blank(NSRange(location: m.range.location, length: 1))
        }
        each(bold) { m in
            paired(m.range, m.range(at: 2), .bold)
            blank(m.range(at: 1))
            blank(NSRange(location: NSMaxRange(m.range(at: 2)), length: m.range(at: 1).length))
        }
        each(italic) { m in
            let inner = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 4)
            paired(m.range, inner, .italic)
        }
        each(strike) { m in paired(m.range, m.range(at: 2), .strike) }
        result.marks.sort { $0.location < $1.location }
        return result
    }
}
