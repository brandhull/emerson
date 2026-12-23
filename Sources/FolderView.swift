import SwiftUI

/// A folder's notes, listed down the middle to choose from: its folders first,
/// then its notes in the folder's order, each with the days it was made and
/// last edited. Sub-notes stay on their notes.
struct FolderView: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let folder: Folder
    let palette: Palette

    var body: some View {
        SteadyScroll { _ in
            VStack(alignment: .leading, spacing: 0) {
                TitleRow(title: folder.path == store.root ? "Notes" : folder.name, palette: palette) {} trailing: {
                    SortControl(folder: folder.path, palette: palette, named: false)
                }
                .padding(.bottom, 12)
                Rectangle().fill(palette.divider.opacity(0.4)).frame(height: 1)
                if folder.folders.isEmpty, folder.pages.isEmpty {
                    empty
                } else {
                    NoteList(key: folder.path, notes: folder.pages.compactMap { store.pages[$0] }, palette: palette) {
                        ForEach(folder.folders) { sub in folderRow(sub) }
                    }
                }
            }
            .frame(maxWidth: TitlePlace.column, alignment: .leading)
            .padding(.horizontal, TitlePlace.margin)
            .padding(.top, TitlePlace.top)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No notes here yet.").font(.system(size: palette.size)).foregroundStyle(palette.secondary)
            PillButton(title: "Add Note", symbol: "plus", palette: palette) { window.showNewNote(in: folder.path) }
        }
        .padding(.top, 16)
    }

    private func folderRow(_ sub: Folder) -> some View {
        let count = sub.pages.count, inside = sub.folders.count
        let holds = [inside > 0 ? "\(inside) folder\(inside == 1 ? "" : "s")" : nil,
                     count > 0 || inside == 0 ? "\(count) note\(count == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return Button { window.openFromClick(sub.path) } label: {
            FolderRow(name: sub.name, count: store.shownCount(sub), holds: holds, palette: palette)
        }
        .buttonStyle(.plain)
        .contextMenu { FolderMenu(path: sub.path) }
    }
}

/// Notes listed to choose from, in a folder or on a note that holds only
/// sub-notes: the date headings, then each note with the days it was made and
/// last edited.
struct NoteList<First: View>: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let key: String             // the folder whose sort order this is
    let notes: [Page]           // already in that order
    let palette: Palette
    var marked: String? = nil   // a note search is pointing at
    @ViewBuilder var first: First   // rows ahead of the notes
    /// Too narrow for two columns of dates, they stack in one.
    @State private var narrow = false

    /// Wide enough for a date at the chosen text size.
    private var column: CGFloat { (palette.size * 6).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headings
            // Lazy: a folder of hundreds of notes draws only the rows in view.
            LazyVStack(alignment: .leading, spacing: 14) {
                first
                ForEach(notes) { page in row(page) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { area in
            Color.clear.onChange(of: area.size.width, initial: true) { _, width in narrow = width < 328 + 2 * column }
        })
    }

    /// The names over the dates. A click on one sorts the list by it.
    private var headings: some View {
        let order = store.order(in: key)
        return HStack(spacing: 12) {
            Spacer(minLength: 0)
            if !notes.isEmpty {
                ForEach([NoteOrder.Dating.created, .modified], id: \.self) { dating in
                    DateHeading(column: dating, order: order, palette: palette) {
                        store.chooseDating(dating, in: key)
                    }
                    // Narrow, the dates stack and the names just sit together.
                    .frame(width: narrow ? nil : column, alignment: .trailing)
                }
            }
        }
        .frame(height: 20)
        .padding(.top, 7).padding(.bottom, 5)
    }

    private func row(_ page: Page) -> some View {
        Button { window.openFromClick(page.path) } label: {
            PageRow(path: page.path, title: page.title, palette: palette, pins: true) { dates(page) }
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(page.path == marked ? palette.accent.opacity(0.14) : .clear)
            .padding(.horizontal, -10).padding(.vertical, -3))
        .contextMenu { PageMenu(path: page.path) }
        // Onto a folder in the side panel to move it there.
        .onDrag { NSItemProvider(object: page.path as NSString) }
        .id(page.path)
    }

    @ViewBuilder
    private func dates(_ page: Page) -> some View {
        let made = Day.string(page.created), edited = Day.string(page.modified)
        Group {
            if narrow {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Created \(made)")
                    Text("Modified \(edited)")
                }
                .fixedSize()
            } else {
                HStack(spacing: 12) {
                    Text(made).frame(width: column, alignment: .trailing)
                        .accessibilityLabel("Created \(made)")
                    Text(edited).frame(width: column, alignment: .trailing)
                        .accessibilityLabel("Modified \(edited)")
                }
            }
        }
        .font(.system(size: palette.size - 3))
        .monospacedDigit()
        .foregroundStyle(palette.secondary)
    }
}

/// "Created" or "Modified" over its dates. The one the folder is sorted by is
/// tinted, with an arrow for which way.
private struct DateHeading: View {
    let column: NoteOrder.Dating
    let order: NoteOrder
    let palette: Palette
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let active = order.key == .date && order.dating == column
        let name = column == .created ? "Created" : "Modified"
        let way = order.ascending ? "oldest first" : "newest first"
        Button(action: action) {
            HStack(spacing: 3) {
                // Ahead of the word, so the word stays in line with the dates.
                if active {
                    Image(systemName: order.ascending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 8, weight: .heavy))
                }
                Text(name)
            }
            .font(.system(size: 11, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? palette.accent : hovering ? palette.text : palette.secondary.opacity(0.85))
            .fixedSize()
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .modifier(HandPointer())
        .help(active ? "Sorted by date \(column.rawValue), \(way); click to reverse. A date in a title wins."
                     : "Sort by date \(column.rawValue). A date in a title wins.")
        .accessibilityLabel(active ? "Sort by date \(column.rawValue), \(way)" : "Sort by date \(column.rawValue)")
    }
}

private struct FolderRow: View {
    let name: String
    var count: Int? = nil
    let holds: String
    let palette: Palette
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "folder").font(.system(size: 18)).foregroundStyle(palette.accent)
                .frame(width: 28, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                (Text(name).fontWeight(.semibold) + Text(count.map { " (\($0))" } ?? "").fontWeight(.light))
                    .font(.system(size: palette.size - 0.5)).foregroundStyle(palette.text)
                Text(holds).font(.system(size: palette.size - 2)).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.secondary.opacity(0.7))
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(hovering ? palette.faint : .clear).padding(-6))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .modifier(HandPointer())
    }
}
