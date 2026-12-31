import SwiftUI

struct TrailerPlayer: View {
    let youtubeID: String
    var direct: URL? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var failed = false
    @State private var paused = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let direct, !failed {
                NativeTrailer(url: direct, muted: false, playing: phase == .active && !paused) { failed = true }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle()).onTapGesture { paused.toggle() }
                    .overlay { if paused { Image(systemName: "play.fill").font(.largeTitle).allowsHitTesting(false) } }
            } else if !youtubeID.isEmpty, let url = URL(string: "https://www.youtube.com/watch?v=" + youtubeID) {
                Link("Watch on YouTube ↗", destination: url)
                    .buttonStyle(.borderedProminent).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Trailer unavailable").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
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
