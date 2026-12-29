import Foundation

#if targetEnvironment(simulator) || !os(iOS)
/// Opt in with the launch argument -StremioFixtures. The reserved .invalid
/// transport is an identifier only. Fixture requests never touch URLSession.
struct DemoCatalog: AddonClient {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-StremioFixtures")
    static let manifest = URL(string: "https://fixtures.invalid/manifest.json")!
    static let genres = ["Drama", "Mystery", "Adventure", "Sci-Fi", "Comedy", "Thriller"]
    private static let descriptor: API.Object = [
        "type": "mixed", "id": "weekly", "name": "This Week’s Picks",
        "extraSupported": ["genre", "skip", "search"], "genres": genres
    ]
    static let catalog = StremioAddon.Catalog(descriptor)!

    private static let stories: [(name: String, hook: String)] = [
        ("Night Signal", "A missing pilot’s voice comes through a radio that lost power decades ago."),
        ("The Orchard", "Two sisters return to the farm where their mother hid her last letter."),
        ("Driftline", "A cartographer races to map a coastline that redraws itself at dawn."),
        ("Low Orbit", "Two stranded astronauts disagree about what they see below their capsule."),
        ("Late Checkout", "A hotel night clerk becomes an unlikely celebrity after a booking mix-up."),
        ("Last Ferry", "The last passenger to board recognises everyone except the captain."),
        ("Northbound", "An amateur cyclist follows her father’s handwritten route across the Highlands."),
        ("The Other Key", "A travelling locksmith discovers a key that fits every door on one street."),
        ("Paper Wings", "Four neighbours build an aircraft in the courtyard of their flats."),
        ("Red Horizon", "A botanist discovers music in the movements of a distant planet’s plants."),
        ("Small Hours", "The staff of a midnight bakery decide to open for breakfast."),
        ("The Long Way Back to December", "A witness pieces together a winter night using only bus receipts.")
    ]

    static let titles: [Title] = stories.enumerated().compactMap { index, story in
        Title(["id": "demo-\(index)", "type": index.isMultiple(of: 2) ? "series" : "movie",
               "name": story.name])
    }

    static func meta(_ title: Title) -> API.Object {
        guard let index = titles.firstIndex(where: { $0.id == title.id }) else { return [:] }
        var result: API.Object = [
            "id": title.id, "name": title.name, "type": title.type,
            "genres": [genres[index % genres.count], genres[(index + 1) % genres.count]],
            "description": stories[index].hook, "releaseInfo": String(2025 - index % 4),
            "runtime": title.type == "movie" ? "107 min" : "42 min"
        ]
        if title.type == "series" {
            let videos: [API.Object] = (0..<8).map { n in
                let season = n / 4 + 1
                let episode = n % 4 + 1
                return ["id": "\(title.id):\(season):\(episode)", "season": season,
                        "episode": episode, "title": "Part \(n + 1)", "runtime": "42 min"]
            }
            result["videos"] = videos
        }
        return result
    }

    static let library: [API.Object] = titles.prefix(6).enumerated().map { index, title in
        let stamp = "2025-06-1\(index)T18:00:00Z"
        let videoID = title.type == "movie" ? title.id : "\(title.id):1:2"
        let state: API.Object = [
            "timeOffset": index == 4 ? 0 : (index + 1) * 310_000,
            "duration": title.type == "movie" ? 6_420_000 : 2_520_000,
            "video_id": videoID, "lastWatched": stamp, "flaggedWatched": index == 4 ? 1 : 0
        ]
        return ["_id": title.id, "type": title.type, "name": title.name,
                "_ctime": stamp, "_mtime": stamp, "state": state]
    }

    func addon(at manifest: URL) async throws -> StremioAddon {
        guard manifest == Self.manifest else { throw URLError(.resourceUnavailable) }
        let record: API.Object = ["id": "local.fixtures", "name": "Offline Preview", "version": "1.0.0",
                                  "catalogs": [Self.descriptor], "resources": ["catalog", "meta"]]
        return StremioAddon(["transportUrl": manifest.absoluteString, "manifest": record])
    }

    func titles(_ request: CatalogRequest) async throws -> [Title] {
        try Task.checkCancellation()
        guard request.skip >= 0 else { throw URLError(.badURL) }
        let results = Self.titles.filter { title in
            guard request.catalog.isMixed || title.type == request.catalog.type else { return false }
            guard request.search.isEmpty || title.name.localizedCaseInsensitiveContains(request.search) else { return false }
            guard let genre = request.genre else { return true }
            return MetaItem(title: title, raw: Self.meta(title)).genres.contains(genre)
        }
        return Array(results.dropFirst(request.skip))
    }

    func metadata(_ title: Title, manifest: URL) async throws -> MetaItem {
        try Task.checkCancellation()
        let raw = Self.meta(title)
        guard !raw.isEmpty else { throw URLError(.resourceUnavailable) }
        return MetaItem(title: title, raw: raw)
    }
}

#else
// Preserve shared branches without compiling fixture content into the IPA.
enum DemoCatalog {
    static let enabled = false
    static let library: [API.Object] = []
    static func meta(_ title: Title) -> API.Object { [:] }
}
#endif
