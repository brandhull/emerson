import Foundation

/// Earlier versions of notes: the words only, one small file each, kept on this
/// Mac for up to 60 days and thinned out as they age.
enum History {
    static let days = 60
    private static var files: FileManager { .default }
    /// Marks the version just before a large part of a note was removed, which
    /// thinning leaves alone.
    private static let cut = " before cut"

    struct Version: Equatable {
        var file: String
        var date: Date
        var beforeCut: Bool
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return formatter
    }()

    /// The versions kept in `folder`, oldest first.
    static func versions(in folder: String) -> [Version] {
        ((try? files.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name -> Version? in
            guard name.hasSuffix(".md") else { return nil }
            var base = String(name.dropLast(3))
            let marked = base.hasSuffix(cut)
            if marked { base = String(base.dropLast(cut.count)) }
            return stamp.date(from: base).map { Version(file: folder + "/" + name, date: $0, beforeCut: marked) }
        }
        .sorted { $0.date < $1.date }
    }

    static func read(_ version: Version) -> String? { try? String(contentsOfFile: version.file, encoding: .utf8) }

    /// Keeps `body` as the newest version, unless it says what the last one
    /// does, and thins the older ones.
    static func record(_ body: String, in folder: String, now: Date = Date()) throws {
        let kept = versions(in: folder)
        let last = kept.last.flatMap(read)
        if last == body { return }
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        if let latest = kept.last, let last, !latest.beforeCut, isCut(from: last, to: body) {
            try files.moveItem(atPath: latest.file, toPath: String(latest.file.dropLast(3)) + cut + ".md")
        }
        // Two in the same thousandth of a second stay two.
        var time = now
        while files.fileExists(atPath: "\(folder)/\(stamp.string(from: time)).md") { time += 0.001 }
        try body.write(toFile: "\(folder)/\(stamp.string(from: time)).md", atomically: true, encoding: .utf8)
        try thin(folder, now: now, present: true)
    }

    /// Whether a good part of a note went: more than a third of one that had
    /// something to lose.
    static func isCut(from old: String, to new: String) -> Bool {
        old.count >= 200 && new.count * 3 < old.count * 2
    }

    /// Which of these to keep: past a day, one every ten minutes; past a week,
    /// one an hour; then one a day, to 60 days. Of each stretch the first stays,
    /// which is the note before that run of changes. The newest of a note still
    /// there always stays, as does one before a large removal until it ages out.
    static func kept(_ versions: [Version], now: Date, present: Bool) -> [Version] {
        var stretches = Set<String>()
        return versions.enumerated().filter { i, version in
            if present, i == versions.count - 1 { return true }
            let age = now.timeIntervalSince(version.date)
            guard age <= Double(days) * 86_400 else { return false }
            let seconds = version.date.timeIntervalSinceReferenceDate
            let stretch = age <= 86_400 ? "m\(Int(seconds / 600))"
                : age <= 7 * 86_400 ? "h\(Int(seconds / 3600))" : "d\(Day.string(version.date))"
            return stretches.insert(stretch).inserted || version.beforeCut
        }
        .map(\.element)
    }

    private static func thin(_ folder: String, now: Date, present: Bool) throws {
        let all = versions(in: folder)
        let stay = Set(kept(all, now: now, present: present).map(\.file))
        for version in all where !stay.contains(version.file) { try files.removeItem(atPath: version.file) }
        if stay.isEmpty { try files.removeItem(atPath: folder) }
    }

    /// Thins every note's versions, including notes since deleted, whose
    /// versions all go once old enough.
    static func sweep(_ root: String, present: Set<String>, now: Date = Date()) throws {
        for key in (try? files.contentsOfDirectory(atPath: root)) ?? [] where !key.hasPrefix(".") {
            try thin(root + "/" + key, now: now, present: present.contains(key))
        }
    }

    /// What a note's versions are filed under: its ID, which stays with it
    /// through renames and moves. Without one, or sharing one with another
    /// note, its place stands in.
    static func keys(_ notes: [(path: String, id: String?)]) -> [String: String] {
        let counts = Dictionary(notes.compactMap { $0.id.map { ($0, 1) } }, uniquingKeysWith: +)
        return Dictionary(notes.map { note in
            let id = note.id.map(Library.fileName)
            if let id, let raw = note.id, counts[raw] == 1 { return (note.path, id) }
            return (note.path, Backups.folderName(for: note.path) + (id.map { " " + $0 } ?? ""))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// How many lines of a version aren't in the note now, and of the note now
    /// weren't in the version.
    static func differences(_ old: String, _ new: String) -> (gone: Int, added: Int) {
        let change = new.components(separatedBy: "\n").difference(from: old.components(separatedBy: "\n"))
        var gone = 0, added = 0
        for step in change {
            switch step {
            case .remove(_, let line, _): if !line.isEmpty { gone += 1 }
            case .insert(_, let line, _): if !line.isEmpty { added += 1 }
            }
        }
        return (gone, added)
    }
}

/// Keeps versions away from the window, one note change at a time.
final class HistoryKeeper: @unchecked Sendable {
    let root: String
    private let queue = DispatchQueue(label: "emerson.history", qos: .utility)

    init(root: String) { self.root = root }

    func record(_ notes: [(key: String, body: String)]) {
        guard !notes.isEmpty else { return }
        queue.async { [root] in
            for note in notes { try? History.record(note.body, in: root + "/" + note.key) }
        }
    }

    /// Deletes every version of a note, as when it becomes private.
    func forget(key: String) {
        queue.sync { try? FileManager.default.removeItem(atPath: root + "/" + key) }
    }

    func sweep(present: Set<String>) {
        queue.async { [root] in try? History.sweep(root, present: present) }
    }

    /// A note's versions with their words, newest first.
    func versions(of key: String) -> [(date: Date, body: String)] {
        queue.sync {
            History.versions(in: root + "/" + key).reversed().compactMap { version in
                History.read(version).map { (version.date, $0) }
            }
        }
    }
}
