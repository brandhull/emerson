import AppKit
import SwiftUI

/// Keeps the place in a note when it changes between reading and editing.
/// The two are different scroll views, so the place is carried as how far down
/// the note it is, as a fraction.
@MainActor
final class ScrollCarrier {
    private weak var window: WindowModel?
    private let path: String
    private weak var scroll: NSScrollView?
    private var observer: NSObjectProtocol?

    init(path: String, window: WindowModel?) {
        self.path = path
        self.window = window
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func attach(_ scroll: NSScrollView) {
        guard self.scroll !== scroll else { return }
        self.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                          object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        guard let carried = window?.carry, carried.path == path else { return }
        // The page lays itself out over a moment; keep putting it back.
        for delay in [0.0, 0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.place(carried.fraction) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if self?.window?.carry?.path == self?.path { self?.window?.carry = nil }
        }
    }

    private func range(_ scroll: NSScrollView) -> CGFloat {
        max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
    }

    private func track() {
        guard let scroll, window?.carry == nil else { return }
        let room = range(scroll)
        let top = scroll.contentView.bounds.minY - (scroll.documentView?.frame.minY ?? 0)
        window?.lastScroll = Carried(path: path, fraction: room > 1 ? min(1, max(0, top / room)) : 0)
    }

    private func place(_ fraction: CGFloat) {
        guard let scroll else { return }
        let room = range(scroll)
        let flipped = scroll.documentView?.isFlipped ?? true
        let y = flipped ? room * fraction : room * (1 - fraction)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

struct Carried {
    let path: String
    let fraction: CGFloat
}

/// Put behind a page shown by SwiftUI's own scroll view.
struct ScrollCarry: NSViewRepresentable {
    let path: String
    let window: WindowModel

    func makeCoordinator() -> ScrollCarrier { ScrollCarrier(path: path, window: window) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let carrier = context.coordinator
        DispatchQueue.main.async { [weak view] in
            if let scroll = view?.enclosingScrollView { carrier.attach(scroll) }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if let scroll = view.enclosingScrollView { context.coordinator.attach(scroll) }
    }
}
