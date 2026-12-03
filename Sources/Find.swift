import Foundation

/// Finding words in the note being edited, and replacing them.
enum Find {
    /// Where `query` is in the words of a page, ignoring capitals, accents and
    /// the shape of quotes. What is hidden or only drawn isn't searched: marks,
    /// link addresses, hidden notes, and rows for pages, files and pictures. So
    /// replacing never breaks any of them.
    static func matches(_ text: String, _ query: String, page path: String) -> [NSRange] {
        let needle = straight(query)
        guard !needle.isEmpty else { return [] }
        // The same length, so places in it are places in the text.
        let flat = straight(text) as NSString
        var result: [NSRange] = []
        func search(from start: Int, to end: Int) {
            var at = start
            while at < end {
                let found = flat.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive],
                                       range: NSRange(location: at, length: end - at))
                guard found.location != NSNotFound, found.length > 0 else { return }
                result.append(found)
                at = NSMaxRange(found)
            }
        }
        for line in Markup.lines(text, page: path) {
            switch line.kind {
            case .card, .picture, .divider: continue
            default: break
            }
            let hidden = (line.comments + line.marks + [line.marker].compactMap { $0 })
                .sorted { $0.location < $1.location }
            var from = line.range.location
            for part in hidden {
                search(from: from, to: min(part.location, NSMaxRange(line.range)))
                from = max(from, NSMaxRange(part))
            }
            search(from: from, to: NSMaxRange(line.range))
        }
        return result
    }

    /// One change putting `replacement` in every place, so one Undo takes it
    /// all back. The cursor ends after the last.
    static func replaceAll(_ text: String, _ query: String, with replacement: String, page path: String) -> Typing.Edit? {
        let found = matches(text, query, page: path)
        guard let first = found.first, let last = found.last else { return nil }
        let source = text as NSString
        var new = ""
        var from = first.location
        for match in found {
            new += source.substring(with: NSRange(location: from, length: match.location - from)) + replacement
            from = NSMaxRange(match)
        }
        let range = NSUnionRange(first, last)
        return Typing.Edit(range: range, text: new,
                           selection: NSRange(location: range.location + (new as NSString).length, length: 0))
    }

    private static func straight(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{2018}", with: "'").replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
    }
}
