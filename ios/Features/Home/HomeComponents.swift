import SwiftUI
import AVKit

struct RouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(NetflixTheme.accent)
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct HomeGenres: View {
    let genres: [String]
    @Binding var selected: String?
    let close: () -> Void
    var body: some View {
        VStack {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(["All Categories"] + genres, id: \.self) { name in
                        let active = (selected ?? "All Categories") == name
                        Button {
                            selected = name == "All Categories" ? nil : name
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            close()
                        } label: {
                            Text(name).font(active ? .title2.bold() : .title3)
                                .foregroundColor(active ? .white : NetflixTheme.secondary)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }.accessibilityAddTraits(active ? .isSelected : [])
                    }
                }.padding(.vertical, 44)
            }
            Button { close() } label: {
                Image(systemName: "xmark").font(.title2).foregroundColor(.black)
                    .frame(width: 54, height: 54).background(.white, in: Circle())
            }.accessibilityLabel("Close categories").padding(.bottom)
        }.background(NetflixTheme.glass).background(.ultraThinMaterial)
    }
}

struct RankNumber: UIViewRepresentable {
    let value: Int
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.textAlignment = .right
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = false
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let font = UIFont.systemFont(ofSize: 124, weight: .black)
        let condensed = font.fontDescriptor.withSymbolicTraits(.traitCondensed) ?? font.fontDescriptor
        label.attributedText = NSAttributedString(string: String(value), attributes: [
            .font: UIFont(descriptor: condensed, size: 124), .foregroundColor: UIColor.black,
            .strokeColor: UIColor(white: 0.84, alpha: 1), .strokeWidth: -2.35, .kern: -5
        ])
    }
}

extension View {
    @ViewBuilder func billboardStretch(reduceMotion: Bool) -> some View {
        if #available(iOS 17, *), !reduceMotion {
            visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView).minY
                return content.scaleEffect(1 + min(0.08, max(0, y / 1100)), anchor: .top)
            }
        } else { self }
    }
}
