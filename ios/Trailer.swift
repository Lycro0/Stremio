import SwiftUI

struct TrailerPlayer: View {
    @AppStorage("clips.muted") private var muted = false
    var direct: URL? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var failed = false
    @State private var paused = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let direct, !failed {
                NativeTrailer(url: direct, muted: muted, playing: phase == .active && !paused) { failed = true }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle()).onTapGesture { paused.toggle() }
                    .overlay(alignment: .bottomTrailing) {
                        Button { muted.toggle() } label: {
                            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                        }.accessibilityLabel(muted ? "Unmute trailer" : "Mute trailer").padding()
                    }
                    .overlay { if paused { Image(systemName: "play.fill").font(.largeTitle).allowsHitTesting(false) } }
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
}
