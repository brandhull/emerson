import SwiftUI
import WebKit

/// A YouTube video that plays where it stands: its still picture until tapped.
struct VideoPlayerBlock: View {
    @EnvironmentObject var look: Look
    let video: Media.Video
    let title: String?
    @State private var playing = false
    @State private var blocked = false

    private var watch: URL {
        URL(string: "https://www.youtube.com/watch?v=\(video.id)" + (video.start > 0 ? "&t=\(video.start)s" : ""))!
    }

    var body: some View {
        let palette = look.palette
        VStack(alignment: .leading, spacing: 6) {
            Color.black.aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if playing {
                        YouTubeView(video: video) {
                            // Its owner doesn't allow it to play away from YouTube.
                            playing = false
                            blocked = true
                            UIApplication.shared.open(watch)
                        }
                    } else {
                        Button { playing = true } label: {
                            ZStack {
                                AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(video.id)/hqdefault.jpg")) {
                                    $0.resizable().scaledToFill()
                                } placeholder: { Color.clear }
                                Image(systemName: "play.circle.fill").font(.system(size: 52))
                                    .foregroundStyle(.white, .black.opacity(0.55))
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play video" + (title.map { ": \($0)" } ?? ""))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 10) {
                if let title { Text(title).foregroundStyle(palette.text).lineLimit(1) }
                if blocked { Text("This video only plays on YouTube.").foregroundStyle(palette.secondary) }
                Link("Watch on YouTube", destination: watch).foregroundStyle(palette.link)
            }
            .font(Typo.footnote)
        }
    }
}

/// The web view that plays a YouTube video, in the reading view and the editor.
@MainActor
enum YouTubeWeb {
    static func make(_ video: Media.Video, handler: WKScriptMessageHandler) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(handler, name: "failed")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        // The ID has been checked to hold only letters, digits, "-" and "_".
        let page = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="strict-origin-when-cross-origin">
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

private struct YouTubeView: UIViewRepresentable {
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

    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.failed = failed
        return YouTubeWeb.make(video, handler: context.coordinator)
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "failed")
        view.loadHTMLString("", baseURL: nil)   // stops the sound
    }
}
