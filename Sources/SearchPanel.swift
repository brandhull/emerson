import SwiftUI

/// The card that floats over a window, with the rest dimmed behind it.
struct PanelCard<Content: View>: View {
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    var width: CGFloat = 540
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.25).onTapGesture { window.panel = nil }
            VStack(spacing: 0) { content }
                .frame(width: width)
                // The shadows are the card's alone, not each thing on it: a
                // close one for its edge and a wide soft one to lift it.
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.panel)
                    .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
                    .shadow(color: .black.opacity(0.32), radius: 32, y: 16))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
                .padding(.top, 80)
        }
    }
}

/// Command-F: every note that holds the words typed, with the lines they
/// are on. Opened from a folder, it stays inside that folder.
struct SearchPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    @State var scope: String?
    @State private var query = ""
    @State private var selection = 0
    @State private var hits: [SearchHit] = []
    @State private var folders: [Folder] = []   // matching by name, ahead of the notes
    @State private var total = 0
    @State private var restingPointer = NSEvent.mouseLocation
    @FocusState private var focused: Bool

    private var scopeName: String? { scope.map { ($0 as NSString).lastPathComponent } }

    var body: some View {
        PanelCard(palette: palette, width: 640) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                if let scopeName { chip(scopeName) }
                TextField(scopeName.map { "Search \($0)" } ?? "Search all notes", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .foregroundStyle(palette.text)
                    .focused($focused)
                    .onSubmit { open() }
                    .onKeyPress(.downArrow) { selection = min(selection + 1, max(folders.count + hits.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
                    .onKeyPress(.escape) { window.panel = nil; return .handled }
                    // Delete in an empty field widens the search to everything.
                    .onKeyPress(.delete) {
                        guard query.isEmpty, scope != nil else { return .ignored }
                        scope = nil
                        return .handled
                    }
                Button { window.panel = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close search")
            }
            .padding(.horizontal, 18).frame(height: 54)
            Rectangle().fill(palette.border).frame(height: 0.5)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if hits.isEmpty && folders.isEmpty {
                            Text("Nothing found.").font(.system(size: 13)).foregroundStyle(palette.secondary).padding(14)
                        }
                        // Rows are known by their note, never by position, or a
                        // new result can keep showing the old one's words.
                        ForEach(Array(folders.enumerated()), id: \.element.id) { i, folder in
                            folderRow(folder, index: i)
                        }
                        ForEach(Array(hits.enumerated()), id: \.element.id) { i, hit in
                            row(hit, index: folders.count + i)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selection) { _, new in
                    if folders.indices.contains(new) { scroll.scrollTo(folders[new].id) }
                    else if hits.indices.contains(new - folders.count) { scroll.scrollTo(hits[new - folders.count].id) }
                }
                // A new list starts at its top.
                .onChange(of: hits) { if let first = hits.first { scroll.scrollTo(first.id, anchor: .top) } }
            }
            .frame(height: 420)
            Rectangle().fill(palette.border).frame(height: 0.5)
            HStack {
                Text(summary)
                Spacer()
                Text("↩ open     ⌘↩ open in new tab")
            }
            .font(.system(size: 11)).foregroundStyle(palette.secondary)
            .padding(.horizontal, 18).frame(height: 28)
        }
        .background(
            Button("") { open(newTab: true) }.keyboardShortcut(.return, modifiers: .command).opacity(0)
        )
        .onChange(of: query) { run() }
        .onChange(of: scope) { run() }
        .onAppear {
            run()
            DispatchQueue.main.async { focused = true }
        }
    }

    private var summary: String {
        let notes = total == 1 ? "1 note" : "\(total) notes"
        return total > hits.count ? "\(notes), showing \(hits.count)" : notes
    }

    private func run() {
        (hits, total) = store.index.search(query, in: scope)
        // Folders are found from everywhere, not from inside one.
        folders = scope == nil ? store.matchingFolders(query) : []
        selection = 0
    }

    private func open(newTab: Bool = false) {
        if folders.indices.contains(selection) {
            window.open(folders[selection].path, newTab: newTab)
            window.panel = nil
        } else if hits.indices.contains(selection - folders.count) {
            pick(hits[selection - folders.count], newTab: newTab)
        }
    }

    private func pick(_ hit: SearchHit, newTab: Bool) {
        // A result showing matched lines lands on the first of them.
        window.open(hit.path, newTab: newTab, finding: hit.lines.isEmpty ? [] : SearchIndex.words(query))
        window.panel = nil
    }

    private func chip(_ name: String) -> some View {
        Button { scope = nil } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                Text(name).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.text)
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.accent.opacity(0.22)))
        }
        .buttonStyle(.plain)
        .help("Search all notes instead")
        .accessibilityLabel("Searching \(name). Search all notes instead")
    }

    private func marked(_ text: String) -> AttributedString {
        AttributedString(text).marking(SearchIndex.words(query), with: palette.accent.opacity(0.35))
    }

    private func folderRow(_ folder: Folder, index: Int) -> some View {
        Button {
            window.open(folder.path, newTab: NSEvent.modifierFlags.contains(.command))
            window.panel = nil
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "folder").font(.system(size: 15)).foregroundStyle(palette.secondary)
                    .frame(width: 28, height: 36)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.thumb))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(marked(folder.name)).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.text)
                        Text(store.folderContext(of: folder)).font(.system(size: 12)).foregroundStyle(palette.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(index == selection ? palette.accent.opacity(0.18) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            if case .active = phase, NSEvent.mouseLocation != restingPointer { selection = index }
        }
    }

    private func row(_ hit: SearchHit, index: Int) -> some View {
        Button {
            pick(hit, newTab: NSEvent.modifierFlags.contains(.command))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Thumbnail(palette: palette)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(marked(hit.title)).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.text)
                        Text(hit.context).font(.system(size: 12)).foregroundStyle(palette.secondary)
                    }
                    ForEach(Array(hit.lines.enumerated()), id: \.offset) { _, line in
                        Text(marked(line)).font(.system(size: 12)).foregroundStyle(palette.text.opacity(0.7))
                    }
                    if hit.more > 0 {
                        Text("+\(hit.more) more \(hit.more == 1 ? "line" : "lines")")
                            .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(index == selection ? palette.accent.opacity(0.18) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            if case .active = phase, NSEvent.mouseLocation != restingPointer { selection = index }
        }
    }
}

