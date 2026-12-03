import AppKit
import CoreText
import SwiftUI

enum ShareFormat: String, CaseIterable, Identifiable {
    case text = "Formatted Text", markdown = "Markdown File", pdf = "PDF"
    var id: String { rawValue }
}

/// Markdown turned into what other apps can take.
enum Rendered {
    /// Styled text. With no `color`, the receiving app picks it, so mail reads
    /// right in light and dark. Without `links`, addresses are written out.
    static func text(_ markdown: String, color: NSColor? = nil, links: Bool = true) -> NSAttributedString {
        let result = NSMutableAttributedString()
        append(CraftMarkdown.parse(markdown), to: result, inset: 0, color: color, links: links)
        return result
    }

    /// `inset` moves a callout's blocks in from the margin.
    private static func append(_ blocks: [CraftMarkdown.Block], to result: NSMutableAttributedString,
                               inset: CGFloat, color: NSColor?, links: Bool) {
        for (block, number) in zip(blocks, CraftMarkdown.numbering(for: blocks)) {
            if case .paragraph(let line) = block, let found = picture(line, inset: inset) {
                result.append(found)
                continue
            }
            if case .callout(_, let inner) = block {
                append(CraftMarkdown.inside(callout: inner), to: result, inset: inset + 14, color: color, links: links)
                continue
            }
            var size: CGFloat = 12, bold = false, mono = false, indent: CGFloat = 0, hang: CGFloat = 0
            var before: CGFloat = 0, after: CGFloat = 7
            var marker = "", words = ""
            switch block {
            case .paragraph(let t): words = t
            case .heading(let level, let t):
                words = t; bold = true; size = [20, 16, 14, 12.5][min(level, 4) - 1]; before = 8
            case .bullet(let l, let t): marker = "•\t"; words = t; indent = CGFloat(l) * 18; hang = 16; after = 3
            case .toggle(let l, let t): marker = "›\t"; words = t; indent = CGFloat(l) * 18; hang = 16; after = 3
            case .numbered(let l, let t): marker = "\(number ?? 1).\t"; words = t; indent = CGFloat(l) * 18; hang = 20; after = 3
            case .task(let l, let done, let t): marker = done ? "☑\t" : "☐\t"; words = t; indent = CGFloat(l) * 18; hang = 18; after = 3
            case .quote(let t): words = t; indent = 14
            case .callout: break    // handled above
            case .code(let c): words = c; mono = true; size = 10.5; indent = 10
            case .divider: words = "———"; before = 4
            }
            indent += inset
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = indent
            style.headIndent = indent + hang
            style.tabStops = [NSTextTab(textAlignment: .left, location: indent + hang)]
            style.paragraphSpacingBefore = before
            style.paragraphSpacing = after
            style.lineSpacing = 2
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font(size, bold: bold, italic: false, mono: mono), .paragraphStyle: style,
            ]
            if let color { attributes[.foregroundColor] = color }
            result.append(NSAttributedString(string: marker, attributes: attributes))
            if mono {
                // One paragraph, so a code block keeps together.
                result.append(NSAttributedString(string: words.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: attributes))
            } else {
                for run in Inline.parse(words).runs {
                    var piece = String(Inline.parse(words)[run.range].characters).replacingOccurrences(of: "\n", with: "\u{2028}")
                    var own = attributes
                    let intent = run.inlinePresentationIntent ?? []
                    own[.font] = font(size, bold: bold || intent.contains(.stronglyEmphasized),
                                      italic: intent.contains(.emphasized), mono: intent.contains(.code))
                    if let link = run.link {
                        if links {
                            own[.link] = link
                        } else if piece != link.absoluteString {
                            piece += " (\(link.absoluteString))"
                        }
                    }
                    result.append(NSAttributedString(string: piece, attributes: own))
                }
            }
            result.append(NSAttributedString(string: "\n", attributes: attributes))
        }
    }

    /// The room across a printed page.
    private static let wide: CGFloat = 492
    private static let shown = NSAttributedString.Key("EmersonPicture")

    /// A line `Export` left pointing at a picture's file, as the picture.
    private static func picture(_ line: String, inset: CGFloat) -> NSAttributedString? {
        guard line.hasPrefix("!["), !line.contains("\n"),
              let link = Media.singleLink(String(line.dropFirst())), let url = URL(string: link.target),
              url.isFileURL, let data = try? Data(contentsOf: url), let image = NSImage(data: data) else { return nil }
        let wrapper = FileWrapper(regularFileWithContents: data)
        wrapper.preferredFilename = url.lastPathComponent
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        // Sized from the picture's pixels as the page shows it, not the file's.
        let natural = MainActor.assumeIsolated { Pictures.load(url)?.size } ?? image.size
        attachment.bounds = CGRect(origin: .zero, size: Media.fit(natural, width: wide - inset))
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = inset
        style.headIndent = inset
        style.paragraphSpacing = 9
        let result = NSMutableAttributedString(attachment: attachment)
        result.append(NSAttributedString(string: "\n"))
        let all = NSRange(location: 0, length: result.length)
        result.addAttribute(.paragraphStyle, value: style, range: all)
        let drawn = MainActor.assumeIsolated { Pictures.load(url)?.image } ?? image
        result.addAttribute(shown, value: drawn, range: NSRange(location: 0, length: 1))
        return result
    }

    /// Core Text leaves a gap of the size it is told and draws nothing there,
    /// so the room is asked for here and the picture drawn afterwards.
    private final class Room {
        let size: CGSize
        init(_ size: CGSize) { self.size = size }
    }

    private static func makeRoom(in text: NSMutableAttributedString) {
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { Unmanaged<Room>.fromOpaque($0).release() },
            getAscent: { Unmanaged<Room>.fromOpaque($0).takeUnretainedValue().size.height },
            getDescent: { _ in 0 },
            getWidth: { Unmanaged<Room>.fromOpaque($0).takeUnretainedValue().size.width })
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let size = (value as? NSTextAttachment)?.bounds.size,
                  let delegate = CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(Room(size)).toOpaque())
            else { return }
            text.addAttribute(NSAttributedString.Key(kCTRunDelegateAttributeName as String), value: delegate, range: range)
        }
    }

    private static func drawPictures(_ frame: CTFrame, in area: CGRect, on context: CGContext) {
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let image = attributes[shown.rawValue] as? NSImage,
                      let size = (attributes[NSAttributedString.Key.attachment.rawValue] as? NSTextAttachment)?.bounds.size
                else { continue }
                let across = CTLineGetOffsetForStringIndex(line, CTRunGetStringRange(run).location, nil)
                var place = CGRect(x: area.minX + origin.x + across, y: area.minY + origin.y,
                                   width: size.width, height: size.height)
                guard let drawn = image.cgImage(forProposedRect: &place, context: nil, hints: nil) else { continue }
                context.draw(drawn, in: place)
            }
        }
    }

    private static func font(_ size: CGFloat, bold: Bool, italic: Bool, mono: Bool) -> NSFont {
        if mono { return .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular) }
        let plain = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        guard italic else { return plain }
        return NSFont(descriptor: plain.fontDescriptor.withSymbolicTraits(plain.fontDescriptor.symbolicTraits.union(.italic)), size: size) ?? plain
    }

    /// The text laid out on as many Letter pages as it needs.
    static func pdf(_ markdown: String, to url: URL) throws {
        let content = NSMutableAttributedString(attributedString: text(markdown, color: .black, links: false))
        makeRoom(in: content)
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &page, nil) else { throw CocoaError(.fileWriteUnknown) }
        let setter = CTFramesetterCreateWithAttributedString(content)
        var start = 0
        repeat {
            context.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0),
                                                 CGPath(rect: page.insetBy(dx: 60, dy: 60), transform: nil), nil)
            CTFrameDraw(frame, context)
            drawPictures(frame, in: page.insetBy(dx: 60, dy: 60), on: context)
            context.endPDFPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            if shown == 0 { break }   // nothing fits: stop rather than loop
            start += shown
        } while start < content.length
        context.closePDF()
    }
}

