import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Pictures read from disk, once for each version of a file.
@MainActor
enum Pictures {
    struct Loaded {
        let image: NSImage
        let size: CGSize        // as the file asks to be shown, in points
    }

    private static var cache: [URL: (changed: Date?, loaded: Loaded)] = [:]

    // MARK: From the web

    /// Sent when a picture from the web has arrived, so pages can draw it.
    static let arrived = Notification.Name("EmersonPictureArrived")

    private static var fetching = Set<URL>()
    /// Web pictures that could not be had, until Emerson is opened again.
    private(set) static var failed = Set<URL>()

    /// Where a web picture is kept once fetched, named for its address.
    static func kept(_ url: URL) -> URL {
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: Safekeeping.support + "/Web Pictures/" + name)
    }

    /// The file to show, open or enlarge: the picture itself, or the copy kept
    /// of one from the web (if it has arrived).
    static func local(_ picture: Media.Picture) -> URL? {
        guard picture.isRemote else { return picture.url }
        let file = kept(picture.url)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Whether a web picture is still on its way.
    static func isLoading(_ url: URL) -> Bool { !url.isFileURL && fetching.contains(url) }

    private static func fetch(_ url: URL) {
        guard !fetching.contains(url), !failed.contains(url) else { return }
        fetching.insert(url)
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let image = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            let kind = response?.mimeType ?? ""
            Task { @MainActor in
                fetching.remove(url)
                // Only pictures, and not enormous ones.
                if image, kind.hasPrefix("image/"), let data, data.count < 25_000_000 {
                    let file = kept(url)
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                             withIntermediateDirectories: true)
                    if (try? data.write(to: file, options: .atomic)) == nil { failed.insert(url) }
                } else {
                    failed.insert(url)
                }
                NotificationCenter.default.post(name: arrived, object: nil)
            }
        }.resume()
    }

    static func load(_ url: URL) -> Loaded? {
        if !url.isFileURL {
            let file = kept(url)
            if !FileManager.default.fileExists(atPath: file.path) { fetch(url); return nil }
            return load(file)
        }
        guard let about = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let changed = about[.modificationDate] as? Date
        if let kept = cache[url], kept.changed == changed { return kept.loaded }
        guard let loaded = read(url) else { return nil }
        cache[url] = (changed, loaded)
        return loaded
    }

    /// A large photo is shrunk as it is read, to no more than a sharp screen
    /// can use, and turned the way it was taken.
    private static func read(_ url: URL) -> Loaded? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let wide = (about[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let high = (about[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(max(wide, high), 2000),
            ]
            if let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                // A screenshot from a sharp screen says it holds more dots to
                // the inch, and shows at half its pixels.
                let dots = (about[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
                let scale = 72 / max(dots, 72)
                let turned = ((about[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
                let size = CGSize(width: (turned ? high : wide) * scale, height: (turned ? wide : high) * scale)
                return Loaded(image: NSImage(cgImage: picture, size: size), size: size)
            }
        }
        // Drawings such as SVG aren't made of pixels.
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
        return Loaded(image: image, size: image.size)
    }

    // MARK: From the clipboard or a drag

    private static let kinds: [(type: NSPasteboard.PasteboardType, ending: String)] = [
        (.png, "png"), (.init(UTType.jpeg.identifier), "jpg"), (.init(UTType.heic.identifier), "heic"),
        (.init(UTType.gif.identifier), "gif"), (.tiff, "png"),
    ]

    /// Files on a pasteboard.
    static func files(on board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Whether there is a picture to take, rather than words. A spreadsheet
    /// offers both, and its words are what was meant.
    static func offered(by board: NSPasteboard) -> Bool {
        let found = files(on: board)
        if !found.isEmpty { return found.allSatisfy(Media.isPicture) }
        guard board.availableType(from: kinds.map(\.type)) != nil else { return false }
        let words = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // A picture copied from a web page may bring its address along.
        return words.isEmpty || (words.hasPrefix("http") && !words.contains(where: \.isWhitespace))
    }

    /// The picture itself, when it isn't a file yet.
    static func data(on board: NSPasteboard) -> (data: Data, name: String)? {
        for kind in kinds {
            guard var data = board.data(forType: kind.type) else { continue }
            if kind.type == .tiff {
                guard let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { continue }
                data = png
            }
            return (data, "Pasted picture \(Day.today).\(kind.ending)")
        }
        return nil
    }
}

/// A picture on a page: no wider than the text and never stretched. A click
/// shows it larger.
struct PictureView: View {
    /// What stands where a picture can't be shown.
    private var missing: String {
        guard picture.isRemote else { return "The picture “\(picture.name)” is missing" }
        if Pictures.isLoading(picture.url) { return "Loading the picture “\(picture.name)”…" }
        return "The picture “\(picture.name)” couldn't be loaded from the web"
    }

    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let picture: Media.Picture
    let page: String
    let palette: Palette
    @State private var arrivals = 0     // changes when a web picture lands

    var body: some View {
        let _ = arrivals
        let loaded = Pictures.load(picture.url)
        let shown = Pictures.local(picture)
        Group {
            if let loaded {
                let size = Media.fit(loaded.size, width: 690)
                Image(nsImage: loaded.image).resizable()
                    .aspectRatio(size.width / max(size.height, 1), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .frame(maxWidth: size.width)
                    .contentShape(Rectangle())
                    .onTapGesture { window.preview = shown }
                    .help("Click to enlarge")
                    .accessibilityLabel(picture.name.isEmpty ? "Picture" : picture.name)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { window.preview = shown }
            } else {
                Label(missing, systemImage: "photo")
                    .font(.system(size: palette.size - 1)).foregroundStyle(palette.secondary)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.faint))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, CGFloat(picture.indent) * 26)
        .onReceive(NotificationCenter.default.publisher(for: Pictures.arrived)) { _ in arrivals += 1 }
        .contextMenu {
            Button("Quick Look") { window.preview = shown }.disabled(shown == nil)
            Button("Open") { if let shown { NSWorkspace.shared.open(shown) } }.disabled(shown == nil)
            if picture.isRemote {
                Button("Open Web Address") { NSWorkspace.shared.open(picture.url) }
            } else {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([picture.url]) }
                    .disabled(loaded == nil)
            }
            if !page.isEmpty {
                Divider()
                Button("Remove from Note") {
                    window.make("Remove Picture", saying: "Removed the picture from the note") {
                        try $0.removePicture(picture, from: page)
                    }
                }
            }
        }
    }
}
