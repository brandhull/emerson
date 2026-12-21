import SwiftUI

/// One note, to read or to edit.
struct NoteScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let path: String
    var find: String?
    var startEditing = false

    @State private var editing = false
    @State private var started = false
    /// True only the first time, for a note opened ready to type.
    @State private var typeAtOnce = false
    @State private var found: Int?
    @State private var renaming = false
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        let palette = look.palette
        Group {
            if let page = store.pages[path] {
                if editing, !page.locked || page.open {
                    NoteEditor(page: page, typeAtOnce: typeAtOnce, rename: { name = page.title; renaming = true })
                        .id(path)
                } else {
                    reading(page)
                }
            } else {
                Column {
                    Text("This note was moved or deleted.").font(Typo.body).foregroundStyle(palette.secondary).padding(.top, 30)
                }
            }
        }
        .toolbar {
            if let page = store.pages[path], !page.unreadable {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if editing, !page.locked || page.open {
                        Button("Cancel") { EditorController.current?.cancel(); typeAtOnce = false; editing = false }
                    }
                    if !page.locked || page.open {
                        Button(editing ? "Done" : "Edit") { typeAtOnce = false; editing.toggle() }.fontWeight(editing ? .semibold : .regular)
                    }
                    // A wide window: Edit, New Note, Voicenote, New Folder, Reflection, then More.
                    if nav.wide {
                        Button("New Note", systemImage: "plus") { nav.sheet = .newNote(folder: nil, template: nil) }
                        Button("Voicenote", systemImage: "water.waves") { nav.sheet = .voice }
                        NewFolderButton()
                        Button("Reflection", systemImage: "square.and.pencil") { nav.sheet = .capture }
                    }
                    Menu("More", systemImage: "ellipsis") {
                        NoteMenu(path: path,
                                 rename: { name = page.title; renaming = true },
                                 subNote: { name = ""; adding = true },
                                 find: {
                                     editing = true
                                     typeAtOnce = false
                                     Task {
                                         try? await Task.sleep(for: .milliseconds(500))
                                         EditorController.current?.showFind()
                                     }
                                 })
                    }
                }
            }
        }
        .alert("Rename Note", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { nav.attempt { _ = try store.rename(path, to: name) } }
        }
        .alert("New Sub-note", isPresented: $adding) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Add") { addSubNote() }
        }
        .onAppear {
            if !started {
                started = true
                editing = startEditing
                typeAtOnce = startEditing
                store.noteOpened(path)
            }
            nav.editing = editing
        }
        .onChange(of: editing) { nav.editing = editing }
        .onDisappear { nav.editing = false }
    }

    private func addSubNote() {
        editing = false
        nav.attempt {
            let row = try store.newSubPage(name, under: path)
            try store.append([row], to: path)
        }
    }

    private func reading(_ page: Page) -> some View {
        let palette = look.palette
        return ScrollViewReader { scroll in
            Column {
                ScreenTitle(title: Day.shownTitle(page.title), design: page.shownFont.design,
                            rename: store.dailyDay(of: path) == nil ? { name = page.title; renaming = true } : nil) {
                    if page.starred { Image(systemName: "star.fill").foregroundStyle(palette.accent) }
                }
                .padding(.bottom, -14)
                if let above = store.trail(of: page) {
                    Text(above).font(Typo.subheadline).foregroundStyle(palette.secondary)
                }
                if let twin = store.conflicts.first(where: { $0.path == path }) {
                    Button { nav.open(.conflict(twin.id)) } label: {
                        Label("Edited in two places. Compare", systemImage: "exclamationmark.triangle.fill")
                            .font(Typo.subheadline.weight(.medium)).foregroundStyle(.orange)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if let day = store.dailyDay(of: path) {
                    HStack(spacing: 14) {
                        Text(day == Day.today ? "Today" : Day.format(day, "EEEE"))
                            .font(Typo.subheadline).foregroundStyle(palette.secondary)
                        QuietButton(title: "Change Date", symbol: "calendar") { nav.sheet = .changeDate(path) }
                    }
                } else if page.parent == nil, store.isTemplate(path) {
                    QuietButton(title: "New Note from This") { nav.sheet = .newNote(folder: nil, template: path) }
                }
                if page.unreadable {
                    Text("This note's file can't be read as text. Emerson leaves it untouched.")
                        .font(Typo.body).foregroundStyle(palette.text).padding(.top, 16)
                } else if page.locked, !page.open {
                    LockedCard(path: path).padding(.top, 4)
                } else {
                    PageBody(page: page, marked: found).padding(.top, 14)
                }
            }
            .task(id: find) {
                guard let find, let target = PageBody.target(find, in: page) else { return }
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation { scroll.scrollTo(PageBody.id(path, target), anchor: .center); found = target }
                try? await Task.sleep(for: .seconds(3))
                withAnimation(.easeOut(duration: 0.8)) { found = nil }
            }
        }
    }
}

extension NoteStore {
    /// Where notes go when no folder is chosen. It is made with the first one.
    var inbox: String { root + "/Inbox" }

    /// The folders a note can be put in, the Inbox first.
    var destinations: [(path: String, name: String)] {
        [(path: inbox, name: "Inbox")] + noteFolders.filter { $0.path != root && $0.path != inbox }
    }

    /// The folders and notes a note sits in. A daily note says its day instead.
    func trail(of page: Page) -> String? {
        guard dailyDay(of: page.path) == nil else { return nil }
        let above = page.folders + ancestors(of: page).map(\.title)
        return above.isEmpty ? nil : above.joined(separator: " › ")
    }

    /// Adds lines as a paragraph of their own at the end of a note.
    func append(_ new: [String], to path: String) throws {
        // An open editor saves first, then takes up what is added.
        saveOpenEditors()
        guard let text = Change.read(path) else { throw SafetyError.unreadable((path as NSString).lastPathComponent) }
        var lines = text.components(separatedBy: "\n")
        TaskLines.appendParagraph(new, to: &lines)
        try Library.write(lines.joined(separator: "\n"), to: path)
        reload()
    }

    /// Adds a task to a chosen note.
    func addTask(_ task: String, due: String?, to path: String) throws {
        saveOpenEditors()
        guard let text = Change.read(path) else { throw SafetyError.unreadable((path as NSString).lastPathComponent) }
        var lines = text.components(separatedBy: "\n")
        TaskLines.add(&lines, text: task, due: due)
        try Library.write(lines.joined(separator: "\n"), to: path)
        reload()
    }
}
