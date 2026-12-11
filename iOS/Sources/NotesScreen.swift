import SwiftUI

/// Everything: starred notes, folders and the notes outside them.
struct NotesScreen: View {
    /// Whether the starred notes are showing, kept between visits.
    @AppStorage("starredOpen") private var starredOpen = true
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        let inbox = store.root + "/Inbox"
        // The Inbox is shown only while it holds something.
        let waiting = store.folder(at: inbox).flatMap { $0.pages.isEmpty && $0.folders.isEmpty ? nil : $0 }
        let templates = store.folder(at: store.templatesFolder)
        let folders = store.tree.folders.filter { $0.path != inbox && $0.path != store.templatesFolder }
        let loose = store.tree.pages.compactMap { store.pages[$0] }
        Column {
            ScreenTitle(title: "Notes", gear: true)
            SortControl(folder: store.root).padding(.leading, -12)
            if !store.conflicts.isEmpty { EditedRow().padding(.top, 10) }
            if let waiting {
                FolderRow(folder: waiting, symbol: "tray", waiting: true).padding(.top, 10)
            }
            if !store.starred.isEmpty {
                Button {
                    withAnimation(.snappy) { starredOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Starred").font(Typo.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right").font(Typo.caption.weight(.bold))
                            .rotationEffect(.degrees(starredOpen ? 90 : 0))
                        Spacer(minLength: 0)
                        if !starredOpen {
                            Text("\(store.starred.count)").font(Typo.subheadline.monospacedDigit())
                        }
                    }
                    .foregroundStyle(look.palette.secondary)
                    .padding(.top, 26).padding(.bottom, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(starredOpen ? "Starred, showing" : "Starred, hidden")
                .accessibilityAddTraits(.isHeader)
                if starredOpen {
                    ForEach(store.starred) { NoteRow(page: $0, context: store.context(of: $0)) }
                }
            }
            if !folders.isEmpty { GroupLabel(words: "Folders") }
            ForEach(folders) { FolderRow(folder: $0) }
            QuietButton(title: "New Folder", symbol: "folder.badge.plus") { nav.sheet = .newFolder(in: store.root) }
            if !loose.isEmpty {
                GroupLabel(words: "Notes")
                ForEach(loose) { NoteRow(page: $0, date: NoteRow.date($0, store.order(in: store.root))) }
            }
            if !store.deleted.isEmpty {
                Button { nav.sheet = .deleted } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "trash").font(.title3).foregroundStyle(look.palette.secondary).frame(width: 30)
                        Text("Recently Deleted").font(Typo.body).foregroundStyle(look.palette.text)
                        Spacer(minLength: 0)
                        Text("\(store.deleted.count)").font(Typo.subheadline.monospacedDigit()).foregroundStyle(look.palette.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(look.palette.secondary.opacity(0.6))
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, 8)
            }
            if let templates {
                GroupLabel(words: "Templates")
                ForEach(templates.pages.compactMap { store.pages[$0] }) { NoteRow(page: $0) }
            }
        }
    }
}

struct FolderRow: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let folder: Folder
    var symbol = "folder"
    /// The Inbox, which says how many notes still need a place.
    var waiting = false
    @ScaledMetric(relativeTo: .body) private var width = 30.0

    var body: some View {
        Button { nav.open(.folder(folder.path)) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(Typo.title3).foregroundStyle(look.palette.accent)
                    .frame(width: width)
                (Text(folder.name).fontWeight(waiting ? .semibold : .regular) + Text(store.shownCount(folder).map { " (\($0))" } ?? "").fontWeight(.light)).font(Typo.body).foregroundStyle(look.palette.text)
                Spacer(minLength: 0)
                if waiting {
                    Text("\(folder.folders.count + folder.pages.count) to file").font(Typo.subheadline.monospacedDigit())
                        .foregroundStyle(look.palette.accent)
                }
                Image(systemName: "chevron.right").font(Typo.footnote.weight(.semibold))
                    .foregroundStyle(look.palette.secondary.opacity(0.6))
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if nav.wide { Button("Open in New Tab", systemImage: "plus.square.on.square") { nav.openInTab(.folder(folder.path)) } }
            FolderMenu(path: folder.path)
        }
    }
}

/// A folder's own folders, then its notes.
struct FolderScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let path: String

    var body: some View {
        Column {
            if let folder = store.folder(at: path) {
                let above = store.folders(above: path).map(\.name)
                if !above.isEmpty {
                    Text(above.joined(separator: " › ")).font(Typo.subheadline).foregroundStyle(look.palette.secondary)
                }
                ScreenTitle(title: folder.name)
                SortControl(folder: path).padding(.leading, -12).padding(.bottom, 6)
                ForEach(folder.folders) { FolderRow(folder: $0) }
                let order = store.order(in: path)
                ForEach(folder.pages.compactMap { store.pages[$0] }) { page in
                    NoteRow(page: page, date: NoteRow.date(page, order))
                }
                QuietButton(title: "New Folder", symbol: "folder.badge.plus") { nav.sheet = .newFolder(in: path) }
                if folder.pages.isEmpty, folder.folders.isEmpty {
                    Text("Nothing here yet.").font(Typo.body).foregroundStyle(look.palette.secondary).padding(.top, 20)
                    QuietButton(title: "Add Note") { nav.sheet = .newNote(folder: path, template: nil) }
                }
            } else {
                Text("This folder was moved or deleted.").font(Typo.body).foregroundStyle(look.palette.secondary)
                    .padding(.top, 30)
            }
        }
        .toolbar {
            if store.folder(at: path) != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") { FolderMenu(path: path) }
                }
            }
        }
    }
}
