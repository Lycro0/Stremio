import SwiftUI

enum CinemaGradient {
    static let scrim = LinearGradient(stops: [
        .init(color: .clear, location: 0.32),
        .init(color: .black.opacity(0.45), location: 0.64),
        .init(color: .black.opacity(0.88), location: 0.91),
        .init(color: .black, location: 1)
    ], startPoint: .top, endPoint: .bottom)

    static func ambient(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color.opacity(0.87), color.opacity(0.55), .clear],
                       startPoint: .top, endPoint: .bottom)
    }
}

struct PosterSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var animate = false
    var body: some View {
        NetflixTheme.card.overlay {
            if !reduce {
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, .white.opacity(0.09), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .offset(x: geo.size.width * (animate ? 1 : -1))
                        .onAppear {
                            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { animate = true }
                        }
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: CinemaLayout.poster)).accessibilityHidden(true)
    }
}
