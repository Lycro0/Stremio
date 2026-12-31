import Foundation
import SwiftUI

/// A skippable range of a video (seconds).
struct SkipSegment: Equatable {
    let start: Double
    let end: Double
    let kind: Kind

    enum Kind: Equatable {
        case intro, recap, credits, preview
    }

    func contains(_ time: Double) -> Bool { time >= start && time < end }
}

/// Intro/recap/credits lookup: TheIntroDB (IMDb / TMDB ids, same as desktop
/// app/src/theintrodb.rs) and AniSkip (anime via MAL id, Kitsu mapped to MAL).
/// Every failure returns [] silently. Results are cached in memory.
enum SkipSegments {
    private actor Cache {
        var segments: [String: [SkipSegment]] = [:]
        var kitsuToMal: [String: String] = [:]
        func get(_ key: String) -> [SkipSegment]? { segments[key] }
        func set(_ key: String, _ value: [SkipSegment]) { segments[key] = value }
        func mal(_ kitsu: String) -> String? { kitsuToMal[kitsu] }
        func setMal(_ kitsu: String, _ mal: String) { kitsuToMal[kitsu] = mal }
    }

    private static let cache = Cache()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    /// videoID formats: "tt123:1:2", "tt123", "tmdb:123:1:2", "kitsu:44042:1", "mal:123:1".
    /// `duration` (seconds) is optional; TheIntroDB uses it to match the cut and to
    /// close open-ended segments (credits running to the end).
    static func fetch(videoID: String?, mediaType: String, duration: Double? = nil) async -> [SkipSegment] {
        guard let videoID, !videoID.isEmpty else { return [] }
        let duration = duration.flatMap { $0.isFinite && $0 > 0 && $0 < Double(Int.max / 1000) ? $0 : nil }
        let durationKey = duration.map { String(Int($0)) } ?? "-"
        let key = "\(videoID)|\(mediaType)|\(durationKey)"
        if let cached = await cache.get(key) { return cached }

        let parts = videoID.split(separator: ":").map(String.init)
        var result: [SkipSegment] = []
        switch parts.first?.lowercased() {
        case "kitsu":
            if parts.count >= 3, let ep = Int(parts[2]), let mal = await malID(forKitsu: parts[1]) {
                result = await aniSkip(malID: mal, episode: ep, duration: duration)
            }
        case "mal":
            if parts.count >= 3, let ep = Int(parts[2]) {
                result = await aniSkip(malID: parts[1], episode: ep, duration: duration)
            }
        case "tmdb":
            if parts.count >= 2 {
                result = await theIntroDB(idType: "tmdb_id", id: parts[1],
                                          season: parts.count >= 4 ? Int(parts[2]) : nil,
                                          episode: parts.count >= 4 ? Int(parts[3]) : nil,
                                          duration: duration)
            }
        default:
            if let first = parts.first, first.hasPrefix("tt") {
                result = await theIntroDB(idType: "imdb_id", id: first,
                                          season: parts.count >= 3 ? Int(parts[1]) : nil,
                                          episode: parts.count >= 3 ? Int(parts[2]) : nil,
                                          duration: duration)
            }
        }
        result.sort { $0.start < $1.start }
        guard !Task.isCancelled else { return [] }
        if !result.isEmpty { await cache.set(key, result) }
        return result
    }

    // MARK: TheIntroDB (GET https://api.theintrodb.org/v3/media)

    private struct TidbSegment: Decodable { let start_ms: Double?; let end_ms: Double? }
    private struct TidbResponse: Decodable {
        let intro: [TidbSegment]?
        let recap: [TidbSegment]?
        let credits: [TidbSegment]?
        let preview: [TidbSegment]?
    }

