import PhotosUI
import SwiftUI

struct SheetContent: View {
    let sheet: Sheet

    var body: some View {
        switch sheet {
        case .capture: CaptureSheet()
        case .voice: VoiceSheet()
        case .recordNow: VoiceSheet(start: true)
        case .newNote(let folder, let template): NewNoteSheet(folder: folder, template: template)
        case .addTask: AddTaskSheet()
        case .jump: JumpSheet()
        case .move(let path): MoveSheet(path: path)
        case .changeDate(let path): ChangeDateSheet(path: path)
        case .due(let path, let index, let text): DueSheet(path: path, index: index, text: text)
        case .editTask(let path, let index, let text): EditTaskSheet(path: path, index: index, text: text)
        case .moveTask(let path, let index, let text): MoveTaskSheet(path: path, index: index, text: text)
        case .settings: SettingsSheet()
        case .newFolder(let parent): NewFolderSheet(parent: parent)
        case .renameFolder(let path): RenameFolderSheet(path: path)
        case .deleteFolder(let path): DeleteFolderSheet(path: path)
        case .deleted: DeletedSheet()
        case .shareLink(let path): ShareLinkSheet(path: path)
        case .versions(let path): VersionsSheet(path: path)
        case .attach(let path, let pictures): AttachSheet(path: path, pictures: pictures)
        case .lock(let path): LockSheet(path: path)
        case .unlock(let path): UnlockSheet(path: path)
        }
    }
}

/// A one-column sheet with Cancel and one button that does the thing.
struct SheetFrame<Content: View>: View {
    @EnvironmentObject var look: Look
    @Environment(\.dismiss) private var dismiss
    let title: String
    var confirm: String?
    var ready = true
    var action: () -> Void = {}
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            Form { content.listRowBackground(look.palette.panel) }
                .scrollContentBackground(.hidden)
                .background(look.palette.background.ignoresSafeArea())
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(confirm == nil ? "Done" : "Cancel") { dismiss() }
                    }
                    if let confirm {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(confirm, action: action).fontWeight(.semibold).disabled(!ready)
                        }
                    }
                }
        }
    }
}

extension View {
    /// Puts the cursor in a sheet's field once the sheet has arrived; asked
    /// any sooner, it is sometimes ignored.
    func typesFirst(_ field: FocusState<Bool>.Binding) -> some View {
        task {
            try? await Task.sleep(for: .milliseconds(600))
            field.wrappedValue = true
        }
    }
}

/// Every note outside templates, to pick one from.
/// Folders found by typing part of their name.
struct FolderPicker: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @Environment(\.dismiss) private var dismiss
    @Binding var path: String
    @State private var query = ""

    var body: some View {
        let words = query.trimmingCharacters(in: .whitespaces)
        let folders: [Folder] = words.isEmpty ? store.tree.folders.filter { $0.name != "Templates" } : store.matchingFolders(words, limit: 30)
        List {
            ForEach(folders, id: \.path) { folder in
                Button {
                    path = folder.path
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.name).foregroundStyle(look.palette.text)
                        Text(store.folderContext(of: folder)).font(Typo.footnote).foregroundStyle(look.palette.secondary)
                    }
                }
                .listRowBackground(look.palette.panel)
            }
        }
        .scrollContentBackground(.hidden)
        .background(look.palette.background.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a folder")
        .navigationTitle("Choose a Folder")
    }
}

struct NotePicker: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @Environment(\.dismiss) private var dismiss
    @Binding var path: String?
    @State private var query = ""

    var body: some View {
        let words = SearchIndex.words(query)
        let notes = words.isEmpty ? store.recentPages
            : store.index.search(query, limit: 30).hits.compactMap { store.pages[$0.path] }
        List {
            ForEach(notes.filter { !store.isTemplate($0.path) }) { page in
                Button {
                    path = page.path
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title).foregroundStyle(look.palette.text)
                        Text(store.context(of: page)).font(Typo.footnote).foregroundStyle(look.palette.secondary)
                    }
                }
                .listRowBackground(look.palette.panel)
            }
        }
        .scrollContentBackground(.hidden)
        .background(look.palette.background.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a note")
        .navigationTitle("Choose a Note")
    }
}

