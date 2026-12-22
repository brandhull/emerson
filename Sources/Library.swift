import Foundation

enum LibraryError: LocalizedError {
    case emptyName, noteHasName, folderExists, reservedName, fixedFolder, dayTaken, missing, insideTemplate, keptFolder, privateTemplate

    var errorDescription: String? {
        switch self {
        case .emptyName: "Type a name first."
        case .noteHasName: "A note here already has that name."
        case .folderExists: "A folder here already has that name."
        case .reservedName: "Emerson uses that name itself. Pick another."
        case .fixedFolder: "Emerson needs this folder, so it can't be renamed or deleted."
        case .dayTaken: "That day has a newer note. Move or delete it first."
        case .privateTemplate: "A private note can't be used as a template. Remove its lock first."
        case .missing: "It is no longer in Recently Deleted."
        case .insideTemplate: "A note can't be made inside its own template."
        case .keptFolder: "Emerson keeps Daily, Templates and Recently Deleted for itself. Pick another folder."
        }
    }
}

/// A note or folder waiting in Recently Deleted.
struct Deleted: Identifiable, Equatable {
    var id: String          // the folder holding it in Recently Deleted
    var title: String
    var isFolder: Bool
    var original: String    // where it was, below the notes folder
    var parent: String?     // the page it was a sub-page of, below the notes folder
    var date: Date
}

/// What a deletion changed, so it can be taken straight back.
struct DeleteRecord {
    var entry: Deleted
    var parent: (path: String, before: String, after: String)?
}

/// Names, new folders, and deleting with a way back. Deleted items move to a
/// "Recently Deleted" folder among the notes, so they travel with them and stay
/// until moved to the Mac's Trash.
enum Library {
    static let binName = "Recently Deleted"
    private static var files: FileManager { .default }

    static func bin(_ root: String) -> String { root + "/" + binName }

    /// Every note's file below `root`, leaving out the deleted ones.
    static func noteFiles(_ root: String) -> [String] {
        (files.enumerator(atPath: root)?.allObjects as? [String] ?? [])
            .filter { $0.hasSuffix(".md") && !$0.hasPrefix(binName + "/") }
            .map { root + "/" + $0 }
    }

    /// A file's words, for mending its links. Nil for one that isn't text,
    /// which has none and mustn't stop a rename. One that can't be read at all
    /// still throws: its links might be left behind.
    static func linkable(_ path: String) throws -> String? {
        String(data: try Data(contentsOf: URL(fileURLWithPath: path)), encoding: .utf8)
    }

    /// Each folder's number of notes below it, for every note path given.
    static func folderCounts<S: Sequence>(of paths: S, root: String) -> [String: Int] where S.Element == String {
        var counts: [String: Int] = [:]
        for path in paths {
            // Cut at each "/" below the top: this runs for every note on every reload.
            var folder = path[...]
            while let cut = folder.lastIndex(of: "/") {
                folder = folder[..<cut]
                guard folder.utf8.count > root.utf8.count, folder.hasPrefix(root) else { break }
                counts[String(folder), default: 0] += 1
            }
        }
        return counts
    }

    /// Whether iCloud still holds a note this device doesn't have yet: a hidden
    /// ".name.icloud" stand-in sits where it will land, or the file is there
    /// with no words downloaded. Making a note of that name now would make a
    /// second one.
    static func isComingFromICloud(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let stand = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud").path
        if files.fileExists(atPath: stand) {
            try? files.startDownloadingUbiquitousItem(at: url)
            return true
        }
        return false
    }

    // MARK: Folder IDs

    /// A hidden file in a folder holding the folder's ID, so a link to the
    /// folder follows it through renames, moves and Recently Deleted.
    static let folderMarker = ".emerson-folder"

