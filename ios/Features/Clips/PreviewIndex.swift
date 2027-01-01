import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Only use the structured title record. The site's global video and recommendations
/// can be for unrelated titles. No script execution, cookies or persisted video.
struct ReviewPage: Equatable {
    var trailer: URL?
    var page: URL?
    var critics: String?
    var audience: String?
    var reviews: Int?
    var audienceCount: String?
    var certificate: String?
    var service: String?
    var duration: String?

    static func slug(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: "_")
    }

    static func parse(_ html: String, name: String, series: Bool, year: String) -> Self? {
        typealias Object = [String: Any]
        let prefix = "https://www.rottentomatoes.com/" + (series ? "tv/" : "m/")
        guard let start = html.range(of: "application/ld+json\">"),
              let end = html[start.upperBound...].range(of: "</script>"),
              let data = try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8)) as? Object,
              data["@type"] as? String == (series ? "TVSeries" : "Movie"),
              let canonical = data["url"] as? String, canonical.hasPrefix(prefix),
              let date = data["dateCreated"] as? String, year.count == 4, date.prefix(4) == year,
              let label = data["name"] as? String,
              slug(label) == slug(name) || slug(label) == slug(name) + "_" + year else { return nil }
        var result = Self()
        result.page = URL(string: canonical)
        result.certificate = data["contentRating"] as? String
        if let video = data["video"] as? Object, video["sourceOrganization"] as? String == "MPX",
           let text = video["name"] as? String, text.localizedCaseInsensitiveContains("trailer"),
           !text.localizedCaseInsensitiveContains("red band"),
           let path = video["contentUrl"] as? String, path.hasPrefix(canonical + "/videos/") {
            let id = String(path.dropFirst((canonical + "/videos/").count))
            if (6...24).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || $0 == "_" || $0 == "-") }) {
                result.trailer = URL(string: "https://link.theplatform.com/s/NGweTC/media/" + id + "?formats=M3U+none")
                result.duration = video["duration"] as? String
            }
        }
        // Older series can list the series trailer only in the title's video carousel.
        // Stay inside one tile and check its own caption, provider and public ID.
        if result.trailer == nil, let start = html.range(of: "data-qa=\"videos-carousel\""),
           let end = html[start.upperBound...].range(of: "</carousel-slider>") {
            for fragment in html[start.upperBound..<end.lowerBound].components(separatedBy: "<tile-video").dropFirst() {
                guard let close = fragment.range(of: "</tile-video>") else { continue }
                let tile = fragment[..<close.lowerBound]
                func attr(_ name: String) -> String? {
                    guard let a = tile.range(of: name + "=\""), let b = tile[a.upperBound...].firstIndex(of: "\"") else { return nil }
                    return String(tile[a.upperBound..<b])
                }
                guard let caption = attr("alt"), let colon = caption.lastIndex(of: ":"),
                      slug(String(caption[..<colon])) == slug(name),
                      let provider = attr("data-mpx-id"), !provider.isEmpty, provider.allSatisfy(\.isNumber),
                      let id = attr("data-public-id"), (6...24).contains(id.count),
                      id.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || $0 == "_" || $0 == "-") }) else { continue }
                let label = slug(String(caption[caption.index(after: colon)...]))
                guard ["series_trailer", "official_trailer", "trailer", "season_1_trailer", "trailer_1", "trailer_2", "trailer_3"].contains(label) else { continue }
                result.trailer = URL(string: "https://link.theplatform.com/s/NGweTC/media/" + id + "?formats=M3U+none")
                break
            }
        }
        if let aggregate = data["aggregateRating"] as? Object {
            result.reviews = aggregate["reviewCount"] as? Int
            if let score = aggregate["ratingValue"] as? String, let n = Int(score), (0...100).contains(n) {
                result.critics = score + "%"
            }
        }
        if let a = html.range(of: "{\"audienceScore\":"),
           let b = html[a.upperBound...].range(of: "</script>"),
           let scores = try? JSONSerialization.jsonObject(with: Data(html[a.lowerBound..<b.lowerBound].utf8)) as? Object {
            if let audience = scores["audienceScore"] as? Object,
               let value = audience["scorePercent"] as? String, value.hasSuffix("%"),
               let n = Int(value.dropLast()), (0...100).contains(n) {
                result.audience = value
                result.audienceCount = audience["bandedRatingCount"] as? String
            }
            if let cta = scores["cta"] as? Object, let service = cta["affiliate"] as? String {
                result.service = ["netflix": "Netflix", "hulu": "Hulu", "disney-plus": "Disney+",
                                  "paramount-plus": "Paramount+", "apple-tv-plus": "Apple TV+",
                                  "peacock": "Peacock", "max": "Max", "prime-video": "Prime Video"][service]
            }
        }
        return result
    }
}

actor PreviewIndex {
    static let shared = PreviewIndex()
    private var pending = [String: Task<ReviewPage, Never>]()
    private var cache = [String: (Date, ReviewPage)]()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 4
        return URLSession(configuration: config)
    }()

    func lookup(_ name: String, series: Bool, year: String) async -> ReviewPage {
        let slug = ReviewPage.slug(name)
        let year = String(year.prefix(4))
        guard year.count == 4, Int(year) != nil, (1...128).contains(slug.count), !Task.isCancelled else { return ReviewPage() }
        let base = "https://www.rottentomatoes.com/" + (series ? "tv/" : "m/") + slug
        let key = base + "/" + year
        if let (expiry, value) = cache[key], expiry > Date() { return value }
        if let task = pending[key] { return await task.value }
        let task = Task { [session] in
            for candidate in [base, base + "_" + year] {
                guard let url = URL(string: candidate) else { continue }
                do {
                    let (data, response) = try await session.data(from: url)
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          response.url?.host == "www.rottentomatoes.com", data.count < 2_000_000,
                          let page = ReviewPage.parse(String(decoding: data, as: UTF8.self), name: name, series: series, year: year)
                    else { continue }
                    return page
                } catch { break }
            }
            return ReviewPage()
        }
        pending[key] = task
        let value = await task.value
        pending[key] = nil
        if cache.count >= 128, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) { cache[oldest.key] = nil }
        cache[key] = (Date().addingTimeInterval(value.page == nil ? 90 : 1800), value)
        return value
    }
}
