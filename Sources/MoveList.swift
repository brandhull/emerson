import SwiftUI

/// "Move to…": pick a folder, or a page to put this one under.
struct MoveList: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let path: String
    let palette: Palette
    @State private var query = ""
    @State private var selection = 0
    @State private var restingPointer = NSEvent.mouseLocation
    @FocusState private var focused: Bool

    private struct Choice: Identifiable {
        var destination: Destination
        var title: String
        var detail: String
        var id: Destination { destination }
    }

    private func folders(_ folder: Folder, above: [String]) -> [Choice] {
        folder.folders.flatMap { sub in
            [Choice(destination: .folder(sub.path), title: sub.name, detail: above.joined(separator: " › "))]
                + folders(sub, above: above + [sub.name])
        }
    }

    private func choice(_ page: Page) -> Choice {
        Choice(destination: .page(page.path), title: page.title, detail: store.context(of: page))
    }

    /// Moving a folder rather than a note.
    private var movingFolder: Bool { store.pages[path] == nil }

    private var sections: [(title: String, choices: [Choice])] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let all = [Choice(destination: .folder(store.root), title: "Notes", detail: "Top level")]
            + folders(store.tree, above: [])
        if movingFolder {
            let fits = all.filter { choice in
                guard case .folder(let target) = choice.destination else { return false }
                return (try? Library.checkMove(folder: path, into: target, root: store.root)) != nil
                    && (q.isEmpty || choice.title.localizedCaseInsensitiveContains(q))
            }
            return [("Folders", fits)].filter { !$0.1.isEmpty }
        }
        // With nothing typed, recent pages stand in for the whole list.
        let pages = q.isEmpty ? store.recentPages : store.search(q).titles.map(\.page)
        let allowed = { (choice: Choice) in (try? PageMover.check(path, to: choice.destination)) != nil }
        return [
            ("Folders", all.filter { allowed($0) && (q.isEmpty || $0.title.localizedCaseInsensitiveContains(q)) }),
            ("Make it a sub-note of", pages.map(choice).filter(allowed)),
        ].filter { !$0.1.isEmpty }
    }

    var body: some View {
        let sections = sections
        let flat = sections.flatMap(\.choices)
        ZStack(alignment: .top) {
            Color.black.opacity(0.25).onTapGesture { window.panel = nil }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(palette.secondary)
                    TextField("Move “\(store.pages[path]?.title ?? (path as NSString).lastPathComponent)” to…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .foregroundStyle(palette.text)
                        .focused($focused)
                        .onSubmit { if flat.indices.contains(selection) { pick(flat[selection]) } }
                        .onKeyPress(.downArrow) { selection = min(selection + 1, max(flat.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
                        .onKeyPress(.escape) { window.panel = nil; return .handled }
                    Button { window.panel = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel move")
                }
                .padding(.horizontal, 18).frame(height: 54)
                Rectangle().fill(palette.border).frame(height: 0.5)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if flat.isEmpty {
                                Text("Nowhere matches.").font(.system(size: 13)).foregroundStyle(palette.secondary).padding(14)
                            }
                            ForEach(Array(sections.enumerated()), id: \.offset) { s, section in
                                Text(section.title.uppercased()).font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(palette.secondary).padding(.horizontal, 12).padding(.top, 8)
                                let before = sections[..<s].reduce(0) { $0 + $1.choices.count }
                                ForEach(Array(section.choices.enumerated()), id: \.element.id) { i, choice in
                                    row(choice, index: before + i).id(before + i)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selection) { _, new in scroll.scrollTo(new) }
                }
                .frame(height: 360)
            }
            .frame(width: 540)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
            .padding(.top, 80)
        }
        .onChange(of: query) { selection = 0 }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func pick(_ choice: Choice) {
        window.panel = nil
        if movingFolder, case .folder(let target) = choice.destination {
            window.moveFolder(path, into: target)
        } else {
            window.move(path, to: choice.destination)
        }
    }

    private func row(_ choice: Choice, index: Int) -> some View {
        Button { pick(choice) } label: {
            HStack(spacing: 10) {
                if case .folder = choice.destination {
                    Image(systemName: "folder").foregroundStyle(palette.accent).frame(width: 22)
                } else {
                    Image(systemName: "doc.text").foregroundStyle(palette.accent).frame(width: 22)
                }
                Text(choice.title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text)
                Text(choice.detail).font(.system(size: 12)).foregroundStyle(palette.secondary)
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(index == selection ? palette.accent.opacity(0.22) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            if case .active = phase, NSEvent.mouseLocation != restingPointer { selection = index }
        }
    }
}