/// Asks what to call a new note, then makes it.
struct NewNotePanel: View {
    @EnvironmentObject var window: WindowModel
    @EnvironmentObject var store: NoteStore
    let palette: Palette
    /// Where the note goes and what it starts from, both open to change.
    @State private var folder: String
    @State private var template: String?
    @State private var title = ""
    @FocusState private var focused: Bool

    init(palette: Palette, folder: String, template: String?) {
        self.palette = palette
        _folder = State(initialValue: folder)
        _template = State(initialValue: template)
    }

    /// Whether this is a template being added, which starts empty and stays put.
    private var addingTemplate: Bool { folder == store.templatesFolder || store.isTemplate(folder) }

    var body: some View {
        PanelCard(palette: palette, width: 440) {
            PanelHeading(title: addingTemplate ? "New template" : "New note", palette: palette)
            VStack(alignment: .leading, spacing: 18) {
                // Left empty, a note from a template takes the template's name.
                TextField(template.flatMap { store.pages[$0]?.title } ?? "Title", text: $title)
                    .modifier(PanelField(palette: palette, focused: focused))
                    .focused($focused)
                    .onSubmit { add() }
                    .onKeyPress(.escape) { window.panel = nil; return .handled }
                HStack(alignment: .bottom, spacing: 12) {
                    if !addingTemplate {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                            GridRow {
                                Text("Folder").fixedSize()
                                PanelPopUp(name: "Folder",
                                           options: store.noteFolders.map { (value: $0.path, title: $0.name) },
                                           selection: $folder, palette: palette)
                                    .frame(width: 210)
                            }
                            if !store.templates.isEmpty {
                                GridRow {
                                    Text("Template").fixedSize()
                                    PanelPopUp(name: "Template",
                                               options: [(value: String?.none, title: "None")]
                                                   + store.templates.map { (value: String?.some($0.path), title: $0.title) },
                                               selection: $template, palette: palette)
                                        .frame(width: 210)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Button("Add Note") { add() }.buttonStyle(PanelButtonStyle(palette: palette)).fixedSize()
                }
                .font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 22).padding(.bottom, 22)
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func add() {
        window.panel = nil
        window.addNote(title, in: folder, from: addingTemplate ? nil : template)
    }
}
