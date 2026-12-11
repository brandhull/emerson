import SwiftUI

/// Every open task, apart from its note, narrowed by when it is due and which
/// folder it is in.
struct TasksScreen: View {
    enum Bucket: String, CaseIterable {
        case overdue = "Overdue", today = "Today", tomorrow = "Tomorrow", later = "Later", none = "No date"

        static func of(_ due: String?) -> Bucket {
            guard let due else { return .none }
            if due < Day.today { return .overdue }
            if due == Day.today { return .today }
            return due == Day.adding(1, to: Day.today) ? .tomorrow : .later
        }
    }

    struct Item: Identifiable {
        var path: String
        var task: TaskLines.Entry
        var id: String { "\(path)#\(task.index)" }
    }

    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @State private var picked: Set<Bucket> = []
    @State private var folders: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "tasksFolders") ?? [])
    @State private var allDone = false
    /// Whether the finished tasks are showing: folded away until asked for.
    @AppStorage("completedOpen") private var completedOpen = false
    /// How many finished tasks show before "Show all".
    private static let firstDone = 25

    var body: some View {
        let found = open()
        Column {
            ScreenTitle(title: "Tasks", gear: true) {
                if !picked.isEmpty || !folders.isEmpty {
                    QuietButton(title: "Clear", symbol: "xmark") { picked = []; folders = [] }
                }
            }
            Color.clear.frame(height: 0)
                .onChange(of: folders) { UserDefaults.standard.set(Array(folders), forKey: "tasksFolders") }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    folderMenu
                    ForEach(Bucket.allCases, id: \.self) { bucket in
                        Button {
                            if picked.remove(bucket) == nil { picked.insert(bucket) }
                        } label: {
                            Chip(words: bucket.rawValue, on: picked.contains(bucket))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked.contains(bucket) ? .isSelected : [])
                    }
                }
            }
            // Out to the screen's edges, so it scrolls from side to side.
            .padding(.horizontal, nav.wide ? 0 : -22)
            .contentMargins(.horizontal, nav.wide ? 0 : 22, for: .scrollContent)
            ForEach(Bucket.allCases, id: \.self) { bucket in
                let items = found.filter { Bucket.of($0.task.due) == bucket }
                if !items.isEmpty, picked.isEmpty || picked.contains(bucket) {
                    GroupLabel(words: bucket.rawValue)
                    ForEach(items) { item in
                        TaskRow(path: item.path, index: item.task.index, text: item.task.text,
                                due: bucket == .today || bucket == .none ? nil : item.task.due)
                            // Open and finished rows never share a place, so one can't be drawn as the other.
                            // The date is part of the identity, so a row whose date changed is drawn anew
                            // rather than keeping what it showed.
                            .id("open \(bucket.rawValue) \(item.task.due ?? "") " + item.id)
                    }
                }
            }
            if !found.contains(where: { picked.isEmpty || picked.contains(Bucket.of($0.task.due)) }) {
                Text("No open tasks match.").font(Typo.body).foregroundStyle(look.palette.secondary).padding(.top, 30)
            }
            // Finished tasks, under the open ones; checking one again opens it.
            let done = finished()
            if !done.isEmpty {
                HStack(spacing: 8) {
                    Button { withAnimation(.snappy) { completedOpen.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text("Completed (\(done.count))").font(Typo.subheadline.weight(.semibold))
                            Image(systemName: "chevron.right").font(.caption.weight(.bold))
                                .rotationEffect(.degrees(completedOpen ? 90 : 0))
                        }
                        .foregroundStyle(look.palette.secondary).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Menu {
                        Button("Archive Them", systemImage: "archivebox") { clear(done, archive: true) }
                        Button("Delete Them", systemImage: "trash", role: .destructive) { clear(done, archive: false) }
                    } label: {
                        Text("Clear…").font(Typo.subheadline.weight(.medium)).foregroundStyle(look.palette.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
                .padding(.top, 26)
                .accessibilityAddTraits(.isHeader)
                if completedOpen {
                    ForEach(allDone ? done : Array(done.prefix(Self.firstDone))) { item in
                        TaskRow(path: item.path, index: item.task.index, text: item.task.text, done: true)
                            .id("done " + item.id)
                    }
                }
                if completedOpen, done.count > Self.firstDone {
                    QuietButton(title: allDone ? "Show Fewer" : "Show All \(done.count)", symbol: allDone ? "chevron.up" : "chevron.down") {
                        allDone.toggle()
                    }
                }
            }
        }
    }

    /// Clears what is listed as finished. Archived, it goes in an Archived Tasks
    /// note in the folder picked, or at the top if none or several are.
    private func clear(_ done: [Item], archive: Bool) {
        let paths = Array(Set(done.map(\.path)))
        let folder = folders.count == 1 ? folders.first! : store.root
        nav.clearCompleted(store, paths: paths, archive: archive, folder: folder)
    }

    /// Finished tasks outside templates and in the folders picked, by note.
    private func finished() -> [Item] {
        // Narrowing by when something is due is about what is still to do.
        guard picked.isEmpty else { return [] }
        return store.pages.values
            .filter { page in
                !store.isTemplate(page.path) && !page.locked && !store.isArchive(page)
                    && (folders.isEmpty || folders.contains { page.path.hasPrefix($0 + "/") })
            }
            .flatMap { page in
                TaskLines.entries(page.body.components(separatedBy: "\n"))
                    .filter { $0.done && !$0.text.isEmpty }
                    .map { Item(path: page.path, task: $0) }
            }
            .sorted { ($0.path, $0.task.index) < ($1.path, $1.task.index) }
    }

    /// Open tasks outside templates and in the folders picked, soonest first.
    private func open() -> [Item] {
        store.pages.values
            .filter { page in
                !store.isTemplate(page.path) && !page.locked && !store.isArchive(page)
                    && (folders.isEmpty || folders.contains { page.path.hasPrefix($0 + "/") })
            }
            .flatMap { page in
                TaskLines.entries(page.body.components(separatedBy: "\n"))
                    .filter { !$0.done && !$0.inCompleted && !$0.text.isEmpty }
                    .map { Item(path: page.path, task: $0) }
            }
            .sorted { ($0.task.due ?? "", $0.path, $0.task.index) < ($1.task.due ?? "", $1.path, $1.task.index) }
    }

    private var folderMenu: some View {
        Menu {
            Button("All Folders") { folders = [] }
            Divider()
            ForEach(store.noteFolders.dropFirst(), id: \.path) { folder in
                Toggle(folder.name, isOn: Binding(
                    get: { folders.contains(folder.path) },
                    set: { if $0 { folders.insert(folder.path) } else { folders.remove(folder.path) } }))
            }
        } label: {
            let name = folders.count == 1 ? folders.first.map { ($0 as NSString).lastPathComponent } : nil
            Chip(words: name ?? (folders.isEmpty ? "Folder" : "\(folders.count) folders"),
                 on: !folders.isEmpty, symbol: "folder")
        }
    }
}

/// A filter that is on or off.
struct Chip: View {
    @EnvironmentObject var look: Look
    let words: String
    let on: Bool
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(words).lineLimit(1)
        }
        .font(Typo.subheadline.weight(on ? .semibold : .regular))
        .foregroundStyle(on ? .white : look.palette.text)
        .padding(.horizontal, 14).frame(minHeight: 36)
        .background(on ? look.palette.accent : look.palette.faint, in: Capsule())
        .contentShape(Capsule())
    }
}
