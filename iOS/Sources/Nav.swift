import Combine
import SwiftUI

/// One screen.
enum Route: Hashable {
    case daily, tasks, notes, search
    case folder(String)
    /// `find` is words to land on; `edit` opens it ready to type.
    case note(String, find: String? = nil, edit: Bool = false)
    case day(String)        // a day that may have no note yet
    case edited             // notes edited in two places
    case conflict(String)   // one of them, by its id
}

/// The four places on the bottom bar.
enum Area: String, CaseIterable, Identifiable {
    case daily, tasks, notes, search
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .daily: "calendar"
        case .tasks: "checkmark.square"
        case .notes: "folder"
        case .search: "magnifyingglass"
        }
    }
    var root: Route {
        switch self {
        case .daily: .daily
        case .tasks: .tasks
        case .notes: .notes
        case .search: .search
        }
    }

    static func holding(_ route: Route) -> Area {
        switch route {
        case .daily, .day: .daily
        case .tasks: .tasks
        case .search: .search
        case .notes, .folder, .note, .edited, .conflict: .notes
        }
    }
}

struct TabState: Identifiable {
    let id = UUID()
    var root: Route
    var path: [Route] = []
    var current: Route { path.last ?? root }
}

enum Sheet: Identifiable {
    case capture
    case voice
    case recordNow
    case newNote(folder: String?, template: String?)
    case addTask
    case move(String)
    case changeDate(String)
    case jump
    case due(path: String, index: Int, text: String)
    case editTask(path: String, index: Int, text: String)
    case moveTask(path: String, index: Int, text: String)
    case settings
    case lock(String)
    case unlock(String)
    case newFolder(in: String)
    case renameFolder(String)
    case deleteFolder(String)
    case deleted
    case shareLink(String)
    case versions(String)
    case attach(path: String, pictures: Bool)

    var id: String {
        switch self {
        case .capture: "capture"
        case .voice: "voice"
        case .recordNow: "recordNow"
        case .newNote: "newNote"
        case .addTask: "addTask"
        case .move(let p): "move " + p
        case .changeDate(let p): "date " + p
        case .jump: "jump"
        case .due(let p, let i, _): "due \(p) \(i)"
        case .editTask(let p, let i, _): "editTask \(p) \(i)"
        case .moveTask(let p, let i, _): "moveTask \(p) \(i)"
        case .settings: "settings"
        case .newFolder(let p): "newFolder " + p
        case .renameFolder(let p): "renameFolder " + p
        case .deleteFolder(let p): "deleteFolder " + p
        case .deleted: "deleted"
        case .shareLink(let p): "shareLink " + p
        case .versions(let p): "versions " + p
        case .attach(let p, _): "attach " + p
        case .lock(let p): "lock " + p
        case .unlock(let p): "unlock " + p
        }
    }
}

/// A short message along the bottom, sometimes with a way back.
struct Toast: Identifiable {
    let id = UUID()
    var words: String
    var undo: (@MainActor () -> Void)?
}

/// Where each screen is. An iPhone, or a narrow iPad window, shows one place at
/// a time with a stack for each; a wide window shows tabs, as the Mac does.
@MainActor
final class Nav: ObservableObject {
    static let opensToKey = "opensTo"
    @Published var area = Area.daily
    @Published var paths: [Area: [Route]] = [:]
    @Published var tabs: [TabState]
    @Published var tab: UUID
    @Published private(set) var wide = false
    @Published var sheet: Sheet?
    /// While a note is being typed in, the bottom bar is out of the way.
    @Published var editing = false
    @Published var toast: Toast?
    /// The day Daily is showing.
    @Published var day = Day.today
    private var watching: Set<AnyCancellable> = []

    init(store: NoteStore) {
        // Opens where Settings says: Daily, Tasks or Notes.
        let start = Area(rawValue: UserDefaults.standard.string(forKey: Nav.opensToKey) ?? "") ?? .daily
        area = start
        let first = TabState(root: start.root)
        tabs = [first]
        tab = first.id
        store.relocated.sink { [weak self] move in self?.change { Self.moved($0, move) } }.store(in: &watching)
        store.removed.sink { [weak self] base in self?.drop(base) }.store(in: &watching)
    }

    var index: Int { tabs.firstIndex { $0.id == tab } ?? 0 }
    var current: Route { wide ? tabs[index].current : paths[area]?.last ?? area.root }

    /// Whether another screen has been pushed over the one at the start.
    var coveredByPush: Bool { wide ? !tabs[index].path.isEmpty : !(paths[area] ?? []).isEmpty }

