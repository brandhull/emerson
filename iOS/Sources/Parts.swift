import SwiftUI

/// The one large title of a screen, with anything small that belongs beside it.
struct ScreenTitle<Trailing: View>: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let title: String
    /// The four main screens keep Settings in the same corner. A wide window
    /// has it in the side panel.
    var gear = false
    /// A note's own font, for its title.
    var design: Font.Design?
    /// Tapping the title renames, where it can be.
    var rename: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            // 24 points at the usual setting, semibold, a touch tighter.
            Text(title).font(Typo.font(.screenTitle).weight(.semibold)).tracking(-0.25).foregroundStyle(look.palette.text)
                .fontDesign(design)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .onTapGesture { rename?() }
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
            if gear, !nav.wide {
                Button("Settings", systemImage: "gearshape") { nav.sheet = .settings }
                    .labelStyle(.iconOnly).font(Typo.title2)
                    .frame(width: 44, height: 34, alignment: .trailing)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 18)
    }
}

extension ScreenTitle where Trailing == EmptyView {
    init(title: String, gear: Bool = false) { self.init(title: title, gear: gear) {} }
}

/// A small quiet heading between groups.
struct GroupLabel: View {
    @EnvironmentObject var look: Look
    let words: String

    var body: some View {
        Text(words).font(Typo.subheadline.weight(.semibold)).foregroundStyle(look.palette.secondary)
            .padding(.top, 26).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Date and A–Z, with an arrow on the one in use. Holding Date picks Modified
/// or Created.
struct SortControl: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    let folder: String

    var body: some View {
        let order = store.order(in: folder)
        HStack(spacing: 6) {
            button("Date", .date, order)
                .contextMenu {
                    Button("By Date Modified") { store.chooseDating(.modified, in: folder) }
                    Button("By Date Created") { store.chooseDating(.created, in: folder) }
                }
            button("A–Z", .name, order)
        }
    }

    private func button(_ label: String, _ key: NoteOrder.Key, _ order: NoteOrder) -> some View {
        let on = order.key == key
        return Button { store.chooseOrder(key, in: folder) } label: {
            HStack(spacing: 4) {
                Text(label).lineLimit(1).fixedSize()
                if on { Image(systemName: order.ascending ? "arrow.up" : "arrow.down").imageScale(.small) }
            }
            .font(Typo.subheadline.weight(on ? .semibold : .regular))
            .foregroundStyle(on ? look.palette.accent : look.palette.secondary)
            .padding(.horizontal, 10).frame(minHeight: 34)
            .background(on ? look.palette.faint : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The stand-in picture of a note.
struct PageIcon: View {
    @EnvironmentObject var look: Look
    var symbol = "doc.text"
    @ScaledMetric(relativeTo: .body) private var width = 30.0

    var body: some View {
        RoundedRectangle(cornerRadius: 5).fill(look.palette.faint)
            .frame(width: width, height: width * 1.28)
            .overlay { Image(systemName: symbol).font(Typo.footnote).foregroundStyle(look.palette.secondary) }
            .accessibilityHidden(true)
    }
}

/// A note in a list: its picture, title and one quiet line.
struct NoteRow: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let page: Page
    var title: String?
    /// A date ahead of the first words, where a list is sorted or searched.
    var date: String?
    var context: String?
    @State private var slide: CGFloat = 0
    @State private var asking = false

    var body: some View {
        let preview = page.locked ? "Locked" : NoteStore.plain(page.body)
        let reveal: CGFloat = 88
        ZStack(alignment: .trailing) {
            // Swiping the row left shows this; it asks before anything is deleted.
            Button(role: .destructive) { asking = true } label: {
                Text("Delete").font(Typo.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: reveal).frame(maxHeight: .infinity)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .opacity(slide < -8 ? 1 : 0)
            .accessibilityHidden(slide == 0)
            HStack(spacing: 14) {
                PageIcon()
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title ?? page.title).font(Typo.body).foregroundStyle(look.palette.text)
                            .lineLimit(2)
                        if page.pinned {
                            Image(systemName: "pin.fill").font(Typo.footnote).foregroundStyle(look.palette.accent)
                                .padding(6).contentShape(Rectangle())
                                .onTapGesture { nav.attempt { try store.togglePin(page.path) } }
                                .accessibilityLabel("Pinned. Tap to unpin")
                        }
                    }
                    Text([date, context, preview.isEmpty ? "Empty note" : preview].compactMap { $0 }
                        .joined(separator: " · "))
                        .font(Typo.subheadline).foregroundStyle(look.palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            // A tap, not a Button: a Button also fires when a drag ends over it, which shut the row again.
            .onTapGesture {
                if slide != 0 { withAnimation(.snappy) { slide = 0 } } else { nav.open(.note(page.path)) }
            }
            .accessibilityAddTraits(.isButton)
            .background(look.palette.background)
            .offset(x: slide)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .local)
                    .onChanged { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                        let start: CGFloat = slide <= -reveal ? -reveal : 0
                        slide = min(0, max(-reveal - 20, start + drag.translation.width))
                    }
                    .onEnded { _ in
                        guard slide != 0 else { return }
                        withAnimation(.snappy) { slide = slide < -reveal / 2 ? -reveal : 0 }
                    }
            )
        }
        .clipped()
        .contextMenu { NoteMenu(path: page.path) }
        .confirmationDialog("Delete “\(page.title)”?", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let title = page.title, path = page.path
                nav.attempt {
                    let record = try store.delete(path)
                    nav.say("Deleted “\(title)”") { nav.attempt { _ = try store.undoDelete(record) } }
                }
            }
            Button("Cancel", role: .cancel) { withAnimation(.snappy) { slide = 0 } }
        } message: {
            Text("It goes to Recently Deleted, where you can bring it back. Any sub-notes go with it.")
        }
    }

    /// The day a list sorted this way goes by.
    static func date(_ page: Page, _ order: NoteOrder) -> String {
        Day.string(order.dating == .created ? page.created : page.modified)
    }
}

/// What can be done with a note, from a held row or the ••• button.
struct NoteMenu: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    let path: String
    /// Asked for on the note itself, where there is room to type a name.
    var rename: (() -> Void)?
    var subNote: (() -> Void)?
    var find: (() -> Void)?

    var body: some View {
        if let page = store.pages[path] {
            let daily = store.dailyDay(of: path) != nil
            if nav.wide { Button("Open in New Tab", systemImage: "plus.square.on.square") { nav.openInTab(.note(path)) } }
            Button(page.starred ? "Remove Star" : "Star", systemImage: page.starred ? "star.slash" : "star") {
                nav.attempt { try store.toggleStar(path) }
            }
            if store.canPin(path) {
                Button(page.pinned ? "Unpin" : "Pin to Top", systemImage: page.pinned ? "pin.slash" : "pin") {
                    nav.attempt { try store.togglePin(path) }
                }
            }
            if page.parent == nil, store.isTemplate(path) {
                Button("New Note from This", systemImage: "doc.badge.plus") {
                    nav.sheet = .newNote(folder: nil, template: path)
                }
            }
            if let subNote { Button("New Sub-note…", systemImage: "doc.badge.plus", action: subNote) }
            if !page.locked || page.open {
                if let find { Button("Find in Note…", systemImage: "magnifyingglass", action: find) }
                Button("Add Picture…", systemImage: "photo") { nav.sheet = .attach(path: path, pictures: true) }
                Button("Attach File…", systemImage: "paperclip") { nav.sheet = .attach(path: path, pictures: false) }
            }
            if store.isArchive(page) {
                Menu("Clear Archive…", systemImage: "archivebox") {
                    Button("Delete Archived Tasks Older Than 30 Days") { nav.deleteArchived(store, path: path, olderThan: 30) }
                    Button("Delete Archived Tasks Older Than 90 Days") { nav.deleteArchived(store, path: path, olderThan: 90) }
                    Button("Delete All Archived Tasks", role: .destructive) { nav.deleteArchived(store, path: path) }
                }
            } else {
                let tasksNote = store.isTasksDocument(page)
                let paths = tasksNote ? store.pagesWithCompleted(in: page).map(\.path) : [path]
                let waiting = paths.reduce(0) { $0 + TaskLines.completedCount((store.pages[$1]?.body ?? "").components(separatedBy: "\n")) }
                if waiting > 0, !page.locked || page.open {
                    let tail = tasksNote ? " in This Folder" : ""
                    Button("Archive Completed Tasks" + tail, systemImage: "archivebox") {
                        nav.clearCompleted(store, paths: paths, archive: true, folder: PageMover.parent(path))
                    }
                    Button("Delete Completed Tasks" + tail, systemImage: "trash") {
                        nav.clearCompleted(store, paths: paths, archive: false, folder: PageMover.parent(path))
                    }
                }
            }
            Menu("Font", systemImage: "textformat") {
                Picker("Font", selection: Binding(get: { page.font?.rawValue ?? "" },
                                                  set: { choice in nav.attempt { _ = try store.setFont(path, NoteFont(rawValue: choice)) } })) {
                    Text("Default (\(NoteFont.preferred.label))").tag("")
                    ForEach(NoteFont.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            if !page.locked || page.open {
                Button("Earlier Versions…", systemImage: "clock.arrow.circlepath") { nav.sheet = .versions(path) }
            }
            if !page.locked {
                Button("Make Private…", systemImage: "lock") { nav.sheet = .lock(path) }
            } else if page.open {
                Button("Lock Now", systemImage: "lock") { store.lockAgain(path) }
                Button("Remove the Lock", systemImage: "lock.open") { nav.attempt { try store.removeLock(path) } }
            } else {
                Button("Unlock…", systemImage: "lock.open") { nav.sheet = .unlock(path) }
            }
            if daily {
                Button("Change Date…", systemImage: "calendar") { nav.sheet = .changeDate(path) }
            } else {
                if let rename { Button("Rename…", systemImage: "pencil", action: rename) }
                Button("Move to…", systemImage: "folder") { nav.sheet = .move(path) }
            }
            if let id = page.noteID {
                Button("Copy Link to Note", systemImage: "link") {
                    UIPasteboard.general.string = BlockLinks.link(noteID: id, title: page.title)
                    nav.say("Link copied")
                }
            }
            ShareLink(item: SearchIndex.plainLines(page.body).joined(separator: "\n"), subject: Text(page.title)) {
                Label("Share Text…", systemImage: "square.and.arrow.up")
            }
            if !page.locked || page.open {
                let pdf = PDFMaker.note(page, store: store)
                ShareLink(item: pdf, preview: SharePreview(page.title)) {
                    Label("Share as PDF…", systemImage: "doc.richtext")
                }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                let title = page.title
                nav.attempt {
                    let record = try store.delete(path)
                    nav.say("Deleted “\(title)”") { nav.attempt { _ = try store.undoDelete(record) } }
                }
            }
        }
    }
}

/// A task with its box, the note it is in and its due date.
struct TaskRow: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let path: String
    let index: Int
    /// The task's first line, which is how it is found in its file.
    let text: String
    /// Any further lines of it.
    var more = ""
    /// The heading it was finished under.
    var origin: String?
    var done = false
    var due: String?
    /// Whether to name the note it comes from.
    var source = true
    @ScaledMetric(relativeTo: .body) private var box = 22.0

    var body: some View {
        let palette = look.palette
        let late = !done && (due ?? "9999") < Day.today
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Button {
                nav.attempt { try store.toggleTask(path, index: index, text: text) }
            } label: {
                Image(systemName: done ? "checkmark.square.fill" : "square")
                    .font(.system(size: box))
                    .foregroundStyle(done ? palette.accent : palette.secondary)
                    .frame(minWidth: 36, alignment: .leading)
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "Done" : "Not done")
            VStack(alignment: .leading, spacing: 3) {
                Text(Inline.styled(text + more, palette, folder: PageMover.parent(path)))
                    .font(Typo.body)
                    .fontDesign(store.pages[path]?.shownFont.design)
                    .strikethrough(done)
                    .foregroundStyle(done ? palette.secondary : palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let origin, !origin.isEmpty, origin != "Tasks" {
                    Text(origin).font(Typo.footnote).foregroundStyle(palette.secondary)
                }
                if source || due != nil {
                    HStack(spacing: 8) {
                        if let due {
                            Label(Day.label(due, today: Day.today), systemImage: late ? "flag.fill" : "calendar")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(late ? palette.late : palette.secondary)
                        }
                        if source, let page = store.pages[path] {
                            Button { nav.open(.note(path, find: text)) } label: {
                                Text(Day.shownTitle(page.title)).lineLimit(1).foregroundStyle(palette.secondary)
                                    .underline(color: palette.secondary.opacity(0.4))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .font(Typo.footnote)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu {
            if !done { Button("Edit Task…", systemImage: "pencil") { nav.sheet = .editTask(path: path, index: index, text: text) } }
            if !done { Button("Move to…", systemImage: "folder") { nav.sheet = .moveTask(path: path, index: index, text: text) } }
            Button("Due Today") { set(Day.today) }
            Button("Due Tomorrow") { set(Day.adding(1, to: Day.today)) }
            Button("Due Next Week") { set(Day.nextMonday(after: Day.today)) }
            Button("Due Date…") { nav.sheet = .due(path: path, index: index, text: text) }
            if due != nil { Button("Remove Due Date") { set(nil) } }
        }
    }

    private func set(_ day: String?) {
        nav.attempt { try store.setDue(path, index: index, text: text, to: day) }
    }
}

/// A faint button for the few actions that sit among words.
struct QuietButton: View {
    @EnvironmentObject var look: Look
    let title: String
    var symbol = "plus"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(Typo.subheadline.weight(.medium))
                .foregroundStyle(look.palette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
