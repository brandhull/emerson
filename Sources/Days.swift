import Foundation

/// A calendar day written as 2026-11-30, which also sorts as it reads.
enum Day {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()

    static func string(_ date: Date) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    /// Noon on that day, or nil if it isn't a real date.
    static func date(_ day: String) -> Date? {
        let n = day.split(separator: "-").compactMap { Int($0) }
        guard day.count == 10, n.count == 3,
              let date = calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: 12)),
              string(date) == day else { return nil }
        return date
    }

    static var today: String { string(Date()) }

    /// A moment on a day, given as minutes after midnight.
    static func time(_ day: String, minutes: Int) -> Date? {
        date(day).flatMap { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0) }
    }

    /// The next hour or half hour from now, as a day and minutes after midnight.
    static func nextHalfHour(after now: Date = Date()) -> (day: String, minutes: Int) {
        let p = calendar.dateComponents([.hour, .minute], from: now)
        let next = ((p.hour! * 60 + p.minute!) / 30 + 1) * 30
        return next < 24 * 60 ? (string(now), next) : (adding(1, to: string(now)), 0)
    }

    static func adding(_ days: Int, to day: String) -> String {
        date(day).flatMap { calendar.date(byAdding: .day, value: days, to: $0) }.map(string) ?? day
    }

    /// The first Monday after this day.
    static func nextMonday(after day: String) -> String {
        guard let date = date(day) else { return day }
        let ahead = (9 - calendar.component(.weekday, from: date)) % 7   // Sunday is 1
        return adding(ahead == 0 ? 7 : ahead, to: day)
    }

    /// The day the week holding `day` began, for weeks starting on `weekday`
    /// (1 is Sunday, 2 Monday).
    static func weekStart(_ day: String, on weekday: Int) -> String {
        guard let date = date(day) else { return day }
        return adding(-((calendar.component(.weekday, from: date) - weekday + 7) % 7), to: day)
    }

    static func format(_ day: String, _ pattern: String) -> String {
        guard let date = date(day) else { return day }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// "Today", "Tomorrow", "Yesterday" or "Dec 4", with the year if it isn't this one.
    static func label(_ day: String, today: String) -> String {
        if day == today { return "Today" }
        if day == adding(1, to: today) { return "Tomorrow" }
        if day == adding(-1, to: today) { return "Yesterday" }
        return format(day, day.prefix(4) == today.prefix(4) ? "MMM d" : "MMM d, yyyy")
    }

    // MARK: Months, written 2026-11

    static func month(_ day: String) -> String { String(day.prefix(7)) }

    /// A month as people write it: "Dec 2026".
    static func monthName(_ month: String) -> String { format(month + "-01", "MMM yyyy") }

    /// A daily note's title as shown: "Dec 1, 2026". Any other title stays.
    static func shownTitle(_ title: String) -> String {
        title.count == 10 && date(title) != nil ? format(title, "MMM d, yyyy") : title
    }

    static func adding(months: Int, to month: String) -> String {
        guard let first = date(month + "-01"),
              let moved = calendar.date(byAdding: .month, value: months, to: first) else { return month }
        return self.month(string(moved))
    }

    /// Six weeks starting on Sunday, with nil outside the month, so the
    /// calendar never changes height.
    static func grid(_ month: String) -> [String?] {
        guard let first = date(month + "-01"),
              let length = calendar.range(of: .day, in: .month, for: first)?.count else { return [] }
        var cells = [String?](repeating: nil, count: calendar.component(.weekday, from: first) - 1)
        cells += (1...length).map { String(format: "%@-%02d", month, $0) }
        return cells + [String?](repeating: nil, count: 42 - cells.count)
    }
}

/// An open task with a due date, and where it lives.
struct DueTask: Identifiable, Equatable {
    var path: String
    var index: Int
    var text: String
    var due: String
    var id: String { "\(path)#\(index)" }
}

enum Agenda {
    /// The tasks a day lists, oldest first. Today also takes everything
    /// overdue, and earlier days list nothing. The day's own note is left out,
    /// because its tasks show in the note itself.
    static func tasks(_ all: [DueTask], on day: String, today: String, except note: String?) -> [DueTask] {
        guard day >= today else { return [] }
        return all.filter { $0.path != note && (day == today ? $0.due <= today : $0.due == day) }
            .sorted { ($0.due, $0.path, $0.index) < ($1.due, $1.path, $1.index) }
    }
}
