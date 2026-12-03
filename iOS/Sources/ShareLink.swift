import SwiftUI

/// A note's public web link: create it, copy it, update it or take it down.
struct ShareLinkSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    @AppStorage(WebShare.themeKey) private var pageTheme = "auto"
    @State private var withSubNotes = false
    @State private var useCode = false
    @State private var password = ""
    @State private var working = false

    var body: some View {
        let page = store.pages[path]
        SheetFrame(title: "Public Link", confirm: nil) {
            if WebShare.saved == nil {
                Section { Text("Add the setup code from Share/deploy.sh in Settings first.").foregroundStyle(look.palette.secondary) }
            } else if let page, let link = store.linkFor(page) {
                Section {
                    Text(link.absoluteString).font(.footnote.monospaced()).textSelection(.enabled)
                    ShareLink(item: link) { Label("Share the Link…", systemImage: "square.and.arrow.up") }
                    Button("Copy Link", systemImage: "doc.on.doc") { UIPasteboard.general.string = link.absoluteString; nav.say("Link copied") }
                } footer: {
                    Text(page.sharedProtected ? "Locked with a password. Anyone with the link and the password can read it."
                         : "Anyone with the link can read it. It is not listed anywhere.")
                }
                Section {
                    if !store.subPages(of: path).isEmpty { Toggle("Include sub-notes", isOn: $withSubNotes) }
                    if page.sharedProtected { SecureField("Password, to update", text: $password) }
                    Button("Update the Page") { publish() }.disabled(working || (page.sharedProtected && password.isEmpty))
                    Button("Stop Sharing", role: .destructive) { stop() }.disabled(working)
                }
            } else {
                Section {
                    if !store.subPages(of: path).isEmpty { Toggle("Include sub-notes", isOn: $withSubNotes) }
                    Picker("Opens", selection: $pageTheme) {
                        Text("Match viewer").tag("auto"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    }
                    Toggle("Lock it with a password", isOn: $useCode)
                    if useCode { SecureField("Password", text: $password) }
                } footer: {
                    Text(useCode ? "The page is scrambled here; the server never sees the words. Choose one you will remember: it can't be recovered."
                         : "Anyone with the link can read it. It is not listed anywhere.")
                }
                Section {
                    Button("Create Link") { publish() }.disabled(working || (useCode && password.isEmpty))
                }
            }
            if working { Section { ProgressView() } }
        }
        .presentationDetents([.medium, .large])
        .disabled(page?.locked == true && page?.open != true)
    }

    private func publish() {
        working = true
        let protectedBefore = store.pages[path]?.sharedProtected == true
        Task {
            do {
                let link = try await store.publishLink(path, includeSubNotes: withSubNotes,
                                                       password: protectedBefore || useCode ? password : nil)
                UIPasteboard.general.string = link.absoluteString
                nav.say("Link copied")
                password = ""
            } catch {
                nav.say(error.localizedDescription)
            }
            working = false
        }
    }

    private func stop() {
        working = true
        Task {
            do {
                try await store.stopSharing(path)
                nav.say("No longer shared")
            } catch {
                nav.say(error.localizedDescription)
            }
            working = false
        }
    }
}
