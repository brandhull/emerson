import Foundation

/// How a folder's notes are listed: by date or by name, either way round.
struct NoteOrder: Equatable {
    enum Key: String { case date, name }
    /// Which day sorting by date goes by, for a note with none in its title.
    enum Dating: String { case modified, created }
    var key: Key
    var ascending: Bool
    var dating = Dating.modified

    /// Newest first for dates, A to Z for names.
    static func usual(_ key: Key, dating: Dating = .modified) -> NoteOrder {
        NoteOrder(key: key, ascending: key == .name, dating: dating)
    }

    /// What a folder gets until one is picked: newest first if every note in it
    /// is dated in its title (the weekly notes), otherwise by name.
    static func starting(for titles: [String]) -> NoteOrder {
        usual(!titles.isEmpty && titles.allSatisfy { titleDate($0) != nil } ? .date : .name)
    }

    /// A second click on the same order turns it round.
    mutating func choose(_ new: Key) {
        if new == key { ascending.toggle() } else { self = .usual(new, dating: dating) }
    }

    /// A click on the Created or Modified heading: sorts by that date, or if it
    /// already does, turns it round.
    mutating func choose(_ column: Dating) {
        if key == .date, dating == column { ascending.toggle() }
        else { self = .usual(.date, dating: column) }
    }

    init(key: Key, ascending: Bool, dating: Dating = .modified) {
        self.key = key
        self.ascending = ascending
        self.dating = dating
    }

    /// Kept in preferences as "date down" or "name up", with "created" after it
    /// where that is the date picked.
    var saved: String {
        "\(key.rawValue) \(ascending ? "up" : "down")" + (dating == .created ? " created" : "")
    }

    init?(saved: String) {
        let parts = saved.split(separator: " ")
        guard parts.count == 2 || parts.count == 3, let key = Key(rawValue: String(parts[0])) else { return nil }
        self.init(key: key, ascending: parts[1] == "up",
                  dating: parts.count == 3 && parts[2] == "created" ? .created : .modified)
    }

    static func titleDate(_ title: String) -> String? {
        title.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression).map { String(title[$0]) }
    }

    /// A note's date is the one in its title, or else the day it was last
    /// edited or was made, whichever is picked.
    func sorted<T>(_ items: [T], title: (T) -> String, made: (T) -> Date, edited: (T) -> Date) -> [T] {
        let keyed = items.map { item in
            let name = title(item)
            let date = key == .name ? "" : Self.titleDate(name).map { $0 + " 12:00:00" }
                ?? Self.stamp.string(from: dating == .created ? made(item) : edited(item))
            return (item: item, name: name, date: date)
        }
        return keyed.sorted { a, b in
            let (x, y) = ascending ? (a, b) : (b, a)
            if x.date != y.date { return x.date < y.date }
            // Notes of the same date stay A to Z, whichever way dates run.
            let (first, second) = key == .name ? (x, y) : (a, b)
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }.map(\.item)
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
