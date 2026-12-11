import SwiftUI

/// Results on every keystroke, each with the lines that match.
struct SearchScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @State private var query = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["query"] as? String ?? ""
    @FocusState private var typing: Bool

    var body: some View {
        let palette = look.palette
        let words = SearchIndex.words(query)
        Column {
            ScreenTitle(title: "Search", gear: true)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                TextField("Search all notes", text: $query)
                    .focused($typing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .foregroundStyle(palette.text)
                if !query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).foregroundStyle(palette.secondary)
                }
            }
            .font(Typo.body)
            .padding(.horizontal, 16).frame(minHeight: 50)
            .background(palette.faint, in: RoundedRectangle(cornerRadius: 14))
            if words.isEmpty {
                GroupLabel(words: "Recent")
                ForEach(store.recentPages) { NoteRow(page: $0, context: store.context(of: $0)) }
            } else {
                let result = store.index.search(query)
                let folders = store.matchingFolders(query)
                if !folders.isEmpty {
                    GroupLabel(words: "Folders")
                    ForEach(folders) { folder in
                        Button {
                            typing = false
                            nav.open(.folder(folder.path))
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "folder").foregroundStyle(palette.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(marked(folder.name, words)).font(Typo.body.weight(.semibold)).foregroundStyle(palette.text)
                                    Text(store.folderContext(of: folder)).font(Typo.footnote).foregroundStyle(palette.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                GroupLabel(words: result.total == 1 ? "1 note" : "\(result.total) notes")
                ForEach(result.hits) { hit in
                    Button {
                        typing = false
                        nav.open(.note(hit.path, find: query))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(marked(hit.title, words)).font(Typo.body.weight(.semibold)).foregroundStyle(palette.text)
                            Text(hit.context).font(Typo.footnote).foregroundStyle(palette.secondary)
                            ForEach(Array(hit.lines.enumerated()), id: \.offset) { _, line in
                                Text(marked(line, words)).font(Typo.subheadline).foregroundStyle(palette.text.opacity(0.85))
                                    .lineLimit(2)
                            }
                            if hit.more > 0 {
                                Text("+\(hit.more) more").font(Typo.footnote).foregroundStyle(palette.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// The words searched for, highlighted, whatever their case, accents or
    /// kind of apostrophe.
    private func marked(_ text: String, _ words: [String]) -> AttributedString {
        var result = AttributedString(text)
        for word in words.flatMap({ [$0, $0.replacingOccurrences(of: "'", with: "\u{2019}")] }) where !word.isEmpty {
            var from = result.startIndex
            while let found = result[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]),
                  !found.isEmpty {
                result[found].backgroundColor = look.palette.accent.opacity(0.32)
                from = found.upperBound
            }
        }
        return result
    }
}
