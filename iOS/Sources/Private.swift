import SwiftUI

/// Asks for a passphrase twice to make a note private.
struct LockSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var first = ""
    @State private var second = ""
    @State private var problem: String?
    @State private var working = false

    var body: some View {
        SheetFrame(title: "Make Private", confirm: "Lock", ready: !first.isEmpty && !second.isEmpty && !working, action: done) {
            Section {
                SecureField("Passphrase", text: $first)
                SecureField("Again", text: $second)
            } footer: {
                Text("Its words are locked with this passphrase; its title stays visible. Emerson doesn't keep the passphrase, so a forgotten one can't be recovered. Each device asks for it again when it opens the note.")
            }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: first) { problem = nil }
        .onChange(of: second) { problem = nil }
    }

    private func done() {
        guard first == second else { return problem = "The two don't match." }
        working = true
        let phrase = first
        // Working the key out takes a moment, so it is done away from the screen.
        Task {
            do {
                try await Task.detached { try await MainActor.run { try store.lock(path, passphrase: phrase) } }.value
                nav.say("The note is private")
                dismiss()
            } catch {
                problem = error.localizedDescription
                working = false
            }
        }
    }
}

/// Asks for the passphrase of a private note.
struct UnlockSheet: View {
    @EnvironmentObject var store: NoteStore
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var phrase = ""
    @State private var problem: String?
    @State private var working = false
    @FocusState private var focused: Bool

    var body: some View {
        SheetFrame(title: "Unlock", confirm: "Unlock", ready: !phrase.isEmpty && !working, action: done) {
            Section {
                SecureField("Passphrase", text: $phrase).focused($focused).onSubmit(done)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
        }
        .presentationDetents([.medium])
        .onChange(of: phrase) { problem = nil }
        .typesFirst($focused)
    }

    private func done() {
        working = true
        let path = path, phrase = phrase
        Task {
            do {
                try await Task.detached { try Vault.unlock(try String(contentsOfFile: path, encoding: .utf8), passphrase: phrase) }.value
                store.reload()
                dismiss()
            } catch {
                problem = error.localizedDescription
                working = false
            }
        }
    }
}

/// Shown in place of a private note's words.
struct LockedCard: View {
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("This note is locked.", systemImage: "lock").font(Typo.headline).foregroundStyle(look.palette.text)
            Text("Its words are encrypted. Unlock it with its passphrase to read or change it. This device asks once each time Emerson is opened.")
                .font(Typo.body).foregroundStyle(look.palette.secondary)
            QuietButton(title: "Unlock…", symbol: "lock.open") { nav.sheet = .unlock(path) }
        }
        .padding(.top, 20)
    }
}
