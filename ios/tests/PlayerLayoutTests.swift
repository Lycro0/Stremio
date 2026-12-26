import Foundation

@main struct PlayerLayoutTests {
    static func main() {
        var layout = PlayerLayoutCoordinator()
        for size in [CGSize(width: 440, height: 860), CGSize(width: 840, height: 390)] {
            let frame = CGRect(origin: .zero, size: size)
            layout.frames = [.header: CGRect(x: 0, y: 0, width: size.width, height: 84),
                             .footer: CGRect(x: 0, y: size.height - 100, width: size.width, height: 100),
                             .transport: CGRect(x: 0, y: size.height / 2 - 36, width: size.width, height: 72)]
            for anchor in ["Inside", "Below", "Custom"] {
                for top in [false, true] {
                    let rect = layout.captions(in: size, picture: frame, controls: true, top: top,
                                               placement: anchor, offset: 100, lineBlock: 74)
                    precondition(!rect.isEmpty && frame.contains(rect))
                    for obstacle in layout.frames.values { precondition(!rect.intersects(obstacle)) }
                }
            }
        }
        layout.frames = [:]
        let picture = CGRect(x: 0, y: 354, width: 440, height: 248)
        let rect = layout.captions(in: CGSize(width: 440, height: 956), picture: picture,
                                    controls: false, top: false, placement: "Inside", offset: 0, lineBlock: 74)
        precondition(rect.maxY == 594)
        print("Player layout tests passed (13 cases)")
    }
}
