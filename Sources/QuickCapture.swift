import SwiftUI
import AppKit
import Carbon.HIToolbox

/// Where a captured note goes.
enum CaptureDestination: Equatable {
    case today                      // the daily note of today
    case inbox                      // a new note in Inbox
    case note(path: String)         // added to the end of this note
    case folder(path: String)       // a new note in this folder

    var saved: String {
        switch self {
        case .today: return "today"
        case .inbox: return "inbox"
        case .note(let path): return "note:" + path
        case .folder(let path): return "folder:" + path
        }
    }

    init?(saved: String) {
        if saved == "today" { self = .today } else if saved == "inbox" { self = .inbox }
        else if saved.hasPrefix("note:") { self = .note(path: String(saved.dropFirst(5))) }
        else if saved.hasPrefix("folder:") { self = .folder(path: String(saved.dropFirst(7))) }
        else { return nil }
    }

    /// Whether this makes a new note, which can be titled.
    var makesNote: Bool {
        switch self {
        case .inbox, .folder: return true
        default: return false
        }
    }
}

/// What the floating panel is doing: its mode, words and where they go.
@MainActor
final class CaptureModel: ObservableObject {
    enum Mode: String { case task = "Task", note = "Note" }

    @Published var mode: Mode = .task
    @Published var text = ""
    @Published var due = ""
    @Published var title = ""
    @Published var separator = true
    @Published var destination: CaptureDestination
    @Published var choosing = false
    @Published var query = ""
    @Published var error: String?
    /// Counted up each time the panel opens, so its fields take the cursor again.
    @Published var opened = 0

    private static let key = "quickCaptureDestination"

    init() {
        destination = UserDefaults.standard.string(forKey: Self.key).flatMap(CaptureDestination.init(saved:)) ?? .today
    }

    func remember(_ new: CaptureDestination) {
        destination = new
        UserDefaults.standard.set(new.saved, forKey: Self.key)
        choosing = false
        query = ""
    }

    func reset(_ mode: Mode) {
        self.mode = mode
        text = ""
        due = ""
        title = ""
        error = nil
        choosing = false
        query = ""
        opened += 1
    }

    /// The day typed in the due box, today when it is empty; nil if it isn't a date.
    var dueDay: String? {
        let words = due.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? Day.today : QuickWords.day(from: words, today: Day.today)
    }
}

/// The panel that floats over whatever is in front. It takes keys without
/// bringing Emerson forward.
final class CapturePanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }

    /// With Emerson in the background the menu doesn't see the standard
    /// editing keys, so they are passed to the field that has the cursor.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let key = event.charactersIgnoringModifiers else { return super.performKeyEquivalent(with: event) }
        let action: Selector?
        switch key {
        case "v": action = #selector(NSText.paste(_:))
        case "c": action = #selector(NSText.copy(_:))
        case "x": action = #selector(NSText.cut(_:))
        case "a": action = #selector(NSText.selectAll(_:))
        case "z": action = Selector(("undo:"))
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The four shortcuts. Each is ⌃⌥⇧⌘ with a key the user can change.
enum QuickKey: String, CaseIterable, Identifiable {
    case task, note, clip, screenshot, record, pause, stop
    var id: String { rawValue }

    var title: String {
        switch self {
        case .task: return "Quick Task"
        case .note: return "Quick Capture"
        case .clip: return "Clip Selection"
        case .screenshot: return "Clip Screenshot"
        case .record: return "Record Audio Note"
        case .pause: return "Pause or Resume Recording"
        case .stop: return "Stop and Save Recording"
        }
    }

    /// A, C, S and 4; R, P and X for recording.
    var usual: UInt32 {
        switch self {
        case .task: return 0
        case .note: return 8
        case .clip: return 1
        case .screenshot: return 21
        case .record: return 15
        case .pause: return 35
        case .stop: return 7
        }
    }

    var keyCode: UInt32 {
        get { (UserDefaults.standard.object(forKey: "quickKey.\(rawValue)") as? Int).map(UInt32.init) ?? usual }
        nonmutating set { UserDefaults.standard.set(Int(newValue), forKey: "quickKey.\(rawValue)") }
    }

    /// Letters and digits that can be chosen, with their key codes.
    static let choices: [(label: String, code: UInt32)] = [
        ("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4), ("I", 34), ("J", 38),
        ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31), ("P", 35), ("Q", 12), ("R", 15), ("S", 1),
        ("T", 17), ("U", 32), ("V", 9), ("W", 13), ("X", 7), ("Y", 16), ("Z", 6),
        ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25), ("0", 29),
    ]

    var label: String { Self.choices.first { $0.code == keyCode }?.label ?? "?" }
}

