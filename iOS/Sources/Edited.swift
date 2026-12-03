import SwiftUI

/// "Edited Twice (2)": a row that opens the list.
struct EditedRow: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    @ScaledMetric(relativeTo: .body) private var width = 30.0

    var body: some View {
        Button { nav.open(.edited) } label: {
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange)
                    .frame(width: width)
                Text("Edited Twice").font(Typo.body.weight(.semibold)).foregroundStyle(look.palette.text)
                Spacer(minLength: 0)
                Text("\(store.conflicts.count)").font(Typo.subheadline.monospacedDigit()).foregroundStyle(.orange)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(look.palette.secondary.opacity(0.6))
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Notes with a second version waiting for a choice.
struct EditedScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav

    var body: some View {
        Column {
            ScreenTitle(title: "Edited Twice")
            if store.conflicts.isEmpty {
                Text("Nothing is waiting. Every note has one version.").font(Typo.body)
                    .foregroundStyle(look.palette.secondary).padding(.top, 10)
            } else {
                Text("These notes were changed in two places before the changes met. Open one to compare and choose.")
                    .font(Typo.subheadline).foregroundStyle(look.palette.secondary).padding(.bottom, 8)
            }
            ForEach(store.conflicts) { conflict in
                if let page = store.pages[conflict.path] {
                    Button { nav.open(.conflict(conflict.id)) } label: {
                        HStack(spacing: 14) {
                            PageIcon()
                            VStack(alignment: .leading, spacing: 3) {
                                Text(page.title).font(Typo.body.weight(.semibold)).foregroundStyle(look.palette.text)
                                Text(store.context(of: page)).font(Typo.subheadline)
                                    .foregroundStyle(look.palette.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(look.palette.secondary.opacity(0.6))
                        }
                        .padding(.vertical, 10).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// The two versions, one above the other (side by side where there is room),
/// to keep both or put one in place of the other.
struct ConflictScreen: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var look: Look
    @EnvironmentObject var nav: Nav
    let id: String
    @State private var sides: (note: NoteStore.Side, other: NoteStore.Side)?
    @State private var tried = false

    var body: some View {
        let conflict = store.conflicts.first { $0.id == id }
        let page = conflict.flatMap { store.pages[$0.path] }
        let palette = look.palette
        Column {
            ScreenTitle(title: page?.title ?? "Edited Twice")
            if let conflict, let sides {
                let mine = Self.lines(sides.note.text), theirs = Self.lines(sides.other.text)
                let onlyMine = Self.added(mine, over: theirs), onlyTheirs = Self.added(theirs, over: mine)
                Text(onlyMine.isEmpty && onlyTheirs.isEmpty ? "The words are the same; something else differs."
                     : "Lines that differ are shaded. Choose which to keep.")
                    .font(Typo.subheadline).foregroundStyle(palette.secondary).padding(.bottom, 16)
                VStack(spacing: 10) {
                    choice("Keep \(name(sides.note.name))", filled: true) { resolve(conflict, .keepNote) }
                    choice("Keep \(name(sides.other.name))", filled: true) { resolve(conflict, .takeOther) }
                    choice("Keep Both", filled: false) { resolve(conflict, .keepBoth) }
                }
                Text("What you don't keep stays in Earlier Versions or Recently Deleted on the Mac, so nothing is lost.")
                    .font(Typo.footnote).foregroundStyle(palette.secondary).padding(.top, 10).padding(.bottom, 26)
                let layout = nav.wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
                layout {
                    column(sides.note, lines: mine, marked: onlyMine, base: conflict.path)
                    column(sides.other, lines: theirs, marked: onlyTheirs, base: conflict.path)
                }
            } else if conflict == nil {
                Text("This is settled now.").font(Typo.body).foregroundStyle(palette.secondary).padding(.top, 10)
            } else if tried {
                Text("That version can't be read yet. It may still be downloading from iCloud. Try again in a moment.")
                    .font(Typo.body).foregroundStyle(palette.secondary).padding(.top, 10)
                QuietButton(title: "Try Again", symbol: "arrow.clockwise") { load() }
            }
        }
        .onAppear { load() }
    }

    private func load() {
        sides = store.conflicts.first { $0.id == id }.flatMap { store.sides(of: $0) }
        tried = true
    }

    /// A device's name is its owner's; a file's is quoted.
    private func name(_ name: String) -> String { name.hasPrefix("“") ? name : name + "’s" }

    private func resolve(_ conflict: Conflict, _ choice: Resolution) {
        if nav.attempt({ try store.resolve(conflict, choice) }) {
            nav.say(choice == .keepBoth ? "Kept both" : "Done")
            nav.back()
        }
    }

    private func choice(_ words: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(words).font(Typo.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(filled ? .white : look.palette.accent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(filled ? look.palette.accent : look.palette.faint, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func column(_ side: NoteStore.Side, lines: [String], marked: Set<Int>, base: String) -> some View {
        let palette = look.palette
        return VStack(alignment: .leading, spacing: 8) {
            Text(side.name).font(Typo.headline).foregroundStyle(palette.text)
            Text("\(Day.string(side.date)), \(side.date.formatted(date: .omitted, time: .shortened))")
                .font(Typo.footnote).foregroundStyle(palette.secondary)
            Rectangle().fill(palette.divider).frame(height: 1)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                    if line == "—" {
                        Rectangle().fill(palette.divider).frame(height: 1).padding(.vertical, 6)
                    } else {
                        Text(Inline.styled(line, palette, folder: PageMover.parent(base)))
                            .font(Typo.subheadline).foregroundStyle(palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2).padding(.horizontal, 6)
                            .background(marked.contains(i) ? palette.accent.opacity(0.2) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The places of the lines in `lines` that `other` doesn't have.
    private static func added(_ lines: [String], over other: [String]) -> Set<Int> {
        var places = Set<Int>()
        for case .insert(let offset, _, _) in lines.difference(from: other) { places.insert(offset) }
        return places
    }

    /// A note's words, line by line as they read: no blank lines, headings
    /// without their marks, dividers as a rule.
    private static func lines(_ text: String) -> [String] {
        NoteStore.split(text).body.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { line in
                if line.range(of: #"^\s*(\*{3,}|-{3,}|_{3,})\s*$"#, options: .regularExpression) != nil { return "—" }
                return plain(line).replacingOccurrences(of: #"^(\s*)#{1,4}\s+"#, with: "$1", options: .regularExpression)
            }
    }

    /// A line as it reads, with its list mark kept and hidden notes dropped.
    private static func plain(_ line: String) -> String {
        line.replacingOccurrences(of: #"[ \t]*<!--.*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(\s*)[-*]\s+\[ \]"#, with: "$1☐", options: .regularExpression)
            .replacingOccurrences(of: #"^(\s*)[-*]\s+\[[xX]\]"#, with: "$1☑", options: .regularExpression)
            .replacingOccurrences(of: #"^(\s*)[-*]\s+"#, with: "$1• ", options: .regularExpression)
    }
}
