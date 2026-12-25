import SwiftUI
import WebKit

/// Lo que se está viendo en el reproductor de YouTube.
@MainActor
final class YouTubeSession: ObservableObject {
    static let shared = YouTubeSession()

    @Published private(set) var song: Song?
    private weak var host: UIViewController?

    /// Muestra el reproductor encima de cualquier pantalla (o cambia de canción si ya está abierto).
    func show(_ song: Song) {
        self.song = song
        guard host == nil, var top = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: { $0.isKeyWindow })?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let controller = UIHostingController(rootView: YouTubePlayerView().tint(Theme.accent))
        host = controller
        top.present(controller, animated: true)
    }

    func close() {
        host?.dismiss(animated: true)
        host = nil
        song = nil
    }
}

struct YouTubePlayerView: View {
    @ObservedObject private var session = YouTubeSession.shared
    @State private var videoId: String?
    @State private var searching = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let song = session.song {
                    if searching {
                        ProgressView("Buscando video…").frame(maxHeight: .infinity)
                    } else if let videoId {
                        WebPlayer(videoId: videoId, url: nil) { AudioPlayer.shared.videoEnded() }
                            .aspectRatio(16 / 9, contentMode: .fit)
                        VStack(spacing: 4) {
                            Text(song.title).font(.title3.bold()).multilineTextAlignment(.center)
                            Text(song.artist).foregroundStyle(Color.secondary)
                        }
                        .padding(.horizontal)
                        HStack(spacing: 44) {
                            Button { AudioPlayer.shared.previous() } label: { Image(systemName: "backward.fill") }
                            Button { AudioPlayer.shared.next() } label: { Image(systemName: "forward.fill") }
                        }
                        .font(.title)
                        .padding(.top, 8)
                        Spacer()
                        Text("Video de YouTube: se detiene al bloquear la pantalla.")
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                            .padding(.bottom, 8)
                    } else {
                        WebPlayer(videoId: nil, url: YouTube.searchURL(for: song), onEnd: {})
                    }
                }
            }
            .navigationTitle("YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { session.close() } }
            }
        }
        .task(id: session.song?.id) {
            searching = true
            if let song = session.song { videoId = await YouTube.videoId(for: song) }
            if !Task.isCancelled { searching = false }
        }
        .onDisappear { session.close() }
    }
}

private struct WebPlayer: UIViewRepresentable {
    let videoId: String?
    let url: URL?
    let onEnd: () -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onEnd: () -> Void = {}
        var loaded = ""

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            onEnd()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: "ended")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onEnd = onEnd
        let wanted = videoId ?? url?.absoluteString ?? ""
        guard context.coordinator.loaded != wanted else { return }
        context.coordinator.loaded = wanted
        if let videoId {
            let origin = "https://\((Bundle.main.bundleIdentifier ?? "com.onda.musica").lowercased())"
            let html = """
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>html,body,#p{margin:0;width:100%;height:100%;background:#000}</style><div id="p"></div>
            <script src="https://www.youtube.com/iframe_api"></script>
            <script>function onYouTubeIframeAPIReady(){new YT.Player('p',{videoId:'\(videoId)',width:'100%',height:'100%',
            playerVars:{autoplay:1,playsinline:1,rel:0},events:{onStateChange:function(e){if(e.data===0)
            window.webkit.messageHandlers.ended.postMessage(1)}}})}</script>
            """
            view.loadHTMLString(html, baseURL: URL(string: origin))
        } else if let url {
            view.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "ended")
        view.loadHTMLString("", baseURL: nil)
    }
}
