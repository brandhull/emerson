import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Where a clip came from: the app in front, and its window's title and web
/// address when it will say.
struct ClipSource {
    var app: String
    var title: String?
    var url: String?

    /// Read when the shortcut is pressed, before anything changes.
    @MainActor
    static func current() -> ClipSource {
        let running = NSWorkspace.shared.frontmostApplication
        var source = ClipSource(app: running?.localizedName ?? "another app")
        guard AXIsProcessTrusted(), let pid = running?.processIdentifier else { return source }
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { return source }
        let element = window as! AXUIElement
        func text(_ name: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value as? String
        }
        if let title = text(kAXTitleAttribute), !title.isEmpty { source.title = title }
        if let document = text(kAXDocumentAttribute), document.hasPrefix("http") { source.url = document }
        return source
    }

    /// The line under a clip, as markdown.
    var line: String {
        func plain(_ s: String) -> String {
            s.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        }
        if let url {
            let name = title ?? URL(string: url)?.host ?? url
            return "*From [\(plain(name))](\(url))*"
        }
        if let title { return "*From \(plain(app)): \(plain(title))*" }
        return "*From \(plain(app))*"
    }
}

/// Gets the text selected in whatever app is in front.
///
/// First choice is the Accessibility API, which asks the app directly and
/// never touches the clipboard. Many apps (Chrome, Electron) don't answer, so
/// the fallback presses ⌘C for you, reads the clipboard and puts back what was
/// on it. Both need Accessibility permission.
@MainActor
enum SelectionGrabber {
    struct Result {
        var text: String?
        var needsPermission = false
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Asks the Mac to show its permission prompt, if it hasn't been answered.
    @discardableResult
    static func requestPermission() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func grab() async -> Result {
        guard requestPermission() else { return Result(text: nil, needsPermission: true) }
        if let text = axSelectedText(), !text.isEmpty { return Result(text: text) }
        return Result(text: await copyViaKeystroke())
    }

    private static func axSelectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success
        else { return nil }
        return value as? String
    }

    private static func copyViaKeystroke() async -> String? {
        // The shortcut's own keys are usually still down; give them a moment
        // to come up so the app sees a plain ⌘C.
        let held: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let deadline = Date().addingTimeInterval(0.6)
        while !NSEvent.modifierFlags.intersection(held).isEmpty && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let board = NSPasteboard.general
        let saved = snapshot(board)
        let before = board.changeCount
        postCommandC()
        var copied: String?
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if board.changeCount != before {
                copied = board.string(forType: .string)
                break
            }
        }
        // Nothing selected leaves the clipboard alone; otherwise put back what was there.
        if board.changeCount != before { restore(saved, to: board) }
        return copied
    }

    private static func postCommandC() {
        // A private source, so keys still held don't leak into the keystroke.
        let source = CGEventSource(stateID: .privateState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap)
        up?.post(tap: .cgSessionEventTap)
    }

    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]

    private static func snapshot(_ board: NSPasteboard) -> Snapshot {
        (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private static func restore(_ saved: Snapshot, to board: NSPasteboard) {
        board.clearContents()
        let items: [NSPasteboardItem] = saved.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { board.writeObjects(items) }
    }

    /// A picture on the clipboard, as PNG data.
    static func clipboardImage() -> Data? {
        let board = NSPasteboard.general
        if let png = board.data(forType: .png) { return png }
        if let tiff = board.data(forType: .tiff), let image = NSBitmapImageRep(data: tiff) {
            return image.representation(using: .png, properties: [:])
        }
        return nil
    }
}

/// Lets the user drag over part of the screen with the Mac's own tool and
/// hands back the picture, through a temporary file so the clipboard is left
/// alone. Needs Screen Recording permission.
@MainActor
enum ScreenCapture {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The selected area as PNG data, or nil if Escape was pressed.
    static func selectArea() async throws -> Data? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("emerson-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -i: choose an area (Space switches to picking a window).
        process.arguments = ["-i", "-tpng", file.path]
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume(throwing: error)
            }
        }
        return try? Data(contentsOf: file)
    }
}

/// The note every clip is added to, and a short history of clips.
struct ClipRecord: Codable, Identifiable {
    var id = UUID()
    var text: String
    var pageTitle: String
    var date = Date()
    var isImage = false
}

enum ClipStore {
    private static let pageKey = "clipPageID", recentsKey = "recentClips", sourceKey = "clipSource"
    private static let maxRecents = 8

    /// The id of the clip note, which stays with it wherever it moves.
    static var pageID: String? {
        get { UserDefaults.standard.string(forKey: pageKey) }
        set { UserDefaults.standard.set(newValue, forKey: pageKey) }
    }

    /// Whether each clip is followed by where it came from.
    static var addsSource: Bool {
        get { UserDefaults.standard.object(forKey: sourceKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: sourceKey) }
    }

    static var recents: [ClipRecord] {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let list = try? JSONDecoder().decode([ClipRecord].self, from: data) else { return [] }
        return list
    }

    static func record(text: String, pageTitle: String, image: Bool = false) {
        var list = recents
        list.insert(ClipRecord(text: text, pageTitle: pageTitle, isImage: image), at: 0)
        if list.count > maxRecents { list = Array(list.prefix(maxRecents)) }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: recentsKey) }
    }
}
