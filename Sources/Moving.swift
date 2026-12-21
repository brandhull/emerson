import Foundation

/// Where a moved page was and where it is now, both without ".md". Its
/// sub-pages live under the same name, so they follow.
struct Relocation: Equatable {
    var from: String
    var to: String

    func map(_ path: String) -> String {
        if path == from + ".md" { return to + ".md" }
        if path.hasPrefix(from + "/") { return to + path.dropFirst(from.count) }
        return path
    }

    var reversed: Relocation { Relocation(from: to, to: from) }
}

enum Destination: Hashable {
    case folder(String)   // the page becomes a document there
    case page(String)     // the page becomes a sub-page of this one
}

/// What a move changed, so it can be taken back.
struct MoveRecord {
    let id = UUID()
    var relocation: Relocation
    var rewritten: [(path: String, before: String, after: String)]  // paths after the move
    var createdFolder: String?
    var removedFolder: String?
    var isFolder = false      // a real folder was renamed, not a page
}

enum MoveError: LocalizedError {
    case intoItself, alreadyThere, changedSince, dayTaken, privateParent

    var errorDescription: String? {
        switch self {
        case .intoItself: "A note can't go inside itself."
        case .alreadyThere: "It's already there."
        case .changedSince: "Notes changed after the move, so it can't be undone."
        case .dayTaken: "That day already has a note."
        case .privateParent: "A note can't be moved under a private note."
        }
    }
}

/// Moves page files, keeping sub-pages with them and links pointing at them.
enum PageMover {
    private static var files: FileManager { .default }

    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// The folder a move to `destination` would put the file in.
    static func directory(for destination: Destination) -> String {
        switch destination {
        case .folder(let path): path
        case .page(let path): String(path.dropLast(3))
        }
    }

    static func check(_ path: String, to destination: Destination) throws {
        let base = String(path.dropLast(3))
        let target = directory(for: destination)
        if target == base || target.hasPrefix(base + "/") { throw MoveError.intoItself }
        if target == parent(path) { throw MoveError.alreadyThere }
    }

    static func move(_ path: String, title: String, to destination: Destination, root: String) throws -> MoveRecord {
        try check(path, to: destination)
        // Its row can't be written there, so say so before anything moves.
        if case .page(let new) = destination,
           (try? String(contentsOfFile: new, encoding: .utf8)).map(Vault.isLocked) == true {
            throw MoveError.privateParent
        }
        let base = String(path.dropLast(3))
        let name = (base as NSString).lastPathComponent
        let target = directory(for: destination)
        var newName = name, number = 1
        while files.fileExists(atPath: "\(target)/\(newName).md") || files.fileExists(atPath: "\(target)/\(newName)") {
            number += 1
            newName = "\(name) \(number)"
        }
        let move = Relocation(from: base, to: "\(target)/\(newName)")
        let oldFolder = parent(path)

        // Work out every file's new text before touching anything.
        var rewritten: [(path: String, before: String, after: String)] = []
        for old in Library.noteFiles(root) {
            guard let before = try Library.linkable(old) else { continue }
            var after = before
            if old == oldFolder + ".md" { after = removingCard(for: path, from: after, in: parent(old)) }
            after = relinking(after, from: parent(old), to: parent(move.map(old)), move)
            if case .page(let new) = destination, old == new {
                let folder = (String(move.map(old).dropLast(3)) as NSString).lastPathComponent
                after = addingCard("[\(escaped(title))](\(encoded(folder))/\(encoded(newName)).md)", to: after, folder: folder)
            }
            if after != before { rewritten.append((move.map(old), before, after)) }
        }

        var record = MoveRecord(relocation: move, rewritten: rewritten)
        if !files.fileExists(atPath: target) {
            try Coordinated.makeDirectory(target, intermediate: false)
            record.createdFolder = target
        }
        try relocate(move)
        for file in rewritten { try Library.write(file.after, to: file.path) }
        // A page whose last sub-page left no longer needs its folder.
        if files.fileExists(atPath: oldFolder + ".md"), isEmpty(oldFolder) {
            try Coordinated.remove(oldFolder)
            record.removedFolder = oldFolder
        }
        return record
    }

    /// Gives a daily note another day: its file and title take the new date,
    /// and open tasks that were due on the old day go with it.
    static func redate(_ path: String, to day: String, root: String) throws -> MoveRecord {
        let base = String(path.dropLast(3))
        let old = (base as NSString).lastPathComponent
        if day == old { throw MoveError.alreadyThere }
        let move = Relocation(from: base, to: "\(parent(path))/\(day)")
        guard !files.fileExists(atPath: move.to + ".md"), !files.fileExists(atPath: move.to) else {
            throw MoveError.dayTaken
        }

        var rewritten: [(path: String, before: String, after: String)] = []
        for file in Library.noteFiles(root) {
            guard let before = try Library.linkable(file) else { continue }
            var after = relinking(before, from: parent(file), to: parent(move.map(file)), move)
            if file == path { after = redated(after, from: old, to: day) }
            if after != before { rewritten.append((move.map(file), before, after)) }
        }

        let record = MoveRecord(relocation: move, rewritten: rewritten)
        try relocate(move)
        for file in rewritten { try Library.write(file.after, to: file.path) }
        return record
    }

    private static func redated(_ text: String, from old: String, to new: String) -> String {
        var lines = text.components(separatedBy: "\n")
        // Only the title in the front matter, and only if it is still the date.
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---"),
           let i = lines[..<end].firstIndex(where: { $0 == "title: \"\(old)\"" || $0 == "title: \(old)" }) {
            lines[i] = "title: \"\(new)\""
        }
        for task in TaskLines.entries(lines) where !task.done && !task.inCompleted && task.due == old {
            TaskLines.setDue(&lines, index: task.index, to: new)
        }
        return lines.joined(separator: "\n")
    }

