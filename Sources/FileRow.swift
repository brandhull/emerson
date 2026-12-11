import AppKit
import QuickLook
import SwiftUI

/// An attached or linked file: click to open it, or look at it where it is.
struct FileRow: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var window: WindowModel
    let file: Media.File
    let page: String
    let palette: Palette
    @State private var preview: URL?
    @State private var hovering = false

    private var exists: Bool { FileManager.default.fileExists(atPath: file.url.path) }

    private var detail: String {
        guard exists else { return file.linked ? "The original is missing" : "The file is missing" }
        let size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        return [file.linked ? "Linked to the original" : nil, size].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let exists = exists
        HStack(spacing: 4) {
            Button { NSWorkspace.shared.open(file.url) } label: {
                HStack(spacing: 9) {
                    if exists {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                            .resizable().frame(width: 32, height: 32)
                            .frame(width: 28)
                    } else {
                        // The file is gone: a red mark where its picture was.
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 15)).foregroundStyle(.red)
                            .frame(width: 28, height: 32)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.red.opacity(0.14)))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name).font(.system(size: palette.size - 0.5, weight: .semibold)).foregroundStyle(palette.text)
                        Text(detail).font(.system(size: palette.size - 2)).foregroundStyle(exists ? palette.secondary : Color.red)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!exists)
            Button { preview = file.url } label: {
                Image(systemName: "eye").foregroundStyle(palette.secondary).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!exists)
            .help("Quick Look")
            .accessibilityLabel("Quick Look \(file.name)")
        }
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(hovering ? palette.faint : .clear).padding(-6))
        .onHover { hovering = $0 }
        .quickLookPreview($preview)
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(file.url) }.disabled(!exists)
            Button("Quick Look") { preview = file.url }.disabled(!exists)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }.disabled(!exists)
            Divider()
            Button(file.linked ? "Remove Link" : "Remove from Note") {
                window.make("Remove File", saying: "Removed “\(file.name)” from the note") {
                    try $0.removeFile(file, from: page)
                }
            }
        }
    }
}
