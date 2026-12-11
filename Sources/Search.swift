import Foundation

/// One note, as search needs it.
struct SearchNote {
    var path: String
    var title: String
    var context: String
    var body: String
    var date: String        // newer notes sort later
    var isTemplate: Bool
}

struct SearchHit: Identifiable, Equatable {
    var path: String
    var title: String
    var context: String
    var lines: [String]     // the best matching lines, cut to fit
    var more = 0            // matching lines not shown
    var id: String { path }
}

/// Every note's words, stripped of markdown and folded for comparison ahead of
/// time, so a keystroke only has to compare bytes.
struct SearchIndex {
    private struct Entry {
        var note: SearchNote
        var lines: [String]
        var title: [UInt8]
        var text: [UInt8]       // the folded lines, joined with newlines
        var lineStarts: [Int]   // where each line begins in `text`
    }

    private var entries: [Entry] = []   // newest first, templates last

    /// Takes in the current notes, redoing only those whose words changed.
    mutating func update(_ notes: [SearchNote]) {
        let old = Dictionary(entries.map { ($0.note.path, $0) }, uniquingKeysWith: { a, _ in a })
        var kept: [Entry] = [], changed: [SearchNote] = []
        for note in notes {
            if var entry = old[note.path], entry.note.body == note.body, entry.note.title == note.title {
                entry.note = note
                kept.append(entry)
            } else {
                changed.append(note)
            }
        }
        // Spread over the processor's cores: this is the slow part at launch.
        let made = [Entry](unsafeUninitializedCapacity: changed.count) { buffer, count in
            let base = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: changed.count) { i in
                (base + i).initialize(to: Self.entry(changed[i]))
            }
            count = changed.count
        }
        entries = (kept + made).sorted { a, b in
            (a.note.isTemplate ? 1 : 0, b.note.date, a.note.title, a.note.path)
                < (b.note.isTemplate ? 1 : 0, a.note.date, b.note.title, b.note.path)
        }
    }

    private static func entry(_ note: SearchNote) -> Entry {
        let lines = plainLines(note.body)
        let text = fold(lines.joined(separator: "\n"))
        var starts = [0]
        for (i, byte) in text.enumerated() where byte == 10 { starts.append(i + 1) }
        return Entry(note: note, lines: lines, title: fold(Self.dated(note.title)), text: text, lineStarts: starts)
    }

    /// A daily note is titled with its date (2026-03-14). Searching goes by how it is read
    /// as well: "Saturday March 14 Mar 2026".
    private static func dated(_ title: String) -> String {
        let parts = title.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let day = Day.date(title) else { return title }
        let words = DateFormatter()
        words.locale = Locale(identifier: "en_US_POSIX")
        words.dateFormat = "EEEE MMMM MMM d yyyy"
        return title + " " + words.string(from: day)
    }

    // MARK: Search

    /// Notes holding every word of the query, title matches first and then
    /// newest first. `scope` is a folder to stay inside. With nothing typed,
    /// lists the notes themselves.
    func search(_ query: String, in scope: String? = nil, limit: Int = 50) -> (hits: [SearchHit], total: Int) {
        let words = Self.words(query)
        let needles = words.map(Self.fold)
        var named: [Entry] = [], others: [Entry] = []
        for entry in entries {
            if let scope, !entry.note.path.hasPrefix(scope + "/") { continue }
            let inTitle = !needles.isEmpty && needles.allSatisfy { Self.find($0, in: entry.title) != nil }
            if inTitle {
                named.append(entry)
            } else if entry.note.isTemplate && scope == nil {
                continue    // across all notes, a template shows only by name
            } else if needles.allSatisfy({ Self.find($0, in: entry.title) != nil || Self.find($0, in: entry.text) != nil }) {
                others.append(entry)
            }
        }
        let found = named + others
        let hits = found.prefix(limit).map { entry in
            let matching = Self.matchingLines(needles, in: entry)
            return SearchHit(path: entry.note.path, title: entry.note.title, context: entry.note.context,
                             lines: matching.prefix(3).map { Self.excerpt(entry.lines[$0], around: words) },
                             more: max(matching.count - 3, 0))
        }
        return (hits, found.count)
    }

    /// For Quick Open: titles holding the whole phrase, then other notes whose
    /// text does, each with the words around it.
    func quickOpen(_ query: String) -> (titles: [String], text: [(path: String, snippet: String)]) {
        let phrase = query.trimmingCharacters(in: .whitespaces)
        let needle = Self.fold(phrase)
        guard !needle.isEmpty else { return ([], []) }
        var exact: [String] = [], titles: [String] = [], templates: [String] = []
        var text: [(String, String)] = []
        for entry in entries {
            if Self.find(needle, in: entry.title) != nil {
                if entry.title == needle { exact.append(entry.note.path) }
                else if entry.note.isTemplate { templates.append(entry.note.path) }
                else { titles.append(entry.note.path) }
            } else if text.count < 20, !entry.note.isTemplate, let at = Self.find(needle, in: entry.text) {
                let line = Self.line(of: at, in: entry.lineStarts)
                text.append((entry.note.path, Self.excerpt(entry.lines[line], around: [phrase])))
            }
        }
        return (Array((exact + titles + templates).prefix(30)), text)
    }

    /// Where on a page to land: the first of the lines holding the most of the
    /// words, as the results list them.
    static func bestLine(in lines: [String], for words: [String]) -> Int? {
        let needles = words.map(fold)
        var best: (line: Int, count: Int)?
        for (i, line) in lines.enumerated() {
            let bytes = fold(line)
            let count = needles.filter { find($0, in: bytes) != nil }.count
            if count > (best?.count ?? 0) { best = (i, count) }
        }
        return best?.line
    }

    // MARK: Words

    /// A body without markdown marks, link addresses or hidden notes.
    static func plainLines(_ body: String) -> [String] {
        body.replacingOccurrences(of: #"[ \t]*<!--.*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?m)" + CraftMarkdown.calloutTag, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^[ \t]*>[ \t]?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"!?\[((?:\\.|[^\]\\\n])*)\]\([^)\n]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^\s*(\*{3,}|#{1,4}\s|[-*]\s\[[ xX]\]\s|[-+]\s)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "*", with: "")
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Ignores case, accents and the difference between curly and straight quotes.
    private static func fold(_ s: String) -> [UInt8] {
        Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2018}", with: "'").replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"").utf8)
    }

    private static func find(_ needle: [UInt8], in bytes: [UInt8], from start: Int = 0) -> Int? {
        guard start < bytes.count, !needle.isEmpty else { return nil }
        return bytes.withUnsafeBytes { hay in
            needle.withUnsafeBytes { n in
                guard let hit = memmem(hay.baseAddress! + start, hay.count - start, n.baseAddress!, n.count) else { return nil }
                return hay.baseAddress!.distance(to: UnsafeRawPointer(hit))
            }
        }
    }

    private static func line(of offset: Int, in starts: [Int]) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// Lines holding any of the words: those with the most words come first.
    private static func matchingLines(_ needles: [[UInt8]], in entry: Entry) -> [Int] {
        var counts: [Int: Int] = [:]
        for needle in needles {
            var from = 0
            while let at = find(needle, in: entry.text, from: from) {
                let found = line(of: at, in: entry.lineStarts)
                counts[found, default: 0] += 1
                guard found + 1 < entry.lineStarts.count else { break }
                from = entry.lineStarts[found + 1]
            }
        }
        return counts.keys.sorted { (counts[$1]!, $0) < (counts[$0]!, $1) }
    }

    /// A line cut down to the part around the first word found in it.
    private static func excerpt(_ line: String, around words: [String]) -> String {
        let hit = words.lazy.compactMap { line.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }.first
        let from = hit?.lowerBound ?? line.startIndex
        let start = line.index(from, offsetBy: -30, limitedBy: line.startIndex) ?? line.startIndex
        let end = line.index(from, offsetBy: 70, limitedBy: line.endIndex) ?? line.endIndex
        return (start == line.startIndex ? "" : "…") + line[start..<end].trimmingCharacters(in: .whitespaces)
            + (end == line.endIndex ? "" : "…")
    }
}
