import Foundation

/// What the menu over selected text does: marks around words, and what whole
/// lines are. All plain changes to the markdown.
enum Format {
    enum Words: CaseIterable { case bold, italic, strike, code }

    enum Block: Equatable {
        case plain, bullet, numbered, task, quote, callout
        case heading(Int)
    }

    /// How the selection stands, for the menu to show.
    struct State: Equatable {
        var words: Set<Words> = []      // on all of it
        var linked = false
        var block: Block?               // what every line is, if they agree
        var boxed = false               // all of it in a callout
        var canMark = false             // there are words to put marks around
        var canLink = false
        var holdsTask = false           // quotes and callouts can't take tasks
    }

    // MARK: Finding

    /// The numbers of the lines the selection touches. One ending where a line
    /// begins does not reach into it.
    private static func touched(_ selection: NSRange, _ lines: [Markup.Line]) -> ClosedRange<Int>? {
        guard let first = lines.firstIndex(where: { selection.location <= NSMaxRange($0.range) }) else { return nil }
        let end = NSMaxRange(selection) - (selection.length > 0 ? 1 : 0)
        let last = lines.firstIndex { end <= NSMaxRange($0.range) } ?? lines.count - 1
        return first...max(first, last)
    }

    /// Whether a line holds words that can be formatted.
    private static func holdsWords(_ line: Markup.Line) -> Bool {
        switch line.kind {
        case .code, .codeFence, .card, .picture, .divider: false
        default: true
        }
    }

    /// The selected words of each line: past its marks, short of its hidden
    /// notes, and without spaces at either end.
    private static func pieces(_ text: NSString, _ selection: NSRange, _ lines: [Markup.Line]) -> [(line: Int, range: NSRange)] {
        guard selection.length > 0, let rows = touched(selection, lines) else { return [] }
        return rows.compactMap { i in
            let line = lines[i]
            guard holdsWords(line) else { return nil }
            var start = max(selection.location, line.marker.map(NSMaxRange) ?? line.range.location)
            var end = min(NSMaxRange(selection), line.comments.first?.location ?? NSMaxRange(line.range))
            func space(_ at: Int) -> Bool { [32, 9].contains(text.character(at: at)) }
            while start < end, space(start) { start += 1 }
            while end > start, space(end - 1) { end -= 1 }
            return end > start ? (i, NSRange(location: start, length: end - start)) : nil
        }
    }

    private static func matches(_ style: Markup.Style, _ words: Words) -> Bool {
        switch (style, words) {
        case (.bold, .bold), (.italic, .italic), (.strike, .strike), (.code, .code): true
        default: false
        }
    }

    /// A styled stretch of a line, with the marks on either side of it.
    private struct Marked {
        var style: Markup.Style
        var open: NSRange
        var close: NSRange
        var whole: NSRange { NSUnionRange(open, close) }
    }

    private static func marked(_ line: Markup.Line) -> [Marked] {
        line.spans.compactMap { span in
            guard let open = line.marks.first(where: { NSMaxRange($0) == span.range.location }),
                  let close = line.marks.first(where: { $0.location == NSMaxRange(span.range) }) else { return nil }
            return Marked(style: span.style, open: open, close: close)
        }
    }

    private static func contains(_ outer: NSRange, _ inner: NSRange) -> Bool {
        outer.location <= inner.location && NSMaxRange(outer) >= NSMaxRange(inner)
    }

    private static func isLink(_ style: Markup.Style) -> Bool {
        if case .link = style { true } else { false }
    }

    /// What a line is, as the menu names it.
    private static func block(of line: Markup.Line) -> Block {
        switch line.kind {
        case .heading(let level): .heading(level)
        case .bullet, .toggle: .bullet
        case .numbered: .numbered
        case .task: .task
        case .quote: .quote
        default: .plain
        }
    }

