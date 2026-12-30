import Foundation

enum ArtworkSlot: String, Hashable {
    case portrait, poster, billboard, backdrop, logo, episode, ambient, detailPoster
}

struct ArtworkURLResolver: Hashable {
    let url: URL
    let slot: ArtworkSlot
    let width: Int
    let height: Int
    let fit: Bool
    let scale: CGFloat
    let mediaID: String
    init?(_ url: URL?, _ size: CGSize, _ scale: CGFloat, fit: Bool = false,
          slot: ArtworkSlot = .poster, mediaID: String? = nil) {
        guard let url, ["https","http"].contains(url.scheme?.lowercased() ?? ""),
              scale.isFinite, scale > 0, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        self.url = url
        self.scale = scale
        self.slot = slot
        self.fit = fit
        width = Int(min(8192, ceil(size.width * scale)))
        height = Int(min(8192, ceil(size.height * scale)))
        self.mediaID = mediaID ?? Self.identity(url)
    }

    /// Reserve at most 12 megapixels per decoded frame. A portrait fallback
    /// in a wide slot is aspect-fit by the view, so size it the same way here.
    func thumbnailEdge(width w: Int, height h: Int) -> Int {
        guard w > 0, h > 0 else { return 1 }
        let x = Double(width) / Double(w), y = Double(height) / Double(h)
        let scale = fit || (width > height && h > w) ? min(x, y) : max(x, y)
        let budget = (12_000_000.0 / (Double(w) * Double(h))).squareRoot()
        let longest = Double(max(w, h)) * min(1, scale, budget)
        return max(1, Int(min(8192, ceil(longest))))
    }

    private static func identity(_ url: URL) -> String {
        let parts = url.pathComponents
        switch url.host?.lowercased() {
        case "image.tmdb.org" where parts.count >= 5:
            return "tmdb/" + parts.dropFirst(4).joined(separator: "/")
        case "images.metahub.space" where parts.count >= 4:
            return "meta/" + parts.dropFirst(3).joined(separator: "/")
        case "episodes.metahub.space": return url.deletingLastPathComponent().absoluteString
        default: return url.absoluteString
        }
    }
    // Include source identity to distinguish editions, signed resources and changed artwork.
    var cacheKey: NSString {
        "\(mediaID)|\(slot.rawValue)|\(width)x\(height)|\(fit)|\(url.absoluteString)" as NSString
    }
    var candidates: [URL] {
        guard slot != .ambient, var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.user == nil, c.password == nil else { return [url] }
        var paths = [String]()
        let p = c.percentEncodedPath.components(separatedBy: "/")
        func variant(_ i: Int, _ value: String) {
            var copy = p
            copy[i] = value
            paths.append(copy.joined(separator: "/"))
        }
        switch c.host?.lowercased() {
        case "image.tmdb.org" where p.count >= 5 && p[1] == "t" && p[2] == "p":
            if p[3] == "original" { return [url] }
            let tier: String
            switch slot {
            case .poster: tier = width <= 500 ? "w500" : "w780"
            case .billboard, .detailPoster: tier = width > 780 ? "original" : "w780"
            case .backdrop: tier = max(width, (height * 16 + 8) / 9) > 1280 ? "original" : "w1280"
            case .episode: tier = width > 780 ? "w1280" : "w780"
            case .logo: tier = url.pathExtension.lowercased() == "svg" ? "original" : "w500"
            case .portrait, .ambient: return [url]
            }
            if tier == "original" || !p[3].hasPrefix("w") ||
                (Int(p[3].dropFirst()) ?? 0) < (Int(tier.dropFirst()) ?? 0) {
                variant(3, tier)
            }
            if slot == .episode && !paths.isEmpty { variant(3, "original") }
        case "images.metahub.space" where p.count >= 4:
            if p[2] == "large" || p[2] == "original" { break }
            switch p[1] {
            case "background": variant(2, "large")
            case "logo": variant(2, "medium")
            case "poster":
                if width > 500 || slot == .billboard || slot == .detailPoster { variant(2,"large") }
                variant(2,"medium")
            default: break
            }
        case "episodes.metahub.space" where p.count >= 5:
            let last = p.count - 1
            if p[last].hasPrefix("w"), let size = Int(p[last].dropFirst().prefix(while: { $0.isNumber })) {
                if width > 780 && size < 1280 { variant(last,"w1280.jpg") }
                if size < 780 { variant(last,"w780.jpg") }
            }
        case "i.ytimg.com" where p.last == "hqdefault.jpg":
            variant(p.count - 1, "maxresdefault.jpg")
        default: break
        }
        var seen = Set<URL>()
        return (paths.compactMap { path -> URL? in
            c.percentEncodedPath = path
            return c.url
        } + [url]).filter { seen.insert($0).inserted }
    }

    func firstAvailable<T>(_ load: (URL) async -> T?) async -> T? {
        for candidate in candidates {
            if Task.isCancelled { return nil }
            if let value = await load(candidate) { return value }
        }
        return nil
    }
}
