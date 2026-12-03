import SwiftUI

/// Asks for a passphrase to make a note private.
struct LockPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @State private var first = ""
    @State private var second = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        let title = store.pages[path]?.title ?? ""
        PanelCard(palette: palette, width: 460) {
            PanelHeading(title: "Make “\(title)” private", palette: palette)
            VStack(alignment: .leading, spacing: 14) {
                Text("Its words are locked with a passphrase. Its title, and the fact that it is locked, stay visible.")
                    .font(.system(size: 13)).foregroundStyle(palette.secondary)
                SecureField("Passphrase", text: $first)
                    .modifier(PanelField(palette: palette, focused: focused))
                    .focused($focused)
                SecureField("Again", text: $second)
                    .modifier(PanelField(palette: palette, focused: false))
                    .onSubmit { done() }
                Text("Emerson doesn't keep the passphrase. If it is forgotten, the words can't be got back.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.text.opacity(0.8))
                HStack(spacing: 12) {
                    Text(problem ?? "").font(.system(size: 12)).foregroundStyle(.red)
                    Spacer(minLength: 0)
                    Button("Lock") { done() }.buttonStyle(PanelButtonStyle(palette: palette))
                        .disabled(first.isEmpty || second.isEmpty)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 22)
        }
        .onChange(of: first) { problem = nil }
        .onChange(of: second) { problem = nil }
        .onKeyPress(.escape) { window.panel = nil; return .handled }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func done() {
        guard first == second else { return problem = "The two don't match." }
        window.lock(path, passphrase: first)
    }
}

/// Asks for the passphrase of a private note.
struct UnlockPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @State private var phrase = ""
    @State private var problem: String?
    @State private var working = false
    @FocusState private var focused: Bool

    var body: some View {
        let title = store.pages[path]?.title ?? ""
        PanelCard(palette: palette, width: 420) {
            PanelHeading(title: "Unlock “\(title)”", palette: palette)
            VStack(alignment: .leading, spacing: 18) {
                SecureField("Passphrase", text: $phrase)
                    .modifier(PanelField(palette: palette, focused: focused))
                    .focused($focused)
                    .onSubmit { done() }
                    .onKeyPress(.escape) { window.panel = nil; return .handled }
                HStack(spacing: 12) {
                    Text(problem ?? "").font(.system(size: 12)).foregroundStyle(.red)
                    Spacer(minLength: 0)
                    Button("Unlock") { done() }.buttonStyle(PanelButtonStyle(palette: palette))
                        .disabled(phrase.isEmpty || working)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 22)
        }
        .onChange(of: phrase) { problem = nil }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func done() {
        working = true
        // Working the key out takes a moment, so it is done off the main thread.
        let path = path, phrase = phrase
        Task {
            do {
                try await Task.detached { try Vault.unlock(try String(contentsOfFile: path, encoding: .utf8), passphrase: phrase) }.value
                window.didUnlock(path)
            } catch {
                problem = error.localizedDescription
                working = false
            }
        }
    }
}

/// Shown in place of a private note's words.
struct LockedNote: View {
    @EnvironmentObject var window: WindowModel
    let path: String
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("This note is locked.", systemImage: "lock")
                .font(.system(size: palette.size + 1, weight: .semibold)).foregroundStyle(palette.text)
            Text("Its words are encrypted. Unlock it with its passphrase to read or change it.")
                .font(.system(size: palette.size)).foregroundStyle(palette.secondary)
            PillButton(title: "Unlock…", symbol: "lock.open", palette: palette) { window.showUnlock(path) }
        }
        .padding(.top, 20)
    }
}
