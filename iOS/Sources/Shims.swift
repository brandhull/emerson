import Foundation
import UIKit

// The note store is shared with the Mac app. These stand in for the few
// Mac-only pieces it reaches for.

/// Looks for changes to the notes folder: every few seconds, and whenever the
/// app comes back to the front. (The Mac listens to the file system instead.)
/// The store only rereads the folder if something in it actually differs.
final class FolderWatcher {
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init(folder: String, changed: @escaping @MainActor () -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { changed() }
        }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
    }

    deinit {
        timer?.invalidate()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

enum Safekeeping {
    /// Where earlier versions are kept, on this device only.
    static var history: String { URL.applicationSupportDirectory.path + "/History" }
}

/// Writing choices, under the same names the Mac app uses.
enum Writing {
    static let smartQuotes = "smartQuotes"
    static let spelling = "checkSpelling"
    static let correction = "correctSpelling"
    /// The day weekly notes are dated: 1 for Sunday, 2 for Monday.
    static let weekStart = "weekStart"
}
