import SwiftUI

/// The font a note is read and written in: one of two, chosen for each note
/// and kept in the note's header (`font: serif`), so it follows the note to
/// every device and into a shared page.
enum NoteFont: String, CaseIterable, Identifiable {
    case system, serif
    var id: String { rawValue }
    var label: String { self == .system ? "System" : "Serif" }
    var design: Font.Design { self == .serif ? .serif : .default }

    static let defaultKey = "defaultFont"
    /// The font for notes that name none, chosen in Settings.
    static var preferred: NoteFont { NoteFont(rawValue: UserDefaults.standard.string(forKey: defaultKey) ?? "") ?? .system }

    /// What a header line says, if it names a font.
    static func from(header line: String) -> NoteFont? {
        line.hasPrefix("font: ") ? NoteFont(rawValue: String(line.dropFirst(6))) : nil
    }
}
