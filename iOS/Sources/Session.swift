import SwiftUI
import UniformTypeIdentifiers

/// Which notes the app is showing: the folder the person chose (usually Emerson
/// in iCloud Drive, shared with the Mac) or the invented ones. Until one is
/// chosen the app shows a welcome screen instead of notes.
@MainActor
final class Session: ObservableObject {
    enum Stage: Equatable {
        case choosing
        case preparing(done: Int, total: Int)
        case ready
    }

    @Published private(set) var stage = Stage.choosing
    @Published private(set) var store: NoteStore?
    @Published private(set) var nav: Nav?
    @Published var problem: String?
    /// The folder being used, for Settings to name.
    @Published private(set) var folderName = ""
    @Published private(set) var invented = false

    private var scoped: URL?
    static let bookmarkKey = "notesFolderBookmark"
    static let inventedKey = "inventedNotes"
    static let containerKey = "usesICloudContainer"

    static let shared = Session()

    private init() { start() }

    // MARK: Starting

    private func start() {
        let d = UserDefaults.standard
        // A folder named on the command line, for testing: `-notes /path`.
        if let path = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["notes"] as? String {
            return open(path: path, name: (path as NSString).lastPathComponent)
        }
        if d.bool(forKey: Self.inventedKey) { return useInvented() }
        if d.bool(forKey: Self.containerKey) { return useContainer() }
        guard let data = d.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else {
            problem = "The notes folder can't be reached any more. Choose it again."
            d.removeObject(forKey: Self.bookmarkKey)
            return
        }
        scoped = url
        if stale, let fresh = try? url.bookmarkData() { d.set(fresh, forKey: Self.bookmarkKey) }
        prepare(url)
    }

    /// A folder chosen in the file chooser.
    func choose(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            problem = "Emerson isn't allowed into that folder."
            return
        }
        guard let data = try? url.bookmarkData() else {
            url.stopAccessingSecurityScopedResource()
            problem = "That folder can't be remembered."
            return
        }
        scoped?.stopAccessingSecurityScopedResource()
        scoped = url
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        UserDefaults.standard.set(false, forKey: Self.inventedKey)
        UserDefaults.standard.set(false, forKey: Self.containerKey)
        problem = nil
        prepare(url)
    }

    /// Emerson's own iCloud folder (iCloud Drive > Emerson), shared with the Mac.
    func useContainer() {
        stage = .preparing(done: 0, total: 0)
        Task {
            let container = await Task.detached {
                FileManager.default.url(forUbiquityContainerIdentifier: "iCloud.com.brandonhull.emerson")
            }.value
            guard let container else {
                problem = "Emerson's iCloud folder isn't available. Check that you are signed in to iCloud and iCloud Drive is on for Emerson."
                UserDefaults.standard.set(false, forKey: Self.containerKey)
                stage = .choosing
                return
            }
            let notes = container.appendingPathComponent("Documents", isDirectory: true)
            try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            scoped?.stopAccessingSecurityScopedResource()
            scoped = nil
            let d = UserDefaults.standard
            d.removeObject(forKey: Self.bookmarkKey)
            d.set(false, forKey: Self.inventedKey)
            d.set(true, forKey: Self.containerKey)
            problem = nil
            prepare(notes)
        }
    }

    func useInvented() {
        UserDefaults.standard.set(true, forKey: Self.inventedKey)
        invented = true
        problem = nil
        open(path: Seed.prepare(), name: "Invented notes")
    }

    /// Back to the welcome screen, to choose another folder.
    func chooseAgain() {
        store = nil
        nav = nil
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.set(false, forKey: Self.inventedKey)
        UserDefaults.standard.set(false, forKey: Self.containerKey)
        invented = false
        stage = .choosing
    }

    // MARK: Getting the notes here

    /// A folder in iCloud Drive may hold notes this device hasn't downloaded.
    /// Asks for them all first, with a count, so opening isn't left waiting on
    /// the network note by note.
    private var preparing: Task<Void, Never>?

    private func prepare(_ url: URL) {
        stage = .preparing(done: 0, total: 0)
        preparing = Task {
            await Downloader.fetchAll(in: url) { [weak self] done, total in
                self?.stage = .preparing(done: done, total: total)
            }
            guard case .preparing = stage else { return }
            open(path: url.path, name: url.lastPathComponent)
        }
    }

    /// Stops waiting for iCloud and opens what is here; the rest keeps
    /// arriving, since `keepFetching` goes on asking for it.
    func openNow() {
        guard case .preparing = stage, let path = scoped?.path else { return }
        preparing?.cancel()
        open(path: path, name: URL(fileURLWithPath: path).lastPathComponent)
    }

    /// iCloud puts a changed note on this device only when something asks for it.
    /// So while the app is open, the files that haven't arrived are asked for
    /// every few seconds, and the folder is looked at again as they land.
    private var nudge: Task<Void, Never>?

    /// iCloud tells the app when the files in the folder change. That is the
    /// signal other iCloud apps go by, so the folder is read again at once.
    private var query: NSMetadataQuery?
    private var queryWatchers: [NSObjectProtocol] = []

    private func watchICloud(_ url: URL) {
        query?.stop()
        queryWatchers.forEach { NotificationCenter.default.removeObserver($0) }
        queryWatchers = []
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope, NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope]
        q.predicate = NSPredicate(format: "%K BEGINSWITH %@", NSMetadataItemPathKey, url.path)
        q.notificationBatchingInterval = 1
        for name in [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            queryWatchers.append(NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.store?.lookAgain() }
            })
        }
        q.start()
        query = q
    }

    private func keepFetching(_ url: URL) {
        watchICloud(url)
        nudge?.cancel()
        guard url.path.contains("Mobile Documents") || url.path.contains("CloudDocs") || scoped != nil else { return }
        nudge = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                let waiting = await Task.detached { Downloader.missing(in: url) }.value
                for file in waiting { try? FileManager.default.startDownloadingUbiquitousItem(at: file) }
                // Always looked at again, so a note changed on another device shows without waiting.
                self?.store?.lookAgain()
            }
        }
    }

    /// Pull to refresh. An app can't force iCloud to move files, only ask: this
    /// asks for every file that hasn't arrived, prods the ones that haven't
    /// gone up, waits a little, then reads the folder again and says what is
    /// still on its way.
    func refresh() async {
        guard let store, let nav else { return }
        let root = URL(fileURLWithPath: store.root)
        let isCloud = root.path.contains("Mobile Documents") || root.path.contains("CloudDocs") || scoped != nil
        guard isCloud else { store.reload(); nav.say("Notes reloaded"); return }
        let seen = await Task.detached { Downloader.survey(root) }.value
        guard seen.cloud || seen.cloudFiles > 0 else {
            store.reload()
            nav.say("This folder isn't in iCloud Drive, so nothing syncs. See Settings.")
            return
        }
        var down = await Task.detached { Downloader.missing(in: root) }.value
        var up = await Task.detached { Downloader.pendingUploads(in: root) }.value
        for file in down { try? FileManager.default.startDownloadingUbiquitousItem(at: file) }
        await Task.detached { Downloader.prod(up) }.value
        var tries = 0
        while (!down.isEmpty || !up.isEmpty), tries < 12, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            down = await Task.detached { Downloader.missing(in: root) }.value
            up = await Task.detached { Downloader.pendingUploads(in: root) }.value
            tries += 1
        }
        store.reload()
        if down.isEmpty, up.isEmpty {
            nav.say("Notes are up to date with iCloud")
        } else {
            var parts: [String] = []
            if !down.isEmpty { parts.append("\(down.count) still to come down") }
            if !up.isEmpty { parts.append("\(up.count) still to go up") }
            nav.say("iCloud is still working: " + parts.joined(separator: ", "))
        }
    }

    private func open(path: String, name: String) {
        keepFetching(URL(fileURLWithPath: path))
        let store = NoteStore(root: path)
        self.store = store
        nav = Nav(store: store)
        folderName = name
        stage = .ready
        if let nav { LaunchScreen.show(store: store, nav: nav) }
    }
}