    func open(_ route: Route) {
        if wide { tabs[index].path.append(route) }
        else { paths[area, default: []].append(route) }
    }

    /// Goes to one of the four places. Asking for the one showing goes to its
    /// start.
    func show(_ new: Area) {
        if wide {
            tabs[index].root = new.root
            tabs[index].path = []
        } else if area == new {
            paths[new] = []
        } else {
            area = new
        }
    }

    /// Goes back one screen.
    func back() {
        if wide { if !tabs[index].path.isEmpty { tabs[index].path.removeLast() } }
        else if var path = paths[area], !path.isEmpty { path.removeLast(); paths[area] = path }
    }

    /// Shows a screen as the start of what is on screen, as a side panel does.
    func choose(_ route: Route) {
        tabs[index].root = route
        tabs[index].path = []
    }

    func openInTab(_ route: Route) {
        let new = TabState(root: route)
        tabs.insert(new, at: index + 1)
        tab = new.id
    }

    func close(_ id: UUID) {
        guard tabs.count > 1, let at = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: at)
        if tab == id { tab = tabs[min(at, tabs.count - 1)].id }
    }

    /// Carries the screen being shown across a change of width.
    func adapt(wide new: Bool) {
        guard new != wide else { return }
        if new {
            tabs[index].root = area.root
            tabs[index].path = paths[area] ?? []
        } else {
            let here = tabs[index]
            area = Area.holding(here.root)
            paths[area] = (here.root == area.root ? [] : [here.root]) + here.path
        }
        wide = new
    }

    func say(_ words: String, undo: (@MainActor () -> Void)? = nil) {
        let new = Toast(words: words, undo: undo)
        toast = new
        Task {
            try? await Task.sleep(for: .seconds(5))
            if toast?.id == new.id { toast = nil }
        }
    }

    /// Takes finished tasks off these notes, or keeps them in an Archived Tasks
    /// note in `folder`, and offers Undo.
    func clearCompleted(_ store: NoteStore, paths: [String], archive: Bool, folder: String) {
        let count = paths.reduce(0) { $0 + TaskLines.completedCount((store.pages[$1]?.body ?? "").components(separatedBy: "\n")) }
        guard count > 0 else { return say("No completed tasks there.") }
        do {
            let done = try store.clearCompleted(on: paths, archive: archive, into: folder)
            let words = count == 1 ? "1 completed task" : "\(count) completed tasks"
            say((archive ? "Archived " : "Deleted ") + words) { [weak self] in
                self?.attempt { _ = try store.takeBack(done.change) }
            }
        } catch {
            say(error.localizedDescription)
        }
    }

    /// Deletes archived tasks from the Archived Tasks note: one day's, older
    /// than some days, or all.
    func deleteArchived(_ store: NoteStore, path: String, olderThan days: Int? = nil) {
        guard let page = store.pages[path] else { return }
        let cutoff = days.map { Day.adding(-$0, to: Day.today) }
        let suits = { (day: String) in cutoff.map { day < $0 } ?? true }
        let count = store.archivedCount(page, where: suits)
        guard count > 0 else { return say("No archived tasks there.") }
        do {
            let done = try store.deleteArchived(path, where: suits)
            say("Deleted " + (count == 1 ? "1 archived task" : "\(count) archived tasks")) { [weak self] in
                self?.attempt { _ = try store.takeBack(done.change) }
            }
        } catch {
            say(error.localizedDescription)
        }
    }

    /// Does something that can fail, and says why if it does.
    @discardableResult
    func attempt(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            say(error.localizedDescription)
            return false
        }
    }

    private func change(_ each: (Route) -> Route) {
        paths = paths.mapValues { $0.map(each) }
        for i in tabs.indices {
            tabs[i].root = each(tabs[i].root)
            tabs[i].path = tabs[i].path.map(each)
        }
    }

    private static func moved(_ route: Route, _ move: Relocation) -> Route {
        switch route {
        case .note(let path, let find, let edit): .note(move.map(path), find: find, edit: edit)
        case .folder(let path): .folder(move.map(path))
        default: route
        }
    }

    /// Leaves screens showing something deleted.
    private func drop(_ base: String) {
        let gone = { (route: Route) -> Bool in
            switch route {
            case .note(let p, _, _): p == base + ".md" || p.hasPrefix(base + "/")
            case .folder(let p): p == base || p.hasPrefix(base + "/")
            default: false
            }
        }
        paths = paths.mapValues { $0.filter { !gone($0) } }
        for i in tabs.indices {
            tabs[i].path.removeAll(where: gone)
            if gone(tabs[i].root) { tabs[i].root = .notes }
        }
    }
}
