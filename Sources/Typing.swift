import Foundation

/// What certain keys do in the editor, as plain changes to the text.
enum Typing {
    struct Edit: Equatable {
        var range: NSRange          // what to replace
        var text: String            // with what
        var selection: NSRange      // where the cursor ends up
    }

    private static func index(_ location: Int, in lines: [Markup.Line]) -> Int {
        lines.firstIndex { location <= NSMaxRange($0.range) } ?? max(lines.count - 1, 0)
    }

    /// Return starts something new: the next item in a list or quote, or a new
    /// paragraph, which markdown marks with a blank line. On an empty item it
    /// ends the list. With `soft` (Shift-Return) the next line stays part of
    /// what came before. Nil leaves the key to do its usual work.
    /// Where the link holding this spot ends, if the spot is inside its markdown
    /// (after its opening "[" and before the end of its closing "](...)").
    static func linkEnd(around location: Int, in line: Markup.Line) -> Int? {
        for span in line.spans {
            guard case .link = span.style,
                  let open = line.marks.first(where: { NSMaxRange($0) == span.range.location }),
                  let close = line.marks.first(where: { $0.location == NSMaxRange(span.range) }) else { continue }
            if location > open.location, location < NSMaxRange(close) { return NSMaxRange(close) }
        }
        return nil
    }

    static func newline(_ text: String, _ selection: NSRange, soft: Bool = false, page path: String) -> Edit? {
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        guard !lines.isEmpty else { return nil }
        let number = index(selection.location, in: lines)
        let line = lines[number]
        // Hidden notes at the end of a line stay with it.
        var at = selection.location
        if selection.length == 0, let last = line.comments.last, NSMaxRange(last) == NSMaxRange(line.range),
           at >= last.location {
            at = NSMaxRange(line.range)
        }
        // Inside a link, a break would split its markdown, so it goes after the link.
        if selection.length == 0, let end = linkEnd(around: at, in: line) { at = end }
        let range = NSRange(location: at, length: at == selection.location ? selection.length : 0)
        func put(_ added: String) -> Edit {
            Edit(range: range, text: added, selection: NSRange(location: at + (added as NSString).length, length: 0))
        }
        // A plain line break, needing us only to keep a hidden note whole.
        var usual: Edit? { at == selection.location ? nil : put("\n") }

        let past = selection.location >= (line.marker.map(NSMaxRange) ?? line.range.location)
        if let box = line.callout, past {
            let space = String(source.substring(with: line.range).prefix { $0 == " " || $0 == "\t" })
            let bare = space + ">", quote = space + "> "
            if let item = line.continuing ?? (line.kind.isListItem || line.kind == .quote ? line.kind : nil) {
                let deeper = String(repeating: "  ", count: line.level)
                if soft { return put("\n" + quote + (item == .quote ? "> " : deeper + "  ")) }
                if selection.length == 0, line.continuing == nil, number > box, line.isEmpty(in: source) {
                    // The list ends, still inside the callout.
                    let gap = lines[number - 1].kind != .blank ? bare + "\n" : ""
                    let added = gap + quote
                    return Edit(range: line.range, text: added, selection: NSRange(
                        location: line.range.location + (added as NSString).length, length: 0))
                }
                return put("\n" + quote + deeper + marker(after: item))
            }
            let last = number + 1 >= lines.count || lines[number + 1].callout != box
            if line.kind == .blank, number > box, last, selection.length == 0 {
                // Return on an empty last line leaves the callout.
                var first = number
                while first - 1 > box, lines[first - 1].kind == .blank { first -= 1 }
                // Nothing was written in it, so it goes altogether.
                let unused = first - 1 == box && lines[box].isEmpty(in: source)
                let from = lines[unused ? box : first].range.location
                let added = unused ? "" : "\n"
                return Edit(range: NSRange(location: from, length: NSMaxRange(line.range) - from), text: added,
                            selection: NSRange(location: from + (added as NSString).length, length: 0))
            }
            if !soft, line.kind == .paragraph { return put("\n" + bare + "\n" + quote) }
            return put("\n" + quote)
        }
        let item = line.continuing ?? (line.kind.isListItem || line.kind == .quote ? line.kind : nil)
        if let item, past {
            let indent = line.continuing != nil ? String(repeating: "  ", count: line.level)
                : line.marker.map { String(source.substring(with: $0).prefix { $0 == " " || $0 == "\t" }) } ?? ""
            if soft {
                if item == .quote { return put("\n" + indent + "> ") }
                return put("\n" + String(repeating: " ", count: line.level * 2 + 2))
            }
            if selection.length == 0, line.continuing == nil, line.isEmpty(in: source) {
                // A blank line, so what is typed next isn't read as more of the list.
                let gap = number > 0 && lines[number - 1].kind != .blank ? "\n" : ""
                return Edit(range: line.range, text: gap,
                            selection: NSRange(location: line.range.location + (gap as NSString).length, length: 0))
            }
            return put("\n" + indent + marker(after: item))
        }
        // After a picture, as after words, comes a new paragraph.
        var picture = false
        if case .picture = line.kind { picture = true }
        if !soft, line.kind == .paragraph || picture, selection.location > line.range.location {
            return put("\n\n")
        }
        return usual
    }

