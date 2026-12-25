import SwiftUI
import AppKit

/// The colors a theme sets, for one of light or dark. Hex values.
struct ThemeColors: Hashable {
    var background: UInt32
    var panel: UInt32      // side panel, Quick Open and tab fill
    var text: UInt32
    var secondary: UInt32
    var link: UInt32
    var accent: UInt32     // checkboxes and highlights
    var divider: UInt32
}

struct Theme: Identifiable, Hashable {
    var name: String
    var dark: ThemeColors
    var light: ThemeColors
    var id: String { name }

    /// A saved name that no longer matches a theme falls back to the first one.
    static func valid(_ name: String?) -> String { all.contains { $0.name == name } ? name! : all[0].name }

    static let all: [Theme] = [
        Theme(name: "Graphite",
              dark: ThemeColors(background: 0x101014, panel: 0x1C1C1F, text: 0xD3D3D3, secondary: 0x8A8A92, link: 0x5B9BFF, accent: 0x5B9BFF, divider: 0x34343A),
              light: ThemeColors(background: 0xF3F3F5, panel: 0xFFFFFF, text: 0x101014, secondary: 0x86868B, link: 0x36568A, accent: 0x5B9BFF, divider: 0xD6D6DB)),
        Theme(name: "Paper",
              dark: ThemeColors(background: 0x101014, panel: 0x1B1B21, text: 0xECECEE, secondary: 0x8A8A92, link: 0x5B9BFF, accent: 0x5B9BFF, divider: 0x2F2F36),
              light: ThemeColors(background: 0xF1E9D2, panel: 0xF7F1DF, text: 0x26231C, secondary: 0x726C5A, link: 0x2563EB, accent: 0x2563EB, divider: 0xDAD0B2)),
        // Close to the system colors, with a darker side panel.
        Theme(name: "Native",
              dark: ThemeColors(background: 0x1E1E1E, panel: 0x27292C, text: 0xDFDFDF, secondary: 0x98989D, link: 0x5B9BFF, accent: 0x5B9BFF, divider: 0x3D3D40),
              light: ThemeColors(background: 0xFFFFFF, panel: 0xECECEC, text: 0x262626, secondary: 0x808080, link: 0x2F6FD6, accent: 0x5B9BFF, divider: 0xD5D5D5)),
        // The dark colors are measured from Craft.
        Theme(name: "Classic",
              dark: ThemeColors(background: 0x272727, panel: 0x222222, text: 0xF4F4F4, secondary: 0x8A8A8A, link: 0x8EB6F7, accent: 0x4479FB, divider: 0x606060),
              light: ThemeColors(background: 0xFFFFFF, panel: 0xF5F5F5, text: 0x1D1D1F, secondary: 0x86868B, link: 0x2563C9, accent: 0x3D72F5, divider: 0xD2D2D2)),
        // Added 2026-12: four palettes with more color than the first four.
        Theme(name: "Fjord",
              dark: ThemeColors(background: 0x2E3440, panel: 0x3B4252, text: 0xE5E9F0, secondary: 0x9AA5BD, link: 0x88C0D0, accent: 0x88C0D0, divider: 0x4C566A),
              light: ThemeColors(background: 0xECEFF4, panel: 0xE5E9F0, text: 0x2E3440, secondary: 0x5A667C, link: 0x3C688C, accent: 0x5E81AC, divider: 0xD0D6E2)),
        Theme(name: "Ember",
              dark: ThemeColors(background: 0x282828, panel: 0x32302F, text: 0xEBDBB2, secondary: 0xA89984, link: 0x83A598, accent: 0xFE8019, divider: 0x504945),
              light: ThemeColors(background: 0xFBF1C7, panel: 0xF2E5BC, text: 0x3C3836, secondary: 0x6F6256, link: 0x076678, accent: 0xD65D0E, divider: 0xD5C4A1)),
        Theme(name: "Forest",
              dark: ThemeColors(background: 0x2D353B, panel: 0x343F44, text: 0xD3C6AA, secondary: 0x9DA9A0, link: 0x7FBBB3, accent: 0xA7C080, divider: 0x475258),
              light: ThemeColors(background: 0xFDF6E3, panel: 0xF4F0D9, text: 0x4A555B, secondary: 0x5E6E66, link: 0x2D7A74, accent: 0x6F8F00, divider: 0xE0DCC7)),
        Theme(name: "Dusk",
              dark: ThemeColors(background: 0x191724, panel: 0x1F1D2E, text: 0xE0DEF4, secondary: 0x908CAA, link: 0xC4A7E7, accent: 0xEBBCBA, divider: 0x353250),
              light: ThemeColors(background: 0xFAF4ED, panel: 0xFFFAF3, text: 0x575279, secondary: 0x6E6A86, link: 0x7B5EA0, accent: 0xC9686A, divider: 0xDFD6D0)),
    ]
}

enum Appearance: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: String { rawValue }
}

