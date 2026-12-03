// Renders the app icon from Design/emerson-icon-source.svg: Mac sizes with
// rounded corners, and an opaque square for iPhone and iPad. Writes Resources/AppIcon.icns (used by build.sh) and
// Design/ios-1024.png (for later).
//
// Run from the project folder:  swift scripts/generate_icon.swift
// To try another concept:       swift scripts/generate_icon.swift Design/concepts/b-acorn.svg
// Needs rsvg-convert (brew install librsvg).
import AppKit

let files = FileManager.default
let source = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Design/emerson-icon-source.svg")
let artwork = try String(contentsOf: source, encoding: .utf8)
let cornerRatio = 0.225
let temporary = files.temporaryDirectory.appendingPathComponent("emerson-icon-\(UUID().uuidString)")
let iconset = temporary.appendingPathComponent("AppIcon.iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? files.removeItem(at: temporary) }

func run(_ arguments: [String]) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(arguments[0]) failed") }
    return data
}

func render(_ svg: String, pixels: Int) throws -> CGImage {
    let input = temporary.appendingPathComponent("icon.svg")
    try svg.write(to: input, atomically: true, encoding: .utf8)
    let png = try run(["rsvg-convert", "-w", String(pixels), "-h", String(pixels), input.path])
    guard let image = NSBitmapImageRep(data: png)?.cgImage else { fatalError("Unreadable image") }
    return image
}

func png(_ image: CGImage, opaque: Bool) -> Data {
    var result = image
    if opaque {
        // iOS icons may not have an alpha channel.
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        result = context.makeImage()!
    }
    return NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])!
}

/// The Mac art with its corners rounded. The smallest sizes get heavier lines
/// so the mark doesn't fade away.
func macArtwork(pixels: Int) -> String {
    var svg = artwork
    if pixels <= 32 {
        svg = svg.replacingOccurrences(of: #"stroke-width="[0-9.]+""#, with: #"stroke-width="62""#,
                                       options: .regularExpression)
    }
    return svg.replacingOccurrences(
        of: #"<rect width="1024" height="1024" fill="url(#bg)"/>"#,
        with: #"<rect width="1024" height="1024" rx="\#(1024 * cornerRatio)" fill="url(#bg)"/>"#)
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png(try render(macArtwork(pixels: pixels), pixels: pixels), opaque: false)
            .write(to: iconset.appendingPathComponent(name))
    }
}
try files.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
_ = try run(["iconutil", "--convert", "icns", "--output", "Resources/AppIcon.icns", iconset.path])
try png(try render(artwork, pixels: 1024), opaque: true).write(to: URL(fileURLWithPath: "Design/ios-1024.png"))
print("Wrote Resources/AppIcon.icns and Design/ios-1024.png from \(source.lastPathComponent)")
