import Foundation

/// The words and days of the morning summary of due tasks. The notifications
/// themselves are scheduled by `DueNotifier`.
enum DueSummary {
    static let onKey = "dueSummary"
    static let minutesKey = "dueSummaryMinutes"
    static let usualMinutes = 8 * 60
    /// How far ahead summaries are laid down, so they keep coming while
    /// Emerson isn't opened.
    static let daysAhead = 14

    struct Morning: Equatable {
        var day: String
        var title: String
        var body: String
    }

    /// The days summaries can be scheduled for: today until its time has
    /// passed, and the ones after.
    static func days(now: Date, minutes: Int, calendar: Calendar = .current) -> [String] {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let first = (parts.hour ?? 0) * 60 + (parts.minute ?? 0) < minutes ? 0 : 1
        let today = Day.string(now)
        return (first..<daysAhead).map { Day.adding($0, to: today) }
    }

    /// One summary for each of those days that has something due or overdue.
    static func mornings(_ tasks: [DueTask], now: Date, minutes: Int, calendar: Calendar = .current) -> [Morning] {
        days(now: now, minutes: minutes, calendar: calendar).compactMap { day in
            let due = tasks.filter { $0.due == day }.sorted { ($0.path, $0.index) < ($1.path, $1.index) }
            let late = tasks.filter { $0.due < day }.sorted { ($0.due, $0.path, $0.index) < ($1.due, $1.path, $1.index) }
            guard !due.isEmpty || !late.isEmpty else { return nil }
            return Morning(day: day, title: title(due: due.count, late: late.count),
                           body: body((due + late).map { words($0.text) }))
        }
    }

    static func title(due: Int, late: Int) -> String {
        if late == 0 { return due == 1 ? "1 task due today" : "\(due) tasks due today" }
        if due == 0 { return late == 1 ? "1 overdue task" : "\(late) overdue tasks" }
        return "\(due) due today, \(late) overdue"
    }

    /// The first few, today's ahead of the overdue ones.
    static func body(_ texts: [String], showing: Int = 4) -> String {
        var lines = texts.prefix(showing).map { "• " + $0 }
        if texts.count > showing { lines.append("and \(texts.count - showing) more") }
        return lines.joined(separator: "\n")
    }

    /// A task without its markdown marks or web addresses.
    static func words(_ text: String) -> String {
        let unlinked = text.replacingOccurrences(of: #"!?\[([^\]\n]*)\]\([^)\n]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"<!--.*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "`", with: "")
        return Export.plainText(unlinked).trimmingCharacters(in: .whitespaces)
    }
}
