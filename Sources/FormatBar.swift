import SwiftUI

/// The small menu that comes up over selected text.
struct FormatBar: View {
    let state: Format.State
    /// Asking for a link's address, in place of the buttons.
    let linking: Bool
    let palette: Palette
    let mark: (Format.Words) -> Void
    let line: (Format.Block) -> Void
    let link: () -> Void
    let point: (String) -> Void     // a link at the address typed
    let cancel: () -> Void

    var body: some View {
        Group {
            if linking {
                LinkField(palette: palette, point: point, cancel: cancel)
            } else {
                buttons
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .padding(6)     // room for the shadow
        .fixedSize()
    }

    private var buttons: some View {
        HStack(spacing: 1) {
            Group {
                words(.bold, "bold", "Bold (⌘B)")
                words(.italic, "italic", "Italic (⌘I)")
                words(.strike, "strikethrough", "Strikethrough")
                words(.code, "chevron.left.forwardslash.chevron.right", "Code")
            }
            .disabled(!state.canMark)
            button("link", state.linked ? "Remove Link" : "Link (⌘K)", on: state.linked, link)
                .disabled(!state.linked && !state.canLink)
            Rectangle().fill(palette.border).frame(width: 1, height: 18).padding(.horizontal, 4)
            headings
            lines(.bullet, "list.bullet", "Bulleted List")
            lines(.numbered, "list.number", "Numbered List")
            lines(.task, "checkmark.square", "Task")
            lines(.quote, "text.quote", "Quote")
                .disabled(state.holdsTask)
            button("text.bubble", "Callout", on: state.boxed) { line(.callout) }
                .disabled(state.holdsTask)
        }
    }

    private var headings: some View {
        let level: Int? = if case .heading(let level) = state.block { level } else { nil }
        return Menu {
            ForEach(1...4, id: \.self) { n in
                Toggle("Heading \(n)", isOn: Binding(get: { level == n }, set: { _ in line(.heading(n)) }))
            }
            Divider()
            Toggle("Plain Text", isOn: Binding(get: { state.block == .plain }, set: { _ in line(.plain) }))
        } label: {
            Image(systemName: "textformat.size")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // A menu takes its color from the tint, which would show it as on.
        .tint(level == nil ? palette.text : palette.accent)
        .foregroundStyle(level == nil ? palette.text : palette.accent)
        .frame(width: 30, height: 26)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(level == nil ? .clear : palette.accent.opacity(0.2)))
        .help("Heading")
        .accessibilityLabel("Heading")
    }

    private func words(_ kind: Format.Words, _ symbol: String, _ name: String) -> some View {
        button(symbol, name, on: state.words.contains(kind)) { mark(kind) }
    }

    private func lines(_ kind: Format.Block, _ symbol: String, _ name: String) -> some View {
        button(symbol, name, on: state.block == kind) { line(kind) }
    }

    private func button(_ symbol: String, _ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        FormatButton(symbol: symbol, name: name, on: on, palette: palette, action: action)
    }
}

private struct FormatButton: View {
    @Environment(\.isEnabled) private var enabled
    let symbol: String
    let name: String
    let on: Bool
    let palette: Palette
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? palette.accent : palette.text)
                .opacity(enabled ? 1 : 0.3)
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(on ? palette.accent.opacity(0.2) : hovering && enabled ? palette.faint : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Where a link's address is typed or pasted. Return makes the link.
private struct LinkField: View {
    let palette: Palette
    let point: (String) -> Void
    let cancel: () -> Void
    @State private var address = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "link").foregroundStyle(palette.secondary)
            TextField("Paste or type an address, then Return", text: $address)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(palette.text)
                .focused($focused)
                .onSubmit { point(address) }
                .onExitCommand(perform: cancel)
                .frame(width: 300)
            Button(action: cancel) { Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel link")
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}
