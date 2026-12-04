import SwiftUI

/// Notes and folders waiting in Recently Deleted: bring one back, or delete it for good.
struct DeletedSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    @State private var asking: Deleted?
    @State private var askingAll = false

    var body: some View {
        SheetFrame(title: "Recently Deleted", confirm: nil) {
            if store.deleted.isEmpty {
                Text("Nothing here. Deleted notes and folders wait here until you remove them for good.")
                    .foregroundStyle(look.palette.secondary)
            }
            ForEach(store.deleted) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: entry.isFolder ? "folder" : "doc.text").foregroundStyle(look.palette.accent)
                        Text(entry.title).font(Typo.body.weight(.semibold))
                    }
                    Text("\(Day.string(entry.date)) · from \(entry.original.components(separatedBy: "/").dropLast().joined(separator: " › ").isEmpty ? "the top level" : entry.original.components(separatedBy: "/").dropLast().joined(separator: " › "))")
                        .font(Typo.footnote).foregroundStyle(look.palette.secondary)
                }
                .swipeActions(edge: .leading) {
                    Button("Restore") { restore(entry) }.tint(look.palette.accent)
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", role: .destructive) { asking = entry }.tint(.red)
                }
                .contextMenu {
                    Button("Restore", systemImage: "arrow.uturn.backward") { restore(entry) }
                    Button("Delete Permanently…", systemImage: "trash", role: .destructive) { asking = entry }
                }
            }
            if !store.deleted.isEmpty {
                Section {
                    Button("Delete All…", role: .destructive) { askingAll = true }
                        .frame(maxWidth: .infinity, alignment: .center)
                } footer: { Text("Swipe a row right to restore it, or left to delete it for good.") }
            }
        }
        .confirmationDialog("Delete it for good?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { entry in
            Button("Delete “\(entry.title)” Permanently", role: .destructive) { forget(entry) }
        } message: { _ in Text("This can't be undone.") }
        .confirmationDialog("Delete everything here for good?", isPresented: $askingAll, titleVisibility: .visible) {
            Button("Delete All \(store.deleted.count) Permanently", role: .destructive) { forgetAll() }
        } message: { Text("This can't be undone.") }
    }

    private func forgetAll() {
        let all = store.deleted
        nav.attempt {
            for entry in all {
                try FileManager.default.removeItem(atPath: Library.bin(store.root) + "/" + entry.id)
            }
            store.reload()
        }
        dismiss()
    }

    private func restore(_ entry: Deleted) {
        do {
            let path = try store.restore(entry)
            nav.say("Restored “\(entry.title)”")
            if !entry.isFolder, store.pages[path] != nil { nav.open(.note(path)) }
            if store.deleted.isEmpty { dismiss() }
        } catch {
            nav.say(error.localizedDescription)
        }
    }

    /// There is no Trash to move it to here, so it is removed outright.
    private func forget(_ entry: Deleted) {
        nav.attempt {
            try FileManager.default.removeItem(atPath: Library.bin(store.root) + "/" + entry.id)
            store.reload()
        }
    }
}

/// Earlier versions of a note kept on this device: read one, and put it back.
struct VersionsSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var versions: [(date: Date, body: String)] = []
    @State private var open: Int?

    var body: some View {
        SheetFrame(title: "Earlier Versions", confirm: nil) {
            if versions.isEmpty {
                Text("No earlier versions yet. This device keeps a version each time it sees the note change, for up to 60 days. Another device keeps its own.")
                    .foregroundStyle(look.palette.secondary)
            }
            ForEach(Array(versions.enumerated()), id: \.offset) { i, version in
                DisclosureGroup(isExpanded: Binding(get: { open == i }, set: { open = $0 ? i : nil })) {
                    Text(version.body.isEmpty ? "(empty)" : version.body)
                        .font(Typo.subheadline).foregroundStyle(look.palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Put This Version Back") { restore(version.body) }
                        .font(Typo.subheadline.weight(.semibold))
                } label: {
                    Text("\(Day.string(version.date)), \(version.date.formatted(date: .omitted, time: .shortened))")
                        .font(Typo.body)
                }
            }
        }
        .onAppear { versions = store.versions(of: path) }
    }

    private func restore(_ body: String) {
        if nav.attempt({ _ = try store.restoreVersion(body, to: path) }) {
            nav.say("Put the earlier version back")
            dismiss()
        }
    }
}
