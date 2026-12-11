import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO

/// A note as a PDF: what the note shows (its words, pictures and sub-notes),
/// not the markdown file with its hidden lines.
struct NotePDF: Transferable {
    let title: String
    /// Makes the file when something is sharing it, not before.
    let make: @MainActor () throws -> URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { note in
            SentTransferredFile(try await note.make(), allowAccessingOriginalFile: true)
        }
    }
}

enum PDFMaker {
    /// A note, with its sub-notes after it, laid out on Letter pages.
    @MainActor static func note(_ page: Page, store: NoteStore) -> NotePDF {
        NotePDF(title: page.title) {
            store.saveOpenEditors()
            func source(_ path: String) -> Export.Source? {
                MainActor.assumeIsolated {
                    store.pages[path].flatMap { $0.locked && !$0.open ? nil : Export.Source(path: $0.path, title: $0.title, body: $0.body) }
                }
            }
            let markdown = Export.markdown(Export.Source(path: page.path, title: page.title, body: page.body),
                                           pictures: true, subPage: source)
            var spent = 0
            let content = WebPage.blocks(markdown, title: page.title) { found in
                guard spent < WebPage.pictureBudget, let shrunk = picture(found) else { return nil }
                spent += shrunk.data.count
                return shrunk
            }
            return try write(html: html(content, serif: page.shownFont == .serif), named: page.title)
        }
    }

    private static func html(_ content: String, serif: Bool) -> String {
        let face = serif ? "Georgia, 'Times New Roman', serif" : "-apple-system, Helvetica, Arial, sans-serif"
        return """
        <html><head><meta charset="utf-8"><style>
        body { font-family: \(face); font-size: 11pt; color: #000; line-height: 1.4 }
        h1 { font-size: 20pt; margin: 0 0 10pt } h2 { font-size: 16pt; margin: 14pt 0 6pt }
        h3 { font-size: 13pt; margin: 12pt 0 4pt } h4 { font-size: 11.5pt; margin: 10pt 0 4pt }
        p { margin: 6pt 0 } ul, ol { margin: 4pt 0; padding-left: 18pt } li { margin: 2pt 0 }
        ul.tasks { list-style: none; padding-left: 0 }
        li.done > span { color: #777; text-decoration: line-through }
        blockquote { margin: 8pt 0; padding-left: 10pt; border-left: 2pt solid #888 }
        .callout { margin: 8pt 0; padding: 6pt 10pt; background: #eef3fb }
        hr { border: 0; border-top: 1pt solid #bbb; margin: 14pt 0 }
        code, pre { font-family: Menlo, monospace; font-size: 9.5pt; background: #f0f0f0 }
        img { max-width: 100%; margin: 8pt 0 }
        a { color: #1f4fa3 }
        </style></head><body>\(boxes(content))</body></html>
        """
    }

    /// The print engine draws no form controls, so a task's box is a character.
    private static func boxes(_ html: String) -> String {
        html.replacingOccurrences(of: "<input type=\"checkbox\" disabled checked>", with: "☑ ")
            .replacingOccurrences(of: "<input type=\"checkbox\" disabled>", with: "☐ ")
    }

    private static func write(html: String, named title: String) throws -> URL {
        let formatter = UIMarkupTextPrintFormatter(markupText: html)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper.insetBy(dx: 54, dy: 54)), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: max(renderer.numberOfPages, 1)))
        let bounds = UIGraphicsGetPDFContextBounds()
        for index in 0..<max(renderer.numberOfPages, 1) {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: index, in: bounds)
        }
        UIGraphicsEndPDFContext()
        let name = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent((name.isEmpty ? "Note" : name) + ".pdf")
        try data.write(to: url)
        return url
    }

    /// A picture shrunk to what a page needs, as a JPEG.
    private static func picture(_ found: Media.Picture) -> WebPage.Picture? {
        guard found.url.isFileURL, let source = CGImageSourceCreateWithURL(found.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1400]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.78) else { return nil }
        return WebPage.Picture(mime: "image/jpeg", data: jpeg)
    }
}