/// Holds the view the share menu opens from, and closes the panel after.
private final class ShareAnchor: NSObject, NSSharingServicePickerDelegate {
    weak var view: NSView?
    var chosen: () -> Void = {}

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // Let the service take what it needs from the window first.
        if service != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.chosen() } }
    }
}

private struct AnchorView: NSViewRepresentable {
    let anchor: ShareAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

/// What to send, and in what form, before the system's share menu.
struct SharePanel: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    let path: String
    @AppStorage("shareFormat") private var format = ShareFormat.text.rawValue
    @State private var withSubPages = false
    @State private var anchor = ShareAnchor()

    private func source(_ path: String) -> Export.Source? {
        store.pages[path].map { Export.Source(path: $0.path, title: $0.title, body: $0.body) }
    }

    /// With `pictures`, for a form that can carry them.
    private func markdown(pictures: Bool = false) -> String? {
        source(path).map { Export.markdown($0, pictures: pictures, subPage: withSubPages ? { source($0) } : nil) }
    }

    var body: some View {
        let page = store.pages[path]
        PanelCard(palette: palette, width: 440) {
            HStack {
                Text("Share “\(page?.title ?? "")”").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text).lineLimit(1)
                Spacer()
                Button { window.panel = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel sharing")
            }
            .padding(.horizontal, 18).frame(height: 50)
            Rectangle().fill(palette.border).frame(height: 0.5)
            VStack(alignment: .leading, spacing: 14) {
                Picker("Send as", selection: $format) {
                    ForEach(ShareFormat.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if !store.subPages(of: path).isEmpty {
                    Toggle("Include sub-notes", isOn: $withSubPages).foregroundStyle(palette.text)
                }
                HStack {
                    Button("Copy as Text") { copy() }
                    Spacer()
                    Button("Share…") { share() }
                        .buttonStyle(.borderedProminent)
                        .background(AnchorView(anchor: anchor))
                }
                Rectangle().fill(palette.border).frame(height: 0.5)
                PublicLinkSection(palette: palette, path: path)
            }
            .padding(18)
        }
    }

    private func copy() {
        guard let markdown = markdown() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Export.plainText(markdown), forType: .string)
        window.panel = nil
        window.notice = Notice(text: "Copied as text")
    }

    private func share() {
        let chosen = ShareFormat(rawValue: format) ?? .text
        guard let markdown = markdown(pictures: chosen != .markdown),
              let title = store.pages[path]?.title, let view = anchor.view else { return }
        do {
            let item: Any
            switch chosen {
            case .text: item = Rendered.text(markdown)
            case .markdown:
                let url = try file(title, "md")
                try markdown.write(to: url, atomically: true, encoding: .utf8)
                item = url
            case .pdf:
                let url = try file(title, "pdf")
                try Rendered.pdf(markdown, to: url)
                item = url
            }
            anchor.chosen = { [weak window] in window?.panel = nil }
            let picker = NSSharingServicePicker(items: [item])
            picker.delegate = anchor
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        } catch {
            window.notice = Notice(text: error.localizedDescription)
        }
    }

    /// A throwaway file named after the note.
    private func file(_ title: String, _ ending: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("EmersonShare/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent(String(safe.prefix(80))).appendingPathExtension(ending)
    }
}
