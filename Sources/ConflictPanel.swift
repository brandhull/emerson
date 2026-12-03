import SwiftUI

/// Above a note that has a second version waiting.
struct ConflictBanner: View {
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("This note was edited in two places.").foregroundStyle(palette.text)
            PillButton(title: "Compare", palette: palette) { window.showConflicts(for: path) }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border).frame(height: 0.5) }
    }
}

/// The two versions side by side, to keep both or put one in place of the other.
struct ConflictPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let id: String
    @State private var sides: (note: NoteStore.Side, other: NoteStore.Side)?

    var body: some View {
        let conflict = store.conflicts.first { $0.id == id }
        let page = conflict.flatMap { store.pages[$0.path] }
        PanelCard(palette: palette, width: 620) {
            PanelHeading(title: "“\(page?.title ?? "A note")” was edited in two places", palette: palette)
            Rectangle().fill(palette.border).frame(height: 0.5)
            if let conflict, let page, let sides {
                HStack(spacing: 0) {
                    column(sides.note, page: page)
                    Rectangle().fill(palette.border).frame(width: 0.5)
                    column(sides.other, page: page)
                }
                .frame(height: 300)
                Rectangle().fill(palette.border).frame(height: 0.5)
                HStack(spacing: 10) {
                    Button("Keep Both") { window.resolve(conflict, .keepBoth) }
                        .buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
                    Spacer(minLength: 0)
                    Button(keep(sides.note.name)) { window.resolve(conflict, .keepNote) }
                        .buttonStyle(PanelButtonStyle(palette: palette))
                    Button(keep(sides.other.name)) { window.resolve(conflict, .takeOther) }
                        .buttonStyle(PanelButtonStyle(palette: palette))
                }
                .lineLimit(1)
                .padding(.horizontal, 18).padding(.vertical, 14)
            } else {
                Text("That version can't be read yet. It may still be downloading.")
                    .font(.system(size: 13)).foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120).padding(.horizontal, 22)
            }
        }
        .onAppear { sides = conflict.flatMap { store.sides(of: $0) } }
    }

    private func keep(_ name: String) -> String {
        // A file's name is quoted; a device's is its owner.
        name.hasPrefix("“") ? "Keep \(name)" : "Keep \(name)’s"
    }

    private func column(_ side: NoteStore.Side, page: Page) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(side.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                Text("\(Day.string(side.date)), \(side.date.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
            .padding(.vertical, 8)
            Rectangle().fill(palette.border).frame(height: 0.5)
            VersionText(page: page, body: NoteStore.split(side.text).body, palette: palette)
        }
        .frame(maxWidth: .infinity)
    }
}
