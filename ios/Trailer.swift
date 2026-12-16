import SwiftUI
import WebKit

/// In-app YouTube trailer (privacy-enhanced embed) shown full screen on black, with a close button.
struct TrailerPlayer: View {
    let youtubeID: String
    @Environment(\.dismiss) private var dismiss

    init(youtubeID: String) {
        self.youtubeID = youtubeID
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            TrailerWebView(youtubeID: youtubeID)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Color(white: 0.15), in: Circle())
            }
            .padding(16)
            .accessibilityLabel("Close trailer")
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
    }

    /// Accepts a bare id or a youtube.com / youtu.be URL and returns the 11-char video id.
    static func extractID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let components = URLComponents(string: trimmed), let host = components.host?.lowercased() {
            if host.contains("youtu.be") {
                let id = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return isValid(id) ? id : nil
            }
            if host.contains("youtube") {
                if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, isValid(v) { return v }
                let last = components.path.split(separator: "/").last.map(String.init) ?? ""
                return isValid(last) ? last : nil
            }
        }
        return isValid(trimmed) ? trimmed : nil
    }

    private static func isValid(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 20 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
}

private struct TrailerWebView: UIViewRepresentable {
    let youtubeID: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        load(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    private func load(_ view: WKWebView) {
        let id = youtubeID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? youtubeID
        let src = "https://www.youtube-nocookie.com/embed/\(id)?playsinline=1&autoplay=1&rel=0&modestbranding=1"
        let html = """
        <!DOCTYPE html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>html,body{margin:0;padding:0;background:#000;height:100%;overflow:hidden}
        iframe{position:absolute;top:0;left:0;width:100%;height:100%;border:0}</style>
        </head><body>
        <iframe src="\(src)" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>
        </body></html>
        """
        view.loadHTMLString(html, baseURL: URL(string: "https://www.youtube-nocookie.com"))
    }
}