    private static func theIntroDB(idType: String, id: String, season: Int?, episode: Int?,
                                   duration: Double?) async -> [SkipSegment] {
        var comps = URLComponents(string: "https://api.theintrodb.org/v3/media")!
        var items: [URLQueryItem] = []
        if let duration, duration > 0 {
            items.append(URLQueryItem(name: "duration_ms", value: String(Int(duration) * 1000)))
        }
        items.append(URLQueryItem(name: idType, value: id))
        if let season { items.append(URLQueryItem(name: "season", value: String(season))) }
        if let episode { items.append(URLQueryItem(name: "episode", value: String(episode))) }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue("TheIntroDB Stremio Native Client", forHTTPHeaderField: "User-Agent")
        guard let response: TidbResponse = await getJSON(request) else { return [] }

        func map(_ list: [TidbSegment]?, _ kind: SkipSegment.Kind) -> [SkipSegment] {
            (list ?? []).compactMap { seg in
                let start = (seg.start_ms ?? 0) / 1000
                guard let end = seg.end_ms.map({ $0 / 1000 }) ?? duration, end > start else { return nil }
                return SkipSegment(start: start, end: end, kind: kind)
            }
        }
        return map(response.intro, .intro) + map(response.recap, .recap)
            + map(response.credits, .credits) + map(response.preview, .preview)
    }

    // MARK: AniSkip (GET https://api.aniskip.com/v2/skip-times/{mal}/{ep})

    private struct AniSkipResponse: Decodable {
        struct Result: Decodable {
            struct Interval: Decodable { let startTime: Double; let endTime: Double }
            let interval: Interval
            let skipType: String
        }
        let found: Bool
        let results: [Result]?
    }

    private static func aniSkip(malID: String, episode: Int, duration: Double?) async -> [SkipSegment] {
        guard let numericID = Int(malID), numericID > 0,
              var comps = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(numericID)/\(episode)") else { return [] }
        var items = ["op", "ed", "recap", "mixed-op", "mixed-ed"].map {
            URLQueryItem(name: "types[]", value: $0)
        }
        items.append(URLQueryItem(name: "episodeLength", value: String(Int(duration ?? 0))))
        comps.queryItems = items
        guard let url = comps.url,
              let response: AniSkipResponse = await getJSON(URLRequest(url: url)),
              response.found else { return [] }
        return (response.results ?? []).compactMap { r in
            let kind: SkipSegment.Kind
            switch r.skipType {
            case "op", "mixed-op": kind = .intro
            case "ed", "mixed-ed": kind = .credits
            case "recap": kind = .recap
            default: return nil
            }
            guard r.interval.endTime > r.interval.startTime else { return nil }
            return SkipSegment(start: r.interval.startTime, end: r.interval.endTime, kind: kind)
        }
    }

    // MARK: Kitsu -> MAL (GET https://kitsu.io/api/edge/anime/{id}/mappings)

    private struct KitsuMappings: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable { let externalSite: String; let externalId: String }
            let attributes: Attributes
        }
        let data: [Item]
    }

    private static func malID(forKitsu kitsuID: String) async -> String? {
        if let cached = await cache.mal(kitsuID) { return cached }
        guard let url = URL(string: "https://kitsu.io/api/edge/anime/\(kitsuID)/mappings?filter[externalSite]=myanimelist/anime") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
        guard let response: KitsuMappings = await getJSON(request),
              let mal = response.data.first(where: { $0.attributes.externalSite == "myanimelist/anime" })?
                .attributes.externalId else { return nil }
        await cache.setMal(kitsuID, mal)
        return mal
    }

    private static func getJSON<T: Decodable>(_ request: URLRequest) async -> T? {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            return nil
        }
    }
}

/// "Skip Intro" / "Skip Recap" / "Skip Credits" pill, OLED black with red accent.
struct SkipButton: View {
    @AppStorage("keys.skip") private var skipKey = "Return"
    let segment: SkipSegment
    let action: () -> Void

    init(segment: SkipSegment, action: @escaping () -> Void) {
        self.segment = segment
        self.action = action
    }

    private static let accent = Color(red: 0.98, green: 0.16, blue: 0.24)

    private var title: String {
        switch segment.kind {
        case .intro: return "Skip Intro"
        case .recap: return "Skip Recap"
        case .credits: return "Skip Credits"
        case .preview: return "Skip Preview"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold))
                Image(systemName: "forward.end.fill").font(.caption.weight(.bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.black))
            .overlay(Capsule().stroke(Self.accent, lineWidth: 1.5))
            .shadow(color: Self.accent.opacity(0.35), radius: 6)
        }
        .buttonStyle(.plain)
        .externalKey(skipKey)
        .accessibilityLabel(title)
    }
}
