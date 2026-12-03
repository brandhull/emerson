import SwiftUI

/// The menu open under the cursor, from "/" or "@": what it offers, what it
/// replaces and what is picked out.
struct MenuState {
    enum Offer: Equatable {
        case slash([Slash.Choice])
        case mention([Mention.Choice])

        var count: Int {
            switch self {
            case .slash(let choices): choices.count
            case .mention(let choices): choices.count
            }
        }
    }

    var range: NSRange
    var offer: Offer
    var selected: Int?      // nil leaves Return to do its usual work
}

struct MenuRow: Identifiable {
    var id: String
    var symbol: String
    var title: String
    var detail: String
    var code = false        // the detail is markdown
}

/// A short list under the cursor.
struct CursorMenu: View {
    let rows: [MenuRow]
    let selected: Int?
    var width: CGFloat = 260
    let palette: Palette
    let point: (Int) -> Void
    let pick: (Int) -> Void
    /// A menu appearing under a resting pointer mustn't take the selection.
    @State private var resting = NSEvent.mouseLocation

    private static let row: CGFloat = 28
    private static let most = 12

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        line(row, i).id(i)
                    }
                }
                .padding(5)
            }
            .onChange(of: selected, initial: true) { if let selected { scroll.scrollTo(selected) } }
        }
        .frame(width: width, height: CGFloat(min(rows.count, Self.most)) * Self.row + 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func line(_ row: MenuRow, _ i: Int) -> some View {
        Button { pick(i) } label: {
            HStack(spacing: 8) {
                Image(systemName: row.symbol).font(.system(size: 12)).foregroundStyle(palette.accent).frame(width: 20)
                Text(row.title).font(.system(size: 13)).foregroundStyle(palette.text).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 8)
                Text(row.detail).font(.system(size: 11, design: row.code ? .monospaced : .default))
                    .foregroundStyle(palette.secondary).lineLimit(1).truncationMode(.head)
            }
            .padding(.horizontal, 8).frame(height: Self.row)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(i == selected ? palette.accent.opacity(0.22) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.title)
        .onContinuousHover { phase in
            if case .active = phase, NSEvent.mouseLocation != resting, i != selected { point(i) }
        }
    }
}