    /// The marks that start the line following an item of this kind.
    private static func marker(after item: Markup.Kind) -> String {
        switch item {
        case .task: "- [ ] "
        case .numbered(let n): "\(n + 1). "
        case .toggle: "+ "
        case .quote: "> "
        default: "- "
        }
    }

    /// Tab and Shift-Tab move list items in and out, two spaces a step. Nil if
    /// no line touched is a list item.
    static func indent(_ text: String, _ selection: NSRange, out: Bool, page path: String) -> Edit? {
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        guard !lines.isEmpty else { return nil }
        let first = index(selection.location, in: lines)
        let last = index(max(NSMaxRange(selection) - (selection.length > 0 ? 1 : 0), selection.location), in: lines)
        guard lines[first...last].contains(where: { $0.kind.isListItem }) else { return nil }
        let whole = NSUnionRange(lines[first].range, lines[last].range)
        var changed: [String] = []
        var shiftFirst = 0, shiftAll = 0
        for i in first...last {
            var words = source.substring(with: lines[i].range)
            // In a callout the item moves within its ">" mark.
            var mark = ""
            if lines[i].callout != nil,
               let found = words.range(of: #"^[ \t]*>[ \t]?"#, options: .regularExpression) {
                mark = String(words[found])
                words.removeSubrange(found)
                if !mark.hasSuffix(" ") { mark += " " }
            }
            var delta = 0
            if lines[i].kind.isListItem {
                if out {
                    if words.hasPrefix("\t") { words.removeFirst(); delta = -1 }
                    else { while delta > -2, words.hasPrefix(" ") { words.removeFirst(); delta -= 1 } }
                } else if lines[i].level < 5 {
                    words = "  " + words
                    delta = 2
                }
            }
            if i == first { shiftFirst = delta }
            shiftAll += delta
            changed.append(mark + words)
        }
        let location = max(selection.location + shiftFirst, whole.location)
        let length = selection.length == 0 ? 0 : max(selection.length + shiftAll - shiftFirst, 0)
        return Edit(range: whole, text: changed.joined(separator: "\n"),
                    selection: NSRange(location: location, length: length))
    }

    /// Puts `mark` (such as "**") around the selection, or takes it away.
    static func wrap(_ text: String, _ selection: NSRange, mark: String) -> Edit {
        let source = text as NSString
        let size = (mark as NSString).length
        let before = NSRange(location: selection.location - size, length: size)
        let after = NSRange(location: NSMaxRange(selection), length: size)
        // A single star beside another is bold, not slant.
        let lone = { (r: NSRange, step: Int) -> Bool in
            guard mark == "*" else { return true }
            let next = r.location + step
            return next < 0 || next >= source.length || source.substring(with: NSRange(location: next, length: 1)) != "*"
        }
        if before.location >= 0, NSMaxRange(after) <= source.length, source.substring(with: before) == mark,
           source.substring(with: after) == mark, lone(before, -1), lone(after, 1) {
            let range = NSRange(location: before.location, length: selection.length + 2 * size)
            return Edit(range: range, text: source.substring(with: selection),
                        selection: NSRange(location: before.location, length: selection.length))
        }
        return Edit(range: selection, text: mark + source.substring(with: selection) + mark,
                    selection: NSRange(location: selection.location + size, length: selection.length))
    }