    /// The lines whose kind can be changed: not blank, not code or a row for a
    /// page or file, not the line that opens a callout without words of its
    /// own, and not more of the item above.
    private static func changeable(_ rows: ClosedRange<Int>, _ lines: [Markup.Line], _ text: NSString) -> [Int] {
        rows.filter { i in
            let line = lines[i]
            guard holdsWords(line), line.kind != .blank, line.continuing == nil else { return false }
            return !(line.callout == i && line.isEmpty(in: text))
        }
    }

    static func state(_ text: String, _ selection: NSRange, page path: String) -> State? {
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        guard selection.length > 0, let rows = touched(selection, lines) else { return nil }
        let words = pieces(source, selection, lines)
        let targets = changeable(rows, lines, source)
        guard !words.isEmpty || !targets.isEmpty else { return nil }
        var state = State()
        state.canMark = !words.isEmpty
        if state.canMark {
            let covered = { (style: (Markup.Style) -> Bool) in
                words.allSatisfy { piece in
                    marked(lines[piece.line]).contains { style($0.style) && contains($0.whole, piece.range) }
                }
            }
            state.words = Set(Words.allCases.filter { kind in covered { matches($0, kind) } })
            state.linked = covered(isLink)
        }
        state.canLink = words.count == 1
        let kinds = targets.map { block(of: lines[$0]) }
        if let first = kinds.first, kinds.allSatisfy({ $0 == first }) { state.block = first }
        state.boxed = !targets.isEmpty && targets.allSatisfy { lines[$0].callout != nil }
        state.holdsTask = targets.contains { if case .task = lines[$0].kind { true } else { false } }
        return state
    }

    // MARK: Marks around words

    /// Characters taken out of and put into a text, applied together.
    private struct Changes {
        var removed = IndexSet()
        var opening: [Int: String] = [:]
        var closing: [Int: String] = [:]

        mutating func remove(_ range: NSRange) { removed.insert(integersIn: range.location..<NSMaxRange(range)) }

        /// The edit these make, selecting what was between `from` and `to`.
        func edit(_ text: NSString, in region: NSRange, selecting from: Int, to: Int) -> Typing.Edit {
            let clamp = { min(max($0, region.location), NSMaxRange(region)) }
            let (from, to) = (clamp(from), clamp(to))
            // Copied in runs between the places that matter, so characters made
            // of two halves stay whole.
            var cuts: Set<Int> = [region.location, NSMaxRange(region), from, to]
            cuts.formUnion(opening.keys)
            cuts.formUnion(closing.keys)
            for run in removed.rangeView { cuts.formUnion([run.lowerBound, run.upperBound]) }
            let places = cuts.sorted()
            let result = NSMutableString()
            var start = region.location, end = region.location
            for (n, place) in places.enumerated() {
                if place == to { end = region.location + result.length }
                result.append(closing[place] ?? "")
                result.append(opening[place] ?? "")
                if place == from { start = region.location + result.length }
                if n + 1 < places.count, !removed.contains(place) {
                    result.append(text.substring(with: NSRange(location: place, length: places[n + 1] - place)))
                }
            }
            return Typing.Edit(range: region, text: result as String,
                               selection: NSRange(location: start, length: max(end - start, 0)))
        }
    }

    /// Puts a style on the selected words, or takes it off if all of them have
    /// it already. Each line gets its own marks.
    static func toggle(_ kind: Words, _ text: String, _ selection: NSRange, page path: String) -> Typing.Edit? {
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        var words = pieces(source, selection, lines)
        guard let first = words.first, let last = words.last else { return nil }
        let region = NSUnionRange(lines[first.line].range, lines[last.line].range)
        var changes = Changes()

        let covering = words.map { piece in
            marked(lines[piece.line]).first { matches($0.style, kind) && contains($0.whole, piece.range) }
        }
        if covering.allSatisfy({ $0 != nil }) {
            for span in covering.compactMap({ $0 }) {
                changes.remove(span.open)
                changes.remove(span.close)
            }
            return changes.edit(source, in: region, selecting: selection.location, to: NSMaxRange(selection))
        }

        for (n, piece) in words.enumerated() where covering[n] == nil {
            var range = piece.range
            let spans = marked(lines[piece.line])
            // Take in the whole of anything the selection cuts across.
            var grew = true
            while grew {
                grew = false
                for span in spans where NSIntersectionRange(span.whole, range).length > 0 {
                    let inside = NSRange(location: NSMaxRange(span.open),
                                         length: span.close.location - NSMaxRange(span.open))
                    if contains(inside, range) || contains(range, span.whole) { continue }
                    range = NSUnionRange(range, span.whole)
                    grew = true
                }
            }
            // The same style within it becomes part of the one around it.
            for span in spans where matches(span.style, kind) && contains(range, span.whole) {
                changes.remove(span.open)
                changes.remove(span.close)
            }
            let mark = mark(kind, around: range, in: source)
            changes.opening[range.location] = mark
            changes.closing[NSMaxRange(range)] = mark
            words[n].range = range
        }
        return changes.edit(source, in: region, selecting: words[0].range.location,
                            to: NSMaxRange(words[words.count - 1].range))
    }

