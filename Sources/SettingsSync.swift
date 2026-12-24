import Foundation

/// Keeps the same choices on every device, through a small file in the notes
/// folder ("Emerson Settings.json"), which iCloud carries like any note.
/// Each choice has the time it was last changed; the newest wins.
/// Left per device on purpose: text size, the tab the app opens
/// to, the automatic weekly note, and window layout.
enum SettingsSync {
    static let fileName = "Emerson Settings.json"
    static let changed = Notification.Name("EmersonSettingsChanged")

    /// The choices shared between devices (their UserDefaults keys).
    static let keys = ["defaultFont", "defaultWide", "smartQuotes", "checkSpelling", "correctSpelling", "weekStart",
                       "theme", "appearance", "dailyNotes", "weeklyFolder", "weeklyTemplate", "weeklyMinutes",
                       "voiceCleanInstructions", "voiceKeepTranscript"]

    struct Entry {
        var value: Any
        var time: Double
    }

    struct Outcome {
        var apply: [String: Entry] = [:]     // file's choices to take on here
        var push: [String: Entry] = [:]      // this device's choices the file should hold
    }

    private static func same(_ a: Any, _ b: Any) -> Bool { (a as AnyObject).isEqual(b) }

    /// Decides what to take and what to write. `known` is what each key held
    /// when last settled; a different value now means it was changed here.
    static func merge(file: [String: Entry], local: [String: Any], known: [String: Any],
                      stamps: [String: Double], now: Double) -> Outcome {
        var out = Outcome()
        for key in keys {
            let mine = local[key], theirs = file[key]
            if let mine, known[key].map({ !same(mine, $0) }) ?? true, theirs.map({ !same(mine, $0.value) }) ?? true,
               known[key] != nil || stamps[key] != nil || theirs == nil {
                out.push[key] = Entry(value: mine, time: now)
            } else if let theirs, theirs.time > (stamps[key] ?? 0), mine.map({ !same($0, theirs.value) }) ?? true {
                out.apply[key] = theirs
            } else if let mine, theirs == nil {
                out.push[key] = Entry(value: mine, time: stamps[key] ?? now)
            }
        }
        return out
    }

    // MARK: Reading and writing the file

    static func read(_ root: String) -> [String: Entry] {
        let path = root + "/" + fileName
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
        var found: [String: Entry] = [:]
        for (key, item) in object where keys.contains(key) {
            if let v = item["v"], let t = item["t"] as? Double { found[key] = Entry(value: v, time: t) }
        }
        return found
    }

    static func write(_ entries: [String: Entry], root: String) {
        var object: [String: [String: Any]] = [:]
        for (key, e) in entries { object[key] = ["v": e.value, "t": e.time] }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        try? Library.write(text + "\n", to: root + "/" + fileName, touching: false)
    }
}

/// Runs the sync for one notes folder.
@MainActor
final class SettingsKeeper {
    private let root: String
    private let defaults = UserDefaults.standard
    private var known: [String: Any] = [:]
    private var observer: NSObjectProtocol?
    private var pending = false
    private var settling = false

    init(root: String) {
        self.root = root
        reconcile()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.soon() }
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func soon() {
        guard !settling, !pending else { return }
        pending = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            pending = false
            reconcile()
        }
    }

    func reconcile() {
        guard FileManager.default.fileExists(atPath: root), !settling else { return }
        settling = true
        defer { settling = false }
        let url = URL(fileURLWithPath: root + "/" + SettingsSync.fileName)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let file = SettingsSync.read(root)
        var local: [String: Any] = [:]
        for key in SettingsSync.keys { if let v = defaults.object(forKey: key) { local[key] = v } }
        var stamps = defaults.dictionary(forKey: "settingsStamps") as? [String: Double] ?? [:]
        let out = SettingsSync.merge(file: file, local: local, known: known, stamps: stamps, now: Date().timeIntervalSince1970)
        var all = file
        for (key, e) in out.push { all[key] = e; stamps[key] = e.time }
        if !out.push.isEmpty { SettingsSync.write(all, root: root) }
        for (key, e) in out.apply { defaults.set(e.value, forKey: key); stamps[key] = e.time; local[key] = e.value }
        defaults.set(stamps, forKey: "settingsStamps")
        known = local
        if !out.apply.isEmpty { NotificationCenter.default.post(name: SettingsSync.changed, object: nil) }
    }
}
