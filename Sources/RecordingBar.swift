#if os(macOS)
import AppKit
import SwiftUI

/// The small bar that floats over every app while an audio note is being
/// recorded and made: the time, the microphone in use, the level, pause,
/// cancel and stop. Drag it anywhere; it comes back to the same spot.
@MainActor
final class RecordingBar {
    static let shared = RecordingBar()

    /// The bar, and the clear room round it for its shadow.
    static let size = NSSize(width: 420, height: 54)
    static let margin: CGFloat = 14
    private static let spot = "EmersonRecordingBar"

    private var panel: NSPanel?

    func show(_ flow: VoiceFlow, look: Look) {
        guard panel == nil else { return }
        let geometry = BarGeometry()
        let view = AnyView(RecordingBarView(flow: flow, recorder: flow.recorder, geometry: geometry,
                                            close: { [weak self] in self?.hide() }).environmentObject(look))
        let hosting = BarHostingView(rootView: view)
        hosting.geometry = geometry
        // The window is sized here, never by SwiftUI (see the capture panel).
        hosting.sizingOptions = []
        let whole = NSSize(width: Self.size.width + Self.margin * 2, height: Self.size.height + Self.margin * 2)
        hosting.frame = NSRect(origin: .zero, size: whole)
        let p = NSPanel(contentRect: hosting.frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        p.contentView = hosting
        place(p, size: whole)
        p.orderFrontRegardless()
        panel = p
    }

    /// Where it was last left, if that is still on a screen; else top left.
    private func place(_ p: NSPanel, size: NSSize) {
        var found = p.setFrameUsingName(Self.spot)
        if found {
            var frame = p.frame
            frame.origin.y = frame.maxY - size.height
            frame.size = size
            p.setFrame(frame, display: false)
            let bar = frame.insetBy(dx: Self.margin, dy: Self.margin)
            found = NSScreen.screens.contains {
                let over = $0.frame.intersection(bar)
                return !over.isNull && over.width * over.height >= bar.width * bar.height * 0.7
            }
        }
        if !found, let screen = NSScreen.main?.visibleFrame {
            p.setContentSize(size)
            p.setFrameOrigin(NSPoint(x: screen.minX + 12 - Self.margin, y: screen.maxY - size.height - 8 + Self.margin))
        }
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    fileprivate static func remember(_ window: NSWindow) { window.saveFrame(usingName: spot) }
}

/// Where the bar's buttons are, so a press elsewhere on it drags the window.
@MainActor
final class BarGeometry {
    var buttons: [String: CGRect] = [:]
}

private final class BarHostingView: NSHostingView<AnyView> {
    var geometry = BarGeometry()
    private var from: (mouse: NSPoint, origin: NSPoint)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func drags(_ point: NSPoint) -> Bool {
        let p = CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y)
        let bar = bounds.insetBy(dx: RecordingBar.margin, dy: RecordingBar.margin)
        return bar.contains(p) && !geometry.buttons.values.contains { $0.insetBy(dx: -5, dy: -5).contains(p) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window, drags(convert(event.locationInWindow, from: nil)) else { super.mouseDown(with: event); return }
        from = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from, let window else { super.mouseDragged(with: event); return }
        let now = window.convertPoint(toScreen: event.locationInWindow)
        window.setFrameOrigin(NSPoint(x: from.origin.x + now.x - from.mouse.x, y: from.origin.y + now.y - from.mouse.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard from != nil, let window else { super.mouseUp(with: event); return }
        from = nil
        RecordingBar.remember(window)
    }
}

private struct RecordingBarView: View {
    @ObservedObject var flow: VoiceFlow
    @ObservedObject var recorder: VoiceRecorder
    let geometry: BarGeometry
    let close: () -> Void
    @EnvironmentObject var look: Look
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = look.palette(scheme)
        HStack(spacing: 11) {
            switch flow.stage {
            case .working(let step):
                ProgressView().controlSize(.small)
                Text(step).font(.system(size: 13)).foregroundStyle(palette.text)
                Spacer(minLength: 0)
            case .done(let path, let title):
                done(path, title, palette)
            default:
                recording(palette)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: RecordingBar.size.width, height: RecordingBar.size.height)
        .background(Capsule().fill(palette.panel))
        .overlay(Capsule().strokeBorder(palette.text.opacity(0.14), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .padding(RecordingBar.margin)
        .coordinateSpace(name: "bar")
    }

    @ViewBuilder
    private func recording(_ palette: Palette) -> some View {
        let late = recorder.elapsed >= VoiceNote.warnAt
        Image(systemName: recorder.isPaused ? "pause.circle.fill" : "record.circle.fill")
            .font(.system(size: 19))
            .foregroundStyle(recorder.isPaused ? Color.orange : Color.red)
        VStack(alignment: .leading, spacing: 1) {
            Text(VoiceNote.clock(recorder.elapsed))
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(late ? Color.red : palette.text)
            Text(late ? "\(VoiceNote.clock(max(0, VoiceNote.longest - recorder.elapsed).rounded(.up))) left" : recorder.inputName)
                .font(.system(size: 11)).foregroundStyle(late ? Color.red : palette.secondary)
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Microphone: \(recorder.inputName)")
        level(palette)
#if !PUBLIC
        if flow.canSend {
            button("transistor", flow.sendToTransistor ? "Audio goes to Transistor; click to keep it off" : "Not sending to Transistor; click to send") {
                flow.sendToTransistor.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: flow.sendToTransistor ? "checkmark.circle.fill" : "circle")
                    Text("Transistor")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(flow.sendToTransistor ? palette.accent : palette.secondary)
                .fixedSize()
            }
        }
#endif
        button("pause", recorder.isPaused ? "Resume" : "Pause") {
            if recorder.isPaused { recorder.resume() } else { recorder.pause() }
        } label: { Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill") }
        button("cancel", "Cancel and throw the recording away") {
            flow.cancel()
        } label: { Image(systemName: "xmark") }
        button("stop", "Stop and save") {
            flow.finish()
        } label: { Image(systemName: "stop.fill").foregroundStyle(.red) }
    }

    @ViewBuilder
    private func done(_ path: String, _ title: String, _ palette: Palette) -> some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(palette.accent)
        VStack(alignment: .leading, spacing: 1) {
            Text("Saved \u{201C}\(title)\u{201D}").font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.text).lineLimit(1)
            if let notice = flow.lastNotice {
                Text(notice).font(.system(size: 11)).foregroundStyle(palette.secondary).lineLimit(1).help(notice)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        button("open", "Open the note") {
            VoiceDesk.shared.open(path)
            close()
        } label: { Text("Open").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.accent) }
        button("dismiss", "Close") { close() } label: { Image(systemName: "xmark") }
    }

    private func level(_ palette: Palette) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { i in
                Capsule()
                    .fill(!recorder.isPaused && recorder.level > Float(i) / 7 ? palette.accent : palette.secondary.opacity(0.28))
                    .frame(width: 3, height: 8 + CGFloat(min(i, 6 - i)) * 3)
            }
        }
        .accessibilityLabel("Microphone level")
    }

    private func button<Label: View>(_ name: String, _ help: String, action: @escaping () -> Void,
                                     @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label().font(.system(size: 14)).foregroundStyle(look.palette(scheme).text)
                .frame(minWidth: 18, minHeight: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        // Reported so a press on it is a click, not the start of a drag.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("bar")) } action: { geometry.buttons[name] = $0 }
        .onDisappear { geometry.buttons[name] = nil }
    }
}
#endif
