import Foundation

enum AttachmentError: LocalizedError {
    case folder

    var errorDescription: String? { "Folders can't be attached, only files." }
}

/// Files kept with a note. A copy goes in `_files` inside the page's own
/// folder, so it moves with the page; a link leaves the original where it is.
enum Attachments {
    static let folderName = "_files"

    /// A place on a page: ahead of the line numbered `line` in its body (the
    /// text after the front matter), which reads `text`.
    struct Spot: Equatable {
        var line: Int
        var text: String
    }

    /// Puts the file's row at `spot`, or at the end of the page without one or
    /// if the page no longer reads that way. Returns the spot as it is
    /// afterwards, so a further file lands next.
    @discardableResult
    static func add(_ source: URL, to path: String, linking: Bool, at spot: Spot? = nil) throws -> Spot? {
        try check(source)
        try Vault.refuseSealed(path)
        return try NoteFile.edit(path) { lines in
            let row = [try keep(source, for: path, linking: linking)]
            var first = TaskLines.bodyStart(lines)
            while first < lines.count, lines[first].isEmpty { first += 1 }
            guard let spot, lines.indices.contains(first + spot.line), lines[first + spot.line] == spot.text else {
                TaskLines.appendParagraph(row, to: &lines)
                return nil
            }
            let count = lines.count
            TaskLines.insertParagraph(row, before: first + spot.line, in: &lines)
            // At the top of a page the new row becomes the body's first line.
            var now = TaskLines.bodyStart(lines)
            while now < lines.count, lines[now].isEmpty { now += 1 }
            return Spot(line: first + spot.line + lines.count - count - now, text: spot.text)
        }.result
    }

    static func check(_ source: URL) throws {
        let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        if values.isDirectory == true, values.isPackage != true { throw AttachmentError.folder }
    }

    /// Copies a file in beside the page, or only notes where it is, and returns
    /// the line that stands for it: a picture for an image, a row for anything
    /// else. The page itself isn't changed.
    static func keep(_ source: URL, for path: String, linking: Bool) throws -> String {
        try check(source)
        try Vault.refuseSealed(path)
        let name = source.lastPathComponent
        let target: String
        if linking {
            target = "file://" + PageMover.encoded(source.standardizedFileURL.path)
        } else {
            let place = try room(for: name, beside: path)
            try FileManager.default.copyItem(atPath: source.path, toPath: place.file)
            target = place.target
        }
        return row(name, target, picture: Media.isPicture(source))
    }

    /// The same for something that isn't a file yet, such as a pasted picture.
    static func keep(_ data: Data, named name: String, for path: String) throws -> String {
        try Vault.refuseSealed(path)
        let place = try room(for: name, beside: path)
        try data.write(to: URL(fileURLWithPath: place.file), options: .atomic)
        return row((place.file as NSString).lastPathComponent, place.target,
                   picture: Media.isPicture(URL(fileURLWithPath: place.file)))
    }

    /// An unused place for a file of this name among the page's own, and the
    /// link that reaches it from the page.
    private static func room(for name: String, beside path: String) throws -> (file: String, target: String) {
        let files = FileManager.default
        let base = String(path.dropLast(3))
        let folder = base + "/" + folderName
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let stem = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        var unique = name, number = 1
        while files.fileExists(atPath: folder + "/" + unique) {
            number += 1
            unique = "\(stem) \(number)" + (ending.isEmpty ? "" : ".\(ending)")
        }
        let target = [(base as NSString).lastPathComponent, folderName, unique].map(PageMover.encoded).joined(separator: "/")
        return (folder + "/" + unique, target)
    }

    private static func row(_ name: String, _ target: String, picture: Bool) -> String {
        // A picture is described by its name without the ending.
        let words = picture ? (name as NSString).deletingPathExtension : name
        let shown = words.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return (picture ? "!" : "") + "[\(shown)](\(target))"
    }

    /// Takes a picture off the page, as for a file.
    @discardableResult
    static func remove(_ picture: Media.Picture, from path: String) throws -> [Change.Item] {
        try remove(from: path, url: picture.url, linked: picture.linked) {
            Media.picture($0, page: path) == picture || Media.listedPicture($0, page: path)?.picture == picture
        }
    }

    /// Takes a file's row off the page. A copy nothing else on the page uses
    /// goes to the Trash; an original is never touched. Both answer with what
    /// went to the Trash.
    @discardableResult
    static func remove(_ file: Media.File, from path: String) throws -> [Change.Item] {
        try remove(from: path, url: file.url, linked: file.linked) {
            Media.singleLink($0).flatMap { Media.file($0, page: path) } == file
        }
    }

    private static func remove(from path: String, url: URL, linked: Bool, row: (String) -> Bool) throws -> [Change.Item] {
        try Vault.refuseSealed(path)
        let edit = try NoteFile.edit(path) { lines in
            let code = TaskLines.codeLines(lines)
            guard let i = lines.indices.first(where: { !code.contains($0) && row(lines[$0]) }) else { return false }
            lines.remove(at: i)
            while i > 0, i < lines.count, lines[i].isEmpty, lines[i - 1].isEmpty { lines.remove(at: i) }
            return true
        }
        guard edit.result, let text = edit.words.after else { return [] }
        let stillUsed = text.contains(folderName + "/" + PageMover.encoded(url.lastPathComponent) + ")")
        // Only a copy among the page's own files is Emerson's to throw away.
        let own = url.path.hasPrefix(String(path.dropLast(3)) + "/" + folderName + "/")
        guard !linked, own, !stillUsed, FileManager.default.fileExists(atPath: url.path) else { return [] }
        let away = try Change.discard(url)
        return [Change.Item(home: url.path, away: away?.path, added: false)]
    }
}
