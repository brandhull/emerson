import SwiftUI

/// What the find bar shows. The editor does the finding.
@MainActor
final class FindModel: ObservableObject {
    @Published var open = false
    @Published var query = "" { didSet { if query != oldValue { editor?.queryChanged() } } }
    @Published var replacement = ""
    @Published var count = 0
    @Published var current: Int?        // which match is picked out
    @Published var asked = 0            // goes up to bring the cursor to the field
    weak var editor: EditorController?
}

/// Find and replace, on a card under the note's title.
struct FindBar: View {
    @ObservedObject var model: FindModel
    let palette: Palette
    @AppStorage("showsReplace") private var replacing = false
    @FocusState private var focus: Field?

    private enum Field { case find, replace }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                field("Find in this note", text: $model.query, symbol: "magnifyingglass", is: .find) {
                    if !model.query.isEmpty {
                        Text(model.count == 0 ? "No results" : "\((model.current ?? 0) + 1) of \(model.count)")
                            .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(palette.secondary).fixedSize()
                    }
                }
                // Return goes on to the next; with Shift, back to the last.
                .onSubmit {
                    model.editor?.step(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
                    focus = .find
                }
                .padding(.trailing, 2)
                icon("chevron.up", "Previous (⇧⌘G)") { model.editor?.step(-1) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(model.count == 0)
                icon("chevron.down", "Next (⌘G)") { model.editor?.step(1) }
                    .keyboardShortcut("g")
                    .disabled(model.count == 0)
                PillButton(title: "Replace", symbol: replacing ? "chevron.down" : "chevron.right", palette: palette) {
                    replacing.toggle()
                    focus = replacing ? .replace : .find
                }
                .padding(.horizontal, 2)
                icon("xmark", "Close (Escape)") { model.editor?.closeFind() }
            }
            if replacing {
                HStack(spacing: 6) {
                    field("Replace with", text: $model.replacement, symbol: "arrow.2.squarepath", is: .replace) { EmptyView() }
                        .onSubmit {
                            model.editor?.replaceOne()
                            focus = .replace
                        }
                    Group {
                        PillButton(title: "Replace", palette: palette) { model.editor?.replaceOne() }
                        PillButton(title: "Replace All", palette: palette) { model.editor?.replaceAll() }
                    }
                    .disabled(model.count == 0)
                    .opacity(model.count == 0 ? 0.45 : 1)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: 470)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .onExitCommand { model.editor?.closeFind() }
        .onChange(of: model.asked, initial: true) {
            // Once the card is on screen, with the old words ready to type over.
            DispatchQueue.main.async { focus = .find }
        }
    }

    private func field(_ prompt: String, text: Binding<String>, symbol: String, is which: Field,
                       @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
                .frame(width: 16)
            TextField(prompt, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(palette.text)
                .focused($focus, equals: which)
            trailing()
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.faint))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focus == which ? palette.accent.opacity(0.7) : .clear, lineWidth: 1.5))
    }

    private func icon(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        FindButton(symbol: symbol, name: name, palette: palette, action: action)
    }
}

private struct FindButton: View {
    @Environment(\.isEnabled) private var enabled
    let symbol: String
    let name: String
    let palette: Palette
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondary)
                .opacity(enabled ? 1 : 0.35)
                .frame(width: 26, height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering && enabled ? palette.faint : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}
