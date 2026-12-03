import SwiftUI

/// A panel's title with its close button.
struct PanelHeading: View {
    @EnvironmentObject var window: WindowModel
    let title: String
    let palette: Palette

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.text).lineLimit(1)
            Spacer(minLength: 0)
            Button { window.panel = nil } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                    .foregroundStyle(palette.secondary.opacity(0.8))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
        }
        .padding(.leading, 22).padding(.trailing, 18).frame(height: 58)
    }
}

/// How tall a panel's name box, pop-ups and buttons all are.
let panelControlHeight: CGFloat = 38

/// The box a name is typed in: roomy, and outlined while it has the cursor.
struct PanelField: ViewModifier {
    let palette: Palette
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 15))
            .foregroundStyle(palette.text)
            .padding(.horizontal, 13)
            .frame(height: panelControlHeight)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.faint))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(focused ? palette.accent.opacity(0.75) : palette.border, lineWidth: focused ? 1.5 : 1))
    }
}

/// A pop-up drawn to match the name box and the buttons. The Mac's own can't
/// be made any taller.
struct PanelPopUp<Value: Hashable>: View {
    let name: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    let palette: Palette

    var body: some View {
        let chosen = options.first { $0.value == selection }?.title ?? ""
        Menu {
            Picker(name, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                // A long folder path keeps its end, where the folder is named.
                Text(chosen).font(.system(size: 13)).foregroundStyle(palette.text)
                    .lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity)
            .frame(height: panelControlHeight)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.faint))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(name)
        .accessibilityValue(chosen)
    }
}

/// A panel's main button, or with `quiet` the one beside it. Until it can be
/// used it is plainly gray, not a washed-out color.
struct PanelButtonStyle: ButtonStyle {
    let palette: Palette
    var color: Color? = nil     // the theme's accent unless given
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        Face(style: self, configuration: configuration)
    }

    private struct Face: View {
        @Environment(\.isEnabled) private var enabled
        let style: PanelButtonStyle
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            let palette = style.palette
            let raised = enabled && !style.quiet
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(raised ? Color.white : enabled ? palette.text : palette.secondary.opacity(0.7))
                .padding(.horizontal, 18)
                .frame(height: panelControlHeight)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(raised ? style.color ?? palette.accent : palette.faint)
                    .shadow(color: .black.opacity(raised ? 0.22 : 0), radius: 3, y: 1.5))
                .brightness(hovering && enabled ? 0.05 : 0)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Asks for one name. What is wrong with it shows under the field.
private struct NamePanel: View {
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let heading: String
    let action: String
    let submit: (String) throws -> Void
    @State private var name: String
    @State private var problem: String?
    @FocusState private var focused: Bool

    init(palette: Palette, heading: String, action: String, name: String = "",
         submit: @escaping (String) throws -> Void) {
        self.palette = palette
        self.heading = heading
        self.action = action
        self.submit = submit
        _name = State(initialValue: name)
    }

    var body: some View {
        PanelCard(palette: palette, width: 440) {
            PanelHeading(title: heading, palette: palette)
            VStack(alignment: .leading, spacing: 18) {
                TextField("Name", text: $name)
                    .modifier(PanelField(palette: palette, focused: focused))
                    .focused($focused)
                    .onSubmit { done() }
                    .onKeyPress(.escape) { window.panel = nil; return .handled }
                HStack(spacing: 12) {
                    Text(problem ?? "").font(.system(size: 12)).foregroundStyle(.red)
                    Spacer(minLength: 0)
                    Button(action) { done() }.buttonStyle(PanelButtonStyle(palette: palette))
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 22)
        }
        .onChange(of: name) { problem = nil }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func done() {
        do {
            try submit(name)
            window.panel = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct RenamePanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String

    var body: some View {
        let title = store.pages[path]?.title ?? ""
        NamePanel(palette: palette, heading: "Rename “\(title)”", action: "Rename", name: title) {
            try window.rename(path, to: $0)
        }
    }
}

struct RenameFolderPanel: View {
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let folder: String

    var body: some View {
        let name = (folder as NSString).lastPathComponent
        NamePanel(palette: palette, heading: "Rename the folder “\(name)”", action: "Rename", name: name) {
            try window.renameFolder(folder, to: $0)
        }
    }
}

struct NewFolderPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let parent: String

    var body: some View {
        let place = parent == store.root ? "at the top level" : "in \((parent as NSString).lastPathComponent)"
        NamePanel(palette: palette, heading: "New folder \(place)", action: "Add Folder") {
            try window.newFolder($0, in: parent)
        }
    }
}

struct NewSubPagePanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String

    var body: some View {
        NamePanel(palette: palette, heading: "New sub-note of “\(store.pages[path]?.title ?? "")”", action: "Add Sub-note") {
            try window.addSubPage($0, under: path)
        }
    }
}

struct DeleteFolderPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let folder: String

    var body: some View {
        let count = store.noteCount(in: folder)
        PanelCard(palette: palette, width: 440) {
            PanelHeading(title: "Delete “\((folder as NSString).lastPathComponent)”?", palette: palette)
            VStack(alignment: .leading, spacing: 18) {
                Text("The folder and its \(count == 1 ? "1 note" : "\(count) notes"), sub-notes included, move to Recently Deleted. You can restore them.")
                    .font(.system(size: 13)).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { window.panel = nil }
                        .buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
                    Button("Delete Folder") {
                        window.panel = nil
                        window.deleteFolder(folder)
                    }
                    .buttonStyle(PanelButtonStyle(palette: palette, color: .red))
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 22)
        }
    }
}

/// What has been deleted, to put back or hand to the Mac's Trash.
struct DeletedPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette

    var body: some View {
        PanelCard(palette: palette, width: 620) {
            PanelHeading(title: "Recently Deleted", palette: palette)
            Rectangle().fill(palette.border).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if store.deleted.isEmpty {
                        Text("Nothing here.").font(.system(size: 13)).foregroundStyle(palette.secondary).padding(14)
                    }
                    ForEach(store.deleted) { row($0) }
                }
                .padding(8)
            }
            .frame(height: 360)
            Rectangle().fill(palette.border).frame(height: 0.5)
            Text("Items stay here until you move them to the Mac's Trash.")
                .font(.system(size: 11)).foregroundStyle(palette.secondary).frame(height: 28)
        }
    }

    private func detail(_ entry: Deleted) -> String {
        let from = (entry.original as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " › ")
        return "From \(from.isEmpty ? "Notes" : from) · \(entry.date.formatted(date: .abbreviated, time: .shortened))"
    }

    private func row(_ entry: Deleted) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.isFolder ? "folder" : "doc.text").foregroundStyle(palette.accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text)
                Text(detail(entry)).font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Button("Restore") { window.restore(entry) }
                .accessibilityLabel("Restore \(entry.title)")
            Button { window.discard(entry) } label: { Image(systemName: "trash") }
                .help("Move to the Mac's Trash")
                .accessibilityLabel("Move \(entry.title) to the Mac's Trash")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}