/// Asks iCloud for the files in a folder that aren't on this device yet, and
/// waits (a while, not forever) until they are.
enum Downloader {
    private struct Wanted { var url: URL }

    static func missing(in folder: URL) -> [URL] {
        var found: [URL] = []
        let keys: [URLResourceKey] = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isDirectoryKey]
        // Hidden files are kept in: an undownloaded file may show as ".name.icloud".
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else { return [] }
        for case let url as URL in walk {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = String(name.dropFirst().dropLast(7))
                found.append(url.deletingLastPathComponent().appendingPathComponent(real))
                continue
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isUbiquitousItem == true,
                  values.isDirectory != true else { continue }
            if let status = values.ubiquitousItemDownloadingStatus, status != .current { found.append(url) }
        }
        return found
    }

    struct Survey {
        var cloud: Bool
        var total = 0, cloudFiles = 0, down = 0, up = 0
        /// Where in the folder the files still to go up are.
        var upNames: [String] = []
    }

    /// What this device knows about a folder: whether iCloud Drive holds it, how
    /// many of its files are iCloud's, and how many are still on their way.
    static func survey(_ folder: URL) -> Survey {
        let isCloud = (try? folder.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) ?? false
        var result = Survey(cloud: isCloud)
        let keys: [URLResourceKey] = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemDownloadingStatusKey, .isDirectoryKey]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else { return result }
        for case let url as URL in walk {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") { result.total += 1; result.cloudFiles += 1; result.down += 1; continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory != true else { continue }
            result.total += 1
            if values.isUbiquitousItem == true {
                result.cloudFiles += 1
                if values.ubiquitousItemIsUploaded == false {
                    result.up += 1
                    if result.upNames.count < 8 { result.upNames.append(String(url.path.dropFirst(folder.path.count + 1))) }
                }
                if let status = values.ubiquitousItemDownloadingStatus, status != .current { result.down += 1 }
            }
        }
        return result
    }

    /// Files here that iCloud hasn't finished sending up.
    static func pendingUploads(in folder: URL) -> [URL] {
        var found: [URL] = []
        let keys: [URLResourceKey] = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .isDirectoryKey]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else { return [] }
        for case let url as URL in walk {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isUbiquitousItem == true,
                  values.isDirectory != true else { continue }
            if values.ubiquitousItemIsUploaded == false { found.append(url) }
        }
        return found
    }

    /// A coordinated look at each file, which is the nearest an app gets to
    /// asking iCloud to send it now.
    static func prod(_ files: [URL]) {
        for file in files {
            var blocked: NSError?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &blocked) { _ in }
        }
    }

    static func fetchAll(in folder: URL, progress: @escaping @MainActor (Int, Int) -> Void) async {
        let start = await Task.detached { missing(in: folder) }.value
        guard !start.isEmpty else { return }
        for url in start { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
        let total = start.count
        // Stops waiting once nothing has arrived for half a minute (the rest
        // goes on arriving after the notes open), or after ten minutes.
        let until = Date().addingTimeInterval(600)
        var best = total, lastGain = Date()
        while Date() < until, !Task.isCancelled {
            let left = await Task.detached { missing(in: folder) }.value.count
            await progress(max(total - left, 0), total)
            if left == 0 { return }
            if left < best { best = left; lastGain = Date() }
            else if Date().timeIntervalSince(lastGain) > 30 { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
