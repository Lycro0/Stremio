import SwiftUI

/// The initial stays centred on launch. As each glyph unfolds, the entire
/// word shifts left to keep the growing mark balanced on the screen.
struct StremioMark: View {
    var elapsed: Double = 2
    var initialOnly = false

    private static let widths: [CGFloat] = [51, 51, 53, 45, 64, 16, 53]
    private let spacing: CGFloat = 9

    var body: some View {
        Canvas { context, size in
            let widths = Self.widths
            let markWidth = initialOnly ? widths[0] : widths.reduce(0, +) + spacing * 6
            let scale = min(size.width / markWidth, size.height / 100)
            let expansion = initialOnly ? 0 : min(1, max(0, (elapsed - 0.16) / 1.28))
            let visible = widths[0] + (markWidth - widths[0]) * CGFloat(expansion * expansion * (3 - 2 * expansion))
            context.translateBy(x: (size.width - visible * scale) / 2, y: (size.height - 100 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            var x: CGFloat = 0
            for i in widths.indices {
                if initialOnly && i > 0 { break }
                let width = widths[i]
                let reveal = i == 0 ? 1.0 : min(1, max(0, (elapsed - 0.15 - Double(i) * 0.18) / 0.26))
                if reveal > 0 {
                    var layer = context
                    layer.translateBy(x: x, y: 0)
                    layer.clip(to: Path(CGRect(x: 0, y: 0, width: width, height: CGFloat(reveal) * 100)))
                    layer.fill(Self.glyph(i, origin: x, extent: markWidth), with: .foreground, style: FillStyle(eoFill: true))
                }
                x += width + spacing
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Stremio")
    }

    private static func glyph(_ i: Int, origin: CGFloat, extent: CGFloat) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let distance = 2 * (x + origin) / extent - 1
            let height = extent < 60 ? 1 : 0.91 + 0.09 * distance * distance
            return CGPoint(x: x, y: y * height)
        }
        var path = Path()
        func polygon(_ vertices: [(CGFloat, CGFloat)]) {
            for (index, pair) in vertices.enumerated() {
                let p = point(pair.0, pair.1)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
        }
        switch i {
        case 0:
            path.move(to: point(51, 29))
            path.addLine(to: point(35, 29))
            path.addCurve(to: point(16, 25), control1: point(35, 9), control2: point(16, 11))
            path.addCurve(to: point(51, 74), control1: point(16, 43), control2: point(51, 46))
            path.addCurve(to: point(0, 71), control1: point(51, 109), control2: point(0, 111))
            path.addLine(to: point(16, 71))
            path.addCurve(to: point(35, 75), control1: point(16, 91), control2: point(35, 89))
            path.addCurve(to: point(0, 26), control1: point(35, 57), control2: point(0, 54))
            path.addCurve(to: point(51, 29), control1: point(0, -9), control2: point(51, -11))
            path.closeSubpath()
        case 1:
            polygon([(0,0),(51,0),(51,16),(34,16),(34,100),(17,100),(17,16),(0,16)])
        case 2:
            polygon([(0,0),(39,0),(51,12),(51,49),(40,60),(53,100),(35,100),(23,62),(16,62),(16,100),(0,100)])
            polygon([(16,16),(31,16),(35,20),(35,42),(31,46),(16,46)])
        case 3:
            polygon([(0,0),(45,0),(45,16),(16,16),(16,41),(40,41),(40,57),(16,57),(16,84),(45,84),(45,100),(0,100)])
        case 4:
            polygon([(0,0),(18,0),(32,46),(46,0),(64,0),(64,100),(49,100),(49,44),(36,83),(28,83),(15,44),(15,100),(0,100)])
        case 5:
            polygon([(0,0),(16,0),(16,100),(0,100)])
        default:
            path.addRoundedRect(in: CGRect(x: 0, y: 0, width: 53, height: 98), cornerSize: CGSize(width: 25, height: 23))
            path.addRoundedRect(in: CGRect(x: 16, y: 16, width: 21, height: 66), cornerSize: CGSize(width: 10, height: 10))
        }
        return path
    }
}
