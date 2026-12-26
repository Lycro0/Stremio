import Foundation

// The existing resolver, player, and library already use these identities and units.
// Keep a single representation across old and new features.
typealias StremioAddon = Addon
typealias VideoEpisode = Episode
typealias StreamItem = Source
typealias WatchProgress = LibraryEntry

struct CatalogRequest {
    let manifest: URL
    let catalog: StremioAddon.Catalog
    var search: String = ""
    var genre: String? = nil
    var skip: Int = 0

    func endpoint() throws -> URL {
        guard skip >= 0 else { throw URLError(.badURL) }
        return try catalog.url(manifest, search: search, genre: genre, skip: skip)
    }
}

struct MetaItem {
    let title: Title
    let raw: API.Object

    var overview: String { raw["description"] as? String ?? "" }
    var episodes: [VideoEpisode] {
        let all = API.parseEpisodes(["meta": raw])
        let grouped = Dictionary(grouping: all, by: { $0.id })
        return all.filter { grouped[$0.id]?.count == 1 }
    }
    var genres: [String] {
        let direct = raw["genres"] as? [String] ?? raw["genre"] as? [String] ?? []
        if !direct.isEmpty { return direct }
        let links = raw["links"] as? [API.Object] ?? []
        return links.filter { ($0["category"] as? String) == "Genres" }.compactMap { $0["name"] as? String }
    }

    /// Merge sparse metadata responses without replacing the catalog identity.
    init(title: Title, raw: API.Object) {
        self.title = title
        // Some series metadata includes coordinates and air dates without a
        // video ID. Keep the same fallback as the release calendar.
        var normalized = raw
        if title.type == "series", let videos = raw["videos"] as? [API.Object] {
            normalized["videos"] = videos.map { video -> API.Object in
                guard (video["id"] as? String ?? "").isEmpty,
                      let season = video["season"] as? Int, season >= 0,
                      let episode = video["episode"] as? Int, episode >= 0 else { return video }
                var copy = video
                copy["id"] = EpisodeIdentityResolver.canonicalID(parent: title.id, season: season, number: episode)
                return copy
            }
        }
        self.raw = normalized
    }
}

/// A provider track, separate from the player's embedded stream selection.
struct SubtitleTrack: Identifiable, Hashable {
    let id: String
    let language: String
    let url: URL
    let forced: Bool
    let hearingImpaired: Bool

    init?(_ item: API.Object) {
        guard let raw = item["url"] as? String, let link = URL(string: raw),
              link.scheme == "https", link.host != nil else { return nil }
        id = item["id"] as? String ?? raw
        language = item["lang"] as? String ?? "und"
        url = link
        forced = item["forced"] as? Bool ?? false
        hearingImpaired = item["hearingImpaired"] as? Bool ?? false
    }
}
