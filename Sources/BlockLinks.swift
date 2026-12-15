import Foundation

/// Links to one paragraph, item or heading inside a note.
///
/// The block carries a hidden mark at the end of its last line,
/// `<!-- block: k3x9qa -->`, the way a task carries its due date. The link
/// is `[Note title](emerson://note/<note id>#block-k3x9qa)`, so it keeps
/// working when either note is renamed or moved.
enum BlockLinks {
    /// The hidden mark, with the space ahead of it.
    static let markPattern = #"[ \t]*<!--[ \t]*block:[ \t]*([A-Za-z0-9]{4,12})[ \t]*-->"#
    private static let mark = try! NSRegularExpression(pattern: markPattern)

    /// What starts a block of its own, so a paragraph's lines stop before it.
    private static let startsBlockPattern = #"^[ \t]*([-*+]|\d{1,6}[.)])[ \t]|^[ \t]*(#{1,6}[ \t]|>|```|(\*{3,}|-{3,}|_{3,})[ \t]*$)"#

    /// The mark a line carries, if any.
    static func id(in line: String) -> String? {
        let ns = line as NSString
        guard let m = mark.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// The line without its mark.
    static func stripped(_ line: String) -> String {
        guard line.contains("<!--") else { return line }
        return mark.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: "")
    }

    /// Whether a line begins a block of its own (a list item, heading, quote, code or rule).
    static func startsBlock(_ line: String) -> Bool {
        line.range(of: startsBlockPattern, options: .regularExpression) != nil
    }

    /// The first line of the block that holds line `index`.
    static func start(of index: Int, in lines: [String]) -> Int {
        var s = index
        while s > 0, !lines[s - 1].trimmingCharacters(in: .whitespaces).isEmpty, !startsBlock(lines[s]) { s -= 1 }
        return s
    }

    /// The last line of the block that starts at `index`: a paragraph runs to
    /// its blank line, anything else is one line.
    static func lastLine(of index: Int, in lines: [String]) -> Int {
        let first = lines[index]
        guard first.range(of: startsBlockPattern, options: .regularExpression) == nil else { return index }
        var last = index
        while last + 1 < lines.count, !lines[last + 1].trimmingCharacters(in: .whitespaces).isEmpty,
              lines[last + 1].range(of: startsBlockPattern, options: .regularExpression) == nil {
            last += 1
        }
        return last
    }

    /// Where the id of the block that starts at `index` is written: its own or
    /// a new one. Returns nil for the start of a code block, which can't carry one.
    static func ensureID(in lines: inout [String], at index: Int, made: () -> String = newID) -> String? {
        guard lines.indices.contains(index),
              !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```"),
              !lines[index].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let last = lastLine(of: index, in: lines)
        for i in index...last { if let existing = id(in: lines[i]) { return existing } }
        let taken = Set(lines.compactMap { id(in: $0) })
        var id = made()
        while taken.contains(id) { id = made() }
        lines[last] += " <!-- block: \(id) -->"
        return id
    }

    /// Six letters and digits, enough that two in one note never meet.
    static func newID() -> String {
        String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
    }

    /// The line that carries a block's mark, if the text still has it.
    static func line(of id: String, in lines: [String]) -> Int? {
        lines.firstIndex { self.id(in: $0) == id }
    }

    /// The words a link to a block is labelled with: the text itself, without
    /// markdown marks, on one line and not too long.
    static func label(from text: String, limit: Int = 70) -> String {
        var words = text.components(separatedBy: "\n").map { stripped($0) }
            .map { $0.replacingOccurrences(of: #"^\s*(#{1,6}\s+|>\s*(\[![A-Za-z]+\]\s*)?|[-*+]\s+(\[[ xX]\]\s+)?|\d{1,6}[.)]\s+)"#, with: "", options: .regularExpression) }
            .joined(separator: " ")
        words = words.replacingOccurrences(of: #"<!--.*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`]{1,3}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if words.count > limit {
            let cut = words.prefix(limit)
            words = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
        }
        return words
    }

    /// The link to paste, as written in a note.
    static func link(noteID: String, title: String, block: String) -> String {
        let name = title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(name)](emerson://note/\(noteID)#block-\(block))"
    }

    /// The link to a folder, as written in a note.
    static func folderLink(id: String, name: String) -> String {
        let shown = name.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(shown)](emerson://folder/\(id))"
    }

    /// The link to a whole note, as written in a note.
    static func link(noteID: String, title: String) -> String {
        let name = title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(name)](emerson://note/\(noteID))"
    }

    /// The block named in an `emerson://note/…#block-…` link.
    static func block(in url: URL) -> String? {
        guard let fragment = url.fragment, fragment.hasPrefix("block-") else { return nil }
        let id = String(fragment.dropFirst("block-".count))
        return id.range(of: #"^[A-Za-z0-9]{4,12}$"#, options: .regularExpression) == nil ? nil : id
    }
}
