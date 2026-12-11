import Foundation

/// Reads a due date typed in plain words: "tomorrow", "fri", "next monday",
/// "dec 15", "12/15", "in 3 days", "2026-12-15". Foundation only, so it is
/// checked with the other rules.
enum QuickWords {
    private static let weekdays: [(names: [String], number: Int)] = [   // Sunday is 1
        (["sunday", "sun"], 1), (["monday", "mon"], 2), (["tuesday", "tues", "tue"], 3),
        (["wednesday", "wed"], 4), (["thursday", "thurs", "thur", "thu"], 5),
        (["friday", "fri"], 6), (["saturday", "sat"], 7),
    ]
    private static let months: [(names: [String], number: Int)] = [
        (["january", "jan"], 1), (["february", "feb"], 2), (["march", "mar"], 3), (["april", "apr"], 4),
        (["may"], 5), (["june", "jun"], 6), (["july", "jul"], 7), (["august", "aug"], 8),
        (["september", "sept", "sep"], 9), (["october", "oct"], 10), (["november", "nov"], 11),
        (["december", "dec"], 12),
    ]

    /// The day the words name, as 2026-12-15, counted from `today`; nil when
    /// they don't name one.
    static func day(from words: String, today: String) -> String? {
        let text = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: " ")
        let parts = text.split(whereSeparator: { $0 == " " }).map(String.init)
        guard !parts.isEmpty, Day.date(today) != nil else { return nil }

        // A full date, as written in the files.
        if parts.count == 1, Day.date(parts[0]) != nil { return parts[0] }

        switch parts.joined(separator: " ") {
        case "today", "tod", "now": return today
        case "tomorrow", "tmrw", "tom", "tmr": return Day.adding(1, to: today)
        case "yesterday": return Day.adding(-1, to: today)
        case "next week": return Day.nextMonday(after: today)
        case "next month": return nextMonth(after: today)
        default: break
        }

        // A weekday: the next one coming, never today. "next fri" is the same.
        let named = parts.count == 2 && parts[0] == "next" ? parts[1] : parts.count == 1 ? parts[0] : nil
        if let named, let weekday = weekdays.first(where: { $0.names.contains(named) })?.number,
           let date = Day.date(today) {
            let now = Calendar(identifier: .gregorian).component(.weekday, from: date)
            let ahead = (weekday - now + 7) % 7
            return Day.adding(ahead == 0 ? 7 : ahead, to: today)
        }

        // "in 3 days", "3 days", "in 2 weeks", "2w", "3d".
        let counted = parts.first == "in" ? Array(parts.dropFirst()) : parts
        if let number = counted.first.flatMap({ Int($0) }), counted.count == 2 {
            switch counted[1] {
            case "day", "days": return Day.adding(number, to: today)
            case "week", "weeks": return Day.adding(number * 7, to: today)
            default: break
            }
        }
        if counted.count == 1, let last = counted[0].last, "dw".contains(last),
           let number = Int(counted[0].dropLast()) {
            return Day.adding(last == "d" ? number : number * 7, to: today)
        }

        // Month and day: "dec 15", "december 15", "15 dec", "dec 15 2027".
        if let found = monthAndDay(parts, today: today) { return found }

        // Numbers: 12/15, 12/15/26, 12-15.
        let slashed = text.replacingOccurrences(of: "-", with: "/").split(separator: "/").compactMap { Int($0) }
        if parts.count == 1, slashed.count >= 2, slashed.count <= 3, text.contains("/") || text.contains("-") {
            var year = slashed.count == 3 ? slashed[2] : nil
            if let y = year, y < 100 { year = 2000 + y }
            return resolve(month: slashed[0], day: slashed[1], year: year, today: today)
        }
        return nil
    }

    private static func monthAndDay(_ parts: [String], today: String) -> String? {
        func month(_ s: String) -> Int? { months.first { $0.names.contains(s) }?.number }
        func number(_ s: String) -> Int? {
            let trimmed = s.replacingOccurrences(of: #"(st|nd|rd|th)$"#, with: "", options: .regularExpression)
            return Int(trimmed)
        }
        guard parts.count >= 2, parts.count <= 3 else { return nil }
        var m: Int?, d: Int?
        if let first = month(parts[0]) { m = first; d = number(parts[1]) }
        else if let second = month(parts[1]) { m = second; d = number(parts[0]) }
        guard let m, let d else { return nil }
        let year = parts.count == 3 ? Int(parts[2]) : nil
        return resolve(month: m, day: d, year: year, today: today)
    }

    /// Without a year, the next time that date comes (today counts).
    private static func resolve(month: Int, day: Int, year: Int?, today: String) -> String? {
        let thisYear = Int(today.prefix(4)) ?? 0
        func make(_ y: Int) -> String? {
            let text = String(format: "%04d-%02d-%02d", y, month, day)
            return Day.date(text) != nil ? text : nil
        }
        if let year { return make(year) }
        if let soon = make(thisYear), soon >= today { return soon }
        return make(thisYear + 1)
    }

    private static func nextMonth(after day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return day }
        let (y, m) = p[1] == 12 ? (p[0] + 1, 1) : (p[0], p[1] + 1)
        return String(format: "%04d-%02d-01", y, m)
    }

    /// The title a new note takes from what was typed: the first line, cut
    /// at a sensible length.
    static func title(from text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^[-*]\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        guard trimmed.count > 60 else { return trimmed.isEmpty ? "Untitled" : trimmed }
        let cut = trimmed.prefix(60)
        if let space = cut.lastIndex(of: " ") { return String(cut[..<space]) + "…" }
        return String(cut) + "…"
    }
}
