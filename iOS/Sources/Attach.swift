import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Adds pictures from the photo library, or any files, to the note being edited
/// (or to its end if it isn't being edited).
struct AttachSheet: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) private var dismiss
    let path: String
    let pictures: Bool
    @State private var picked: [PhotosPickerItem] = []
    @State private var choosing = false
    @State private var working = false

    var body: some View {
        SheetFrame(title: pictures ? "Add a Picture" : "Attach a File", confirm: nil) {
            Section {
                PhotosPicker(selection: $picked, maxSelectionCount: 8, matching: .images) {
                    Label("Photo Library", systemImage: "photo")
                }
                Button { choosing = true } label: {
                    Label(pictures ? "Choose a Picture File" : "Choose Files", systemImage: "folder")
                }
            } footer: {
                if working { Text("Adding…") }
                else { Text("A copy is kept with the note, so it moves with it.") }
            }
        }
        .presentationDetents([.medium])
        .onChange(of: picked) {
            working = true
            Task {
                var rows: [String] = []
                for (i, item) in picked.enumerated() {
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.85) else { continue }
                    if let row = try? Attachments.keep(jpeg, named: "Picture \(Day.today) \(i + 1).jpg", for: path) { rows.append(row) }
                }
                add(rows)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: pictures ? [.image] : [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            working = true
            var rows: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { rows.append(try Attachments.keep(url, for: path, linking: false)) }
                catch { nav.say(error.localizedDescription) }
            }
            add(rows)
        }
    }

    private func add(_ rows: [String]) {
        guard !rows.isEmpty else { working = false; return }
        // Into the editor at the cursor if one is open on this note; else at the end.
        if let editor = EditorController.current, editor.path == path, nav.editing {
            editor.insert(rows: rows)
        } else {
            nav.attempt { try store.append(rows, to: path) }
        }
        nav.say(rows.count == 1 ? "Added" : "Added \(rows.count)")
        dismiss()
    }
}
