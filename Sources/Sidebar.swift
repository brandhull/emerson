import SwiftUI

enum SidebarSelection: Hashable {
    case daily
    case tasks
    case folder(String)
    case starred(String)
    case page(String)
}

/// Daily Notes, starred notes, folders, then templates. A standard collapsible
/// side panel. Pages can be dragged onto a folder to move there, or onto
/// another page to become its sub-page.
struct Sidebar: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette

    @AppStorage("starredExpanded") private var starredExpanded = true
    @AppStorage("templatesExpanded") private var templatesExpanded = true
    @State private var pickedStar: String?

    /// A starred page is listed twice, so remember which row was clicked.
    private var selection: Binding<SidebarSelection?> {
        Binding(
            get: {
                guard let current = window.current else { return nil }
                if current == WindowModel.tasks { return .tasks }
                if current == WindowModel.daily { return .daily }
                if store.folder(at: current) != nil { return .folder(current) }
                return pickedStar == current ? .starred(current) : .page(current)
            },
            set: { new in
                switch new {
                case .tasks: pickedStar = nil; window.openTasks(newTab: NSEvent.modifierFlags.contains(.command))
                case .daily: pickedStar = nil; window.openDaily(newTab: NSEvent.modifierFlags.contains(.command))
                case .folder(let path), .page(let path): pickedStar = nil; window.openFromClick(path)
                case .starred(let path): pickedStar = path; window.openFromClick(path)
                case nil: break
                }
            }
        )
    }

    /// "Folders" and the sort buttons, set out like the "Starred" heading.
    private var foldersHeading: some View {
        HStack(spacing: 6) {
            if store.tree.folders.contains(where: { $0.path != store.templatesFolder }) {
                Text("Folders").font(.system(size: 12 * palette.scale, weight: .semibold)).foregroundStyle(.secondary).fixedSize()
            }
            SortControl(folder: window.sortFolder ?? store.root, palette: palette)
        }
        // Rows sit further in than headings do.
        .padding(.leading, -11)
        .padding(.top, 10)
        .contentShape(Rectangle())
        // Dropping here moves a page to the top level.
        .modifier(DropTarget(destination: .folder(store.root), palette: palette))
        .contextMenu { Button("New Folder…") { window.showNewFolder(in: store.root) } }
    }

    /// What the sort buttons should turn to for what is on screen: the folder
    /// listed, the note listing its sub-notes, or else the folder a note is in.
    /// Daily Notes has nothing to sort, and templates have their own section,
    /// apart from the buttons.
    private var sortTarget: String? {
        guard let current = window.current else { return nil }
        if store.folder(at: current) != nil {
            return (current + "/").hasPrefix(store.templatesFolder + "/") ? nil : current
        }
        guard let page = store.pages[current], page.folders.first != "Templates" else { return nil }
        if store.listedSubNotes(of: current) != nil { return String(current.dropLast(3)) }
        if store.dailyDay(of: current) != nil { return nil }
        return ([store.root] + page.folders).joined(separator: "/")
    }

    var body: some View {
        List(selection: selection) {
            if store.dailyEnabled {
                SidebarLabel(title: "Daily Notes", symbol: "calendar", palette: palette,
                             selected: selection.wrappedValue == .daily)
                    .tag(SidebarSelection.daily)
            }
            SidebarLabel(title: "Tasks", symbol: "checkmark.square", palette: palette,
                         selected: selection.wrappedValue == .tasks)
                .tag(SidebarSelection.tasks)
            SidebarLabel(title: "Notes", symbol: "folder", palette: palette,
                         selected: selection.wrappedValue == .folder(store.root))
                .tag(SidebarSelection.folder(store.root))
            if !store.starred.isEmpty {
                Section(isExpanded: $starredExpanded) {
                    ForEach(store.starred) { page in
                        SidebarLabel(title: page.title, symbol: "star", palette: palette,
                                     selected: selection.wrappedValue == .starred(page.path))
                            .tag(SidebarSelection.starred(page.path))
                            .contextMenu { PageMenu(path: page.path) }
                            .itemProvider { Dragging.begin(page.path) }
                    }
                } header: {
                    Text("Starred").font(.system(size: 12 * palette.scale, weight: .semibold))
                }
            }
            // The heading is an ordinary row. As a section header, the system
            // lets it fold the folders away and puts an arrow by the buttons.
            Section {
                foldersHeading.selectionDisabled()
                ForEach(store.tree.folders.filter { $0.path != store.templatesFolder }) { folder in
                    FolderGroup(folder: folder, palette: palette, selection: selection.wrappedValue)
                }
                ForEach(store.tree.pages, id: \.self) { path in
                    SidebarPage(path: path, palette: palette, selection: selection.wrappedValue)
                }
            }
            if let templates = store.tree.folders.first(where: { $0.path == store.templatesFolder }) {
                Section(isExpanded: $templatesExpanded) {
                    ForEach(templates.folders) { folder in
                        FolderGroup(folder: folder, palette: palette, selection: selection.wrappedValue)
                    }
                    ForEach(templates.pages, id: \.self) { path in
                        SidebarPage(path: path, palette: palette, selection: selection.wrappedValue)
                    }
                } header: {
                    Text("Templates")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .modifier(DropTarget(destination: .folder(templates.path), palette: palette))
                        .contextMenu {
                            Button("Add Template…") { window.showNewNote(in: templates.path) }
                            Button("Search Templates…") { window.showSearch(in: templates.path) }
                        }
                }
            }
            if !store.conflicts.isEmpty {
                Section {
                    Button { window.showConflicts() } label: {
                        SidebarLabel(title: "Edited Twice (\(store.conflicts.count))", symbol: "exclamationmark.triangle",
                                     palette: palette, selected: false)
                    }
                    .buttonStyle(.plain)
                    .selectionDisabled()
                }
            }
            // Only there while something is waiting in it.
            if !store.deleted.isEmpty {
                Section {
                    Button { window.showDeleted() } label: {
                        SidebarLabel(title: "Recently Deleted", symbol: "trash", palette: palette, selected: false)
                    }
                    .buttonStyle(.plain)
                    .selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        // Breathing room between the toolbar and the first heading.
        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 12) }
        .background(palette.panel)
        .onChange(of: sortTarget, initial: true) {
            // Where there is nothing to sort, the last one stays.
            if let sortTarget { window.sortFolder = sortTarget }
        }
    }
}

