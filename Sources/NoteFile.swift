import Foundation

enum SafetyError: LocalizedError {
    case unreadable(String), taskChanged, folderMissing, folderInside

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): "“\(name)” can't be read, so nothing was changed."
        case .taskChanged: "That task changed elsewhere. Nothing was checked; look again and retry."
        case .folderMissing: "The notes folder can't be found, so nothing was saved."
        case .folderInside: "Pick a folder outside your current notes folder and outside the backups."
        }
    }
}

/// The one way to change the lines of a note that is already there, used by the
/// app and by the server Claude talks to. (The editors save whole pages, with
/// `Library.save`; moving and renaming relink many notes at once.)
///
/// The app goes through `NoteStore`, which also has open editors save first and
/// reads the folder again afterwards.
enum NoteFile {
    /// Reads the note, lets `change` alter its lines, and writes it if they
    /// differ. Nothing is written if the note can't be read or `change` throws.
    /// A private note that isn't open keeps its words: only its header (a star,
    /// a pin, the font) may change. Answers with what the file said before and
    /// after, which is what Undo needs.
    @discardableResult
    static func edit<Result>(_ path: String, touching: Bool = true,
                             _ change: (inout [String]) throws -> Result) throws -> (result: Result, words: Change.Words) {
        guard let before = Change.read(path) else {
            throw SafetyError.unreadable(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        }
        var lines = before.components(separatedBy: "\n")
        let result = try change(&lines)
        let after = lines.joined(separator: "\n")
        if after != before {
            if Vault.isSealed(before), words(after) != words(before) { throw VaultError.locked }
            try Library.write(after, to: path, touching: touching)
        }
        return (result, Change.Words(path: path, before: before, after: after, touching: touching))
    }

    private static func words(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        return lines[TaskLines.bodyStart(lines)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
}
