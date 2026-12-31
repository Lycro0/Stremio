import Foundation

protocol ManifestFetching {
    func addon(at manifest: URL) async throws -> StremioAddon
}

protocol CatalogServing {
    func titles(_ request: CatalogRequest) async throws -> [Title]
    func metadata(_ title: Title, manifest: URL) async throws -> MetaItem
}

protocol AddonClient: ManifestFetching, CatalogServing {}

enum StremioServices {
    static let client: any AddonClient = {
        #if targetEnvironment(simulator) || !os(iOS)
        if DemoCatalog.enabled { return DemoCatalog() }
        #endif
        return NetworkAddonClient()
    }()
}

struct NetworkAddonClient: AddonClient {
    func addon(at manifest: URL) async throws -> StremioAddon {
        guard let url = API.normalizeManifestURL(manifest.absoluteString) else { throw URLError(.badURL) }
        let record = try await API.addonRecord(manifestURL: url)
        return StremioAddon(record)
    }

    func titles(_ request: CatalogRequest) async throws -> [Title] {
        try Task.checkCancellation()
        let payload = try await API.fetch(request.endpoint())
        try Task.checkCancellation()
        let titles = try Self.parseTitles(payload)
        if request.manifest == API.cinema.appendingPathComponent("manifest.json"),
           let rows = payload["metas"] as? [API.Object] {
            for row in rows.prefix(100) { CatalogPreviews.store(row) }
        }
        return titles
    }

    /// Preserve provider order, even when a mixed catalog reuses IDs across types.
    static func parseTitles(_ payload: API.Object) throws -> [Title] {
        guard let results = payload["metas"] as? [API.Object] else {
            throw URLError(.cannotParseResponse)
        }
        var seen = Set<String>()
        return results.compactMap(Title.init).filter { seen.insert($0.type + "|" + $0.id).inserted }
    }

    func metadata(_ title: Title, manifest: URL) async throws -> MetaItem {
        try Task.checkCancellation()
        let endpoint = try StremioAddon.endpoint(manifest, "meta", title.type, title.id)
        let payload = try await API.fetch(endpoint)
        guard let raw = payload["meta"] as? API.Object else { throw URLError(.cannotParseResponse) }
        return MetaItem(title: title, raw: raw)
    }
}

/// Keep a short-lived, memory-only projection of the public Cinemeta catalog.
/// Private add-on data and episode lists never enter the shared cache.
enum CatalogPreviews {
    private final class Entry {
        let record: API.Object
        let created = Date()
        init(_ record: API.Object) { self.record = record }
    }
    private static let entries: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 240
        return cache
    }()
    private static let fields: Set<String> = [
        "type", "id", "name", "poster", "background", "logo", "year", "releaseInfo", "released", "first_air_date", "release_date", "runtime",
        "tagline", "genres", "genre", "description", "trailerStreams", "trailers", "trailer", "ageRating",
        "certification", "moviedb_id", "imdbRating", "ratings", "country", "status", "language", "awards"
    ]

    static func store(_ raw: API.Object) {
        guard let title = Title(raw), raw["background"] is String, raw["description"] is String,
              raw["year"] != nil || raw["releaseInfo"] != nil else { return }
        var record = raw.filter { fields.contains($0.key) }
        if let videos = raw["videos"] as? [API.Object] {
            let seasons = videos.compactMap { $0["season"] as? Int }.filter { $0 > 0 }
            record["catalogSeasons"] = Set(seasons).count
            record["catalogEpisodes"] = seasons.count
        }
        entries.setObject(Entry(record), forKey: (title.type + "/" + title.id) as NSString)
    }

    static func read(_ title: Title, from provider: URL) -> MetaItem? {
        guard provider == API.cinema.appendingPathComponent("manifest.json"),
              let entry = entries.object(forKey: (title.type + "/" + title.id) as NSString),
              entry.record["name"] as? String == title.name,
              entry.created.timeIntervalSinceNow > -600 else { return nil }
        return MetaItem(title: title, raw: entry.record)
    }
}
