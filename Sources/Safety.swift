import Foundation

enum ICloudError: LocalizedError {
    case stillComing

    var errorDescription: String? { "That note is still coming from iCloud. Try again in a moment." }
}

enum PinError: LocalizedError {
    case full, notHere

    var errorDescription: String? {
        switch self {
        case .full: "Two notes are already pinned here. Unpin one first."
        case .notHere: "Notes here can't be pinned."
        }
    }
}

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

/// What is in a folder: every file's place, size and time of last change. Two
/// that match mean nothing needs reading or copying again.
enum Fingerprint {
    static func of(_ root: String) -> [String] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        let top = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath()
        guard let walk = FileManager.default.enumerator(at: top, includingPropertiesForKeys: keys,
                                                        options: [.skipsHiddenFiles]) else { return [] }
        let skip = top.path.count + 1
        var result: [String] = []
        for case let url as URL in walk {
            let about = try? url.resourceValues(forKeys: Set(keys))
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(skip))
            if about?.isDirectory == true { result.append(path + "/") }
            else {
                let changed = about?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
                result.append("\(path)|\(about?.fileSize ?? 0)|\(Int(changed * 1000))")
            }
        }
        return result.sorted()
    }
}

/// Dated copies of the whole notes folder. On the Mac's own disk a copy takes
/// no room for files that haven't changed since, so many cost little.
enum Backups {
    static let keep = 30
    private static var files: FileManager { .default }
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    /// The room the backups in `folder` take, as best the disk lets us tell:
    /// a file that is the same in several backups (same place, size and time
    /// last changed) is a clone sharing its data, so it counts once. At most
    /// that, since the notes themselves may share it too. `listed` is what
    /// Finder would add up.
    static func room(in folder: String) -> (real: Int64, listed: Int64) {
        var real: Int64 = 0, listed: Int64 = 0
        var seen = Set<String>()
        for backup in list(in: folder) {
            let base = folder + "/" + backup.name
            guard let walk = files.enumerator(atPath: base) else { continue }
            for case let name as String in walk {
                guard let attributes = try? files.attributesOfItem(atPath: base + "/" + name),
                      attributes[.type] as? FileAttributeType == .typeRegular else { continue }
                let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
                listed += size
                let changed = Int((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
                if seen.insert("\(name)|\(size)|\(changed)").inserted { real += size }
            }
        }
        return (real, listed)
    }

    /// The backups in `folder`, oldest first. Anything not named as one is
    /// left out, and so never deleted.
    static func list(in folder: String) -> [(name: String, date: Date)] {
        ((try? files.contentsOfDirectory(atPath: folder)) ?? [])
            .compactMap { name in
                stamp.date(from: name).flatMap { stamp.string(from: $0) == name ? (name: name, date: $0) : nil }
            }
            .sorted { $0.name < $1.name }
    }

    /// Whether a day's backup is wanted: none yet today, and the notes differ
    /// from the last one.
    static func due(of root: String, in folder: String, now: Date = Date()) -> Bool {
        guard let last = list(in: folder).last else { return true }
        if Day.string(last.date) == Day.string(now) { return false }
        return Fingerprint.of(root) != Fingerprint.of(folder + "/" + last.name)
    }

    /// Copies the notes folder now and drops the oldest beyond those kept.
    /// Answers with the new copy, or nil if there were no notes to copy: an
    /// emptied folder must not push good backups out.
    @discardableResult
    static func make(of root: String, in folder: String, now: Date = Date(), keeping: Int = keep) throws -> String? {
        guard !within(folder, root), !within(root, folder) else { throw SafetyError.folderInside }
        guard files.fileExists(atPath: root) else { throw SafetyError.folderMissing }
        guard Fingerprint.of(root).contains(where: { $0.contains(".md|") }) else { return nil }
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let name = stamp.string(from: now)
        let target = folder + "/" + name
        if files.fileExists(atPath: target) { return target }
        // Under another name until whole, so a broken copy is never listed.
        let partial = folder + "/unfinished " + UUID().uuidString
        do {
            try files.copyItem(atPath: root, toPath: partial)
            try files.moveItem(atPath: partial, toPath: target)
        } catch {
            try? files.removeItem(atPath: partial)
            throw error
        }
        for old in list(in: folder).dropLast(max(keeping, 1)) {
            try files.removeItem(atPath: folder + "/" + old.name)
        }
        return target
    }

    /// Whether `path` is `folder` or somewhere inside it.
    static func within(_ path: String, _ folder: String) -> Bool {
        let a = URL(fileURLWithPath: path).resolvingSymlinksInPath().path.lowercased()
        let b = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path.lowercased()
        return a == b || a.hasPrefix(b + "/")
    }

    /// Each notes folder has backups of its own, named for it.
    static func folderName(for root: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in root.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return "\((root as NSString).lastPathComponent) \(String(hash, radix: 16))"
    }

    /// Keeps words that couldn't be saved to their note, and says where.
    static func rescue(_ words: String, from path: String, in folder: String, now: Date = Date()) throws -> String {
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let file = "\(folder)/\(base) \(stamp.string(from: now)).md"
        try words.write(toFile: file, atomically: true, encoding: .utf8)
        return file
    }

    /// Copies everything in the notes folder into an empty one. The originals
    /// stay where they are.
    static func copyNotes(from root: String, to folder: String) throws {
        guard !within(folder, root), !within(root, folder) else { throw SafetyError.folderInside }
        for name in try files.contentsOfDirectory(atPath: root) where name != ".DS_Store" {
            try files.copyItem(atPath: root + "/" + name, toPath: folder + "/" + name)
        }
    }
}