/// Date and A–Z as one small segmented control: the one in use
/// is tinted, with an arrow in its corner, and a second click reverses it.
struct SortControl: View {
    @EnvironmentObject var store: NoteStore
    let folder: String
    let palette: Palette
    var named = true        // says which folder it sorts

    private var name: String { folder == store.root ? "Notes" : (folder as NSString).lastPathComponent }

    var body: some View {
        let order = store.order(in: folder)
        HStack(spacing: 6) {
            if named {
                Text(name).font(.system(size: 10 * palette.scale)).foregroundStyle(palette.secondary.opacity(0.8))
                    .lineLimit(1).help("The sort buttons apply to \(name)")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: 2) {
                segment(.date, order)
                segment(.name, order)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.faint))
            .fixedSize()
        }
    }

    private func segment(_ key: NoteOrder.Key, _ order: NoteOrder) -> some View {
        let active = order.key == key
        let way = switch (key, order.ascending) {
        case (.date, true): "oldest first"
        case (.date, false): "newest first"
        case (.name, true): "A to Z"
        case (.name, false): "Z to A"
        }
        // Which date the calendar goes by is picked on the folder's headings.
        let what = "Sort \(name) by \(key == .date ? "date \(order.dating.rawValue)" : "name")"
        return Button { store.chooseOrder(key, in: folder) } label: {
            Group {
                if key == .date {
                    Image(systemName: "calendar").font(.system(size: 12 * palette.scale, weight: .medium))
                } else {
                    Text("A–Z").font(.system(size: 10 * palette.scale, weight: .semibold, design: .rounded)).fixedSize()
                }
            }
            .foregroundStyle(active ? palette.accent : palette.secondary)
            .frame(width: 38 * palette.scale, height: 23 * palette.scale)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(active ? palette.accent.opacity(0.2) : .clear))
            .overlay(alignment: .topTrailing) {
                if active {
                    Image(systemName: order.ascending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 7 * palette.scale, weight: .heavy)).foregroundStyle(palette.accent)
                        .padding(.top, 1.5).padding(.trailing, 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(active ? "\(what) (\(way); click to reverse)" : what)
        .accessibilityLabel(active ? "\(what), \(way)" : what)
    }
}

/// Which folders and pages are open in the side panel, kept between launches.
private struct Disclosure: DynamicProperty {
    @AppStorage("expanded") private var expanded = ""

    func isOpen(_ key: String) -> Binding<Bool> {
        Binding(
            get: { expanded.components(separatedBy: "\n").contains(key) },
            set: { open in
                var set = Set(expanded.components(separatedBy: "\n"))
                if open { set.insert(key) } else { set.remove(key) }
                expanded = set.sorted().joined(separator: "\n")
            }
        )
    }
}

/// What is being dragged in the side panel. A row asks for its item when a drag
/// starts; targets use it to light up only where the drop would be accepted,
/// so the row being dragged, and what is inside it, stay still.
@MainActor
enum Dragging {
    static var item: String?
    static var since = Date.distantPast

    static func begin(_ item: String) -> NSItemProvider {
        Self.item = item
        since = Date()
        return NSItemProvider(object: item as NSString)
    }

    /// Nothing is held for more than a minute, whatever became of the drag.
    static var current: String? { Date().timeIntervalSince(since) < 60 ? item : nil }
    static func end() { item = nil }
}

/// Takes a dragged page. Resting over a closed folder or page opens it.
private struct DropTarget: ViewModifier {
    static let folderMark = "folder:"
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let destination: Destination
    let palette: Palette
    var opens: Binding<Bool>?
    @State private var targeted = false

    private func accepts(_ item: String) -> Bool {
        if item.hasPrefix(Self.folderMark) {
            guard case .folder(let target) = destination else { return false }
            return (try? Library.checkMove(folder: String(item.dropFirst(Self.folderMark.count)), into: target, root: store.root)) != nil
        }
        return (try? PageMover.check(item, to: destination)) != nil
    }

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(targeted ? palette.accent.opacity(0.3) : .clear).padding(-4))
            .dropDestination(for: String.self) { items, _ in
                Dragging.end()
                // A folder is dragged as "folder:" and its path.
                if let item = items.first, item.hasPrefix(Self.folderMark) {
                    let folder = String(item.dropFirst(Self.folderMark.count))
                    guard case .folder(let target) = destination,
                          (try? Library.checkMove(folder: folder, into: target, root: store.root)) != nil else { return false }
                    DispatchQueue.main.async { window.moveFolder(folder, into: target) }
                    return true
                }
                guard let path = items.first, store.pages[path] != nil,
                      (try? PageMover.check(path, to: destination)) != nil else { return false }
                // Moving rebuilds the list, so let the drop finish first.
                DispatchQueue.main.async { window.move(path, to: destination) }
                return true
            } isTargeted: { on in
                // Only where the drop would be taken: not onto itself or what it holds.
                let fits = Dragging.current.map { accepts($0) } ?? true
                if targeted != (on && fits) { targeted = on && fits }
                if !on, Dragging.current == nil { Dragging.end() }
            }
            .task(id: targeted) {
                guard targeted, let opens else { return }
                try? await Task.sleep(for: .milliseconds(700))
                if !Task.isCancelled { withAnimation { opens.wrappedValue = true } }
            }
    }
}

