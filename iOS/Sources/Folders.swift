import SwiftUI

/// A name for a new folder.
struct NewFolderSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let parent: String
    @State private var place = ""
    @State private var name = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        SheetFrame(title: "New Folder", confirm: "Create", ready: !name.trimmingCharacters(in: .whitespaces).isEmpty, action: done) {
            Section {
                TextField("Name", text: $name).focused($focused).submitLabel(.done).onSubmit(done)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            Section {
                Picker("Place in", selection: $place) {
                    ForEach(store.noteFolders, id: \.path) { Text($0.name).tag($0.path) }
                }
            }
        }
        .presentationDetents([.medium])
        .onChange(of: name) { problem = nil }
        .onAppear { place = parent }
        .typesFirst($focused)
    }

    private func done() {
        do {
            try store.newFolder(name, in: place.isEmpty ? parent : place)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct RenameFolderSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var name = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        SheetFrame(title: "Rename Folder", confirm: "Rename", ready: !name.trimmingCharacters(in: .whitespaces).isEmpty, action: done) {
            Section {
                TextField("Name", text: $name).focused($focused).submitLabel(.done).onSubmit(done)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
                else { Text("Links to its notes follow, and so does its Tasks note.") }
            }
        }
        .presentationDetents([.medium])
        .onAppear { name = (path as NSString).lastPathComponent }
        .onChange(of: name) { problem = nil }
        .typesFirst($focused)
    }

    private func done() {
        do {
            let records = try store.renameFolder(path, to: name)
            nav.say("Renamed the folder") {
                nav.attempt { for record in records.reversed() { try store.undoMove(record) } }
            }
            dismiss()
        } catch MoveError.alreadyThere {
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Asks before a folder goes to Recently Deleted.
struct DeleteFolderSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String

    var body: some View {
        let name = (path as NSString).lastPathComponent
        let count = store.noteCount(in: path)
        SheetFrame(title: "Delete Folder", confirm: "Delete", action: done) {
            Section {
                Text(count == 0 ? "Delete “\(name)”?"
                     : "Delete “\(name)” and the \(count == 1 ? "1 note" : "\(count) notes") in it?")
            } footer: {
                Text("It goes to Recently Deleted, where you can bring it back.")
            }
        }
        .presentationDetents([.medium])
    }

    private func done() {
        let name = (path as NSString).lastPathComponent
        do {
            let record = try store.deleteFolder(path)
            nav.say("Deleted “\(name)”") { nav.attempt { _ = try store.undoDelete(record) } }
            dismiss()
            // Leaves the folder if it was open.
        } catch {
            nav.say(error.localizedDescription)
            dismiss()
        }
    }
}

/// What can be done with a folder.
struct FolderMenu: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var nav: Nav
    let path: String

    var body: some View {
        Button("New Note Here", systemImage: "plus") { nav.sheet = .newNote(folder: path, template: nil) }
        Button("New Folder Here…", systemImage: "folder.badge.plus") { nav.sheet = .newFolder(in: path) }
        if !Library.isFixed(path, root: store.root) {
            Button("Copy Link to Folder", systemImage: "link") {
                nav.attempt {
                    let id = try Library.ensureFolderID(path)
                    UIPasteboard.general.string = BlockLinks.folderLink(id: id, name: (path as NSString).lastPathComponent)
                    nav.say("Link copied")
                }
            }
            Button("Rename…", systemImage: "pencil") { nav.sheet = .renameFolder(path) }
            Button("Delete…", systemImage: "trash", role: .destructive) { nav.sheet = .deleteFolder(path) }
        }
    }
}
