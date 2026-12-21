import Foundation

/// One note edited in two places: two versions waiting for you to choose.
struct Conflict: Identifiable, Equatable {
    enum Other: Equatable {
        case copy(String)       // a second file holding the same note
        case version(String)    // a version iCloud set aside, by its file
    }

    var path: String
    var other: Other

    var id: String {
        switch other {
        case .copy(let file), .version(let file): path + "|" + file
        }
    }
}

enum Resolution { case keepNote, takeOther, keepBoth }

enum Conflicts {
    /// Notes with a numbered twin carrying the same ID, as a sync leaves them:
    /// "Talk 2" beside "Talk". Notes that only share a name have IDs of their own.
    static func copies(_ notes: [(path: String, id: String?)]) -> [Conflict] {
        let ids = Dictionary(notes.map { ($0.path, $0.id) }, uniquingKeysWith: { a, _ in a })
        return notes.compactMap { note in
            let base = String(note.path.dropLast(3))
            guard let id = note.id,
                  let number = base.range(of: #" ([2-9]|[1-9][0-9]+)$"#, options: .regularExpression) else { return nil }
            let original = String(base[..<number.lowerBound]) + ".md"
            guard ids[original] == id else { return nil }
            return Conflict(path: original, other: .copy(note.path))
        }
        .sorted { $0.id < $1.id }
    }

    /// The other version's file, as the note's own: it keeps the note's ID and
    /// the day it was made, so links and history still find it.
    static func taking(_ other: String, into note: String) -> String {
        let mine = note.components(separatedBy: "\n")
        var theirs = other.components(separatedBy: "\n")
        let identity = { (line: String) in line.hasPrefix("id: ") || line.hasPrefix("created: ") }
        let kept = mine[..<TaskLines.bodyStart(mine)].filter(identity)
        guard TaskLines.bodyStart(theirs) > 0 else {
            return (mine[..<TaskLines.bodyStart(mine)] + [""] + theirs[...]).joined(separator: "\n")
        }
        let end = TaskLines.bodyStart(theirs)
        theirs.replaceSubrange(1..<(end - 1), with: kept + theirs[1..<(end - 1)].filter { !identity($0) })
        return theirs.joined(separator: "\n")
    }

    /// The other version as a note in its own right, named for where it's from.
    static func separate(_ other: String, from where_: String, fallback: String) throws -> String {
        // A private note's words are tied to its ID. A new ID means opening
        // them now, to be encrypted again when written.
        var source = other
        if Vault.isSealed(other) {
            guard let plain = Vault.opening(other) else { throw VaultError.locked }
            source = plain
        }
        let title = (Library.title(of: source) ?? fallback) + " (\(where_))"
        let new = Library.setting(title: title, in: Library.asNew(source))
        if let old = Vault.noteID(of: other), let id = Vault.noteID(of: new), Vault.isLocked(other) {
            Vault.shareKey(from: old, to: id)
        }
        return new
    }

    /// Does what was chosen with the note and the other version's words. A
    /// second file is kept as its own note or put in Recently Deleted; a version
    /// of iCloud's is for the caller to let go afterwards.
    static func resolve(_ conflict: Conflict, _ choice: Resolution, other: String, from where_: String,
                        root: String) throws {
        let note = try String(contentsOfFile: conflict.path, encoding: .utf8)
        let name = ((conflict.path as NSString).lastPathComponent as NSString).deletingPathExtension
        switch choice {
        case .keepNote:
            break
        case .takeOther:
            try Library.write(taking(other, into: note), to: conflict.path)
        case .keepBoth:
            let new = try separate(other, from: where_, fallback: name)
            if case .copy(let file) = conflict.other { return try Library.write(new, to: file) }
            let folder = PageMover.parent(conflict.path)
            let free = Library.free(Library.fileName("\(name) (\(where_))"), in: folder)
            return try Library.write(new, to: "\(folder)/\(free).md")
        }
        if case .copy(let file) = conflict.other { _ = try Library.delete(file, root: root) }
    }
}
