import SwiftUI

/// Every open task, apart from its note, narrowed by when it is due and which
/// folder it is in. The same list the iPhone and iPad show.
struct TasksView: View {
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
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    @State private var picked: Set<Bucket> = []
    @State private var folders: Set<String> = []
    @State private var doneOpen = false
    @State private var allDone = false
    private static let firstDone = 25

    var body: some View {
        let found = open()
        SteadyScroll { _ in
            VStack(alignment: .leading, spacing: 0) {
                TitleRow(title: "Tasks", palette: palette) {} trailing: {
                    if !picked.isEmpty || !folders.isEmpty {
                        PillButton(title: "Clear", symbol: "xmark", palette: palette) { picked = []; folders = [] }
                    }
                }
                .padding(.bottom, 12)
                HStack(spacing: 8) {
                    folderMenu
                    ForEach(Bucket.allCases, id: \.self) { bucket in
                        Button { if picked.remove(bucket) == nil { picked.insert(bucket) } } label: {
                            chip(bucket.rawValue, on: picked.contains(bucket))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 8)
                Rectangle().fill(palette.divider.opacity(0.4)).frame(height: 1)
                ForEach(Bucket.allCases, id: \.self) { bucket in
                    let items = found.filter { Bucket.of($0.task.due) == bucket }
                    if !items.isEmpty, picked.isEmpty || picked.contains(bucket) {
                        heading(bucket.rawValue)
                        ForEach(items) { item in
                            row(item, done: false, showDue: bucket != .today && bucket != .none)
                                .id("open " + item.id)
                        }
                    }
                }
                if !found.contains(where: { picked.isEmpty || picked.contains(Bucket.of($0.task.due)) }) {
                    Text("No open tasks match.").font(.system(size: palette.size)).foregroundStyle(palette.secondary)
                        .padding(.top, 24)
                }
                finishedSection
            }
            .frame(maxWidth: TitlePlace.column, alignment: .leading)
            .padding(.horizontal, TitlePlace.margin)
            .padding(.top, TitlePlace.top)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var finishedSection: some View {
        let done = finished()
        if !done.isEmpty {
            Button { withAnimation(.snappy) { doneOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    Text("Completed (\(done.count))").font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(doneOpen ? 90 : 0))
                }
                .foregroundStyle(palette.secondary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 26).padding(.bottom, 6)
            if doneOpen {
                ForEach(allDone ? done : Array(done.prefix(Self.firstDone))) { item in
                    row(item, done: true, showDue: false).id("done " + item.id)
                }
                if done.count > Self.firstDone {
                    PillButton(title: allDone ? "Show Fewer" : "Show All \(done.count)", palette: palette) { allDone.toggle() }
                        .padding(.top, 8)
                }
            }
        }
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.secondary)
            .padding(.top, 22).padding(.bottom, 6)
    }

    private func row(_ item: Item, done: Bool, showDue: Bool) -> some View {
        let page = store.pages[item.path]
        return BlockView(block: .task(level: 0, done: done, text: item.task.text), number: nil, palette: palette,
                         base: page.map(PageContent.base) ?? URL(fileURLWithPath: store.root),
                         due: done ? nil : item.task.due, dayShown: showDue ? nil : item.task.due, source: page?.title,
                         openSource: { window.openFromClick(item.path) },
                         setDue: { window.setDue(item.path, index: item.task.index, to: $0) },
                         schedule: { window.showCalendar(item.path, title: $0) }) {
            window.toggleTask(item.path, index: item.task.index)
        }
    }

    private func chip(_ words: String, on: Bool, symbol: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(words).lineLimit(1)
        }
        .font(.system(size: 12, weight: on ? .semibold : .regular))
        .foregroundStyle(on ? Color.white : palette.text)
        .padding(.horizontal, 12).frame(height: 26)
        .background(on ? palette.accent : palette.faint, in: Capsule())
        .contentShape(Capsule())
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
            chip(name ?? (folders.isEmpty ? "Folder" : "\(folders.count) folders"), on: !folders.isEmpty, symbol: "folder")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    /// Pages whose tasks are listed: not templates, locked notes or the archive,
    /// and only in the folders picked.
    private func pages() -> [Page] {
        store.pages.values.filter { page in
            !store.isTemplate(page.path) && !page.locked && !store.isArchive(page)
                && (folders.isEmpty || folders.contains { page.path.hasPrefix($0 + "/") })
        }
    }

    private func open() -> [Item] {
        pages().flatMap { page in
            TaskLines.entries(page.body.components(separatedBy: "\n"))
                .filter { !$0.done && !$0.inCompleted && !$0.text.isEmpty }
                .map { Item(path: page.path, task: $0) }
        }
        .sorted { ($0.task.due ?? "", $0.path, $0.task.index) < ($1.task.due ?? "", $1.path, $1.task.index) }
    }

    private func finished() -> [Item] {
        guard picked.isEmpty else { return [] }
        return pages().flatMap { page in
            TaskLines.entries(page.body.components(separatedBy: "\n"))
                .filter { $0.done && !$0.text.isEmpty }
                .map { Item(path: page.path, task: $0) }
        }
        .sorted { ($0.path, $0.task.index) < ($1.path, $1.task.index) }
    }
}
