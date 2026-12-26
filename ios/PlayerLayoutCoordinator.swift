import SwiftUI

/// Measured in the safe container. Only the movie and gesture recognizer
/// extend under the island. Use sibling frames to avoid hard-coded HUD offsets.
struct PlayerLayoutCoordinator {
    enum Part: Hashable { case header, footer, cards, transport }
    struct Frames: PreferenceKey {
        static var defaultValue: [Part: CGRect] = [:]
        static func reduce(value: inout [Part: CGRect], nextValue: () -> [Part: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
        }
    }
    var frames: [Part: CGRect] = [:]

    func available(in size: CGSize, controls: Bool) -> CGRect {
        let safe = CGRect(origin: .zero, size: size)
        let header = frames[.header]?.maxY ?? (controls ? 64 : 0)
        var bottom = frames[.footer]?.minY ?? (controls ? size.height - 106 : size.height)
        if let cards = frames[.cards], !cards.isEmpty { bottom = min(bottom, cards.minY) }
        let top = header + 10
        return CGRect(x: 0, y: top, width: safe.width, height: max(0, bottom - 12 - top))
    }
}

extension View {
    func playerRegion(_ key: PlayerLayoutCoordinator.Part) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: PlayerLayoutCoordinator.Frames.self,
                                   value: [key: geometry.frame(in: .named("Cinema.safe"))])
        })
    }
}

extension PlayerLayoutCoordinator {
    /// All inputs use Cinema.safe point coordinates. Keep two readable lines
    /// even when using the lower letterbox area or compact landscape chrome.
    func captions(in size: CGSize, picture: CGRect, controls: Bool, top: Bool,
                  placement: String, offset: CGFloat, lineBlock: CGFloat) -> CGRect {
        var region = available(in: size, controls: controls)
        guard !region.isEmpty else { return .zero }
        if controls, let buttons = frames[.transport], region.intersects(buttons) {
            let high = max(0, buttons.minY - 6 - region.minY)
            let low = max(0, region.maxY - buttons.maxY - 6)
            if top ? high >= lineBlock || high >= low : low < lineBlock && high > low {
                region.size.height = high
            } else {
                region.origin.y = region.maxY - low
                region.size.height = low
            }
        }
        guard !region.isEmpty else { return .zero }
        let video = picture.isEmpty ? region : picture
        let room = min(region.height, lineBlock)
        if top {
            let y = min(region.maxY - room, max(region.minY, video.minY + 8 + offset))
            return CGRect(x: 0, y: y, width: size.width, height: region.maxY - y)
        }
        if placement == "Below", video.maxY >= region.minY, region.maxY - video.maxY >= lineBlock + 8 {
            return CGRect(x: 0, y: video.maxY + 8, width: size.width, height: lineBlock)
        }
        let desiredBottom = video.maxY - 8 - offset
        let bottom = max(region.minY + room, min(region.maxY, desiredBottom))
        return CGRect(x: 0, y: region.minY, width: size.width, height: bottom - region.minY)
    }
}

private struct HDRCaptionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var useHDRCaptionWhite: Bool {
        get { self[HDRCaptionKey.self] }
        set { self[HDRCaptionKey.self] = newValue }
    }
}
