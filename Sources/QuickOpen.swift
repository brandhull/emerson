import SwiftUI

/// Command-O: recent documents first, then titles and text as you type.
struct QuickOpen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let inNewTab: Bool
    @State private var query = ""
    @State private var selection = 0
    /// Where the pointer was at opening. A list appearing under a resting
    /// pointer must not take the selection away from the first row.
    @State private var restingPointer = NSEvent.mouseLocation
    @FocusState private var focused: Bool

    /// A row: a folder, or a note with the line that matched.
    private enum Item: Identifiable {
        case folder(Folder)
        case note(SearchResult)
        var id: String {
            switch self {
            case .folder(let folder): return "folder:" + folder.path
            case .note(let result): return result.id
            }
        }
    }

    private var sections: [(title: String, results: [Item])] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            return [("Recent", store.recentPages.map { .note(SearchResult(page: $0, snippet: nil)) })]
        }
        let found = store.search(query)
        return [("Folders", store.matchingFolders(query).map { Item.folder($0) }),
                ("Notes", found.titles.map { Item.note($0) }),
                ("In the text", found.text.map { Item.note($0) })].filter { !$0.1.isEmpty }
    }

    var body: some View {
        let sections = sections
        let flat = sections.flatMap(\.results)
        ZStack(alignment: .top) {
            Color.black.opacity(0.25).onTapGesture { window.panel = nil }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                    TextField("Quick Open", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .foregroundStyle(palette.text)
                        .focused($focused)
                        .onSubmit { choose(flat) }
                        .onKeyPress(.downArrow) { selection = min(selection + 1, max(flat.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
                        .onKeyPress(.escape) { window.panel = nil; return .handled }
                    Button { window.panel = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close Quick Open")
                }
                .padding(.horizontal, 18).frame(height: 54)
                Rectangle().fill(palette.border).frame(height: 0.5)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if flat.isEmpty {
                                Text("Nothing found.").font(.system(size: 13)).foregroundStyle(palette.secondary).padding(14)
                            }
                            ForEach(Array(sections.enumerated()), id: \.offset) { s, section in
                                Text(section.title.uppercased()).font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(palette.secondary).padding(.horizontal, 12).padding(.top, 8)
                                let before = sections[..<s].reduce(0) { $0 + $1.results.count }
                                ForEach(Array(section.results.enumerated()), id: \.element.id) { i, result in
                                    row(result, index: before + i, flat: flat).id(before + i)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selection) { _, new in scroll.scrollTo(new) }
                }
                .frame(height: 360)
                Rectangle().fill(palette.border).frame(height: 0.5)
                Text(inNewTab ? "↩ open in new tab" : "↩ open     ⌘↩ open in new tab")
                    .font(.system(size: 11)).foregroundStyle(palette.secondary).frame(height: 28)
            }
            .frame(width: 540)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
            .padding(.top, 80)
        }
        .background(
            // Command-Return opens in a new tab.
            Button("") { choose(flat, newTab: true) }.keyboardShortcut(.return, modifiers: .command).opacity(0)
        )
        .onChange(of: query) { selection = 0 }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func choose(_ flat: [Item], newTab: Bool = false) {
        guard flat.indices.contains(selection) else { return }
        pick(flat[selection], newTab: newTab)
    }

    private func pick(_ item: Item, newTab: Bool) {
        guard case .note(let result) = item else {
            if case .folder(let folder) = item {
                window.open(folder.path, newTab: newTab || inNewTab)
                window.panel = nil
            }
            return
        }
        // A match in the text lands on its line; a title match opens at the top.
        let phrase = query.trimmingCharacters(in: .whitespaces)
        window.open(result.page.path, newTab: newTab || inNewTab, finding: result.snippet == nil ? [] : [phrase])
        window.panel = nil
    }

    private func row(_ item: Item, index: Int, flat: [Item]) -> some View {
        Button {
            pick(item, newTab: NSEvent.modifierFlags.contains(.command))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                switch item {
                case .folder(let folder):
                    Image(systemName: "folder").font(.system(size: 15)).foregroundStyle(palette.secondary)
                        .frame(width: 28, height: 36)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.thumb))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.name).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text)
                        Text(store.folderContext(of: folder)).font(.system(size: 12)).foregroundStyle(palette.secondary)
                    }
                    .lineLimit(1)
                case .note(let result):
                    Thumbnail(palette: palette)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.page.title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text)
                        Text(store.context(of: result.page)).font(.system(size: 12)).foregroundStyle(palette.secondary)
                        if let snippet = result.snippet {
                            Text(snippet).font(.system(size: 12)).foregroundStyle(palette.text.opacity(0.7))
                        }
                    }
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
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
