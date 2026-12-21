import SwiftUI
import UIKit

/// The colors a theme sets, for one of light or dark. Hex values, copied from
/// the Mac app's Theme.swift (which needs AppKit, so it can't be shared).
struct ThemeColors: Hashable {
    var background: UInt32
    var panel: UInt32
    var text: UInt32
    var secondary: UInt32
    var link: UInt32
    var accent: UInt32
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
              light: ThemeColors(background: 0xF3F3F5, panel: 0xFFFFFF, text: 0x101014, secondary: 0x75757A, link: 0x36568A, accent: 0x3F7FE0, divider: 0xD6D6DB)),
        Theme(name: "Paper",
              dark: ThemeColors(background: 0x101014, panel: 0x1B1B21, text: 0xECECEE, secondary: 0x8A8A92, link: 0x5B9BFF, accent: 0x5B9BFF, divider: 0x2F2F36),
              light: ThemeColors(background: 0xF1E9D2, panel: 0xF7F1DF, text: 0x26231C, secondary: 0x726C5A, link: 0x2563EB, accent: 0x2563EB, divider: 0xDAD0B2)),
        Theme(name: "Native",
              dark: ThemeColors(background: 0x1E1E1E, panel: 0x27292C, text: 0xDFDFDF, secondary: 0x98989D, link: 0x5B9BFF, accent: 0x5B9BFF, divider: 0x3D3D40),
              light: ThemeColors(background: 0xFFFFFF, panel: 0xECECEC, text: 0x262626, secondary: 0x737373, link: 0x2F6FD6, accent: 0x3F7FE0, divider: 0xD5D5D5)),
        Theme(name: "Classic",
              dark: ThemeColors(background: 0x272727, panel: 0x222222, text: 0xF4F4F4, secondary: 0x9A9A9A, link: 0x8EB6F7, accent: 0x4479FB, divider: 0x606060),
              light: ThemeColors(background: 0xFFFFFF, panel: 0xF5F5F5, text: 0x1D1D1F, secondary: 0x75757A, link: 0x2563C9, accent: 0x3D72F5, divider: 0xD2D2D2)),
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

/// The reading size, in points, as on the Mac (whose default is 15).
enum TextStep: Int, CaseIterable, Identifiable {
    case standard, larger, largest
    var id: Int { rawValue }
    var points: Int {
        switch self {
        case .standard: 15
        case .larger: 18
        case .largest: 21
        }
    }
    var label: String {
        switch self {
        case .standard: "Standard"
        case .larger: "Larger"
        case .largest: "Largest"
        }
    }
}

/// Emerson's own text: a body size picked in Settings, with the other sizes a
/// set number of points either side, all growing and shrinking with the text
/// size set on the device. The system's own controls keep the system's sizes.
enum Typo {
    nonisolated(unsafe) static var step = TextStep.larger

    /// Points at the usual device text size.
    enum Style { case body, callout, subheadline, footnote, caption, caption2, headline, title3, title2, screenTitle, largeTitle }

    private static func base(_ style: Style) -> CGFloat {
        let body = CGFloat(step.points)
        switch style {
        case .body, .headline: return body
        case .callout: return body - 1
        case .subheadline: return body - 2
        case .footnote: return body - 3
        case .caption: return body - 4
        case .caption2: return body - 5
        case .title3: return body + 3
        case .title2: return body + 5
        // The title of each screen: 24 at 18.
        case .screenTitle: return body + 6
        case .largeTitle: return body + 17
        }
    }

    /// Points now, with the device's own text size applied.
    static func size(_ style: Style) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: base(style)).rounded()
    }

    static func font(_ style: Style) -> Font { .system(size: size(style)) }
    static var body: Font { font(.body) }
    static var callout: Font { font(.callout) }
    static var subheadline: Font { font(.subheadline) }
    static var footnote: Font { font(.footnote) }
    static var caption: Font { font(.caption) }
    static var caption2: Font { font(.caption2) }
    static var headline: Font { font(.headline).weight(.semibold) }
    static var title3: Font { font(.title3) }
    static var title2: Font { font(.title2) }
    static var largeTitle: Font { font(.largeTitle) }
}

@MainActor
final class Look: ObservableObject {
    @Published var appearance: Appearance { didSet { save("appearance", appearance.rawValue); apply() } }
    @Published var themeName: String { didSet { save("theme", themeName) } }
    @Published var textStep: TextStep { didSet { Typo.step = textStep; save("textStep", textStep.rawValue); apply() } }

    init() {
        let d = UserDefaults.standard
        appearance = Appearance(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        themeName = Theme.valid(d.string(forKey: "theme"))
        textStep = TextStep(rawValue: d.object(forKey: "textStep") as? Int ?? 1) ?? .larger
        Typo.step = textStep
        NotificationCenter.default.addObserver(forName: SettingsSync.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let name = Theme.valid(UserDefaults.standard.string(forKey: "theme"))
                if name != self?.themeName { self?.themeName = name }
                if let raw = UserDefaults.standard.string(forKey: "appearance"), let mode = Appearance(rawValue: raw), mode != self?.appearance { self?.appearance = mode }
            }
        }
        NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

    var theme: Theme { Theme.all.first { $0.name == themeName } ?? Theme.all[0] }
    var palette: Palette { Palette(theme: theme) }

    /// Applies light or dark to every window, so sheets and the keyboard bar follow.
    func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = switch appearance {
                case .system: .unspecified
                case .light: .light
                case .dark: .dark
                }
            }
        }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// A theme's colors, each switching itself between light and dark.
struct Palette {
    var theme: Theme

    func ui(_ slot: KeyPath<ThemeColors, UInt32>) -> UIColor {
        let theme = theme
        return UIColor { UIColor(hex: ($0.userInterfaceStyle == .dark ? theme.dark : theme.light)[keyPath: slot]) }
    }

    var background: Color { Color(uiColor: ui(\.background)) }
    var panel: Color { Color(uiColor: ui(\.panel)) }
    var text: Color { Color(uiColor: ui(\.text)) }
    var secondary: Color { Color(uiColor: ui(\.secondary)) }
    var link: Color { Color(uiColor: ui(\.link)) }
    var accent: Color { Color(uiColor: ui(\.accent)) }
    var divider: Color { Color(uiColor: ui(\.divider)) }
    /// The one soft fill, for the few things that need an edge.
    var faint: Color { text.opacity(0.07) }
    var late: Color { .red }
}
