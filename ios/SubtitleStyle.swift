import SwiftUI
import UIKit

private enum CaptionPalette {
    static func color(_ value: String) -> Color {
        switch value {
        case "yellow": return .yellow
        case "cyan": return .cyan
        case "green": return .green
        default:
            guard let rgb = Int(value, radix: 16) else { return .white }
            return Color(red: Double(rgb >> 16 & 255) / 255,
                         green: Double(rgb >> 8 & 255) / 255,
                         blue: Double(rgb & 255) / 255)
        }
    }

    // Scale the linear-light foreground only. Keep the box and its alpha independent.
    static func foreground(_ value: String, scale: Double) -> Color {
        guard scale < 1 else { return color(value) }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color(value)).getRed(&r, green: &g, blue: &b, alpha: &a) else { return color(value) }
        func channel(_ v: CGFloat) -> Double {
            let x = Double(v)
            return (x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)) * max(0.4, scale)
        }
        return Color(.sRGBLinear, red: channel(r), green: channel(g), blue: channel(b), opacity: Double(a))
    }

    static func binding(_ key: Binding<String>) -> Binding<Color> {
        Binding(get: { color(key.wrappedValue) }, set: { chosen in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(chosen).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            let bytes = [r,g,b].map { Int((min(1, max(0, $0)) * 255).rounded()) }
            key.wrappedValue = String(format: "%02X%02X%02X", bytes[0], bytes[1], bytes[2])
        })
    }
}

private struct CaptionOptions: DynamicProperty {
    @AppStorage("sub.size") var size = 1.0
    @AppStorage("sub.color") var ink = "white"
    @AppStorage("sub.background") var opacity = 0.35
    @AppStorage("sub.bottomOffset") var offset = 0.0
    @AppStorage("sub.bold") var bold = true
    @AppStorage("sub.italic") var italic = false
    @AppStorage("sub.face") var face = "System"
    @AppStorage("sub.box") var box = "000000"
    @AppStorage("sub.edge") var edge = "000000"
    @AppStorage("sub.outline") var outline = 1.0
    @AppStorage("sub.shadow") var shadow = 0.8
    @AppStorage("sub.spacing") var spacing = 0.0
    @AppStorage("sub.tracking") var tracking = 0.0
    @AppStorage("sub.align") var align = "Centre"
    @AppStorage("sub.top") var top = false
    @AppStorage("sub.placement") var placement = "Inside"
    @AppStorage("sub.adjustment") var adjustment = 0.0
    @AppStorage("sub.hdrWhite") var hdrWhite = 0.75
    @AppStorage("sub.weight") var weight = "Regular"

    var font: Font {
        let pointSize = CGFloat(20 * size)
        let fontWeight: Font.Weight = bold ? .bold : (weight == "Medium" ? .medium : weight == "Semibold" ? .semibold : .regular)
        if !["System", "Rounded", "Serif", "Mono"].contains(face), UIFont(name: face, size: pointSize) != nil {
            return Font.custom(face, fixedSize: pointSize).weight(fontWeight)
        }
        return .system(size: pointSize, weight: fontWeight, design: design)
    }

    var design: Font.Design {
        switch face {
        case "Rounded": return .rounded
        case "Serif": return .serif
        case "Mono": return .monospaced
        default: return .default
        }
    }

    func preset(_ name: String) {
        size = name == "Large print" ? 1.35 : 1
        ink = name == "Yellow" ? "yellow" : "white"
        opacity = name == "Large print" ? 0.85 : (name == "Default" ? 0.35 : 0)
        offset = 0
        adjustment = 0
        placement = "Inside"
        hdrWhite = 0.75
        weight = "Regular"
        bold = true
        italic = false
        face = name == "Cinema" ? "Rounded" : "System"
        box = "000000"
        edge = "000000"
        outline = name == "Large print" ? 0 : 1
        shadow = 0.8
        spacing = 0
        tracking = 0
        align = "Centre"
        top = false
    }
}

struct SubtitleText: View {
    let text: String
    let lifted: Bool
    private var style = CaptionOptions()
    @Environment(\.useHDRCaptionWhite) private var hdr

    init(_ text: String, lifted: Bool = false) {
        self.text = CaptionText.repair(text)
        self.lifted = lifted
    }

    private var lettering: some View {
        let s = style
        let edge = CaptionPalette.color(s.edge).opacity(s.outline > 0 ? 1 : 0)
        let w = CGFloat(s.outline)
        let font = s.font
        return Text(verbatim: text)
            .font(s.italic ? font.italic() : font)
            .tracking(CGFloat(s.tracking))
            .lineSpacing(CGFloat(s.spacing))
            .multilineTextAlignment(s.align == "Left" ? .leading : (s.align == "Right" ? .trailing : .center))
            .foregroundColor(CaptionPalette.foreground(s.ink, scale: hdr ? s.hdrWhite : 1))
            .shadow(color: edge, radius: 0, x: w, y: 0)
            .shadow(color: edge, radius: 0, x: -w, y: 0)
            .shadow(color: edge, radius: 0, x: 0, y: w)
            .shadow(color: edge, radius: 0, x: 0, y: -w)
            .shadow(color: .black.opacity(s.shadow), radius: 3, y: 1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(CaptionPalette.color(s.box).opacity(s.opacity))
            .cornerRadius(6)
    }

    var body: some View {
        GeometryReader { proxy in
            let h = proxy.size.height
            let inset = min(8, h * 0.1)
            lettering
                .padding(.horizontal, 20)
                .padding(style.top ? .top : .bottom, inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: style.top ? .top : .bottom)
                .animation(.easeInOut(duration: 0.2), value: lifted)
        }
        .allowsHitTesting(false)
    }
}

struct SubtitleSettingsPanel: View {
    private let titleDelay: Binding<Double>?

