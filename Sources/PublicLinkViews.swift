import AppKit
import SwiftUI

/// In the share panel: publish the note as a web page, copy its link, update it
/// or stop sharing.
struct PublicLinkSection: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @AppStorage(WebShare.themeKey) private var pageTheme = "auto"
    @State private var withSubNotes = false
    @State private var useCode = false
    @State private var password = ""
    @State private var working = false
    @State private var setup = WebShare.saved

    var body: some View {
        let page = store.pages[path]
        VStack(alignment: .leading, spacing: 10) {
            Text("Public link").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
            if setup == nil {
                Text("Add the setup code from Share/deploy.sh in Settings to share notes by link.")
                    .font(.system(size: 12)).foregroundStyle(palette.secondary)
            } else if let page, let link = store.linkFor(page) {
                Text(link.absoluteString).font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.text)
                    .textSelection(.enabled).lineLimit(2)
                Text(page.sharedProtected ? "Locked with a password. Anyone with the link and the password can read it."
                     : "Anyone with the link can read it. It is not listed anywhere.")
                    .font(.system(size: 12)).foregroundStyle(palette.secondary)
                if !store.subPages(of: path).isEmpty { Toggle("Include sub-notes", isOn: $withSubNotes).foregroundStyle(palette.text) }
                if page.sharedProtected {
                    SecureField("Password, to update", text: $password).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Button("Copy Link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link.absoluteString, forType: .string)
                        window.notice = Notice(text: "Link copied")
                    }
                    Button("Update") { publish() }.disabled(working || (page.sharedProtected && password.isEmpty))
                    Spacer()
                    Button("Stop Sharing", role: .destructive) { stop() }.disabled(working)
                }
                if working { ProgressView().controlSize(.small) }
            } else {
                if !store.subPages(of: path).isEmpty { Toggle("Include sub-notes", isOn: $withSubNotes).foregroundStyle(palette.text) }
                Picker("Opens", selection: $pageTheme) {
                    Text("Match viewer").tag("auto"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }
                Toggle("Lock it with a password", isOn: $useCode).foregroundStyle(palette.text)
                if useCode { SecureField("Password", text: $password).textFieldStyle(.roundedBorder) }
                HStack {
                    Text(useCode ? "The page is scrambled here; the server never sees the words." : "")
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    Spacer()
                    Button("Create Link") { publish() }.disabled(working || (useCode && password.isEmpty))
                        .buttonStyle(.borderedProminent)
                }
                if working { ProgressView().controlSize(.small) }
            }
        }
        .disabled(page?.locked == true && page?.open != true)
    }

    private func publish() {
        working = true
        let wasProtected = store.pages[path]?.sharedProtected == true
        Task {
            do {
                let secret = wasProtected || useCode ? password : nil
                let link = try await store.publishLink(path, includeSubNotes: withSubNotes, password: secret)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link.absoluteString, forType: .string)
                window.notice = Notice(text: "Link copied")
                password = ""
            } catch {
                window.notice = Notice(text: error.localizedDescription)
            }
            working = false
        }
    }

    private func stop() {
        working = true
        Task {
            do {
                try await store.stopSharing(path)
                window.notice = Notice(text: "No longer shared")
            } catch {
                window.notice = Notice(text: error.localizedDescription)
            }
            working = false
        }
    }
}
