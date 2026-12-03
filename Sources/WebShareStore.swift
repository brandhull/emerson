import Foundation

extension NoteStore {
    /// Publishes a note as a web page and returns its link. Shared before, it
    /// is replaced at the same address. With a password the page is locked.
    @MainActor
    func publishLink(_ path: String, includeSubNotes: Bool, password: String?) async throws -> URL {
        guard let setup = WebShare.saved else { throw WebShare.Failure.notSetUp }
        guard let page = pages[path], !page.locked || page.open else { throw VaultError.locked }
        func source(_ p: String) -> Export.Source? {
            pages[p].flatMap { $0.locked && !$0.open ? nil : Export.Source(path: $0.path, title: $0.title, body: $0.body) }
        }
        var html = WebPage.html(Export.Source(path: page.path, title: page.title, body: page.body),
                                includeSubNotes: includeSubNotes, picture: { WebShare.picture($0) }, subPage: source,
                                serif: page.shownFont == .serif, theme: WebShare.theme)
        if let password, !password.isEmpty { html = try WebPage.locked(html, title: page.title, password: password,
                                                                        serif: page.shownFont == .serif, theme: WebShare.theme) }
        let id = page.sharedID ?? WebShare.newID()
        try await WebShare.upload(Data(html.utf8), id: id)
        try setShared(path, id: id, protected: password?.isEmpty == false)
        guard let link = WebShare.link(id, setup) else { throw WebShare.Failure.notSetUp }
        return link
    }

    /// Takes the page down and forgets that the note was shared.
    @MainActor
    func stopSharing(_ path: String) async throws {
        guard let id = pages[path]?.sharedID else { return }
        try await WebShare.remove(id: id)
        try setShared(path, id: nil, protected: false)
    }

    /// The link for a note that is shared, if this device is set up to say.
    func linkFor(_ page: Page) -> URL? {
        guard let id = page.sharedID, let setup = WebShare.saved else { return nil }
        return WebShare.link(id, setup)
    }
}

extension WebShare {
    static let themeKey = "shareTheme"
    /// How a shared page first looks to a viewer, as set when sharing.
    static var theme: WebPage.Theme { WebPage.Theme(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "") ?? .auto }
}