    /// Bold and slant use underscores beside a star, so the two don't run
    /// together into something else.
    private static func mark(_ kind: Words, around range: NSRange, in text: NSString) -> String {
        let beside = [range.location - 1, NSMaxRange(range)].contains {
            $0 >= 0 && $0 < text.length && text.character(at: $0) == 42     // "*"
        }
        return switch kind {
        case .bold: beside ? "__" : "**"
        case .italic: beside ? "_" : "*"
        case .strike: "~~"
        case .code: "`"
        }
    }

    // MARK: Links

    /// Makes the selected words a link, or points an existing one elsewhere.
    static func link(_ address: String, _ text: String, _ selection: NSRange, page path: String) -> Typing.Edit? {
        var target = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // A whole markdown link, such as one copied for a block, gives its address.
        if let whole = target.range(of: #"^!?\[.*\]\((\S+?)\)$"#, options: .regularExpression),
           let inner = target[whole].range(of: #"(?<=\]\()\S+?(?=\)$)"#, options: .regularExpression) {
            target = String(target[whole][inner])
        }
        guard !target.isEmpty else { return nil }
        if target.hasPrefix("www.") { target = "https://" + target }
        else if target.contains("@"), !target.contains(":"), !target.contains("/") { target = "mailto:" + target }
        // Spaces and brackets would end the address early.
        for (character, code) in [(" ", "%20"), ("(", "%28"), (")", "%29")] {
            target = target.replacingOccurrences(of: character, with: code)
        }
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        let words = pieces(source, selection, lines)
        guard words.count == 1, let piece = words.first else { return nil }
        var range = piece.range
        var label: String
        if let old = marked(lines[piece.line]).first(where: { isLink($0.style) && NSIntersectionRange($0.whole, range).length > 0 }) {
            range = old.whole
            label = source.substring(with: NSRange(location: NSMaxRange(old.open),
                                                   length: old.close.location - NSMaxRange(old.open)))
        } else {
            label = source.substring(with: range)
                .replacingOccurrences(of: #"(?<!\\)([\[\]])"#, with: #"\\$1"#, options: .regularExpression)
        }
        let made = "[\(label)](\(target))"
        return Typing.Edit(range: range, text: made,
                           selection: NSRange(location: range.location + 1, length: (label as NSString).length))
    }

    /// Leaves a link's words and takes its address away.
    static func unlink(_ text: String, _ selection: NSRange, page path: String) -> Typing.Edit? {
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        let words = pieces(source, selection, lines)
        guard let first = words.first, let last = words.last else { return nil }
        var changes = Changes()
        for piece in words {
            for span in marked(lines[piece.line]) where isLink(span.style)
                && NSIntersectionRange(span.whole, piece.range).length > 0 {
                changes.remove(span.open)
                changes.remove(span.close)
            }
        }
        guard !changes.removed.isEmpty else { return nil }
        return changes.edit(source, in: NSUnionRange(lines[first.line].range, lines[last.line].range),
                            selecting: selection.location, to: NSMaxRange(selection))
    }

    // MARK: Whole lines

    /// Makes the selected lines this kind, or plain text again if they all are
    /// already. Nil if there is nothing it can do.
    static func set(_ wanted: Block, _ text: String, _ selection: NSRange, page path: String) -> Typing.Edit? {
        guard let now = state(text, selection, page: path) else { return nil }
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        guard let rows = touched(selection, lines) else { return nil }
        let targets = changeable(rows, lines, source)
        guard let first = targets.first, let last = targets.last else { return nil }
        if wanted == .callout {
            return now.boxed ? unbox(targets, lines, source) : box(first...last, lines, source, holdsTask: now.holdsTask)
        }
        if wanted == .quote, now.holdsTask { return nil }
        let kind: Block = now.block == wanted ? .plain : wanted
        let isList = [.bullet, .numbered, .task].contains(kind)
        func words(_ i: Int) -> String { source.substring(with: lines[i].range) }

        var result: [String] = []
        var begins = 0, ends = 0        // the first and last changed lines in `result`
        var numbers: [Int: Int] = [:]   // the next number at each indent
        for i in first...last {
            guard targets.contains(i) else {
                // Items of a list sit together, without gaps between them.
                if isList, lines[i].kind == .blank, lines[i].callout == lines[first].callout { continue }
                result.append(words(i))
                continue
            }
            let line = lines[i]
            var body = words(i)
            var lead = ""
            if line.callout != nil,
               let found = body.range(of: #"^[ \t]*>[ \t]?"#, options: .regularExpression) {
                lead = String(body[found])
                body.removeSubrange(found)
                if !lead.hasSuffix(" ") { lead += " " }
            }
            let indent = line.kind.isListItem ? String(body.prefix { $0 == " " || $0 == "\t" }) : ""
            body = body.replacingOccurrences(
                of: #"^[ \t]*(#{1,4}[ \t]+|[-*][ \t]+\[[ xX]\][ \t]+|[-*+][ \t]+|\d{1,6}[.)][ \t]+|>[ \t]?)"#,
                with: "", options: .regularExpression)
            var mark = ""
            switch kind {
            case .heading(let level): mark = String(repeating: "#", count: level) + " "
            case .bullet: mark = indent + "- "
            case .numbered:
                let level = indent.count
                numbers = numbers.filter { $0.key <= level }
                numbers[level, default: 0] += 1
                mark = indent + "\(numbers[level]!). "
            case .task: mark = indent + "- [ ] "
            case .quote: mark = "> "
            case .plain, .callout: break
            }
            // A date or a heading to return to means nothing off a task.
            if case .task = line.kind, kind != .task {
                body = body.replacingOccurrences(of: #"[ \t]*<!--[ \t]*(due|from):.*?-->"#, with: "",
                                                 options: .regularExpression)
            }
            // Lines that must stay apart get a gap between them.
            if kind == .plain, i > first, let before = result.last,
               !before.trimmingCharacters(in: CharacterSet(charactersIn: " \t>")).isEmpty {
                result.append(lead.trimmingCharacters(in: .whitespaces))
            }
            if i == first { begins = result.count }
            result.append(lead + mark + body)
            if i == last { ends = result.count - 1 }
        }

        // And from the paragraphs around them, so neither runs into the other.
        func joins(_ i: Int) -> Bool {
            lines.indices.contains(i) && lines[i].kind != .blank && lines[i].callout == lines[first].callout
        }
        let gap = lines[first].callout == nil ? "" : ">"
        if kind == .plain, joins(first - 1), !isHeading(lines[first - 1]) {
            result.insert(gap, at: 0)
            begins += 1
            ends += 1
        }
        if kind == .plain || isList, joins(last + 1), lines[last + 1].kind == .paragraph,
           lines[last + 1].continuing == nil {
            result.append(gap)
        }
        return replace(first...last, with: result, selecting: begins...ends, lines: lines)
    }

    private static func isHeading(_ line: Markup.Line) -> Bool {
        if case .heading = line.kind { true } else { false }
    }

    /// Puts whole lines in place of others, selecting from the words of the
    /// first to select to the end of the last.
    private static func replace(_ old: ClosedRange<Int>, with new: [String], selecting: ClosedRange<Int>,
                                lines: [Markup.Line]) -> Typing.Edit {
        let range = NSUnionRange(lines[old.lowerBound].range, lines[old.upperBound].range)
        let text = new.joined(separator: "\n")
        func offset(_ i: Int) -> Int { new[..<i].reduce(0) { $0 + ($1 as NSString).length + 1 } }
        let head = new[selecting.lowerBound]
        let marks = head.range(of: #"^(>[ \t]?)*[ \t]*(#{1,4}[ \t]+|[-*][ \t]+\[[ xX]\][ \t]+|[-*+][ \t]+|\d{1,6}[.)][ \t]+)?"#,
                               options: .regularExpression)
        let skip = marks.map { (String(head[$0]) as NSString).length } ?? 0
        let from = offset(selecting.lowerBound) + skip
        var tail = new[selecting.upperBound] as NSString
        let note = tail.range(of: #"[ \t]*<!--"#, options: .regularExpression)
        if note.location != NSNotFound { tail = tail.substring(to: note.location) as NSString }
        let to = offset(selecting.upperBound) + tail.length
        return Typing.Edit(range: range, text: text,
                           selection: NSRange(location: range.location + from, length: max(to - from, 0)))
    }

    /// Wraps lines in a callout, taking in the whole of any already begun.
    private static func box(_ rows: ClosedRange<Int>, _ lines: [Markup.Line], _ source: NSString,
                            holdsTask: Bool) -> Typing.Edit? {
        var low = rows.lowerBound, high = rows.upperBound
        if let id = lines[low].callout { low = id }
        if let id = lines[high].callout { while high + 1 < lines.count, lines[high + 1].callout == id { high += 1 } }
        // A task would stop being one, and a row for a page or file a row.
        guard !holdsTask, !lines[low...high].contains(where: {
            switch $0.kind {
            case .task, .card, .picture, .codeFence: true
            default: false
            }
        }) else { return nil }
        var inside: [String] = []
        for i in low...high {
            var words = source.substring(with: lines[i].range)
            if let id = lines[i].callout {
                let pattern = i == id ? CraftMarkdown.calloutTag : #"^[ \t]*>[ \t]?"#
                words = words.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
                if i == id, words.isEmpty { continue }
            }
            inside.append(words.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> " + words)
        }
        var result = ["> [!note]"] + inside
        var begins = 1
        // Kept apart from what is around it, or a quote there would join in.
        if low > 0, lines[low - 1].kind != .blank { result.insert("", at: 0); begins += 1 }
        let ends = result.count - 1
        if high + 1 < lines.count, lines[high + 1].kind != .blank { result.append("") }
        return replace(low...high, with: result, selecting: begins...ends, lines: lines)
    }

    /// Takes the selected lines' callouts away, leaving their words.
    private static func unbox(_ targets: [Int], _ lines: [Markup.Line], _ source: NSString) -> Typing.Edit? {
        guard let low = targets.first.flatMap({ lines[$0].callout }),
              let id = targets.last.flatMap({ lines[$0].callout }) else { return nil }
        var high = id
        while high + 1 < lines.count, lines[high + 1].callout == id { high += 1 }
        var result: [String] = []
        for i in low...high {
            var words = source.substring(with: lines[i].range)
            if let box = lines[i].callout {
                let pattern = i == box ? CraftMarkdown.calloutTag : #"^[ \t]*>[ \t]?"#
                words = words.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
                if i == box, words.isEmpty { continue }
            }
            result.append(words)
        }
        guard !result.isEmpty else { return nil }
        var begins = 0
        if low > 0, lines[low - 1].kind != .blank { result.insert("", at: 0); begins = 1 }
        let ends = result.count - 1
        if high + 1 < lines.count, lines[high + 1].kind != .blank { result.append("") }
        return replace(low...high, with: result, selecting: begins...ends, lines: lines)
    }
}
