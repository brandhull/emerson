import SwiftUI

/// A wide window: a side panel and tabs, as on the Mac.
struct PadRoot: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        NavigationSplitView {
            SidePanel()
                .navigationSplitViewColumnWidth(min: 290, ideal: 300, max: 360)
        } detail: {
            NavigationStack(path: Binding(get: { nav.tabs[nav.index].path },
                                          set: { nav.tabs[nav.index].path = $0 })) {
                RouteScreen(route: nav.tabs[nav.index].root)
                    .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
            }
            .id(TabPlace(tab: nav.tab, root: nav.tabs[nav.index].root))
        }
        .navigationSplitViewStyle(.balanced)
    }

    private struct TabPlace: Hashable {
        var tab: UUID
        var root: Route
    }
}

struct TabStrip: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        let palette = look.palette
        HStack(spacing: 6) {
            ForEach(nav.tabs) { tab in
                let on = tab.id == nav.tab
                HStack(spacing: 2) {
                    Button { nav.tab = tab.id } label: {
                        Text(title(tab.current)).font(Typo.subheadline.weight(on ? .semibold : .regular)).lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    if nav.tabs.count > 1 {
                        Button("Close Tab", systemImage: "xmark") { nav.close(tab.id) }
                            .labelStyle(.iconOnly).font(Typo.caption2.weight(.bold))
                            .frame(width: 30, height: 36)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(on ? palette.text : palette.secondary)
                .padding(.leading, nav.tabs.count > 1 ? 14 : 8).padding(.trailing, nav.tabs.count > 1 ? 2 : 8)
                .background(on ? palette.faint : .clear, in: Capsule())
                .frame(maxWidth: 240)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.top, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func title(_ route: Route) -> String {
        switch route {
        case .daily: "Daily"
        case .tasks: "Tasks"
        case .notes: "Notes"
        case .search: "Search"
        case .folder(let path): (path as NSString).lastPathComponent
        case .note(let path, _, _): store.pages[path]?.title ?? "Note"
        case .day(let day): day
        case .edited, .conflict: "Edited Twice"
        }
    }
}

/// The places, starred notes, folders and templates.
struct SidePanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @State private var open: Set<String> = []
    /// The folder the sort buttons act on: the last one opened or chosen.
    @State private var sortTarget: String?

    var body: some View {
        let inbox = store.root + "/Inbox"
        List {
            Section {
                ForEach(Area.allCases) { area in
                    row(area.title, area.symbol, area.root)
                }
            }
            if !store.conflicts.isEmpty {
                Section { row("Edited Twice (\(store.conflicts.count))", "exclamationmark.triangle", .edited) }
            }
            if !store.starred.isEmpty {
                Section("Starred") {
                    ForEach(store.starred) { row($0.title, "star", .note($0.path)) }
                }
            }
            Section {
                ForEach(store.tree.folders.filter { folder in
                    folder.path != store.templatesFolder
                        && !(folder.path == inbox && folder.pages.isEmpty && folder.folders.isEmpty)
                }) { branch($0, depth: 0) }
                ForEach(store.tree.pages.compactMap { store.pages[$0] }) { row($0.title, "doc.text", .note($0.path)) }
            } header: {
                HStack {
                    // The word only shows while there are folders to name.
                    if store.tree.folders.contains(where: { $0.path != store.templatesFolder
                        && !($0.path == inbox && $0.pages.isEmpty && $0.folders.isEmpty) }) {
                        Button("Folders") { nav.choose(.notes) }.buttonStyle(.plain)
                    }
                    Spacer(minLength: 4)
                    if sortFolder != store.root {
                        Text((sortFolder as NSString).lastPathComponent).font(.system(size: 10))
                            .foregroundStyle(look.palette.secondary.opacity(0.8)).lineLimit(1).textCase(nil)
                    }
                    SidebarSort(folder: sortFolder).textCase(nil)
                }
            }
            if let templates = store.folder(at: store.templatesFolder) {
                Section("Templates") {
                    ForEach(templates.pages.compactMap { store.pages[$0] }) { row($0.title, "doc.on.doc", .note($0.path)) }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(look.palette.panel.ignoresSafeArea())
        .navigationTitle("Emerson")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { nav.sheet = .settings }
            }
        }
    }

    /// A folder, with what it holds under it once its arrow is opened.
    /// The folder the sort buttons apply to: the one being shown, else the top.
    private var sortFolder: String {
        if let sortTarget, store.folder(at: sortTarget) != nil { return sortTarget }
        if case .folder(let path) = nav.tabs[nav.index].current { return path }
        return store.root
    }

    private func branch(_ folder: Folder, depth: Int) -> AnyView {
        let isOpen = open.contains(folder.path)
        return AnyView(Group {
            row(folder.name, count: store.shownCount(folder), folder.path.hasSuffix("/Inbox") ? "tray" : "folder", .folder(folder.path), depth: depth,
                open: isOpen) {
                if open.remove(folder.path) == nil { open.insert(folder.path); sortTarget = folder.path }
                else if sortTarget == folder.path { sortTarget = nil }
            }
            if isOpen {
                ForEach(folder.folders) { branch($0, depth: depth + 1) }
                ForEach(folder.pages.compactMap { store.pages[$0] }) {
                    row($0.title, "doc.text", .note($0.path), depth: depth + 1)
                }
            }
        })
    }

    private func row(_ title: String, count: Int? = nil, _ symbol: String, _ route: Route, depth: Int = 0,
                     open: Bool? = nil, toggle: (() -> Void)? = nil) -> some View {
        let palette = look.palette
        let on = nav.tabs[nav.index].current == route
        return HStack(spacing: 0) {
            Button {
                nav.choose(route)
                if case .folder(let path) = route { sortTarget = path }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol).foregroundStyle(palette.accent).frame(width: 26)
                    (Text(title) + Text(count.map { " (\($0))" } ?? "").fontWeight(.light)).foregroundStyle(palette.text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(Typo.body)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let open, let toggle {
                Button(open ? "Close" : "Open", systemImage: open ? "chevron.down" : "chevron.right", action: toggle)
                    .labelStyle(.iconOnly).font(Typo.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondary)
                    .frame(width: 36, height: 32)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.leading, CGFloat(depth) * 18)
        .listRowBackground(RoundedRectangle(cornerRadius: 10).fill(on ? palette.faint : .clear).padding(.horizontal, 8))
        .listRowSeparator(.hidden)
        .contextMenu {
            Button("Open in New Tab", systemImage: "plus.square.on.square") { nav.openInTab(route) }
        }
    }
}

/// Date and A–Z as one pill, the same as the Mac's side panel.
struct SidebarSort: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    let folder: String

    var body: some View {
        let order = store.order(in: folder)
        HStack(spacing: 2) {
            segment(.date, order)
            segment(.name, order)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(look.palette.faint))
        .fixedSize()
        // The list pads its headings; this pulls the pill to the panel's edge.
        .padding(.trailing, -28)
    }

    private func segment(_ key: NoteOrder.Key, _ order: NoteOrder) -> some View {
        let palette = look.palette
        let active = order.key == key
        let button = Button { store.chooseOrder(key, in: folder) } label: {
            Group {
                if key == .date {
                    Image(systemName: "calendar").font(.system(size: 12, weight: .medium))
                } else {
                    Text("A–Z").font(.system(size: 10, weight: .semibold, design: .rounded)).fixedSize()
                }
            }
            .foregroundStyle(active ? palette.accent : palette.secondary)
            .frame(width: 38, height: 23)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(active ? palette.accent.opacity(0.2) : .clear))
            .overlay(alignment: .topTrailing) {
                if active {
                    Image(systemName: order.ascending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 7, weight: .heavy)).foregroundStyle(palette.accent)
                        .padding(.top, 1.5).padding(.trailing, 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(key == .date ? "Sort by date" : "Sort by name")
        return Group {
            if key == .date {
                button.contextMenu {
                    Button("By Date Modified") { store.chooseDating(.modified, in: folder) }
                    Button("By Date Created") { store.chooseDating(.created, in: folder) }
                }
            } else { button }
        }
    }
}
