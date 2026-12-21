import Foundation

// Stand-ins for the two app pieces the note store reaches for that draw windows,
// so the store can be checked here.

enum Safekeeping {
    static let history = NSTemporaryDirectory() + "emerson-check-history"
}

enum Writing {
    static let smartQuotes = "smartQuotes"
    static let spelling = "checkSpelling"
    static let correction = "correctSpelling"
    static let weekStart = "weekStart"
}