/// Words or pictures sent to a note without opening it.
struct CaptureSheet: View {
    enum Place: String, CaseIterable, Identifiable {
        case today = "Today's note", inbox = "Inbox", folder = "New note in a folder", note = "Add to a note"
        var id: String { rawValue }
    }

    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var task = false
    @State private var due = ""
    @State private var place = Place.today
    @State private var folder = ""
    @State private var note: String?
    @State private var picked: [PhotosPickerItem] = []
    @State private var pictures: [Data] = []
    @FocusState private var typing: Bool

    var body: some View {
        let palette = look.palette
        let empty = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pictures.isEmpty
        let dueDay = due.trimmingCharacters(in: .whitespaces).isEmpty ? Day.today : QuickWords.day(from: due, today: Day.today)
        SheetFrame(title: task ? "Task" : "Reflection", confirm: "Save",
                   ready: task ? (!empty && dueDay != nil) : (!empty && (place != .note || note != nil)), action: send) {
            Section {
                Picker("Kind", selection: $task) {
                    Text("Note").tag(false)
                    Text("Task").tag(true)
                }
                .pickerStyle(.segmented)
                TextField(task ? "What needs doing?" : "What's on your mind today?", text: $words, axis: .vertical)
                    .lineLimit(task ? 1...4 : 3...12)
                    .focused($typing)
                if task {
                    TextField("Due (fri, in 3 days, dec 15)", text: $due)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text(dueDay.flatMap { Day.date($0) }.map { "Goes in the note for \($0.formatted(.dateTime.weekday(.wide).month(.wide).day()))" }
                         ?? "That isn't a date I can read.")
                        .font(Typo.footnote)
                        .foregroundStyle(dueDay == nil ? Color.red : look.palette.secondary)
                }
                if !pictures.isEmpty, !task {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(Array(pictures.enumerated()), id: \.offset) { _, data in
                                if let image = UIImage(data: data) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                }
                if !task {
                    PhotosPicker(selection: $picked, maxSelectionCount: 6, matching: .images) {
                        Label("Add Picture", systemImage: "photo")
                    }
                }
            }
            if !task {
            Section("Send to") {
                ForEach(Place.allCases) { choice in
                    Button { place = choice } label: {
                        HStack {
                            Text(choice.rawValue).foregroundStyle(palette.text)
                            Spacer()
                            if place == choice { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                    }
                    .accessibilityAddTraits(place == choice ? .isSelected : [])
                }
                if place == .folder {
                    NavigationLink {
                        FolderPicker(path: $folder)
                    } label: {
                        LabeledContent("Folder", value: store.destinations.first { $0.path == folder }?.name ?? "Choose…")
                    }
                }
                if place == .note {
                    NavigationLink {
                        NotePicker(path: $note)
                    } label: {
                        LabeledContent("Note", value: note.flatMap { store.pages[$0]?.title } ?? "Choose…")
                    }
                }
            }
            }
        }
        .onAppear { if folder.isEmpty { folder = store.destinations.dropFirst().first?.path ?? store.root } }
        .typesFirst($typing)
        .onChange(of: picked) {
            Task {
                var found: [Data] = []
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.85) {
                        found.append(jpeg)
                    }
                }
                pictures = found
            }
        }
    }

    private func send() {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if task {
            let words = due.trimmingCharacters(in: .whitespaces)
            guard let day = words.isEmpty ? Day.today : QuickWords.day(from: words, today: Day.today) else { return }
            if nav.attempt({ try store.addTask(text.replacingOccurrences(of: "\n", with: " "), on: day) }) {
                dismiss()
                nav.say("Task added for \(Day.date(day)?.formatted(.dateTime.weekday(.wide).month().day()) ?? day)")
            }
            return
        }
        let done = nav.attempt {
            let path: String
            var body = text.isEmpty ? [] : text.components(separatedBy: "\n")
            switch place {
            case .today:
                path = try store.makeDailyNote(Day.today)
            case .note:
                guard let note else { return }
                path = note
            case .folder, .inbox:
                var target = folder
                if place == .inbox {
                    target = store.inbox
                    try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
                }
                // The first line names the note.
                let title = body.first.map { String($0.prefix(60)) } ?? "Capture \(Day.today)"
                if let first = body.first, first.count <= 60 { body.removeFirst() }
                path = try store.addNote(title, in: target)
            }
            let rest = body.drop { $0.isEmpty }
            if !rest.isEmpty { try store.append(Array(rest), to: path) }
            for (i, data) in pictures.enumerated() {
                let target = try Attachments.keep(data, named: "Picture \(Day.today) \(i + 1).jpg", for: path)
                try store.append(["![Picture](\(target))"], to: path)
            }
        }
        if done {
            dismiss()
            nav.say(place == .today ? "Added to today's note" : "Saved")
        }
    }
}

struct NewNoteSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let folder: String?
    let template: String?
    @State private var title = ""
    @State private var chosen = ""
    @State private var from = ""
    @FocusState private var typing: Bool