private struct FolderGroup: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let folder: Folder
    let palette: Palette
    let selection: SidebarSelection?
    private var disclosure = Disclosure()

    init(folder: Folder, palette: Palette, selection: SidebarSelection?) {
        self.folder = folder
        self.palette = palette
        self.selection = selection
    }

    var body: some View {
        let isOpen = disclosure.isOpen(folder.path)
        let selected = selection == .folder(folder.path)
        DisclosureGroup(isExpanded: isOpen) {
            ForEach(folder.folders) { sub in
                // Type-erased because a folder contains folders.
                AnyView(FolderGroup(folder: sub, palette: palette, selection: selection))
            }
            ForEach(folder.pages, id: \.self) { path in
                SidebarPage(path: path, palette: palette, selection: selection)
            }
        } label: {
            SidebarLabel(title: folder.name, count: store.shownCount(folder), symbol: "folder", palette: palette, selected: selected)
                // A click lists the folder's notes; another opens or shuts it.
                .onTapGesture {
                    if selected, !NSEvent.modifierFlags.contains(.command) {
                        withAnimation { isOpen.wrappedValue.toggle() }
                    } else {
                        window.openFromClick(folder.path)
                        withAnimation { isOpen.wrappedValue = true }
                    }
                }
                .modifier(DropTarget(destination: .folder(folder.path), palette: palette, opens: isOpen))
                .tag(SidebarSelection.folder(folder.path))
                .contextMenu { FolderMenu(path: folder.path) }
                .itemProvider { Dragging.begin("folder:" + folder.path) }
        }
    }
}

