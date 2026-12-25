import SwiftUI

/// The screen a route stands for.
struct RouteScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let route: Route

    var body: some View {
        Group {
            switch route {
            case .daily: DailyScreen()
            case .tasks: TasksScreen()
            case .notes: NotesScreen()
            case .search: SearchScreen()
            case .folder(let path): FolderScreen(path: path)
            case .note(let path, let find, let edit): NoteScreen(path: path, find: find, startEditing: edit)
            case .day(let day): DayScreen(day: day)
            case .edited: EditedScreen()
            case .conflict(let id): ConflictScreen(id: id)
            }
        }
        // The tabs head every screen of a wide window, pushed ones included.
        .safeAreaInset(edge: .top, spacing: 0) {
            if nav.wide && nav.tabs.count > 1 { TabStrip().padding(.bottom, 6).background(look.palette.background) }
        }
        .background(look.palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(look.palette.background, for: .navigationBar)
        .toolbar {
            // A wide window has no bottom bar, so its two buttons live up here.
            // (A note's own toolbar draws them, after its Edit button.)
            if nav.wide, !route.isNote {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Capture", systemImage: "square.and.pencil") { nav.sheet = .capture }
                    Button("New Note", systemImage: "plus") { nav.sheet = .newNote(folder: nil, template: nil) }
                    Button("Audio Note", systemImage: "water.waves") { nav.sheet = .voice }
                    NewFolderButton()
                }
            }
        }
    }
}

extension Route {
    var isNote: Bool { if case .note = self { return true } else { return false } }
}

struct NewFolderButton: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    var body: some View {
        Button("New Folder", systemImage: "folder.badge.plus") {
            if case .folder(let here) = nav.current { nav.sheet = .newFolder(in: here) }
            else { nav.sheet = .newFolder(in: store.root) }
        }
    }
}

/// The scrolling column every reading screen sits in: one large title at its
/// head, open space around it, and room at the foot for the bar.
struct Column<Content: View>: View {
    @EnvironmentObject var nav: Nav
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, nav.wide ? 40 : 22)
                .frame(maxWidth: .infinity)
        }
        .contentMargins(.bottom, nav.wide ? 40 : 110, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        // Pull down to ask iCloud for what hasn't arrived and to send what hasn't gone.
        .refreshable { await Session.shared.refresh() }
    }
}

// MARK: - iPhone

struct PhoneRoot: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationStack(path: Binding(get: { nav.paths[nav.area] ?? [] }, set: { nav.paths[nav.area] = $0 })) {
                RouteScreen(route: nav.area.root)
                    // No bar over the four places, so their titles share a spot.
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    // A narrow iPad window has its own buttons in the top corner.
                    .safeAreaPadding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 36 : 0)
                    .overlay(alignment: .top) {
                        // Keeps words from scrolling under the clock.
                        Color.clear.frame(height: 0).background(look.palette.background, ignoresSafeAreaEdges: .top)
                    }
                    .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
            }
            .id(nav.area)
            if !nav.editing {
                // Words fade out under the bar, so its labels stay easy to read.
                LinearGradient(colors: [look.palette.background.opacity(0), look.palette.background.opacity(0.92)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 120)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                BottomBar().ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
    }
}

/// Floating and labeled, with the + for a new note apart from the places.
struct BottomBar: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        let palette = look.palette
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(Area.allCases) { area in
                    let on = nav.area == area
                    Button { nav.show(area) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: area.symbol).font(.system(size: 20, weight: on ? .semibold : .regular))
                                .frame(height: 24)
                            Text(area.title).font(.caption2.weight(on ? .semibold : .medium)).lineLimit(1)
                        }
                        .foregroundStyle(on ? palette.accent : palette.secondary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(on ? palette.faint : .clear, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(5)
            .modifier(Floating(shape: Capsule()))
            Menu {
                Button("Reflection", systemImage: "square.and.pencil") { nav.sheet = .capture }
                Button("Task", systemImage: "checkmark.square") { nav.sheet = .addTask }
                // The menu opens upward and shows these last to first, so this puts Audio Note just under Note.
                Button("Audio Note", systemImage: "water.waves") { nav.sheet = .voice }
                Button("Note", systemImage: "doc.badge.plus") { nav.sheet = .newNote(folder: nil, template: nil) }
                Button("Folder", systemImage: "folder.badge.plus") {
                    // In a folder it goes inside; at the top, the sheet offers where.
                    if case .folder(let here) = nav.current { nav.sheet = .newFolder(in: here) }
                    else { nav.sheet = .newFolder(in: store.root) }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 24, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .frame(width: 60, height: 60)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .modifier(Floating(shape: Circle()))
            .accessibilityLabel("Reflection, Task or Note")
        }
        // The labels grow with the text size only as far as they still fit.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
        .frame(maxWidth: 520)
    }
}

struct Floating<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(.regularMaterial, in: shape).shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        }
    }
}

/// While notes are still coming down from iCloud: a quiet count at the top,
/// over the notes that are already here.
struct SyncBanner: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var session: Session

    var body: some View {
        if let sync = session.syncing {
            VStack(spacing: 6) {
                Text("Getting notes from iCloud · \(sync.done.formatted()) of \(sync.total.formatted())")
                    .font(.footnote.monospacedDigit()).foregroundStyle(look.palette.secondary)
                ProgressView(value: Double(sync.done), total: Double(max(sync.total, 1)))
                    .tint(look.palette.accent).frame(width: 180)
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(look.palette.panel, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
            .padding(.top, 6)
            .allowsHitTesting(false)
            .transition(.move(edge: .top).combined(with: .opacity))
            .animation(.snappy, value: sync)
        }
    }
}

struct ToastView: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        if let toast = nav.toast {
            HStack(spacing: 16) {
                Text(toast.words).font(.subheadline).foregroundStyle(look.palette.text)
                if let undo = toast.undo {
                    Button("Undo") { nav.toast = nil; undo() }.font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            // Solid, so the words under it don't show through.
            .background(look.palette.panel, in: Capsule())
            .shadow(color: .black.opacity(0.22), radius: 14, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, nav.wide || nav.editing ? 20 : 84)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