    init(titleDelay: Binding<Double>? = nil) {
        self.titleDelay = titleDelay
    }

    private var s = CaptionOptions()
    private static let faces = UIFont.familyNames.flatMap { UIFont.fontNames(forFamilyName: $0) }.sorted()
    @AppStorage("sub.delay") private var delay = 0.0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vertical

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        _ step: Double, percent: Bool = false) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text(percent ? String(format: "%.0f%%", value.wrappedValue * 100)
                             : String(format: "%g pt", value.wrappedValue))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step).accessibilityLabel(Text(title))
        }
    }

    private var typography: some View {
        Section("Text") {
            Picker("Font", selection: s.$face) {
                ForEach(["System", "Rounded", "Serif", "Mono"], id: \.self) { Text($0) }
                ForEach(Self.faces, id: \.self) { name in Text(verbatim: name).tag(name) }
            }
            slider("Size", s.$size, 0.5...2, 0.05, percent: true)
            ColorPicker("Text colour", selection: CaptionPalette.binding(s.$ink), supportsOpacity: false)
            HStack(spacing: 16) {
                ForEach(["white","yellow","cyan","green"], id: \.self) { key in
                    Button { s.ink = key } label: {
                        Circle().fill(CaptionPalette.color(key)).frame(width: 28, height: 28)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: s.ink == key ? 2 : 0).padding(-3))
                    }.buttonStyle(.plain).accessibilityLabel(Text(key))
                }
            }
            Toggle("Bold", isOn: s.$bold).tint(NetflixTheme.accent)
            if !s.bold {
                Picker("Weight", selection: s.$weight) {
                    ForEach(["Regular", "Medium", "Semibold"], id: \.self) { Text($0) }
                }
            }
            Toggle("Italic", isOn: s.$italic).tint(NetflixTheme.accent)
            slider("Letter spacing", s.$tracking, -2...6, 0.25)
            slider("Line spacing", s.$spacing, 0...16, 1)
            Picker("Line alignment", selection: s.$align) {
                ForEach(["Left", "Centre", "Right"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var contrast: some View {
        Section("Outline & shadow") {
            slider("Outline width", s.$outline, 0...4, 0.5)
            ColorPicker("Outline colour", selection: CaptionPalette.binding(s.$edge), supportsOpacity: false)
            slider("Shadow", s.$shadow, 0...1, 0.05, percent: true)
        }
        Section("Background & position") {
            ColorPicker("Background colour", selection: CaptionPalette.binding(s.$box), supportsOpacity: false)
            slider("Opacity", s.$opacity, 0...1, 0.05, percent: true)
            Picker("Position", selection: s.$top) {
                Text("Bottom").tag(false)
                Text("Top").tag(true)
            }.pickerStyle(.segmented)
            Picker("Anchor", selection: s.$placement) {
                Text("Inside picture").tag("Inside")
                Text("Below picture").tag("Below").disabled(s.top)
                Text("Custom").tag("Custom")
            }
            .onChange(of: s.top) { if $0 && s.placement == "Below" { s.placement = "Inside" } }
            if s.placement == "Custom" {
                slider("Adjustment", s.$adjustment, -100...100, 1)
            } else if s.placement == "Inside" {
                slider("Extra inset", s.$offset, 0...200, 4)
            }
            slider("HDR caption brightness", s.$hdrWhite, 0.4...1, 0.05, percent: true)
        }
    }

    private var preview: some View {
        ZStack {
            LinearGradient(colors: [.gray, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            SubtitleText("♪ One more song\nbefore sunrise ♪")
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16)
    }

    private func timing(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(.headline)
                Spacer()
                Text(String(format: "%+.2f s", value.wrappedValue)).monospacedDigit()
            }
            HStack(spacing: 4) {
                ForEach([-1.0, -0.05, 0.05, 1.0], id: \.self) { delta in
                    Button {
                        value.wrappedValue = ((value.wrappedValue + delta) * 20).rounded() / 20
                    } label: {
                        Text(String(format: "%+g", delta)).font(.subheadline.monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(NetflixTheme.input, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                    .accessibilityLabel(String(format: "%.2f seconds %@", abs(delta), delta < 0 ? "earlier" : "later"))
                }
            }
            Button("Reset delay") { value.wrappedValue = 0 }
                .buttonStyle(.borderless).disabled(value.wrappedValue == 0)
        }
    }

    private var controls: some View {
        List {
            Section {
                Menu("Apply a preset") {
                    ForEach(["Cinema", "Yellow", "Large print"], id: \.self) { name in
                        Button(name) { s.preset(name) }
                    }
                }
                Button("Reset appearance") { s.preset("Default") }
            } footer: {
                Text("Applies to text captions drawn by the app. Picture subtitles keep their original appearance.")
            }
            Section {
                if let titleDelay { timing("This video", value: titleDelay) }
                timing("Profile default", value: $delay)
            } header: { Text("Timing") } footer: {
                Text("Positive values show captions later. The video adjustment adds to your profile delay. Applies to add-on and FFmpeg captions. Apple’s native captions use the system clock.")
            }
            typography
            contrast
        }
    }

    var body: some View {
        Group {
            if vertical == .compact {
                HStack(spacing: 0) { preview.frame(maxWidth: 300); controls }
            } else {
                VStack(spacing: 0) { preview.frame(height: 170); controls }
            }
        }
        .tint(NetflixTheme.accent)
        .navigationTitle("Subtitle style")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
