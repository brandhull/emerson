import SwiftUI

/// Lets a sub-note row be dragged, and dropped above or below another: the top
/// half of a row means above it, the bottom half below it, and a line shows
/// which.
struct RowReorder: ViewModifier {
    static let mark = "emerson-row:"
    /// This row's note.
    let path: String
    let accent: Color
    /// Called with the dragged row's note and whether it goes below this row.
    let move: (_ moved: String, _ below: Bool) -> Void
    @State private var spot: Bool?
    @State private var height: CGFloat = 40

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { box in
                Color.clear.onAppear { height = box.size.height }
                    .onChange(of: box.size.height) { _, new in height = new }
            })
            .overlay(alignment: spot == true ? .bottom : .top) {
                if spot != nil { Capsule().fill(accent).frame(height: 3).padding(.horizontal, 2) }
            }
            .draggable(Self.mark + path)
            .onDrop(of: [.plainText], delegate: Drop(path: path, height: height, spot: $spot, move: move))
    }

    private struct Drop: DropDelegate {
        let path: String
        let height: CGFloat
        @Binding var spot: Bool?
        let move: (String, Bool) -> Void

        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }
        func dropEntered(info: DropInfo) { spot = info.location.y > height / 2 }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            spot = info.location.y > height / 2
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { spot = nil }

        func performDrop(info: DropInfo) -> Bool {
            let below = info.location.y > height / 2
            spot = nil
            guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
            let target = path, move = move
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                DispatchQueue.main.async {
                    guard let text, text.hasPrefix(RowReorder.mark) else { return }
                    let moved = String(text.dropFirst(RowReorder.mark.count))
                    if moved != target { move(moved, below) }
                }
            }
            return true
        }
    }
}
