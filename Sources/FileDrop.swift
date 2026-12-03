import SwiftUI
import UniformTypeIdentifiers

/// A place between two items on a page that a dragged file may go.
struct DropGap: Equatable {
    var item: Int                    // the item it is above, or one past the last
    var below: Bool                  // whether an item comes before it
    var space: CGFloat               // the gap the page leaves there
    var spot: Attachments.Spot?      // nil for the end of the page

    /// Where the marker is drawn, given where the items are.
    func height(in frames: [Int: CGRect]) -> CGFloat? {
        if below { return frames[item - 1].map { $0.maxY + space / 2 } }
        return frames[item].map { $0.minY - space / 2 }
    }
}

struct DropGaps: PreferenceKey {
    static let defaultValue: [DropGap] = []
    static func reduce(value: inout [DropGap], nextValue: () -> [DropGap]) { value += nextValue() }
}

struct DropFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Takes files dragged onto a page, showing a line where they will land.
struct FileDrop: ViewModifier {
    static let space = "page-drop"
    let palette: Palette
    let take: ([URL], Attachments.Spot?, Bool) -> Void
    @State private var gaps: [DropGap] = []
    @State private var frames: [Int: CGRect] = [:]
    @State private var pointer: CGFloat?

    /// The gap closest to the pointer.
    private func nearest(_ y: CGFloat) -> (gap: DropGap, height: CGFloat)? {
        gaps.compactMap { gap in gap.height(in: frames).map { (gap: gap, height: $0) } }
            .min { abs($0.height - y) < abs($1.height - y) }
    }

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: Self.space)
            .onPreferenceChange(DropGaps.self) { gaps = $0 }
            .onPreferenceChange(DropFrames.self) { frames = $0 }
            .overlay(alignment: .top) {
                if let pointer, let place = nearest(pointer) {
                    Capsule().fill(palette.accent)
                        .frame(maxWidth: 690, minHeight: 3, maxHeight: 3)
                        .padding(.horizontal, 40)
                        .offset(y: place.height - 1.5)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], delegate: Delegate(pointer: $pointer) { providers, y in
                // Read the key and the place now: loading the names takes a moment.
                let linking = NSEvent.modifierFlags.contains(.option)
                let spot = nearest(y)?.gap.spot
                Task { @MainActor in
                    var files: [URL] = []
                    for provider in providers {
                        if let url = await Self.url(from: provider), url.isFileURL { files.append(url) }
                    }
                    if !files.isEmpty { take(files, spot, linking) }
                }
            })
    }

    private static func url(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
    }

    private struct Delegate: DropDelegate {
        @Binding var pointer: CGFloat?
        let drop: ([NSItemProvider], CGFloat) -> Void

        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }
        func dropEntered(info: DropInfo) { pointer = info.location.y }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            pointer = info.location.y
            return DropProposal(operation: .copy)
        }
        func dropExited(info: DropInfo) { pointer = nil }
        func performDrop(info: DropInfo) -> Bool {
            pointer = nil
            drop(info.itemProviders(for: [.fileURL]), info.location.y)
            return true
        }
    }
}
