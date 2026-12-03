import Foundation

/// A change made to a note where it is — a box checked, a star, a due date, a
/// file put on or taken off — kept so it can be taken back, or made again.
/// Moving, renaming and deleting keep their own records.
struct Change {
    /// What a note's file said before and after. Nil: there was no file.
    struct Words: Equatable {
        var path: String
        var before: String?
        var after: String?
        var touching = true     // whether it counts as editing the note
    }

    /// A file kept with a note that the change put there, or took away.
    struct Item: Equatable {
        var home: String        // where it is while on the note
        var away: String?       // where it went when taken off: the Trash
        var added: Bool         // whether the change left it on the note
    }

    var words: [Words] = []
    var files: [Item] = []
    var isEmpty: Bool { words.isEmpty && files.isEmpty }

    /// Where a file taken off a note goes, answering with where it ended up.
    nonisolated(unsafe) static var discard: (URL) throws -> URL? = { url in
        var landed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &landed)
        return landed as URL?
    }

    static func read(_ path: String) -> String? { Vault.read(path) }

    /// Puts things back as they were, and returns the change that does it over.
    /// Nothing is touched if anything has changed again since.
    func takeBack() throws -> Change {
        let manager = FileManager.default
        for note in words where Self.read(note.path) != note.after { throw MoveError.changedSince }
        for file in files {
            // To be taken off, it must be there; to come back, it must be in
            // the Trash still, with its place free.
            let ready = file.added ? manager.fileExists(atPath: file.home)
                : file.away.map { manager.fileExists(atPath: $0) } == true && !manager.fileExists(atPath: file.home)
            guard ready else { throw MoveError.changedSince }
        }
        var over = Change()
        // Files come back before the words that point at them.
        for file in files {
            if file.added {
                let away = try Self.discard(URL(fileURLWithPath: file.home))
                over.files.append(Item(home: file.home, away: away?.path, added: false))
            } else if let away = file.away {
                try manager.createDirectory(atPath: PageMover.parent(file.home), withIntermediateDirectories: true)
                try manager.moveItem(atPath: away, toPath: file.home)
                over.files.append(Item(home: file.home, away: nil, added: true))
            }
        }
        for note in words {
            if let before = note.before {
                try manager.createDirectory(atPath: PageMover.parent(note.path), withIntermediateDirectories: true)
                try Library.write(before, to: note.path, touching: note.touching)
            } else {
                _ = try Self.discard(URL(fileURLWithPath: note.path))
            }
            over.words.append(Words(path: note.path, before: note.after, after: note.before, touching: note.touching))
        }
        return over
    }

    /// Does `work` to the note at `path`, and answers with what it changed
    /// there: the words, and any files it added or says it took off.
    static func recording(_ path: String, touching: Bool = true, _ work: () throws -> [Item]) rethrows -> Change {
        let own = String(path.dropLast(3)) + "/" + Attachments.folderName
        let list = { Set((try? FileManager.default.contentsOfDirectory(atPath: own)) ?? []) }
        let before = read(path), had = list()
        let taken = try work()
        let after = read(path)
        var change = Change(files: taken)
        if before != after { change.words = [Words(path: path, before: before, after: after, touching: touching)] }
        change.files += list().subtracting(had).sorted().map { Item(home: own + "/" + $0, added: true) }
        return change
    }
}
