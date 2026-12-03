import Foundation

/// When the weekly note is made by itself.
enum Weekly {
    /// Preference keys: whether to make it, and the time as minutes after midnight.
    static let autoKey = "autoWeek"
    static let minutesKey = "weeklyMinutes"
    /// 7:00 AM, as chosen 2026-11-30.
    static let usualMinutes = 7 * 60
    /// It is only made within this many minutes of the set time, as a Mac asleep
    /// at that moment can wake a little late. Opening Emerson hours later does
    /// nothing (you did not keep "the first time it is opened after").
    static let window = 30

    /// The day a weekly note should be made right now, if one should: today,
    /// when today is the day weeks start (1 Sunday, 2 Monday) and it is within
    /// the window after the set time.
    static func dueDay(now: Date, weekStart: Int, minutes: Int) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard parts.weekday == weekStart, let hour = parts.hour, let minute = parts.minute else { return nil }
        let since = hour * 60 + minute - minutes
        return (0..<window).contains(since) ? Day.string(now) : nil
    }
}
