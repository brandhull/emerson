import SwiftUI

/// A note's earlier versions: pick one by its time, read it, and put it back.
struct VersionsPanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @State private var versions: [(date: Date, body: String)] = []
    @State private var picked = 0

    var body: some View {
        let page = store.pages[path]
        PanelCard(palette: palette, width: 620) {
            PanelHeading(title: "Earlier versions of “\(page?.title ?? "")”", palette: palette)
            Rectangle().fill(palette.border).frame(height: 0.5)
            if versions.isEmpty {
                Text("None yet. Emerson keeps them as a note changes, for \(History.days) days.")
                    .font(.system(size: 13)).foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120).padding(.horizontal, 22)
            } else {
                HStack(spacing: 0) {
                    list(page?.body ?? "").frame(width: 190)
                    Rectangle().fill(palette.border).frame(width: 0.5)
                    if versions.indices.contains(picked), let page {
                        VersionText(page: page, body: versions[picked].body, palette: palette)
                            .id(picked)     // each starts at its top
                    }
                }
                .frame(height: 320)
                Rectangle().fill(palette.border).frame(height: 0.5)
                HStack(spacing: 10) {
                    Text("Words only: a file removed since isn't brought back.")
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    Spacer(minLength: 0)
                    Button("Copy") { copy() }.buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
                    Button("Restore This Version") { restore() }.buttonStyle(PanelButtonStyle(palette: palette))
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
            }
        }
        .onAppear { versions = store.versions(of: path) }
    }

    private func list(_ now: String) -> some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(versions.enumerated()), id: \.offset) { i, version in
                    Button { picked = i } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Day.string(version.date)), \(version.date.formatted(date: .omitted, time: .shortened))")
                                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(palette.text)
                            Text(Self.compare(version.body, now))
                                .font(.system(size: 11)).foregroundStyle(palette.secondary)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(i == picked ? palette.accent.opacity(0.22) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
    }

    /// How a version differs from the note now, in lines.
    private static func compare(_ old: String, _ now: String) -> String {
        let (gone, added) = History.differences(old, now)
        let had = gone > 0 ? "\(gone) \(gone == 1 ? "line" : "lines") gone" : nil
        let since = added > 0 ? "\(added) added" : nil
        return [had, since].compactMap { $0 }.joined(separator: ", ")
    }

    private func copy() {
        guard versions.indices.contains(picked) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(versions[picked].body, forType: .string)
        window.panel = nil
        window.notice = Notice(text: "Copied that version's words")
    }

    private func restore() {
        guard versions.indices.contains(picked) else { return }
        window.restoreVersion(versions[picked].body, to: path, from: versions[picked].date)
    }
}

/// An earlier version set out as the note would show it, only to be read.
struct VersionText: View {
    let page: Page
    let palette: Palette
    private let items: [Item]

    init(page: Page, body: String, palette: Palette) {
        var then = page
        then.body = body
        self.page = page
        self.palette = palette
        items = Item.list(for: then)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("Empty.").font(.system(size: palette.size)).foregroundStyle(palette.secondary)
                }
                ForEach(items.indices, id: \.self) { i in
                    row(items[i]).padding(.top, i == 0 ? 0 : items[i].gap(after: items[i - 1]))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        // Nothing in it acts: no links followed, no boxes checked.
        .environment(\.openURL, OpenURLAction { _ in .handled })
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        switch item {
        case .block(let block, let number, _):
            BlockView(block: block, number: number, palette: palette, base: PageContent.base(page)) {}
        case .subPage(let path, let title):
            PageRow(path: path, title: title, palette: palette)
        case .video(let video, let title):
            Label(title ?? video.url.absoluteString, systemImage: "play.rectangle")
                .font(.system(size: palette.size)).foregroundStyle(palette.secondary)
        case .file(let file):
            Label(file.name, systemImage: "paperclip").font(.system(size: palette.size)).foregroundStyle(palette.secondary)
        case .picture(let picture):
            Label(picture.name.isEmpty ? "Picture" : picture.name, systemImage: "photo")
                .font(.system(size: palette.size)).foregroundStyle(palette.secondary)
        }
    }
}