    /// The folder's ID, if it has one.
    static func folderID(_ folder: String) -> String? {
        guard let text = try? String(contentsOfFile: folder + "/" + folderMarker, encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.range(of: #"^[a-z0-9]{6,16}$"#, options: .regularExpression) == nil ? nil : id
    }

    /// The folder's ID, giving it one the first time.
    static func ensureFolderID(_ folder: String) throws -> String {
        if let id = folderID(folder) { return id }
        let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let id = String((0..<10).map { _ in letters.randomElement()! })
        var failure: Error?
        var blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: URL(fileURLWithPath: folder + "/" + folderMarker),
                                       options: .forReplacing, error: &blocked) { target in
            do { try (id + "\n").write(to: target, atomically: true, encoding: .utf8) } catch { failure = error }
        }
        if let failure = failure ?? blocked { throw failure }
        return id
    }

    /// The folder with this ID, anywhere below `root`.
    static func folder(withID id: String, root: String) -> String? {
        guard let walk = files.enumerator(atPath: root) else { return nil }
        for case let name as String in walk {
            if name == binName { walk.skipDescendants(); continue }
            guard name.hasSuffix("/" + folderMarker) || name == folderMarker else { continue }
            let folder = root + (name == folderMarker ? "" : "/" + String(name.dropLast(folderMarker.count + 1)))
            if folderID(folder) == id { return folder }
        }
        return nil
    }

    /// The top folder and the ones Emerson finds by name.
    static func isFixed(_ folder: String, root: String) -> Bool {
        [root, root + "/Daily", root + "/Templates", bin(root)].contains(folder)
    }

    /// A title made safe to name a file with.
    static func fileName(_ title: String) -> String {
        var name = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? "Untitled" : String(name.prefix(100))
    }

    /// `name`, numbered if a note or folder in `dir` already goes by it.
    static func free(_ name: String, in dir: String) -> String {
        var result = name, number = 1
        while files.fileExists(atPath: "\(dir)/\(result).md") || files.fileExists(atPath: "\(dir)/\(result)") {
            number += 1
            result = "\(name) \(number)"
        }
        return result
    }

    // MARK: Titles

    static func title(of text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---"),
              let line = lines[..<end].first(where: { $0.hasPrefix("title: ") }) else { return nil }
        let raw = String(line.dropFirst(7))
        return (try? JSONDecoder().decode(String.self, from: Data(raw.utf8))) ?? raw
    }

    private static func quoted(_ title: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(title)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    static func setting(title: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        let line = "title: " + quoted(title)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            return "---\n\(line)\n---\n\n" + text
        }
        if let i = lines[..<end].firstIndex(where: { $0.hasPrefix("title: ") }) { lines[i] = line }
        else { lines.insert(line, at: end) }
        return lines.joined(separator: "\n")
    }

    /// Gives links to `page` that are worded with its old title the new one.
    private static func relabeling(_ text: String, in folder: String, page: String, from old: String, to new: String) -> String {
        let link = try! NSRegularExpression(pattern: #"\[((?:\\.|[^\]\\\n])*)\]\(([^)\s]+)\)"#)
        let result = NSMutableString(string: text)
        let escaped = { (s: String) in s.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]") }
        for match in link.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let label = (text as NSString).substring(with: match.range(at: 1))
            let raw = (text as NSString).substring(with: match.range(at: 2))
            guard label == escaped(old) || label == old, !raw.contains(":"),
                  PageMover.normalized(folder + "/" + (raw.removingPercentEncoding ?? raw)) == page else { continue }
            result.replaceCharacters(in: match.range(at: 1), with: escaped(new))
        }
        return result as String
    }

    // MARK: Writing

    /// Writes a note's file. Saving puts a new file in its place, so the date
    /// the note was made is carried across. Not `touching` keeps the date it
    /// was last edited too.
    static func write(_ text: String, to path: String, touching: Bool = true) throws {
        let old = try? files.attributesOfItem(atPath: path)
        // A locked note's words are encrypted whenever they are written.
        var text = text
        if Vault.isLocked(text) {
            if !Vault.isSealed(text) { text = try Vault.sealing(text) }
            else if !Vault.isWhole(text) { throw VaultError.locked }
        }
        // Through a file coordinator, so iCloud and other devices are told of the
        // change properly and never see a half-written note.
        var failure: Error?
        var blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: URL(fileURLWithPath: path), options: .forReplacing, error: &blocked) { target in
            do { try text.write(to: target, atomically: true, encoding: .utf8) } catch { failure = error }
        }
        if let failure { throw failure }
        if let blocked { throw blocked }
        var kept: [FileAttributeKey: Any] = [:]
        kept[.creationDate] = old?[.creationDate]
        if !touching { kept[.modificationDate] = old?[.modificationDate] }
        if !kept.isEmpty { try? files.setAttributes(kept, ofItemAtPath: path) }
    }

