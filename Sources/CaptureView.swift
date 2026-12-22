import SwiftUI

/// The floating quick capture panel: a task with a due date in plain words,
/// or words for a note, with a place to put them.
struct CaptureView: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: CaptureModel
    let close: () -> Void
    let save: () -> Void
    /// The height the panel's window should be.
    let resized: (CGSize) -> Void

    private enum Field { case text, due, title, query }
    @FocusState private var focus: Field?
    @State private var picked = 0

    private var palette: Palette { look.palette(scheme) }
    private var ready: Bool { !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let palette = palette
        VStack(alignment: .leading, spacing: 14) {
            header(palette)
            if model.mode == .task { taskFields(palette) } else { noteFields(palette) }
            if let error = model.error {
                Text(error).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack(spacing: 10) {
                Text("⌘↩ to save   esc to close").font(.system(size: 11)).foregroundStyle(palette.secondary)
                Spacer()
                Button("Save", action: save)
                    .buttonStyle(PanelButtonStyle(palette: palette))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!ready)
            }
        }
        .padding(18)
        .frame(width: 520)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .padding(8)
        // The window is sized from here. Letting SwiftUI size it itself
        // (`sizingOptions`) looped in layout until the app crashed.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGSize.self, of: { $0.size }, action: resized)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: model.opened) { focusText() }
        .onAppear { focusText() }
        .onChange(of: model.text) { model.error = nil }
        .onChange(of: model.due) { model.error = nil }
    }

    private func focusText() { DispatchQueue.main.async { focus = .text } }

    // MARK: Parts

    private func header(_ palette: Palette) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "leaf").foregroundStyle(palette.accent)
            HStack(spacing: 2) {
                ForEach([CaptureModel.Mode.task, .note], id: \.self) { mode in
                    Button { model.mode = mode; focusText() } label: {
                        Text(mode.rawValue).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(model.mode == mode ? palette.text : palette.secondary)
                            .padding(.horizontal, 14).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(model.mode == mode ? palette.faint : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(palette.secondary.opacity(0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    private func taskFields(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("What needs doing?", text: $model.text)
                .modifier(PanelField(palette: palette, focused: focus == .text))
                .focused($focus, equals: .text)
                .onSubmit { if ready { save() } }
            HStack(spacing: 10) {
                Text("Due").font(.system(size: 13)).foregroundStyle(palette.secondary)
                TextField("today — or fri, tomorrow, next monday, dec 15, in 3 days", text: $model.due)
                    .modifier(PanelField(palette: palette, focused: focus == .due))
                    .focused($focus, equals: .due)
                    .onSubmit { if ready { save() } }
            }
            dueReading(palette)
        }
    }

    /// What the words typed in the due box come to.
    private func dueReading(_ palette: Palette) -> some View {
        let words = model.due.trimmingCharacters(in: .whitespaces)
        let day = model.dueDay
        return Group {
            if let day {
                Text("Goes in the note for \(Day.format(day, "EEEE, MMMM d"))" + (words.isEmpty ? " (today)" : ""))
                    .foregroundStyle(palette.secondary)
            } else {
                Text("I don’t know that date yet").foregroundStyle(.red)
            }
        }
        .font(.system(size: 12))
    }

    private func noteFields(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.text)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 15))
                    .foregroundStyle(palette.text)
                    .focused($focus, equals: .text)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                if model.text.isEmpty {
                    Text("Type or paste anything").font(.system(size: 15))
                        .foregroundStyle(palette.secondary.opacity(0.75))
                        .padding(.horizontal, 13).padding(.vertical, 6).allowsHitTesting(false)
                }
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.faint))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(focus == .text ? palette.accent.opacity(0.75) : palette.border, lineWidth: focus == .text ? 1.5 : 1))

            destinationRow(palette)
            if model.choosing { chooser(palette) }
            if model.destination.makesNote {
                TextField("Title (the first line if left empty)", text: $model.title)
                    .modifier(PanelField(palette: palette, focused: focus == .title))
                    .focused($focus, equals: .title)
            } else if !model.choosing {
                Toggle("Add a divider first", isOn: $model.separator)
                    .toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(palette.secondary)
            }
        }
    }

    // MARK: Destination

    private func name(_ destination: CaptureDestination) -> (title: String, detail: String, symbol: String) {
        switch destination {
        case .today: return ("Today’s note", "Added to the end", "sun.max")
        case .inbox: return ("Inbox", "A new note in Inbox", "tray")
        case .note(let path):
            let page = store.pages[path]
            return (page?.title ?? "A note that’s gone", page.map { store.context(of: $0) } ?? "", "doc.text")
        case .folder(let path):
            return ((path as NSString).lastPathComponent, "A new note in this folder", "folder")
        }
    }

    private func destinationRow(_ palette: Palette) -> some View {
        let now = name(model.destination)
        return Button {
            model.choosing.toggle()
            if model.choosing { picked = 0; DispatchQueue.main.async { focus = .query } } else { focusText() }
        } label: {
            HStack(spacing: 10) {
                Text("Put it in").font(.system(size: 13)).foregroundStyle(palette.secondary)
                Image(systemName: now.symbol).foregroundStyle(palette.secondary)
                Text(now.title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text).lineLimit(1)
                Text(now.detail).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: model.choosing ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 13).frame(height: panelControlHeight)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.faint))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The places offered: the fixed ones, then matches for what was typed.
    private var choices: [CaptureDestination] {
        let words = model.query.trimmingCharacters(in: .whitespaces)
        var found: [CaptureDestination] = []
        func add(_ d: CaptureDestination) { if !found.contains(d) { found.append(d) } }
        if words.isEmpty {
            if store.dailyEnabled { add(.today) }
            add(.inbox)
            add(model.destination)
            for page in store.recentPages.prefix(4) { add(.note(path: page.path)) }
        } else {
            for folder in store.matchingFolders(words, limit: 4) { add(.folder(path: folder.path)) }
            for hit in store.search(words).titles.prefix(6) { add(.note(path: hit.page.path)) }
            if store.dailyEnabled, "today".hasPrefix(words.lowercased()) { add(.today) }
            if "inbox".hasPrefix(words.lowercased()) { add(.inbox) }
        }
        return found
    }

    private func chooser(_ palette: Palette) -> some View {
        let list = choices
        return VStack(alignment: .leading, spacing: 6) {
            TextField("A note, or a folder for a new note", text: $model.query)
                .modifier(PanelField(palette: palette, focused: focus == .query))
                .focused($focus, equals: .query)
                .onSubmit { if list.indices.contains(picked) { model.remember(list[picked]); focusText() } }
                .onKeyPress(.downArrow) { picked = min(picked + 1, max(list.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { picked = max(picked - 1, 0); return .handled }
                .onChange(of: model.query) { picked = 0 }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, choice in
                    let n = name(choice)
                    Button { model.remember(choice); focusText() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: n.symbol).foregroundStyle(palette.secondary).frame(width: 18)
                            Text(n.title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text)
                            Text(n.detail).font(.system(size: 12)).foregroundStyle(palette.secondary)
                            Spacer(minLength: 0)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(i == picked ? palette.accent.opacity(0.22) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if list.isEmpty {
                    Text("Nothing matches.").font(.system(size: 13)).foregroundStyle(palette.secondary).padding(8)
                }
            }
        }
    }
}
