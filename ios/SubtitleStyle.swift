import SwiftUI

/// Subtitle appearance shared by add-on and embedded captions. Values live in AppStorage.
struct SubtitleStyle {
    static let colors: [(key: String, label: String, color: Color)] = [
        ("white", "White", .white), ("yellow", "Yellow", .yellow),
        ("cyan", "Cyan", .cyan), ("green", "Green", .green)
    ]

    var size: Double = 1.0
    var colorKey: String = "white"
    var background: Double = 0.35
    var bottomOffset: Double = 0
    var delay: Double = 0
    var bold: Bool = true

    var color: Color { Self.colors.first { $0.key == colorKey }?.color ?? .white }
    var scale: Double { min(max(size, 0.6), 2.0) }
    var boxOpacity: Double { min(max(background, 0), 1) }

    /// Reads the current values straight from UserDefaults (for non-View code).
    static var current: SubtitleStyle {
        let d = UserDefaults.standard
        var s = SubtitleStyle()
        if d.object(forKey: "sub.size") != nil { s.size = d.double(forKey: "sub.size") }
        s.colorKey = d.string(forKey: "sub.color") ?? "white"
        if d.object(forKey: "sub.background") != nil { s.background = d.double(forKey: "sub.background") }
        s.bottomOffset = d.double(forKey: "sub.bottomOffset")
        s.delay = d.double(forKey: "sub.delay")
        if d.object(forKey: "sub.bold") != nil { s.bold = d.bool(forKey: "sub.bold") }
        return s
    }
}

/// Renders one caption with the user's style, bottom-aligned in the available space.
/// `lifted` raises it above the player controls.
struct SubtitleText: View {
    let text: String
    var lifted: Bool
    @AppStorage("sub.size") private var size = 1.0
    @AppStorage("sub.color") private var colorKey = "white"
    @AppStorage("sub.background") private var background = 0.35
    @AppStorage("sub.bottomOffset") private var bottomOffset = 0.0
    @AppStorage("sub.bold") private var bold = true

    init(_ text: String, lifted: Bool = false) {
        self.text = CaptionText.repair(text)
        self.lifted = lifted
    }

    private var style: SubtitleStyle {
        SubtitleStyle(size: size, colorKey: colorKey, background: background, bottomOffset: bottomOffset, bold: bold)
    }

    var body: some View {
        let s = style
        // Outline: tight black shadows in several directions, then a soft drop shadow.
        Text(verbatim: text)
            .font(.system(size: 20 * s.scale, weight: s.bold ? .semibold : .regular))
            .multilineTextAlignment(.center)
            .foregroundColor(s.color)
            .shadow(color: .black, radius: 0, x: 1, y: 1)
            .shadow(color: .black, radius: 0, x: -1, y: -1)
            .shadow(color: .black, radius: 0, x: 1, y: -1)
            .shadow(color: .black, radius: 0, x: -1, y: 1)
            .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.black.opacity(s.boxOpacity))
            .cornerRadius(6)
            .padding(.horizontal, 24)
            .padding(.bottom, max(0, (lifted ? 120 : 28) + s.bottomOffset))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.easeInOut(duration: 0.2), value: lifted)
            .allowsHitTesting(false)
    }
}

/// Sheet content for subtitle appearance and timing.
struct SubtitleSettingsPanel: View {
    @AppStorage("sub.size") private var size = 1.0
    @AppStorage("sub.color") private var colorKey = "white"
    @AppStorage("sub.background") private var background = 0.35
    @AppStorage("sub.bottomOffset") private var bottomOffset = 0.0
    @AppStorage("sub.delay") private var delay = 0.0
    @AppStorage("sub.bold") private var bold = true

    private func nudge(_ amount: Double) {
        delay = ((delay + amount) * 10).rounded() / 10
    }

    var body: some View {
        List {
            Section {
                ZStack {
                    LinearGradient(colors: [.gray.opacity(0.5), .black], startPoint: .top, endPoint: .bottom)
                    SubtitleText("The quick brown fox\njumps over the lazy dog")
                        .padding(.bottom, -16)
                }
                .frame(height: 170)
                .clipped()
                .listRowInsets(EdgeInsets())
            }
            Section("Text") {
                VStack(alignment: .leading) {
                    Text("Size \(Int((size * 100).rounded()))%")
                    Slider(value: $size, in: 0.6...2.0, step: 0.05)
                }
                HStack(spacing: 14) {
                    ForEach(SubtitleStyle.colors, id: \.key) { item in
                        Button { colorKey = item.key } label: {
                            Circle().fill(item.color).frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color.accentColor, lineWidth: colorKey == item.key ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.label)
                        .accessibilityAddTraits(colorKey == item.key ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
                Toggle("Bold", isOn: $bold)
            }
            Section("Background & position") {
                VStack(alignment: .leading) {
                    Text("Background \(Int((background * 100).rounded()))%")
                    Slider(value: $background, in: 0...1, step: 0.05)
                }
                VStack(alignment: .leading) {
                    Text("Raise by \(Int(bottomOffset)) pt")
                    Slider(value: $bottomOffset, in: 0...200, step: 4)
                }
            }
            Section {
                HStack {
                    Text(String(format: "%+.1f s", delay)).monospacedDigit()
                    Spacer()
                    Button("−1") { nudge(-1) }.buttonStyle(.bordered)
                    Button("−0.1") { nudge(-0.1) }.buttonStyle(.bordered)
                    Button("+0.1") { nudge(0.1) }.buttonStyle(.bordered)
                    Button("+1") { nudge(1) }.buttonStyle(.bordered)
                }
                Button("Reset delay") { delay = 0 }.disabled(delay == 0)
            } header: {
                Text("Delay")
            } footer: {
                Text("Positive values show subtitles later; negative values show them earlier.")
            }
        }
        .navigationTitle("Subtitle style")
        .navigationBarTitleDisplayMode(.inline)
    }
}