/// Look settings, kept in the app's preferences.
@MainActor
final class Look: ObservableObject {
    @Published var appearance: Appearance { didSet { save("appearance", appearance.rawValue); apply() } }
    @Published var themeName: String { didSet { save("theme", themeName) } }
    @Published var textSize: Double { didSet { save("textSize", textSize) } }
    /// Colors changed by hand, keyed "Theme.dark.link".
    @Published var overrides: [String: Int] { didSet { save("overrides", overrides) } }

    init() {
        let d = UserDefaults.standard
        appearance = Appearance(rawValue: d.string(forKey: "appearance") ?? "") ?? .dark
        themeName = Theme.valid(d.string(forKey: "theme"))
        textSize = d.object(forKey: "textSize") as? Double ?? 15
        overrides = d.dictionary(forKey: "overrides") as? [String: Int] ?? [:]
        NotificationCenter.default.addObserver(forName: SettingsSync.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let name = Theme.valid(UserDefaults.standard.string(forKey: "theme"))
                if name != self?.themeName { self?.themeName = name }
                if let raw = UserDefaults.standard.string(forKey: "appearance"), let mode = Appearance(rawValue: raw), mode != self?.appearance { self?.appearance = mode }
            }
        }
    }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

    func apply() {
        switch appearance {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    var theme: Theme { Theme.all.first { $0.name == themeName } ?? Theme.all[0] }

    func key(_ slot: String, dark: Bool) -> String { "\(theme.name).\(dark ? "dark" : "light").\(slot)" }

    static let slots: [(name: String, label: String, path: WritableKeyPath<ThemeColors, UInt32>)] = [
        ("background", "Background", \.background), ("panel", "Side panel", \.panel), ("text", "Text", \.text),
        ("link", "Links", \.link), ("accent", "Checkboxes", \.accent), ("divider", "Dividers", \.divider),
    ]

    func colors(dark: Bool) -> ThemeColors {
        var colors = dark ? theme.dark : theme.light
        for slot in Self.slots {
            if let value = overrides[key(slot.name, dark: dark)] { colors[keyPath: slot.path] = UInt32(value) }
        }
        return colors
    }

    func palette(_ scheme: ColorScheme) -> Palette { Palette(c: colors(dark: scheme == .dark), size: textSize) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    var hex: UInt32 {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return 0 }
        let part = { (v: CGFloat) in UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return part(c.redComponent) << 16 | part(c.greenComponent) << 8 | part(c.blueComponent)
    }
}

/// Ready-to-draw colors and the body text size.
struct Palette {
    var c: ThemeColors
    var size: Double
    /// How much bigger or smaller than the usual 15-point text this is, for the
    /// side panel and calendar, which follow the text size too.
    var scale: Double { size / 15 }
    var background: Color { Color(hex: c.background) }
    var panel: Color { Color(hex: c.panel) }
    var text: Color { Color(hex: c.text) }
    var secondary: Color { Color(hex: c.secondary) }
    var link: Color { Color(hex: c.link) }
    var accent: Color { Color(hex: c.accent) }
    var divider: Color { Color(hex: c.divider) }
    /// Hairline border for cards.
    var border: Color { text.opacity(0.16) }
    var faint: Color { text.opacity(0.08) }
    var thumb: Color { text.opacity(0.10) }
    var thumbLine: Color { text.opacity(0.30) }
}

/// The editor's writing choices, kept in the app's preferences.
enum Writing {
    static let smartQuotes = "smartQuotes"
    static let spelling = "checkSpelling"
    static let correction = "correctSpelling"
    /// The day weekly notes are dated: 1 for Sunday, 2 for Monday.
    static let weekStart = "weekStart"
    /// Whether a note opens ready for typing (the default) or for reading.
    static let opensEditing = "opensEditing"
    /// What happens to an audio or video file added to a note: "link" to the
    /// original (the default), "copy" it into the note, or "ask" each time.
    static let mediaPlacement = "mediaPlacement"
    static var mediaPlacementNow: String { UserDefaults.standard.string(forKey: mediaPlacement) ?? "link" }
    /// Automatic correction starts as the Mac's keyboard settings have it.
    static var systemCorrects: Bool { NSSpellChecker.isAutomaticSpellingCorrectionEnabled }
}

struct SettingsView: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var store: NoteStore
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Weekly.autoKey) private var autoWeek = true
    @AppStorage(Weekly.minutesKey) private var weeklyMinutes = Weekly.usualMinutes
    @AppStorage(Writing.weekStart) private var weekStart = 1
    @AppStorage(Writing.smartQuotes) private var smartQuotes = true
    @AppStorage(Writing.opensEditing) private var opensEditing = true
    @AppStorage(Writing.mediaPlacement) private var mediaPlacement = "link"
    @AppStorage(NoteFont.defaultKey) private var defaultFont = NoteFont.system.rawValue
    @AppStorage(Page.defaultWideKey) private var defaultWide = false
    @AppStorage(Writing.spelling) private var spelling = true
    @AppStorage(Writing.correction) private var correction = Writing.systemCorrects

    var body: some View {
        let dark = scheme == .dark
        // Two columns, so it can all be seen at once: how Emerson looks and
        // writes on the left, where things are kept on the right.
        HStack(alignment: .top, spacing: 0) {
            Form {
                Section("Appearance") {
                    Picker("Mode", selection: $look.appearance) {
                        ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Theme", selection: $look.themeName) {
                        ForEach(Theme.all) { Text($0.name).tag($0.name) }
                    }
                    .pickerStyle(.menu)
                    Slider(value: $look.textSize, in: 13...21, step: 1) { Text("Text size: \(Int(look.textSize))") }
                }
                Section("Colors in \(look.themeName), \(dark ? "dark" : "light")") {
                    // Two across, to keep the column short.
                    Grid(horizontalSpacing: 28, verticalSpacing: 10) {
                        ForEach(Array(stride(from: 0, to: Look.slots.count, by: 2)), id: \.self) { i in
                            GridRow {
                                ForEach(Look.slots[i..<min(i + 2, Look.slots.count)], id: \.name) { slot in
                                    ColorPicker(selection: Binding(
                                        get: { Color(hex: look.colors(dark: dark)[keyPath: slot.path]) },
                                        set: { look.overrides[look.key(slot.name, dark: dark)] = Int($0.hex) }
                                    ), supportsOpacity: false) {
                                        Text(slot.label).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }
                    Button("Reset these colors") {
                        let prefix = look.key("", dark: dark)
                        look.overrides = look.overrides.filter { !$0.key.hasPrefix(prefix) }
                    }
                }
                Section("Writing") {
                    Toggle("Open notes ready to edit", isOn: $opensEditing)
                    Text("Off, notes open for reading; click Edit (⌘E) to change one.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Audio and video files", selection: $mediaPlacement) {
                        Text("Link to the original").tag("link")
                        Text("Copy into the note").tag("copy")
                        Text("Ask each time").tag("ask")
                    }
                    Text("Linking uses no iCloud space and plays on this Mac only. Hold Option while adding to do the other one.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Font for notes", selection: $defaultFont) {
                        ForEach(NoteFont.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Toggle("Wide layout for notes", isOn: $defaultWide)
                    Text("A note can choose its own width from its menu.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Smart quotes", isOn: $smartQuotes)
                    Text("Quotes curl as you type, except in code and web addresses.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Check spelling while typing", isOn: $spelling)
                    Toggle("Correct spelling automatically", isOn: $correction)
                }
                Section("Daily Notes") {
                    Toggle("Show Daily Notes", isOn: $store.dailyEnabled)
                    Text("Turning this off keeps every daily note, in a Daily folder with your other folders.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .frame(width: 450)
            // A quiet line between the two, clear of the top and bottom.
            Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1).padding(.vertical, 26)
            Form {
                Section("Weekly document") {
                    Picker("Date each week", selection: $weekStart) {
                        Text("Sunday").tag(1)
                        Text("Monday").tag(2)
                    }
                    .pickerStyle(.segmented)
                    Picker("Template", selection: $store.weeklyTemplate) {
                        ForEach(store.templates) { Text($0.title).tag(String($0.path.dropFirst(store.root.count + 1).dropLast(3))) }
                        // One deleted since it was picked.
                        if !store.templates.contains(where: { $0.path == "\(store.root)/\(store.weeklyTemplate).md" }) {
                            Text("Missing").tag(store.weeklyTemplate)
                        }
                    }
                    Picker("Folder", selection: $store.weeklyFolder) {
                        ForEach(store.noteFolders, id: \.path) {
                            Text($0.name).tag(String($0.path.dropFirst(store.root.count + 1)))
                        }
                        // One not there yet is made with the first note.
                        if !store.noteFolders.contains(where: { String($0.path.dropFirst(store.root.count + 1)) == store.weeklyFolder }) {
                            Text(store.weeklyFolder.replacingOccurrences(of: "/", with: " › ")).tag(store.weeklyFolder)
                        }
                    }
                    Toggle("Create automatically", isOn: $autoWeek)
                    if autoWeek {
                        DatePicker("Time", selection: Binding(
                            get: { Calendar.current.date(bySettingHour: weeklyMinutes / 60, minute: weeklyMinutes % 60,
                                                         second: 0, of: Date()) ?? Date() },
                            set: {
                                let p = Calendar.current.dateComponents([.hour, .minute], from: $0)
                                weeklyMinutes = (p.hour ?? 7) * 60 + (p.minute ?? 0)
                            }), displayedComponents: .hourAndMinute)
                    }
                    Text(autoWeek ? "Made once, at this time on the day weeks start, while Emerson is open. Or use File > This Week from Template (⇧⌘N)."
                                  : "Use File > This Week from Template (⇧⌘N).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Notifications") {
                    DueSummarySettings()
                }
                SafekeepingSettings()
                Section {
                    LabeledContent("Version", value: AppVersion.text)
                }
            }
            .formStyle(.grouped)
            .frame(width: 450)
        }
        // Tall enough to show it all, on a screen with the room; otherwise each column scrolls.
        .frame(width: 901, height: min(1000, (NSScreen.main?.visibleFrame.height ?? 1000) - 40))
    }
}


/// The version and build number, as in Settings: `0.3.0 (97)`.
enum AppVersion {
    static var text: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