    var body: some View {
        SheetFrame(title: "New Note", confirm: "Create", action: create) {
            Section {
                TextField("Title", text: $title).focused($typing).submitLabel(.done).onSubmit(create)
            }
            Section {
                Picker("Folder", selection: $chosen) {
                    ForEach(store.destinations, id: \.path) { Text($0.name).tag($0.path) }
                }
                Picker("Template", selection: $from) {
                    Text("None").tag("")
                    ForEach(store.templates) { Text($0.title).tag($0.path) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            from = template ?? ""
            // The folder on screen, or the one holding the note on screen.
            var here = folder
            if here == nil {
                switch nav.current {
                case .folder(let path) where path != store.templatesFolder: here = path
                case .note(let path, _, _): here = store.folder(forNoteBeside: path)
                default: break
                }
            }
            // No folder in sight: the Inbox, to be filed later.
            chosen = store.destinations.contains { $0.path == here } ? here! : store.inbox
        }
        .typesFirst($typing)
    }

    private func create() {
        nav.attempt {
            if chosen == store.inbox {
                try FileManager.default.createDirectory(atPath: chosen, withIntermediateDirectories: true)
            }
            let path = try store.addNote(title, in: chosen, from: from.isEmpty ? nil : from)
            dismiss()
            nav.open(.note(path, edit: true))
        }
    }
}

struct EditTaskSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    let index: Int
    let text: String
    @State private var words = ""
    @FocusState private var typing: Bool

    var body: some View {
        SheetFrame(title: "Edit Task", confirm: "Save", ready: !words.trimmingCharacters(in: .whitespaces).isEmpty, action: save) {
            Section { TextField("Task", text: $words, axis: .vertical).focused($typing) }
        }
        .presentationDetents([.medium])
        .onAppear { words = text }
        .typesFirst($typing)
    }

    private func save() {
        nav.attempt { _ = try store.setTaskText(path, index: index, text: text, to: words) }
        dismiss()
    }
}

/// Chooses the note a task goes to: a folder's Tasks note, a recent note, or
/// any note found by name.
struct MoveTaskSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    let index: Int
    let text: String
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        let searching = !SearchIndex.words(query).isEmpty
        let found = searching ? store.index.search(query, limit: 30).hits.compactMap { store.pages[$0.path] } : []
        let tasksNotes = store.pages.values.filter { store.isTasksDocument($0) }.sorted { $0.title < $1.title }
        SheetFrame(title: "Move Task to…", confirm: nil) {
            Section { TextField("Find a note", text: $query).focused($typing) }
            if searching {
                Section { choices(found) }
            } else {
                if !tasksNotes.isEmpty { Section("Folder task notes") { choices(tasksNotes) } }
                Section("Recent") { choices(store.recentPages) }
            }
        }
    }