    static func undo(_ record: MoveRecord) throws {
        let move = record.relocation
        // Never write over something done since the move.
        for file in record.rewritten {
            guard (try? String(contentsOfFile: file.path, encoding: .utf8)) == file.after else { throw MoveError.changedSince }
        }
        // A change of capitals only leaves the old name looking taken.
        let renamed = move.from.lowercased() != move.to.lowercased()
        let file = record.isFolder ? "" : ".md"
        guard files.fileExists(atPath: move.to + file),
              !renamed || (!files.fileExists(atPath: move.from + file) && !files.fileExists(atPath: move.from))
        else { throw MoveError.changedSince }
        if let folder = record.removedFolder, !files.fileExists(atPath: folder) {
            try Coordinated.makeDirectory(folder, intermediate: true)
        }
        for file in record.rewritten { try Library.write(file.before, to: file.path) }
        if record.isFolder { try shift(move.to, to: move.from) } else { try relocate(move.reversed) }
        if let folder = record.createdFolder, isEmpty(folder) { try Coordinated.remove(folder) }
    }

    /// Moves a page's file and the folder of its sub-pages, or neither.
    static func relocate(_ move: Relocation) throws {
        let folder = files.fileExists(atPath: move.from)
        try shift(move.from + ".md", to: move.to + ".md")
        guard folder else { return }
        do { try shift(move.from, to: move.to) }
        catch {
            try? shift(move.to + ".md", to: move.from + ".md")
            throw error
        }
    }

    /// Moves one file or folder, including to the same name in other capitals.
    static func shift(_ from: String, to: String) throws {
        if from == to { return }
        guard from.lowercased() == to.lowercased() else { return try Coordinated.move(from, to: to) }
        let between = from + ".renaming-" + UUID().uuidString
        try Coordinated.move(from, to: between)
        try Coordinated.move(between, to: to)
    }

    static func isEmpty(_ folder: String) -> Bool {
        guard let names = try? files.contentsOfDirectory(atPath: folder) else { return false }
        return names.allSatisfy { $0 == ".DS_Store" || $0 == Library.folderMarker }
    }

    // MARK: Links

    /// A path with "." and ".." worked out.
    static func normalized(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    static func relativePath(_ target: String, from folder: String) -> String {
        let a = folder.split(separator: "/"), b = target.split(separator: "/")
        var shared = 0
        while shared < a.count, shared < b.count - 1, a[shared] == b[shared] { shared += 1 }
        return (Array(repeating: "..", count: a.count - shared) + b[shared...].map(String.init)).joined(separator: "/")
    }

    static func encoded(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))) ?? s
    }

    private static func escaped(_ title: String) -> String {
        title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }

    /// Rewrites links to other pages and attached files so they still arrive
    /// after the move.
    static func relinking(_ text: String, from old: String, to new: String, _ move: Relocation) -> String {
        let link = try! NSRegularExpression(pattern: #"\]\(([^)\s]+)\)"#)
        let result = NSMutableString(string: text)
        for match in link.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let raw = (text as NSString).substring(with: match.range(at: 1))
            guard !raw.contains(":") else { continue }   // a web address
            let written = raw.removingPercentEncoding ?? raw
            guard written.hasSuffix(".md") || written.contains(Attachments.folderName + "/") else { continue }
            let wanted = move.map(normalized(old + "/" + written))
            if normalized(new + "/" + written) == wanted { continue }
            result.replaceCharacters(in: match.range(at: 1), with: encoded(relativePath(wanted, from: new)))
        }
        return result as String
    }

    /// The target of a line that holds only a link to a page.
    static func cardTarget(_ line: String) -> String? {
        guard line.range(of: #"^\[.*\]\([^)\s]+\.md\)$"#, options: .regularExpression) != nil,
              let open = line.range(of: "](", options: .backwards) else { return nil }
        let raw = String(line[open.upperBound...].dropLast())
        return raw.removingPercentEncoding ?? raw
    }

    /// The sub-notes the note at `path` lists, if its words are nothing else.
    /// Such a note is a list to choose from, and is shown like a folder.
    static func onlySubNotes(_ body: String, of path: String) -> [String]? {
        let folder = parent(path), own = String(path.dropLast(3)) + "/"
        var found: [String] = []
        for line in body.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let target = cardTarget(line) else { return nil }
            let full = normalized(folder + "/" + target)
            // Directly under this note: not a link elsewhere, or a file kept with it.
            guard full.hasPrefix(own), !full.dropFirst(own.count).contains("/") else { return nil }
            found.append(full)
        }
        return found.isEmpty ? nil : found
    }

    static func removingCard(for page: String, from text: String, in folder: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            if let target = cardTarget(lines[i]), normalized(folder + "/" + target) == page {
                lines.remove(at: i)
                while i > 0, i < lines.count, lines[i].isEmpty, lines[i - 1].isEmpty { lines.remove(at: i) }
            } else {
                i += 1
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Lists a new sub-page after the others, or else above anything completed.
    static func addingCard(_ card: String, to text: String, folder: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if let last = lines.lastIndex(where: { cardTarget($0)?.hasPrefix(folder + "/") == true }) {
            lines.insert(contentsOf: ["", card], at: last + 1)
        } else {
            var at = TaskLines.completedSection(lines, code: TaskLines.codeLines(lines))?.lowerBound ?? lines.count
            while at > 0, lines[at - 1].isEmpty { at -= 1 }
            var end = at
            while end < lines.count, lines[end].isEmpty { end += 1 }
            lines.replaceSubrange(at..<end, with: ["", card, ""])
        }
        return lines.joined(separator: "\n")
    }
}