/// The right-click choices for a folder, wherever it is listed.
struct FolderMenu: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let path: String

    var body: some View {
        let name = (path as NSString).lastPathComponent
        Button("Add Note…") { window.showNewNote(in: path) }
        Button("New Folder…") { window.showNewFolder(in: path) }
        Button("Search in “\(name)”…") { window.showSearch(in: path) }
        if !Library.isFixed(path, root: store.root) {
            Button("Copy Link to Folder") { window.copyFolderLink(path) }
            Divider()
            Button("Rename Folder…") { window.showRenameFolder(path) }
            Button("Move Folder to…") { window.showMoveFolder(path) }
            Button("Delete Folder…", role: .destructive) { window.askToDeleteFolder(path) }
        }
    }
}

/// A page, with an arrow for its sub-pages if it has any.
private struct SidebarPage: View {
    @EnvironmentObject var store: NoteStore
    let path: String
    let palette: Palette
    let selection: SidebarSelection?
    private var disclosure = Disclosure()

    init(path: String, palette: Palette, selection: SidebarSelection?) {
        self.path = path
        self.palette = palette
        self.selection = selection
    }

    var body: some View {
        let children = store.subPages(of: path)
        if children.isEmpty {
            row(opens: nil)
        } else {
            let isOpen = disclosure.isOpen(String(path.dropLast(3)))
            DisclosureGroup(isExpanded: isOpen) {
                ForEach(children) { child in
                    AnyView(SidebarPage(path: child.path, palette: palette, selection: selection))
                }
            } label: {
                row(opens: isOpen)
            }
        }
    }

    private func row(opens: Binding<Bool>?) -> some View {
        SidebarLabel(title: store.pages[path]?.title ?? "", symbol: "doc.text", palette: palette,
                     selected: selection == .page(path), pinned: store.pages[path]?.pinned == true)
            .modifier(DropTarget(destination: .page(path), palette: palette, opens: opens))
            .tag(SidebarSelection.page(path))
            .contextMenu { PageMenu(path: path) }
            .itemProvider { Dragging.begin(path) }
    }
}

/// A row in regular weight with a blue icon.
private struct SidebarLabel: View {
    let title: String
    var count: Int? = nil           // a folder's notes, lighter than its name
    let symbol: String
    let palette: Palette
    let selected: Bool
    var pinned = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                // A selected icon takes the text's color, which the system
                // keeps readable on a blue selection.
                .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                .frame(width: 22 * palette.scale)
            // The system picks the selected row's text color, which depends on
            // light or dark and on whether the window is in front.
            (Text(title).fontWeight(.regular) + Text(count.map { " (\($0))" } ?? "").fontWeight(.light))
                .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(palette.text))
            Spacer(minLength: 0)
            if pinned {
                Image(systemName: "pin.fill").font(.system(size: 10 * palette.scale))
                    .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
            }
        }
        .font(.system(size: 13 * palette.scale))
        .lineLimit(1)
        .contentShape(Rectangle())
        .help(title + (count.map { " (\($0))" } ?? ""))
    }
}