    /// Where the cursor goes when lines have moved: with the line it was on,
    /// wherever that is now.
    static func follow(_ location: Int, from old: String, to new: String) -> Int {
        let before = old.components(separatedBy: "\n"), after = new.components(separatedBy: "\n")
        var line = 0, start = 0
        while line < before.count - 1, location > start + (before[line] as NSString).length {
            start += (before[line] as NSString).length + 1
            line += 1
        }
        // The same words, taking whichever copy is nearest to where they were.
        guard let now = after.indices.filter({ after[$0] == before[line] })
            .min(by: { abs($0 - line) < abs($1 - line) }) else {
            return min(location, (new as NSString).length)
        }
        return after[..<now].reduce(0) { $0 + ($1 as NSString).length + 1 } + (location - start)
    }

    /// Whether a quote typed here must stay straight, because the cursor is in
    /// code, a link's address or a hidden note.
    static func keepsStraightQuotes(_ text: String, at location: Int, page path: String) -> Bool {
        let source = text as NSString
        let lines = Markup.lines(text, page: path)
        guard let line = lines.first(where: { location <= NSMaxRange($0.range) }) else { return false }
        if line.kind == .code || line.kind == .codeFence { return true }
        let before = source.substring(with: NSRange(location: line.range.location,
                                                    length: max(location - line.range.location, 0)))
        // An odd number of backticks means one is still open.
        if before.filter({ $0 == "`" }).count % 2 == 1 { return true }
        for (open, close) in [("](", ")"), ("<!--", "-->")] {
            if let last = before.range(of: open, options: .backwards),
               before.range(of: close, range: last.upperBound..<before.endIndex) == nil { return true }
        }
        return false
    }

    /// A second hyphen typed after a first makes a long dash. Not at the start
    /// of a line, where hyphens are markdown, nor in code, a web address or a
    /// hidden note. `location` is just after the second hyphen.
    static func longDash(_ text: String, endingAt location: Int, page path: String) -> Edit? {
        let source = text as NSString
        guard location >= 2, location <= source.length,
              source.substring(with: NSRange(location: location - 2, length: 2)) == "--" else { return nil }
        let start = source.lineRange(for: NSRange(location: location - 2, length: 0)).location
        let before = source.substring(with: NSRange(location: start, length: location - 2 - start))
        // Only spaces and quote or callout marks ahead of it is still the start.
        let words = before.replacingOccurrences(of: "^(?:" + CraftMarkdown.calloutTag.dropFirst() + #"|[ \t>])*"#,
                                                with: "", options: .regularExpression)
        let word = before.components(separatedBy: .whitespaces).last ?? ""
        guard !words.isEmpty, !before.hasSuffix("-"), !before.hasSuffix("<!"),
              !word.contains("://"), !word.hasPrefix("www."),
              !keepsStraightQuotes(text, at: location - 2, page: path) else { return nil }
        return Edit(range: NSRange(location: location - 2, length: 2), text: "\u{2014}",
                    selection: NSRange(location: location - 1, length: 0))
    }

    /// Keeps the cursor from landing inside a hidden note: it stops before it.
    static func safeCaret(_ location: Int, in lines: [Markup.Line]) -> Int {
        for line in lines where location > line.range.location && location <= NSMaxRange(line.range) {
            if let note = line.comments.first(where: { location > $0.location && location <= NSMaxRange($0) }) {
                return note.location
            }
        }
        return location
    }

    /// Whether a change would cut into a hidden note without removing all of it.
    static func breaksNote(_ change: NSRange, in lines: [Markup.Line]) -> Bool {
        lines.contains { line in
            line.comments.contains { note in
                if change.length == 0 { return change.location > note.location && change.location < NSMaxRange(note) }
                let shared = NSIntersectionRange(change, note).length
                return shared > 0 && shared < note.length
            }
        }
    }
}
