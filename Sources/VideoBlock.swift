import AppKit
import SwiftUI
import WebKit

/// A YouTube link as a player: a still picture until play is pressed.
struct VideoBlock: View {
    let video: Media.Video
    let title: String?
    let palette: Palette
    @State private var playing = false
    @State private var blocked = false

    private var watch: URL {
        URL(string: "https://www.youtube.com/watch?v=\(video.id)" + (video.start > 0 ? "&t=\(video.start)s" : ""))!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.black
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if playing {
                        YouTubePlayer(video: video) {
                            // Its owner doesn't allow it to play elsewhere.
                            playing = false
                            blocked = true
                            NSWorkspace.shared.open(watch)
                        }
                    } else {
                        still
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 8) {
                if let title { Text(title).foregroundStyle(palette.text).lineLimit(1) }
                if blocked { Text("This video only plays on YouTube.").foregroundStyle(palette.secondary) }
                Link("Watch on YouTube", destination: watch).foregroundStyle(palette.link).modifier(HandPointer())
            }
            .font(.system(size: palette.size - 3))
        }
    }

    private var still: some View {
        Button { playing = true } label: {
            ZStack {
                AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg")) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.black
                }
                Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 64, height: 46)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.7)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play video" + (title.map { ": \($0)" } ?? ""))
    }
}

/// The web view that plays a YouTube video, in the reading view and the editor.
@MainActor
enum YouTubeWeb {
    static func make(_ video: Media.Video, handler: WKScriptMessageHandler) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.userContentController.add(handler, name: "failed")
        let view = WKWebView(frame: .zero, configuration: configuration)
        // The ID has been checked to hold only letters, digits, "-" and "_".
        let page = """
        <!doctype html><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;overflow:hidden;background:#000}iframe{display:block;width:100%;height:100%;border:0}</style>
        <div id="player"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        function onYouTubeIframeAPIReady() {
          new YT.Player('player', { videoId: '\(video.id)', width: '100%', height: '100%',
            host: 'https://www.youtube-nocookie.com',
            playerVars: { autoplay: 1, playsinline: 1, rel: 0, start: \(video.start) },
            events: { onReady: e => e.target.playVideo(),
                      onError: e => window.webkit.messageHandlers.failed.postMessage(e.data) } });
        }
        </script>
        """
        // YouTube refuses players that don't say where they are from.
        view.loadHTMLString(page, baseURL: URL(string: "https://emerson.localhost/"))
        return view
    }

    /// Stops the sound and lets the web view go.
    static func stop(_ view: WKWebView) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "failed")
        view.loadHTMLString("", baseURL: nil)
    }
}

/// Hears that a video can't be played away from YouTube.
final class PlayerFailure: NSObject, WKScriptMessageHandler {
    var failed: () -> Void = {}
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let code = message.body as? Int, code == 101 || code == 150 { failed() }
    }
}

private struct YouTubePlayer: NSViewRepresentable {
    let video: Media.Video
    let failed: () -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var failed: () -> Void = {}
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // 101 and 150: embedding is not allowed.
            if let code = message.body as? Int, code == 101 || code == 150 { failed() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.failed = failed
        return YouTubeWeb.make(video, handler: context.coordinator)
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        YouTubeWeb.stop(view)
    }
}

/// The hand over something to click that isn't running text: a link on its
/// own, or a row that opens a note or folder.
struct HandPointer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.pointerStyle(.link) } else { content }
    }
}
