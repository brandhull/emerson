import Foundation

/// "@" in the editor: link to another note, or make one. Also what a link to a
/// note is.
enum Mention {
    struct Note: Equatable {
        var path: String
        var title: String
    }

    enum Choice: Equatable {
        case note(Note)
        case create(String)         // a new note of this name, beside this one
        case createSub(String)      // a new note of this name, inside this one
    }

    /// The most the menu offers.
    static let most = 8

    /// What is being typed after an "@" just before the cursor, and the
    /// characters to replace when something is chosen. Nil in an email address,
    /// code, a link or a hidden note.
    static func query(_ text: String, _ selection: NSRange, page path: String) -> (range: NSRange, typed: String)? {
        guard selection.length == 0 else { return nil }
        let source = text as NSString
        let cursor = selection.location
        guard let line = Markup.lines(text, page: path).first(where: { cursor <= NSMaxRange($0.range) }) else { return nil }
        switch line.kind {
        case .code, .codeFence, .card, .picture, .divider: return nil
        default: break
        }
        let start = line.marker.map(NSMaxRange) ?? line.range.location
        guard cursor > start else { return nil }
        let sign = source.range(of: "@", options: .backwards, range: NSRange(location: start, length: cursor - start))
        guard sign.location != NSNotFound else { return nil }
        // At the start of a word.
        if sign.location > start {
            let before = source.substring(with: NSRange(location: sign.location - 1, length: 1))
            guard " \t(\"'\u{2018}\u{201C}\u{2014}".contains(before) else { return nil }
        }
        let typed = source.substring(with: NSRange(location: NSMaxRange(sign), length: cursor - NSMaxRange(sign)))
        guard typed.count <= 60, !typed.hasPrefix(" "), !typed.hasPrefix("\t"),
              !typed.contains(where: { "[]()<>`".contains($0) }),
              !Typing.keepsStraightQuotes(text, at: sign.location, page: path) else { return nil }
        // Not within the words of a link.
        let ahead = source.substring(with: NSRange(location: start, length: sign.location - start))
        if let open = ahead.lastIndex(of: "["), !ahead[open...].contains("]") { return nil }
        return (NSRange(location: sign.location, length: cursor - sign.location), typed)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }

    /// The notes whose titles hold every word typed, best first and otherwise
    /// in the order given, then the offer to make one of that name.
    static func choices(_ typed: String, among notes: [Note]) -> [Choice] {
        let name = typed.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return notes.prefix(most).map(Choice.note) }
        let want = fold(name)
        let words = want.split(separator: " ").map(String.init)
        var found: [(rank: Int, order: Int, note: Note)] = []
        var taken = false
        for (order, note) in notes.enumerated() {
            let title = fold(note.title)
            guard words.allSatisfy({ title.contains($0) }) else { continue }
            let parts = title.split { !$0.isLetter && !$0.isNumber }
            let rank = title == want ? 0 : title.hasPrefix(want) ? 1
                : words.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } }) ? 2 : 3
            if rank == 0 { taken = true }
            found.append((rank, order, note))
        }
        // A long run of words matching nothing is only writing.
        if found.isEmpty, words.count > 4 { return [] }
        var result = found.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }
            .prefix(taken ? most : most - 2).map { Choice.note($0.note) }
        if !taken { result.append(.create(name)); result.append(.createSub(name)) }
        return result
    }

    /// What Return would take. With several words and no note to match, none:
    /// Return then ends the line as usual.
    static func preselected(_ choices: [Choice], typed: String) -> Int? {
        if case .create = choices.first, typed.contains(" ") { return nil }
        return choices.isEmpty ? nil : 0
    }

    /// The markdown linking to the note at `target` from the page at `path`.
    static func link(to target: String, title: String, from path: String) -> String {
        let shown = title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        let folder = (path as NSString).deletingLastPathComponent
        return "[\(shown)](\(PageMover.encoded(PageMover.relativePath(target, from: folder))))"
    }

    /// Puts a link in place of the "@" and what followed it, with the cursor
    /// after it and a space before any words that follow.
    static func edit(_ link: String, replacing range: NSRange, in text: String) -> Typing.Edit {
        let source = text as NSString
        let end = NSMaxRange(range)
        let next = end < source.length ? source.substring(with: NSRange(location: end, length: 1)) : "\n"
        let added = link + (next == "\n" || next.first?.isLetter == true || next.first?.isNumber == true ? " " : "")
        return Typing.Edit(range: range, text: added,
                           selection: NSRange(location: range.location + (added as NSString).length, length: 0))
    }

    /// The note a link on the page at `path` points to, if it is a link to one.
    static func note(_ target: String, from path: String) -> String? {
        guard !target.contains(":") else { return nil }
        let written = target.removingPercentEncoding ?? target
        guard written.hasSuffix(".md") else { return nil }
        let folder = (path as NSString).deletingLastPathComponent
        return PageMover.normalized(written.hasPrefix("/") ? written : folder + "/" + written)
    }
}