/// The menu bar item, the shortcuts and the floating panel.
@MainActor
final class QuickCapture: NSObject, NSMenuDelegate {
    static let shared = QuickCapture()

    private var store: NoteStore?
    private(set) var look: Look?
    private let model = CaptureModel()
    private var panel: CapturePanel?
    private var item: NSStatusItem?
    private var keys: [HotKey] = []
    private var toast: NSPanel?
    private var clickWatchers: [Any] = []

    func start(store: NoteStore, look: Look) {
        guard self.store == nil else { return }
        self.store = store
        self.look = look
        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = bar.button {
            let image = NSImage(systemSymbolName: "leaf", accessibilityDescription: "Emerson")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Emerson"
        }
        item = bar
        buildMenu()
        registerKeys()
    }

    /// The keys another app already holds, after the last time they were set.
    private(set) var taken: Set<QuickKey> = []

    /// Sets the shortcuts from the chosen keys, again after one changes.
    func registerKeys() {
        keys = []
        taken = []
        var made: [HotKey] = []
        for key in QuickKey.allCases {
            let action: () -> Void
            switch key {
            case .task: action = { [weak self] in self?.toggle(.task) }
            case .note: action = { [weak self] in self?.toggle(.note) }
            case .clip: action = { [weak self] in self?.clipSelection() }
            case .screenshot: action = { [weak self] in self?.clipScreenshot() }
            case .record: action = { [weak self] in if let s = self?.store { VoiceDesk.shared.begin(s) } }
            case .pause: action = { VoiceDesk.shared.togglePause() }
            case .stop: action = { VoiceDesk.shared.stop() }
            }
            if let hot = HotKey(keyCode: key.keyCode, callback: action) { made.append(hot) } else { taken.insert(key) }
        }
        keys = made
        buildMenu()
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        item?.menu = menu
        fill(menu)
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ key: QuickKey?, _ action: Selector) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key.map { $0.label.lowercased() } ?? "")
            entry.keyEquivalentModifierMask = key == nil ? [] : [.control, .option, .shift, .command]
            entry.target = self
            menu.addItem(entry)
        }
        add("Quick Task", .task, #selector(openTask))
        add("Quick Capture", .note, #selector(openNote))
        menu.addItem(.separator())
        add("Clip Selection", .clip, #selector(clipSelectionItem))
        add("Clip Screenshot", .screenshot, #selector(clipScreenshotItem))
        menu.addItem(.separator())
        add("Record Audio Note", .record, #selector(recordItem))
        add("Pause or Resume Recording", .pause, #selector(pauseItem))
        add("Stop and Save Recording", .stop, #selector(stopItem))
        let recent = ClipStore.recents
        if !recent.isEmpty {
            let sub = NSMenu()
            for clip in recent {
                let shown = clip.isImage ? "Picture" : String(clip.text.replacingOccurrences(of: "\n", with: " ").prefix(48))
                let entry = NSMenuItem(title: shown, action: #selector(copyClip(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = clip.id.uuidString
                entry.isEnabled = !clip.isImage
                entry.toolTip = "Copies this clip to the clipboard"
                sub.addItem(entry)
            }
            let parent = NSMenuItem(title: "Recent Clips", action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        add("Open Emerson", nil, #selector(openEmerson))
        let settings = NSMenuItem(title: "Quick Capture Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    @objc private func clipSelectionItem() { clipSelection() }
    @objc private func recordItem() { if let store { VoiceDesk.shared.begin(store) } }
    @objc private func pauseItem() { VoiceDesk.shared.togglePause() }
    @objc private func stopItem() { VoiceDesk.shared.stop() }

    /// The menu bar mark shows a recording: red while it runs, a pause mark when held.
    func showRecording(_ state: VoiceDesk.Mark) {
        guard let button = item?.button else { return }
        switch state {
        case .idle:
            let image = NSImage(systemSymbolName: "leaf", accessibilityDescription: "Emerson")
            image?.isTemplate = true
            button.image = image
        case .recording:
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")?
                .withSymbolConfiguration(.init(paletteColors: [.systemRed]))
        case .paused:
            button.image = NSImage(systemSymbolName: "pause.circle.fill", accessibilityDescription: "Recording paused")?
                .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
        }
    }

    func say(_ message: String, error: Bool = false) { showToast(message, error: error) }
    @objc private func clipScreenshotItem() { clipScreenshot() }
    @objc private func openSettings() { showSettings() }

    private var settingsWindow: NSWindow?

    /// The window for the shortcuts and clips, kept apart from Settings so
    /// that stays the size it is.
    func showSettings() {
        guard let store, let look else { return }
        if settingsWindow == nil {
            let view = QuickCaptureSettings().environmentObject(store).environmentObject(look)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Quick Capture"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    private var voiceWindow: NSWindow?
    /// Voicenotes: folder, summary length and the Transistor key and show.
    func showVoiceSettings() {
        guard let store, let look else { return }
        if voiceWindow == nil {
            let view = VoiceSettingsWindow(retry: { await VoiceUploads.run(store: store) }).environmentObject(look)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Voicenotes"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            voiceWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        voiceWindow?.makeKeyAndOrderFront(nil)
    }
    @objc private func copyClip(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let clip = ClipStore.recents.first(where: { $0.id.uuidString == id }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clip.text, forType: .string)
        showToast("Copied to the clipboard")
    }

    @objc private func openTask() { show(.task) }
    @objc private func openNote() { show(.note) }
    @objc private func openEmerson() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.windows.contains(where: { $0.isVisible && !($0 is NSPanel) }) {
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }

    // MARK: Panel

    private func toggle(_ mode: CaptureModel.Mode) {
        if let panel, panel.isVisible {
            // The same key again puts it away; the other one switches mode.
            if model.mode == mode { close() } else { model.mode = mode; model.opened += 1 }
            return
        }
        show(mode)
    }

    func show(_ mode: CaptureModel.Mode) {
        guard let store, let look else { return }
        // Nothing to write to while the notes folder is missing.
        if store.missing { NSSound.beep(); return }
        model.reset(mode)
        if panel == nil {
            let view = CaptureView(model: model, close: { [weak self] in self?.close() },
                                   save: { [weak self] in self?.save() },
                                   resized: { [weak self] in self?.resize($0) })
                .environmentObject(store)
                .environmentObject(look)
            let hosting = NSHostingController(rootView: view)
            hosting.sizingOptions = []
            let p = CapturePanel(contentViewController: hosting)
            p.styleMask = [.borderless, .nonactivatingPanel]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.onCancel = { [weak self] in self?.close() }
            p.setContentSize(hosting.view.fittingSize)
            panel = p
        }
        guard let panel else { return }
        panel.layoutIfNeeded()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + area.height * 0.12))
        }
        panel.makeKeyAndOrderFront(nil)
        stopWatchingClicks()
        watchClicks()
    }

    /// Makes the panel fit its contents, its top edge staying put. A turn
    /// later, so the window isn't changed in the middle of a layout.
    private func resize(_ size: CGSize) {
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.panel, panel.frame.size != size else { return }
            var frame = panel.frame
            frame.origin.y += frame.height - size.height
            frame.size = size
            panel.setFrame(frame, display: true)
        }
    }

    private func close() {
        stopWatchingClicks()
        panel?.orderOut(nil)
    }

    /// Clicking anywhere else puts it away. (Losing the key is no sign of
    /// that: the panel's own fields change it while you type.)
    private func watchClicks() {
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        clickWatchers = [
            NSEvent.addGlobalMonitorForEvents(matching: kinds) { [weak self] _ in
                DispatchQueue.main.async { self?.close() }
            } as Any,
            NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self] event in
                if event.window !== self?.panel { self?.close() }
                return event
            } as Any,
        ]
    }

    private func stopWatchingClicks() {
        clickWatchers.forEach { NSEvent.removeMonitor($0) }
        clickWatchers = []
    }

    // MARK: Clips

    private var capturing = false

    /// The clip note, or nil with a message if none is chosen.
    private func clipPage() -> Page? {
        guard let store else { return nil }
        guard let id = ClipStore.pageID, let page = store.page(withID: id) else {
            showToast("Choose a clip note in Emerson’s Quick Capture settings", error: true)
            openSettings()
            return nil
        }
        if page.locked { showToast("The clip note is private", error: true); return nil }
        return page
    }

    /// Text selected in the app in front (or, with none, what is on the
    /// clipboard) goes to the end of the clip note.
    func clipSelection() {
        guard let store, let page = clipPage() else { return }
        let source = ClipStore.addsSource ? ClipSource.current() : nil
        Task { @MainActor in
            let grabbed = await SelectionGrabber.grab()
            if grabbed.needsPermission {
                showToast("Allow Emerson in Accessibility to clip selected text", error: true)
                return
            }
            var text = grabbed.text ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let image = SelectionGrabber.clipboardImage() {
                    addPicture(image, to: page, source: source, store: store)
                    return
                }
                text = NSPasteboard.general.string(forType: .string) ?? ""
            }
            let clip = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clip.isEmpty else { showToast("Nothing selected or copied", error: true); return }
            do {
                try store.appendText(source.map { clip + "\n\n" + $0.line } ?? clip, to: page.path, separator: false)
                ClipStore.record(text: clip, pageTitle: page.title)
                showToast("Added to “\(page.title)”")
            } catch {
                // Keep the words, so they aren't lost.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(clip, forType: .string)
                showToast("Couldn’t save. Copied to the clipboard instead", error: true)
            }
        }
    }

    /// A dragged area of the screen goes to the end of the clip note.
    func clipScreenshot() {
        guard !capturing, let store, let page = clipPage() else { return }
        guard ScreenCapture.isAllowed || ScreenCapture.requestPermission() else {
            showToast("Allow Emerson in Screen Recording, then reopen it", error: true)
            ScreenCapture.openSettings()
            return
        }
        let source = ClipStore.addsSource ? ClipSource.current() : nil
        capturing = true
        Task { @MainActor in
            let image: Data?
            do { image = try await ScreenCapture.selectArea() } catch {
                capturing = false
                showToast("Couldn’t start the screenshot tool", error: true)
                return
            }
            capturing = false
            guard let image else { return }
            addPicture(image, to: page, source: source, store: store)
        }
    }

    private func addPicture(_ data: Data, to page: Page, source: ClipSource?, store: NoteStore) {
        let stamp = Day.format(Day.today, "yyyy-MM-dd") + " " + Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()).replacingOccurrences(of: ":", with: ".")
        do {
            try store.appendPicture(data, named: "Clip \(stamp).png", to: page.path, under: source?.line)
            ClipStore.record(text: "", pageTitle: page.title, image: true)
            showToast("Picture added to “\(page.title)”")
        } catch {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(data, forType: .png)
            showToast("Couldn’t save. Copied the picture to the clipboard", error: true)
        }
    }

    // MARK: Saving

    private func save() {
        guard let store else { return }
        let words = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        do {
            switch model.mode {
            case .task:
                guard let day = model.dueDay else { model.error = "I couldn't read that date."; return }
                // One line; a task is not a paragraph.
                let line = words.components(separatedBy: .newlines).joined(separator: " ")
                try store.addTask(line, on: day)
                finish("Task added for \(Day.label(day, today: Day.today).lowercased())")
            case .note:
                try saveNote(words, store)
            }
        } catch {
            model.error = error.localizedDescription
        }
    }

    private func saveNote(_ words: String, _ store: NoteStore) throws {
        let typed = model.title.trimmingCharacters(in: .whitespaces)
        let title = typed.isEmpty ? QuickWords.title(from: words) : typed
        switch model.destination {
        case .today:
            guard store.dailyEnabled else { model.error = "Daily Notes is off."; return }
            let path = try store.makeDailyNote(Day.today)
            try store.appendText(words, to: path, separator: model.separator)
            finish("Added to today’s note")
        case .note(let path):
            guard let page = store.pages[path] else { model.error = "That note is gone."; return }
            if page.locked { model.error = "That note is private."; return }
            try store.appendText(words, to: path, separator: model.separator)
            finish("Added to “\(page.title)”")
        case .inbox:
            _ = try store.addNote(title, in: store.root + "/Inbox", text: words)
            finish("New note “\(title)” in Inbox")
        case .folder(let folder):
            _ = try store.addNote(title, in: folder, text: words)
            finish("New note “\(title)” in \((folder as NSString).lastPathComponent)")
        }
    }

    private func finish(_ message: String) {
        close()
        model.text = ""
        showToast(message)
    }

    /// A line that says what happened, gone after a moment.
    private func showToast(_ message: String, error: Bool = false) {
        guard let look else { return }
        toast?.orderOut(nil)
        let view = CaptureToast(message: message, error: error).environmentObject(look)
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []
        let p = NSPanel(contentViewController: hosting)
        p.styleMask = [.borderless, .nonactivatingPanel]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.setContentSize(hosting.sizeThatFits(in: NSSize(width: 900, height: 400)))
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: area.midX - p.frame.width / 2, y: area.maxY - p.frame.height - 60))
        }
        p.orderFrontRegardless()
        toast = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self, weak p] in
            guard let p, self?.toast === p else { return }
            p.orderOut(nil)
            self?.toast = nil
        }
    }
}

struct CaptureToast: View {
    @EnvironmentObject var look: Look
    @Environment(\.colorScheme) private var scheme
    let message: String
    var error = false

    var body: some View {
        let palette = look.palette(scheme)
        HStack(spacing: 8) {
            Image(systemName: error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(error ? Color.red : palette.accent)
            Text(message).foregroundStyle(palette.text)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .padding(10)
        .fixedSize()
    }
}
