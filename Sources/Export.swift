import Foundation

/// A note made ready to leave Emerson: nothing in it that only makes sense
/// inside the app, and nothing that gives away where files are kept.
enum Export {
    struct Source {
        var path: String
        var title: String
        var body: String
    }

    /// Markdown for a note, with its sub-pages after it if `subPage` supplies
    /// them. Hidden notes go, and links to notes and files become their words.
    /// A picture is named, unless `pictures` keeps it pointing at its file, for
    /// making a form that carries the picture itself.
    static func markdown(_ page: Source, pictures: Bool = false, subPage: ((String) -> Source?)? = nil) -> String {
        var seen: Set<String> = []
        return section(page, level: 1, pictures: pictures, subPage: subPage, seen: &seen).joined(separator: "\n\n") + "\n"
    }

    private static func section(_ page: Source, level: Int, pictures: Bool, subPage: ((String) -> Source?)?,
                                seen: inout Set<String>) -> [String] {
        seen.insert(page.path)
        let (text, subs) = clean(page, pictures: pictures, row: nil)
        var result = [String(repeating: "#", count: min(level, 4)) + " " + page.title]
        if !text.isEmpty { result.append(text) }
        guard let subPage else { return result }
        for path in subs where !seen.contains(path) {
            if let sub = subPage(path) {
                result += section(sub, level: level + 1, pictures: pictures, subPage: subPage, seen: &seen)
            }
        }
        return result
    }

    /// A note's words made ready to leave, and the paths of its sub-note rows.
    /// With `row` the rows stay where they are, each as the line `row` gives
    /// for it (none drops the row); without it they are taken out.
    private static func clean(_ page: Source, pictures: Bool, row: ((String) -> String?)?) -> (text: String, subs: [String]) {
        let lines = page.body.components(separatedBy: "\n")
        let code = TaskLines.codeLines(lines)
        let folder = (page.path as NSString).deletingLastPathComponent
        let base = ((page.path as NSString).lastPathComponent as NSString).deletingPathExtension
        var kept: [String] = [], subs: [String] = []
        // Taking a sub-page row out can leave the lines around it touching.
        var dropped = false
        func isDivider(_ line: String) -> Bool {
            line.range(of: #"^\s*(\*{3,}|-{3,}|_{3,})\s*$"#, options: .regularExpression) != nil
        }
        func endsInDivider() -> Bool {
            kept.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(isDivider) ?? false
        }
        for (i, line) in lines.enumerated() {
            if code.contains(i) { kept.append(line); dropped = false; continue }
            if let target = PageMover.cardTarget(line), target.hasPrefix(base + "/") {
                let path = PageMover.normalized(folder + "/" + target)
                subs.append(path)
                if let row {
                    if let marker = row(path) { kept += ["", marker, ""] }
                    continue
                }
                dropped = true
                continue
            }
            if dropped, isDivider(line), endsInDivider() { continue }
            if !line.trimmingCharacters(in: .whitespaces).isEmpty { dropped = false }
            let bare = line.replacingOccurrences(of: #"[ \t]*<!--.*?-->"#, with: "", options: .regularExpression)
            if let picture = Media.picture(bare, page: page.path) {
                // On its own, so it isn't read as part of the words around it.
                kept += pictures ? ["", "![\(picture.name.replacingOccurrences(of: "]", with: "\\]"))](\(picture.url.absoluteString))", ""]
                    : ["[Picture: \(picture.name)]"]
                continue
            }
            // Links with a kind of address stay; the rest keep only their words.
            kept.append(bare.replacingOccurrences(of: #"\[((?:\\.|[^\]\\\n])*)\]\((?!"# + outside + #")[^)\n]*\)"#,
                                                  with: "$1", options: .regularExpression))
        }
        // Nor should the note end on a line that only led to its sub-pages.
        if dropped, endsInDivider() {
            while let last = kept.popLast(), !isDivider(last) {}
        }
        let text = kept.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .newlines)
        return (text, subs)
    }

    /// How an address that means something outside the notes starts: web, mail,
    /// another app's. Not one that could run code, or name a file on this device.
    static let outside = "(?!(?i:javascript|data|vbscript|file|blob):)[A-Za-z][A-Za-z0-9+.-]+:"

    /// One note of a tree: its own words, with a marker line (`@@sub:3@@`) where
    /// each sub-note row sat, for a web page that keeps each note on its own page.
    struct Node {
        var id: Int
        var parent: Int?
        var title: String
        var markdown: String
        var preview: String
    }

    /// A note and every sub-note below it, as separate pages. The first is the
    /// note itself (id 0).
    static func tree(_ page: Source, subPage: @escaping (String) -> Source?) -> [Node] {
        var ids: [String: Int] = [page.path: 0]
        var next = 1
        var nodes: [Int: Node] = [:]
        func visit(_ source: Source, parent: Int?) {
            let id = ids[source.path]!
            nodes[id] = Node(id: id, parent: parent, title: source.title, markdown: "", preview: "")
            let (text, subs) = clean(source, pictures: true) { path in
                if ids[path] == nil {
                    guard subPage(path) != nil else { return nil }
                    ids[path] = next
                    next += 1
                }
                return "@@sub:\(ids[path]!)@@"
            }
            let words = plainText(text.components(separatedBy: "\n").filter { !$0.hasPrefix("@@sub:") && !$0.hasPrefix("![") }
                .joined(separator: "\n")
                // A preview is for reading, so links show only their words.
                .replacingOccurrences(of: #"\[((?:\\.|[^\]\\\n])*)\]\([^)\n]*\)"#, with: "$1", options: .regularExpression))
                .components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            nodes[id]?.markdown = (text.isEmpty ? "" : text)
            nodes[id]?.preview = words.count > 110 ? String(words.prefix(110)) + "…" : words
            for path in subs {
                guard let child = ids[path], nodes[child] == nil, let sub = subPage(path) else { continue }
                visit(sub, parent: id)
            }
        }
        visit(page, parent: nil)
        return nodes.values.sorted { $0.id < $1.id }
    }

    /// The same words without markdown marks, for pasting anywhere.
    static func plainText(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        let code = TaskLines.codeLines(lines)
        return lines.enumerated().compactMap { i, line -> String? in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { return nil }
            if code.contains(i) { return line }
            var s = line
            func swap(_ pattern: String, _ with: String) {
                s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
            }
            // A callout's opening line goes, unless it has words of its own.
            swap(CraftMarkdown.calloutTag, "")
            if s.isEmpty, !line.isEmpty { return nil }
            swap(#"^[ \t]*>[ \t]?"#, "")
            swap(#"^\s*(\*{3,}|-{3,}|_{3,})\s*$"#, "———")
            swap(#"^#{1,4}\s+"#, "")
            swap(#"^(\s*)[-*]\s+\[ \]\s+"#, "$1☐ ")
            swap(#"^(\s*)[-*]\s+\[[xX]\]\s+"#, "$1☑ ")
            swap(#"^(\s*)[-*+]\s+"#, "$1• ")
            swap(#"\[([^\]\n]*)\]\((?:mailto:)?([^)\n]*)\)"#, "$1 ($2)")
            swap(#"\*\*([^*\n]+)\*\*"#, "$1")
            // A star beside a space is arithmetic, not slant.
            swap(#"(?<![\w*])\*(?=\S)([^*\n]*[^*\s])\*(?![\w*])"#, "$1")
            return s
        }.joined(separator: "\n")
    }
}