    @ViewBuilder private func choices(_ pages: [Page]) -> some View {
        ForEach(pages.filter { $0.path != self.path && !store.isTemplate($0.path) && !$0.locked }) { page in
            Button { move(to: page) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title).foregroundStyle(look.palette.text)
                    Text(store.context(of: page)).font(Typo.footnote).foregroundStyle(look.palette.secondary)
                }
            }
        }
    }

    private func move(to page: Page) {
        var change: Change?
        guard nav.attempt({ change = try store.moveTask(path, index: index, text: text, to: page.path) }) else { return }
        dismiss()
        if let change, !change.isEmpty {
            nav.say("Moved to “\(page.title)”") { nav.attempt { _ = try store.takeBack(change) } }
        }
    }
}

struct AddTaskSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var dated = true
    @State private var due = Date()
    @State private var note: String?
    @FocusState private var typing: Bool

    var body: some View {
        let ready = !text.trimmingCharacters(in: .whitespaces).isEmpty
        SheetFrame(title: "New Task", confirm: "Add", ready: ready, action: add) {
            Section {
                TextField("Task", text: $text, axis: .vertical).focused($typing)
            }
            Section {
                Toggle("Due date", isOn: $dated)
                if dated {
                    DatePicker("Day", selection: $due, displayedComponents: .date)
                    Text(Day.format(Day.string(due), "EEEE, MMM d, yyyy")).font(Typo.subheadline).foregroundStyle(.secondary)
                }
            }
            Section {
                NavigationLink {
                    NotePicker(path: $note)
                } label: {
                    LabeledContent("Note", value: note.flatMap { store.pages[$0]?.title }
                                   ?? "Daily note, \(dated ? Day.string(due) : Day.today)")
                }
                if note != nil { Button("Use the daily note") { note = nil } }
            }
        }
        .onAppear {
            // Asked for on a day, it is due then.
            if nav.area == .daily, let day = Day.date(nav.day) { due = day }
        }
        .typesFirst($typing)
    }

    private func add() {
        let done = nav.attempt {
            let day = dated ? Day.string(due) : nil
            if let note {
                try store.addTask(text, due: day, to: note)
            } else if let day {
                try store.addTask(text, on: day)
            } else {
                let path = try store.makeDailyNote(Day.today)
                try store.addTask(text, due: nil, to: path)
            }
        }
        if done { dismiss() }
    }
}

struct MoveSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String

    var body: some View {
        SheetFrame(title: "Move to…", confirm: nil) {
            ForEach(store.noteFolders.filter { $0.path != PageMover.parent(path) }, id: \.path) { folder in
                Button {
                    nav.attempt { _ = try store.move(path, to: .folder(folder.path)) }
                    dismiss()
                } label: {
                    Label(folder.name, systemImage: "folder").foregroundStyle(look.palette.text)
                }
            }
        }
    }
}

struct ChangeDateSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var date = Date()

    var body: some View {
        let day = Day.string(date)
        let current = store.dailyDay(of: path)
        let taken = day != current && store.dailyDays.contains(day)
        SheetFrame(title: "Change Date", confirm: "Move", ready: day != current && !taken, action: {
            if nav.attempt({ _ = try store.redate(path, to: day) }) {
                nav.day = day
                dismiss()
            }
        }) {
            Section {
                DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
            } footer: {
                Text(taken ? "\(day) already has a note." : "\(current ?? "") → \(day). Its open tasks due that day move too.")
            }
        }
        .onAppear { date = current.flatMap(Day.date) ?? Date() }
    }
}

struct DueSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    let index: Int
    let text: String
    @State private var date = Date()

    var body: some View {
        SheetFrame(title: "Due Date", confirm: "Set", action: {
            nav.attempt { try store.setDue(path, index: index, text: text, to: Day.string(date)) }
            dismiss()
        }) {
            DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
        }
    }
}
