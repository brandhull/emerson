import Foundation

/// Things sent to Emerson from other apps' share sheets. The share extension
/// can't open the notes folder, so it leaves each capture in a folder both
/// programs can reach, and the app files them as notes when it next runs.
enum Captures {
    static let group = "group.com.brandonhull.emerson"

    struct Item: Codable {
        var title: String?
        var text: String?
        var url: String?
        var pictures: [String]
        /// Where it goes: "inbox" (or none), "today", "folder:<path>" or "note:<id>".
        var destination: String?
    }

    /// Where a capture can be sent, written by the app for the share sheet
    /// to offer (the extension can't read the notes folder itself).
    struct Index: Codable {
        struct Place: Codable, Hashable { var name: String; var key: String }
        var folders: [Place]
        var notes: [Place]
    }

    /// Some apps offer the highlighted words as the title too. A title that
    /// only repeats how the text starts is dropped, so it isn't written twice.
    static func ownTitle(_ title: String?, text: String?) -> String? {
        guard var name = title?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        if name.hasSuffix("…") { name = String(name.dropLast()).trimmingCharacters(in: .whitespaces) }
        let words = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let flat = { (s: String) in s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return flat(words).hasPrefix(flat(name)) ? nil : title
    }

    static var indexFile: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("destinations.json")
    }

    static func publish(_ index: Index) {
        guard let file = indexFile, let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: file, options: .atomic)
    }

    static func index() -> Index {
        guard let file = indexFile, let data = try? Data(contentsOf: file),
              let found = try? JSONDecoder().decode(Index.self, from: data) else { return Index(folders: [], notes: []) }
        return found
    }

    /// The choice made last time, kept for next time.
    static var lastDestination: String {
        get { UserDefaults(suiteName: group)?.string(forKey: "lastDestination") ?? "inbox" }
        set { UserDefaults(suiteName: group)?.set(newValue, forKey: "lastDestination") }
    }

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Captures", isDirectory: true)
    }

    /// Leaves one capture for the app. Returns false if nothing could be kept.
    @discardableResult
    static func leave(title: String?, text: String?, url: URL?, pictures: [Data], destination: String? = nil) -> Bool {
        guard let folder else { return false }
        let mine = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
            var names: [String] = []
            for (i, data) in pictures.enumerated() {
                let name = "picture-\(i + 1).jpg"
                try data.write(to: mine.appendingPathComponent(name))
                names.append(name)
            }
            let item = Item(title: title, text: text, url: url?.absoluteString, pictures: names, destination: destination)
            try JSONEncoder().encode(item).write(to: mine.appendingPathComponent("capture.json"))
            return true
        } catch { return false }
    }

    /// Everything waiting, oldest first, as (folder, item).
    static func waiting() -> [(URL, Item)] {
        guard let folder,
              let dirs = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return [] }
        return dirs.compactMap { dir -> (URL, Item, Date)? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("capture.json")),
                  let item = try? JSONDecoder().decode(Item.self, from: data) else { return nil }
            let made = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return (dir, item, made)
        }.sorted { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }
}
