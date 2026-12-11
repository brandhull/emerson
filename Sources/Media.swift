import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// A line that stands for something other than words: a video, a file or a
/// picture.
enum Media {
    struct Video: Equatable {
        var id: String
        var start: Int          // seconds in
        var url: URL            // as written in the note
    }

    struct File: Equatable {
        var name: String
        var url: URL
        var linked: Bool        // the original, not a copy kept with the note
    }

    struct Picture: Equatable {
        var name: String        // its description, as written between the brackets
        var url: URL
        var linked: Bool        // the original, not a copy kept with the note
        /// How many list steps in, for one that is a list item's whole content.
        var indent = 0
        /// Fetched from the web rather than read from a file.
        var isRemote: Bool { !url.isFileURL }
    }

    /// What a file plays as, when macOS can play it where it stands.
    enum Playable { case audio, video }

    private static let audioEndings: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac"]
    private static let videoEndings: Set<String> = ["mp4", "mov", "m4v"]

    static func playable(_ url: URL) -> Playable? {
        let ending = url.pathExtension.lowercased()
        return audioEndings.contains(ending) ? .audio : videoEndings.contains(ending) ? .video : nil
    }

    /// Longer than this, a recording opens as the larger player.
    static let longAudio: Double = 180

    /// A length of time as a clock reads it: 4:07, or 1:02:09 past an hour.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down)), h = total / 3600, m = total % 3600 / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The most a picture is shown at, high. It is never wider than the text.
    static let tallest: CGFloat = 600

    static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    /// The picture a line stands for on the page at `path`: a line holding only
    /// `![description](file or web address)`.
    static func picture(_ line: String, page path: String) -> Picture? {
        guard line.hasPrefix("!["), let link = singleLink(String(line.dropFirst())), let name = link.title else { return nil }
        // Written as an image, so a web address is one whatever it ends in.
        if link.target.hasPrefix("https://") || link.target.hasPrefix("http://") {
            guard let url = URL(string: link.target), url.host != nil else { return nil }
            return Picture(name: name, url: url, linked: true)
        }
        if link.target.hasPrefix("file://") {
            guard let url = URL(string: link.target), url.isFileURL, isPicture(url) else { return nil }
            return Picture(name: name, url: url, linked: true)
        }
        guard !link.target.contains(":") else { return nil }
        let target = link.target.removingPercentEncoding ?? link.target
        let full = target.hasPrefix("/") ? target : (path as NSString).deletingLastPathComponent + "/" + target
        let url = URL(fileURLWithPath: PageMover.normalized(full))
        return isPicture(url) ? Picture(name: name, url: url, linked: false) : nil
    }

    /// A list item that is only a picture: how many characters its marker
    /// takes (spaces, "-" or "1." and the space after), and the picture.
    static func listedPicture(_ line: String, page path: String) -> (marker: Int, picture: Picture)? {
        guard let match = line.range(of: #"^[ \t]*([-*+]|\d{1,6}[.)])[ \t]+(?=!\[)"#, options: .regularExpression),
              var picture = picture(String(line[match.upperBound...]), page: path) else { return nil }
        let lead = line[..<match.upperBound]
        let spaces = lead.prefix { $0 == " " || $0 == "\t" }
        picture.indent = min(5, spaces.filter { $0 == " " }.count / 2 + spaces.filter { $0 == "\t" }.count) + 1
        return (line.utf16.distance(from: line.startIndex, to: match.upperBound), picture)
    }

    /// The size a picture is shown at: its own, shrunk to fit if need be, and
    /// never stretched.
    static func fit(_ size: CGSize, width: CGFloat, height: CGFloat = tallest) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = min(1, width / size.width, height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// The link on a line that holds nothing else: `[title](target)` or a bare
    /// web address.
    static func singleLink(_ line: String) -> (title: String?, target: String)? {
        var line = Substring(line)
        while line.last?.isWhitespace == true { line = line.dropLast() }
        if line.range(of: #"^<?https?://[^\s<>]+>?$"#, options: .regularExpression) != nil {
            return (nil, line.trimmingCharacters(in: CharacterSet(charactersIn: "<>")))
        }
        guard line.range(of: #"^\[.*\]\([^)\s]+\)$"#, options: .regularExpression) != nil,
              let open = line.range(of: "](", options: .backwards) else { return nil }
        let title = line[line.index(after: line.startIndex)..<open.lowerBound]
        // Two links on one line are words, not one link.
        guard !title.contains("](") else { return nil }
        return (title.replacingOccurrences(of: "\\[", with: "[").replacingOccurrences(of: "\\]", with: "]"),
                String(line[open.upperBound...].dropLast()))
    }

    static func video(at url: URL) -> Video? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https" || parts.scheme == "http", var host = parts.host?.lowercased() else { return nil }
        for prefix in ["www.", "m.", "music."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        let path = parts.path.split(separator: "/").map(String.init)
        let query = { (name: String) in parts.queryItems?.first { $0.name == name }?.value }
        var id: String?
        if host == "youtu.be" {
            id = path.first
        } else if host == "youtube.com" || host == "youtube-nocookie.com" {
            if path.first == "watch" { id = query("v") }
            else if path.count > 1, ["shorts", "embed", "live"].contains(path[0]) { id = path[1] }
        }
        guard let id, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
        return Video(id: id, start: seconds(query("t") ?? query("start") ?? ""), url: url)
    }

    /// "90", "90s" or "1h2m3s".
    private static func seconds(_ text: String) -> Int {
        var total = 0, number = 0
        for c in text {
            if let digit = c.wholeNumberValue { number = min(number * 10 + digit, 1_000_000) }
            else if let unit = ["h": 3600, "m": 60, "s": 1][c] { total += number * unit; number = 0 }
            else { return 0 }
        }
        return total + number
    }

    /// The file a line stands for on the page at `path`: a copy in the page's
    /// own folder, or a link to the original.
    static func file(_ link: (title: String?, target: String), page path: String) -> File? {
        guard let title = link.title else { return nil }
        if link.target.hasPrefix("file://") {
            guard let url = URL(string: link.target), url.isFileURL else { return nil }
            return File(name: title, url: url, linked: true)
        }
        let target = link.target.removingPercentEncoding ?? link.target
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard target.hasPrefix(base + "/" + Attachments.folderName + "/") else { return nil }
        let full = (path as NSString).deletingLastPathComponent + "/" + target
        return File(name: title, url: URL(fileURLWithPath: PageMover.normalized(full)), linked: false)
    }
}
