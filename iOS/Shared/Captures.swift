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
    }

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Captures", isDirectory: true)
    }

    /// Leaves one capture for the app. Returns false if nothing could be kept.
    @discardableResult
    static func leave(title: String?, text: String?, url: URL?, pictures: [Data]) -> Bool {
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
            let item = Item(title: title, text: text, url: url?.absoluteString, pictures: names)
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