    /// The header lines every new note starts with: what it is known by, and
    /// when it was made.
    static func identity() -> [String] {
        ["id: \(UUID().uuidString)", "created: \(ISO8601DateFormatter().string(from: Date()))"]
    }

    /// A copy of a note, made into a note of its own.
    static func asNew(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return text }
        let kept = lines[1..<end].filter { !$0.hasPrefix("id: ") && !$0.hasPrefix("created: ") }
        lines.replaceSubrange(1..<end, with: identity() + kept)
        return lines.joined(separator: "\n")
    }

    /// An empty note under the given title.
    static func blank(titled title: String) -> String {
        (["---"] + identity() + ["title: \(quoted(title))", "---", "", ""]).joined(separator: "\n")
    }

    enum Saved: Equatable {
        case written, unchanged, gone
        case conflict(copy: String)    // someone else changed the page meanwhile
    }

    /// Writes a page's edited words under its header. `was` is what the page
    /// said when editing began or was last saved; if the file says something
    /// else now, the file is left alone and the edit goes into a note beside it.
    static func save(_ body: String, to path: String, was: String) throws -> Saved {
        guard let text = Vault.read(path) else { return .gone }
        let lines = text.components(separatedBy: "\n")
        let start = TaskLines.bodyStart(lines)
        let trim = { (s: String) in s.trimmingCharacters(in: .newlines) }
        let now = trim(lines[start...].joined(separator: "\n"))
        if now == trim(body) { return .unchanged }
        let head = start > 0 ? lines[..<start].joined(separator: "\n") + "\n\n" : ""
        guard now == trim(was) else {
            let base = String(path.dropLast(3))
            let dir = PageMover.parent(path)
            let name = free((base as NSString).lastPathComponent + " (my edit)", in: dir)
            let title = (self.title(of: text) ?? (base as NSString).lastPathComponent) + " (my edit)"
            let copy = "\(dir)/\(name).md"
            var mine = blank(titled: title) + trim(body) + "\n"
            // A private note's words stay private in the copy.
            if Vault.isLocked(text) { mine = try Vault.privately(mine, like: text) }
            try write(mine, to: copy)
            return .conflict(copy: copy)
        }
        try write(head + trim(body) + "\n", to: path)
        return .written
    }

    /// Makes the empty file of a sub-page under `path`, and returns where it is
    /// and its title. Nothing is listed on the page.
    static func makeSubPage(_ typed: String, under path: String) throws -> (file: String, title: String) {
        let title = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw LibraryError.emptyName }
        let folder = String(path.dropLast(3))
        try Coordinated.makeDirectory(folder, intermediate: true)
        let name = free(fileName(title), in: folder)
        try write(blank(titled: title), to: "\(folder)/\(name).md")
        return ("\(folder)/\(name).md", title)
    }

    /// Makes an empty sub-page under `path` and returns the row that lists it.
    /// The row is for the caller to put on the page.
    static func newSubPage(_ typed: String, under path: String) throws -> String {
        let (file, title) = try makeSubPage(typed, under: path)
        let name = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = String(path.dropLast(3))
        let label = title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(label)](\(PageMover.encoded((folder as NSString).lastPathComponent))/\(PageMover.encoded(name)).md)"
    }

    // MARK: Templates

    /// Makes a note in `folder` from the template at `template`, with its
    /// sub-notes and files. Links still arrive where they did, every note is a
    /// note of its own, and tasks start open.
    static func copy(template: String, titled typed: String, in folder: String) throws -> String {
        let base = String(template.dropLast(3))
        let source = try String(contentsOfFile: template, encoding: .utf8)
        let old = title(of: source) ?? (base as NSString).lastPathComponent
        let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = wanted.isEmpty ? old : wanted
        // A note can't be made inside the template it is made from.
        guard !(folder + "/").hasPrefix(base + "/") else { throw LibraryError.insideTemplate }
        // A copy of a private note couldn't be opened, so none is made.
        let below = (files.enumerator(atPath: base)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".md") }
        for note in [template] + below.map({ base + "/" + $0 })
        where (try? String(contentsOfFile: note, encoding: .utf8)).map(Vault.isLocked) == true {
            throw LibraryError.privateTemplate
        }
        try Coordinated.makeDirectory(folder, intermediate: true)
        let new = "\(folder)/\(free(fileName(title), in: folder))"
        let move = Relocation(from: base, to: new)

        var notes = [(from: template, to: new + ".md")]
        if files.fileExists(atPath: base) {
            try files.copyItem(atPath: base, toPath: new)
            notes += (files.enumerator(atPath: new)?.allObjects as? [String] ?? [])
                // A markdown file attached to a note is not one of the notes.
                .filter { $0.hasSuffix(".md") && !("/" + $0).contains("/" + Attachments.folderName + "/") }
                .map { (from: base + "/" + $0, to: new + "/" + $0) }
        }
        for note in notes {
            var text = try String(contentsOfFile: note.from, encoding: .utf8)
            let here = PageMover.parent(note.to)
            text = PageMover.relinking(text, from: PageMover.parent(note.from), to: here, move)
            text = relabeling(text, in: here, page: new + ".md", from: old, to: title)
            var lines = text.components(separatedBy: "\n")
            TaskLines.reopen(&lines)
            text = asNew(lines.joined(separator: "\n"))
            if note.from == template { text = setting(title: title, in: text) }
            try write(text, to: note.to)
        }
        return new + ".md"
    }

    // MARK: Renaming

    /// Gives a note a new title. Its file and sub-pages take the name, and
    /// links to it follow.
    static func rename(_ path: String, to newTitle: String, root: String) throws -> MoveRecord {
        let base = String(path.dropLast(3))
        let dir = PageMover.parent(base), old = (base as NSString).lastPathComponent
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw LibraryError.emptyName }
        let oldTitle = self.title(of: try String(contentsOfFile: path, encoding: .utf8)) ?? old
        if title == oldTitle { throw MoveError.alreadyThere }
        var name = fileName(title)
        // A change of capitals only is the same file to the Mac.
        if name.lowercased() != old.lowercased() { name = free(name, in: dir) }
        let move = Relocation(from: base, to: "\(dir)/\(name)")

        var rewritten: [(path: String, before: String, after: String)] = []
        for file in noteFiles(root) {
            guard let before = try linkable(file) else { continue }
            var after = relabeling(before, in: PageMover.parent(file), page: path, from: oldTitle, to: title)
            after = PageMover.relinking(after, from: PageMover.parent(file), to: PageMover.parent(move.map(file)), move)
            if file == path { after = setting(title: title, in: after) }
            if after != before { rewritten.append((move.map(file), before, after)) }
        }
        try PageMover.relocate(move)
        for file in rewritten { try write(file.after, to: file.path) }
        return MoveRecord(relocation: move, rewritten: rewritten)
    }

    /// Moves a folder to another, with its notes, and repairs the links that
    /// cross its edge. A name already there is numbered ("Plans 2").
    static func moveFolder(_ folder: String, into target: String, root: String) throws -> MoveRecord {
        try checkMove(folder: folder, into: target, root: root)
        let old = (folder as NSString).lastPathComponent
        if target == root, ["daily", "templates", binName.lowercased()].contains(old.lowercased()) {
            throw LibraryError.reservedName
        }
        return try relocateFolder(Relocation(from: folder, to: "\(target)/\(free(old, in: target))"), root: root)
    }

    /// Whether a folder can go into another.
    static func checkMove(folder: String, into target: String, root: String) throws {
        guard !isFixed(folder, root: root) else { throw LibraryError.fixedFolder }
        if target == folder || target.hasPrefix(folder + "/") { throw MoveError.intoItself }
        if target == PageMover.parent(folder) { throw MoveError.alreadyThere }
        // Daily, Templates and the bin hold only what Emerson puts there.
        let kept = [root + "/Daily", root + "/Templates", bin(root)]
        if kept.contains(where: { target == $0 || target.hasPrefix($0 + "/") }) { throw LibraryError.keptFolder }
    }

    /// Moves or renames a folder, keeping every link pointing where it did.
    private static func relocateFolder(_ move: Relocation, root: String) throws -> MoveRecord {
        var rewritten: [(path: String, before: String, after: String)] = []
        for file in noteFiles(root) {
            guard let before = try linkable(file) else { continue }
            let after = PageMover.relinking(before, from: PageMover.parent(file), to: PageMover.parent(move.map(file)), move)
            if after != before { rewritten.append((move.map(file), before, after)) }
        }
        try PageMover.shift(move.from, to: move.to)
        for file in rewritten { try write(file.after, to: file.path) }
        return MoveRecord(relocation: move, rewritten: rewritten, isFolder: true)
    }

    private static func folderName(_ typed: String, in parent: String, root: String, now: String?) throws -> String {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryError.emptyName }
        name = fileName(name)
        if parent == root, ["daily", "templates", binName.lowercased()].contains(name.lowercased()) {
            throw LibraryError.reservedName
        }
        let path = "\(parent)/\(name)"
        if path.lowercased() != now?.lowercased() {
            // A folder named like a note would be taken for its sub-pages.
            if files.fileExists(atPath: path + ".md") { throw LibraryError.noteHasName }
            if files.fileExists(atPath: path) { throw LibraryError.folderExists }
        }
        return name
    }

    static func newFolder(_ typed: String, in parent: String, root: String) throws -> String {
        let path = "\(parent)/\(try folderName(typed, in: parent, root: root, now: nil))"
        try Coordinated.makeDirectory(path, intermediate: false)
        return path
    }

    /// Renames a folder, and with it the folder's Tasks document, which is
    /// known by the folder's name. Undo the records last first.
    static func renameFolder(_ folder: String, to typed: String, root: String) throws -> [MoveRecord] {
        guard !isFixed(folder, root: root) else { throw LibraryError.fixedFolder }
        let parent = PageMover.parent(folder), old = (folder as NSString).lastPathComponent
        let name = try folderName(typed, in: parent, root: root, now: folder)
        if name == old { throw MoveError.alreadyThere }
        let move = Relocation(from: folder, to: "\(parent)/\(name)")
        var records = [try relocateFolder(move, root: root)]

        let tasks = "\(move.to)/\(old) Tasks.md"
        if let text = try? String(contentsOfFile: tasks, encoding: .utf8), title(of: text) == old + " Tasks" {
            records.append(try rename(tasks, to: name + " Tasks", root: root))
        }
        return records
    }

    // MARK: Links kept through a deletion

    /// A note a deleted one links to, known by the ID that stays with it
    /// through renames and moves.
    private struct Target: Codable {
        var id: String
        var title: String
    }

    private static func noteID(of text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        return lines[..<end].first { $0.hasPrefix("id: ") }.map { String($0.dropFirst(4)) }
    }

    /// The links to files in a note's text: where the label and address are, and
    /// the path each one arrives at from `folder`.
    private static func links(in text: String, from folder: String) -> [(label: NSRange, address: NSRange, path: String)] {
        let link = try! NSRegularExpression(pattern: #"\[((?:\\.|[^\]\\\n])*)\]\(([^)\s]+)\)"#)
        return link.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            let raw = (text as NSString).substring(with: match.range(at: 2))
            guard !raw.contains(":") else { return nil }   // a web address
            let path = PageMover.normalized(folder + "/" + (raw.removingPercentEncoding ?? raw))
            return (match.range(at: 1), match.range(at: 2), path)
        }
    }

    /// The note a path belongs to: itself, or the one an attached file is on.
    private static func owner(of path: String) -> String? {
        if let files = path.range(of: "/" + Attachments.folderName + "/") { return path[..<files.lowerBound] + ".md" }
        return path.hasSuffix(".md") ? path : nil
    }

    /// The notes that `leaving` link to and that are staying, or went before.
    private static func targets(of leaving: [String], root: String) -> [String: Target] {
        // Where each note already in Recently Deleted used to be.
        var gone: [String: String] = [:]
        for entry in deleted(root) {
            let holder = bin(root) + "/" + entry.id
            let above = PageMover.parent(root + "/" + entry.original)
            for case let file as String in files.enumerator(atPath: holder)?.allObjects ?? [] where file.hasSuffix(".md") {
                gone[above + "/" + file] = holder + "/" + file
            }
        }
        var found: [String: Target] = [:]
        for file in leaving {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            for link in links(in: text, from: PageMover.parent(file)) {
                guard let note = owner(of: link.path), note.hasPrefix(root + "/"), !leaving.contains(note),
                      let other = (try? String(contentsOfFile: note, encoding: .utf8))
                        ?? gone[note].flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }),
                      let id = noteID(of: other) else { continue }
                let name = (String(note.dropLast(3)) as NSString).lastPathComponent
                found[below(root, note)] = Target(id: id, title: title(of: other) ?? name)
            }
        }
        return found
    }

    /// Points restored notes at the notes they linked to, wherever those are
    /// now. A link worded with a note's old title takes the new one.
    private static func reconnect(_ restored: [String], to targets: [String: Target], root: String) throws {
        let read = { (path: String) in try? String(contentsOfFile: path, encoding: .utf8) }
        var places: [String: String]?     // every note by its ID, read only if needed
        let escaped = { (s: String) in s.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]") }
        for file in restored {
            guard let before = try linkable(file) else { continue }
            let folder = PageMover.parent(file)
            let after = NSMutableString(string: before)
            for link in links(in: before, from: folder).reversed() {
                guard let note = owner(of: link.path), note.hasPrefix(root + "/"),
                      let target = targets[below(root, note)],
                      read(note).flatMap(noteID) != target.id else { continue }
                if places == nil {
                    places = [:]
                    for path in noteFiles(root) {
                        if let id = read(path).flatMap(noteID) { places?[id] = path }
                    }
                }
                guard let now = places?[target.id] else { continue }
                let attached = note != link.path
                let wanted = attached ? String(now.dropLast(3)) + link.path.dropFirst(note.count - 3) : now
                after.replaceCharacters(in: link.address,
                                        with: PageMover.encoded(PageMover.relativePath(wanted, from: folder)))
                let label = (before as NSString).substring(with: link.label)
                if !attached, label == escaped(target.title) || label == target.title,
                   let new = read(now).flatMap(title(of:)) {
                    after.replaceCharacters(in: link.label, with: escaped(new))
                }
            }
            if after as String != before { try write(after as String, to: file) }
        }
    }

    /// Keeps deleted items up with a rename or move of the folder or page they
    /// came out of, so they go back inside it and links to them still arrive.
    /// `until` leaves alone anything deleted after that moment.
    static func follow(_ move: Relocation, root: String, until: Date = .distantFuture) throws {
        let waiting = deleted(root)
        for entry in waiting {
            let original = root + "/" + entry.original
            guard original.hasPrefix(move.from + "/"), entry.date <= until else { continue }
            // If what really held it was deleted too, whatever moved is a
            // newcomer that took the name.
            let replaced = waiting.contains { other in
                let path = root + "/" + other.original
                let base = other.isFolder ? path : String(path.dropLast(3))
                return other.id != entry.id && other.date >= entry.date && original.hasPrefix(base + "/")
                    && (base == move.from || base.hasPrefix(move.from + "/") || move.from.hasPrefix(base + "/"))
            }
            let holder = bin(root) + "/" + entry.id
            guard !replaced, let data = files.contents(atPath: holder + "/info.json") else { continue }
            var info = try JSONDecoder().decode(Info.self, from: data)

            // The files still read as they did where they were; make them read
            // as they would in the new place.
            let above = PageMover.parent(original)
            for case let file as String in files.enumerator(atPath: holder)?.allObjects ?? [] where file.hasSuffix(".md") {
                let path = holder + "/" + file, was = above + "/" + file
                guard let before = try linkable(path) else { continue }
                let after = PageMover.relinking(before, from: PageMover.parent(was),
                                                to: PageMover.parent(move.map(was)), move)
                if after != before { try write(after, to: path) }
            }
            let moved = { (path: String) in below(root, move.map(root + "/" + path)) }
            info.original = moved(info.original)
            info.parent = info.parent.map(moved)
            info.links = info.links.map { links in
                Dictionary(links.map { (moved($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
            }
            try JSONEncoder().encode(info).write(to: URL(fileURLWithPath: holder + "/info.json"))
        }
    }

    // MARK: Deleting

    private struct Info: Codable {
        var title: String
        var isFolder: Bool
        var original: String
        var parent: String?
        var date: Date
        var links: [String: Target]?   // by path below the notes folder
    }

    private static func below(_ root: String, _ path: String) -> String { String(path.dropFirst(root.count + 1)) }

    /// Makes a place in Recently Deleted and notes there what is coming.
    private static func box(_ info: Info, root: String) throws -> Deleted {
        let id = UUID().uuidString
        let folder = bin(root) + "/" + id
        try Coordinated.makeDirectory(folder, intermediate: true)
        try JSONEncoder().encode(info).write(to: URL(fileURLWithPath: folder + "/info.json"))
        return Deleted(id: id, title: info.title, isFolder: info.isFolder, original: info.original,
                       parent: info.parent, date: info.date)
    }

    /// Moves a note and its sub-pages to Recently Deleted. A parent page loses
    /// the row that listed it.
    static func delete(_ path: String, root: String, now: Date = Date()) throws -> DeleteRecord {
        let base = String(path.dropLast(3))
        let dir = PageMover.parent(path), name = (base as NSString).lastPathComponent
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let above = files.fileExists(atPath: dir + ".md") ? dir + ".md" : nil
        var parent: (path: String, before: String, after: String)?
        if let above {
            let before = try String(contentsOfFile: above, encoding: .utf8)
            parent = (above, before, PageMover.removingCard(for: path, from: before, in: PageMover.parent(above)))
        }
        let entry = try box(Info(title: title(of: text) ?? name, isFolder: false, original: below(root, path),
                                 parent: above.map { below(root, $0) }, date: now,
                                 links: targets(of: [path] + noteFiles(root).filter { $0.hasPrefix(base + "/") }, root: root)),
                            root: root)
        let to = "\(bin(root))/\(entry.id)/\(name)"
        try PageMover.relocate(Relocation(from: base, to: to))
        if let parent { try write(parent.after, to: parent.path) }
        // A page whose last sub-page left no longer needs its folder.
        if above != nil, PageMover.isEmpty(dir) { try Coordinated.remove(dir) }
        return DeleteRecord(entry: entry, parent: parent)
    }

    static func deleteFolder(_ folder: String, root: String, now: Date = Date()) throws -> DeleteRecord {
        guard !isFixed(folder, root: root) else { throw LibraryError.fixedFolder }
        let name = (folder as NSString).lastPathComponent
        let links = targets(of: noteFiles(root).filter { $0.hasPrefix(folder + "/") }, root: root)
        let entry = try box(Info(title: name, isFolder: true, original: below(root, folder), parent: nil, date: now,
                                 links: links), root: root)
        try Coordinated.move(folder, to: "\(bin(root))/\(entry.id)/\(name)")
        return DeleteRecord(entry: entry, parent: nil)
    }

    /// What is in Recently Deleted, newest first.
    static func deleted(_ root: String) -> [Deleted] {
        ((try? files.contentsOfDirectory(atPath: bin(root))) ?? []).compactMap { id in
            guard let data = files.contents(atPath: "\(bin(root))/\(id)/info.json"),
                  let info = try? JSONDecoder().decode(Info.self, from: data) else { return nil }
            return Deleted(id: id, title: info.title, isFolder: info.isFolder, original: info.original,
                           parent: info.parent, date: info.date)
        }
        .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// Puts a deleted item back where it was and returns its path. A taken name
    /// gets a number; a sub-page whose parent has gone becomes a document in
    /// the nearest folder that remains.
    @discardableResult
    static func restore(_ asked: Deleted, root: String) throws -> String {
        // Where it belongs may have been renamed since `asked` was listed.
        guard let entry = deleted(root).first(where: { $0.id == asked.id }) else { throw LibraryError.missing }
        let holder = bin(root) + "/" + entry.id
        let original = root + "/" + entry.original
        let ending = entry.isFolder ? "" : ".md"
        let originalBase = String(original.dropLast(ending.count))
        let name = (originalBase as NSString).lastPathComponent
        guard files.fileExists(atPath: "\(holder)/\(name)\(ending)") else { throw LibraryError.missing }

        var dir = PageMover.parent(original)
        var above: String?
        if let parent = entry.parent.map({ root + "/" + $0 }) {
            if files.fileExists(atPath: parent) {
                above = parent
            } else {
                dir = PageMover.parent(parent)
                while dir != root, !files.fileExists(atPath: dir) { dir = PageMover.parent(dir) }
                if files.fileExists(atPath: dir + ".md") { above = dir + ".md" }
            }
        }
        // A daily note is only that under its own date.
        if dir == root + "/Daily", files.fileExists(atPath: "\(dir)/\(name)\(ending)") { throw LibraryError.dayTaken }
        try Coordinated.makeDirectory(dir, intermediate: true)
        let newName = free(name, in: dir)
        let move = Relocation(from: originalBase, to: "\(dir)/\(newName)")
        // Something else may have taken the old place since.
        let taken = files.fileExists(atPath: originalBase + ending)

        if entry.isFolder {
            try Coordinated.move("\(holder)/\(name)", to: move.to)
        } else {
            try PageMover.relocate(Relocation(from: "\(holder)/\(name)", to: move.to))
        }
        if move.from != move.to {
            for file in noteFiles(root) {
                let old = move.reversed.map(file)
                // Links elsewhere now mean whatever holds the old place.
                if taken, old == file { continue }
                guard let before = try linkable(file) else { continue }
                let after = PageMover.relinking(before, from: PageMover.parent(old), to: PageMover.parent(file), move)
                if after != before { try write(after, to: file) }
            }
        }
        if let data = files.contents(atPath: holder + "/info.json"),
           let links = try? JSONDecoder().decode(Info.self, from: data).links {
            let own = entry.isFolder ? [] : [move.to + ".md"]
            try reconnect(own + noteFiles(root).filter { $0.hasPrefix(move.to + "/") }, to: links, root: root)
        }
        if let above {
            let path = move.to + ".md"
            let text = try Vault.text(above)
            let listed = text.components(separatedBy: "\n").compactMap(PageMover.cardTarget)
                .contains { PageMover.normalized(PageMover.parent(above) + "/" + $0) == path }
            // A closed private note can't take a row; the note still goes back.
            if !listed, !Vault.isSealed(text) {
                let folder = (dir as NSString).lastPathComponent
                let label = entry.title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                let card = "[\(label)](\(PageMover.encoded(folder))/\(PageMover.encoded(newName)).md)"
                try write(PageMover.addingCard(card, to: text, folder: folder), to: above)
            }
        }
        try Coordinated.remove(holder)
        // Anything deleted from inside it earlier goes where it went.
        if move.from != move.to { try follow(move, root: root, until: entry.date) }
        return move.to + ending
    }

    /// Takes a deletion straight back, leaving the parent page exactly as it
    /// was if nothing has touched it since.
    @discardableResult
    static func undo(_ record: DeleteRecord, root: String) throws -> String {
        let untouched = record.parent.map { (try? String(contentsOfFile: $0.path, encoding: .utf8)) == $0.after } ?? false
        let path = try restore(record.entry, root: root)
        if untouched, let parent = record.parent, path == root + "/" + record.entry.original,
           files.fileExists(atPath: parent.path) {
            try write(parent.before, to: parent.path)
        }
        return path
    }

    /// Hands an item to the Mac's Trash.
    static func discard(_ entry: Deleted, root: String) throws {
        try files.trashItem(at: URL(fileURLWithPath: bin(root) + "/" + entry.id), resultingItemURL: nil)
    }
}

/// File changes that tell iCloud (and so the other devices) about themselves.
/// A move or removal made without a coordinator can go unnoticed on iPhone and
/// iPad, so the change stays on that one device.
enum Coordinated {
    static func move(_ from: String, to: String) throws {
        var failure: Error?, blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: URL(fileURLWithPath: from), options: .forMoving,
                                       writingItemAt: URL(fileURLWithPath: to), options: .forReplacing,
                                       error: &blocked) { source, target in
            do { try FileManager.default.moveItem(at: source, to: target) } catch { failure = error }
        }
        if let failure { throw failure }
        if let blocked { throw blocked }
    }

    static func remove(_ path: String) throws {
        var failure: Error?, blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: URL(fileURLWithPath: path), options: .forDeleting, error: &blocked) { target in
            do { try FileManager.default.removeItem(at: target) } catch { failure = error }
        }
        if let failure { throw failure }
        if let blocked { throw blocked }
    }

    static func makeDirectory(_ path: String, intermediate: Bool) throws {
        var failure: Error?, blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: URL(fileURLWithPath: path), options: [], error: &blocked) { target in
            do { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: intermediate) } catch { failure = error }
        }
        if let failure { throw failure }
        if let blocked { throw blocked }
    }
}
