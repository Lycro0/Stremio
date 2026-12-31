import Foundation

@main struct CoreTests {
    static func main() async throws {
        func state(_ input: String, _ submitted: String, _ resultsFor: String,
                   rows: Bool = true, loading: Bool = false, titles: Bool = false,
                   failed: Bool = false) -> SearchPresentation {
            SearchPresentation.resolve(input: input, submitted: submitted, resultsFor: resultsFor,
                                       hasRows: rows, loading: loading, hasTitles: titles, failed: failed)
        }
        precondition(state("", "a", "a", titles: true) == .recent)
        precondition(state("b", "a", "a", titles: true) == .searching)
        precondition(state("b", "b", "a", titles: true) == .searching)
        precondition(state("a", "a", "a", rows: false) == .searching)
        precondition(state("a", "a", "a", loading: true) == .results)
        precondition(state("a", "a", "a", failed: true) == .unavailable)
        precondition(state("a", "a", "a", titles: true, failed: true) == .results)
        precondition(state("a", "a", "a") == .empty)
        precondition(Browse.imdbID(" tt1234567\n") == "tt1234567")
        precondition(Browse.imdbID("https://www.imdb.com/title/tt12345678/?src=foo") == "tt12345678")
        precondition(Browse.imdbID("https://imdb.com.invalid/title/tt1234567") == nil)
        precondition(Browse.imdbID("tt1234567:1:1") == nil)
        precondition(Browse.imdbID("東京 이야기") == nil)
        precondition(Browse.isChart(name: "This week's Top 10 shows", key: "custom"))
        precondition(!Browse.isChart(name: "Popular", key: "top"))
        precondition(!Browse.isChart(name: "Top 100", key: "list"))
        let season = (0..<2400).map { Episode(id: "opaque-\($0)", name: "Épisode \($0)", season: 8, number: $0) }
        precondition(Browse.episodes(in: season, matching: " 1456 ") { _ in fatalError() }.first?.id == "opaque-1456")
        precondition(Browse.episodes(in: season, matching: "épisode 1951") { $0.name }.count == 1)
        precondition(Browse.episodes(in: season, matching: "Épisode") { _ in nil }.isEmpty)
        precondition(Browse.episodes(in: season, matching: "") { _ in nil }.count == season.count)
        var received = [Int: Int]()
        await Browse.load(Array(0..<200), limit: 3, fetch: { $0 * 2 }, receive: { received[$0] = $1 })
        precondition(received.count == 200 && received[42] == 84)
        print("Search presentation and browse tests passed")
        precondition(WatchValues.number("NaN") == 0)
        precondition(WatchValues.number("1e90") == 0)
        precondition(WatchValues.number(Double.infinity) == 0)
        precondition(WatchValues.number(-1) == 0)
        precondition(WatchValues.number("90001") == 90001)
        precondition(WatchValues.remaining(milliseconds: 29999) == "Less than a minute left")
        precondition(WatchValues.remaining(milliseconds: 60000) == "1 min left")
        precondition(WatchValues.remaining(milliseconds: 60001) == "2 min left")
        print("Watch value tests passed")
        let feature: API.Object = ["type": "series", "id": "tt21344706", "name": "The Glory",
            "year": "2022", "description": "Synopsis", "background": "https://example.org/image",
            "videos": [["season": 0], ["season": 1], ["season": 1]], "private": "discard"]
        CatalogPreviews.store(feature)
        let example = Title(feature)!
        let cached = CatalogPreviews.read(example, from: API.cinema.appendingPathComponent("manifest.json"))
        precondition(cached?.raw["catalogEpisodes"] as? Int == 2 && cached?.raw["catalogSeasons"] as? Int == 1)
        precondition(cached?.raw["private"] == nil && cached?.raw["videos"] == nil)
        precondition(CatalogPreviews.read(example, from: DemoCatalog.manifest) == nil)
        let client: any AddonClient = DemoCatalog()
        let manifest = DemoCatalog.manifest
        let addon = try await client.addon(at: manifest)
        guard let catalog = addon.catalogs.first else { fatalError("Missing demo catalog") }
        var request = CatalogRequest(manifest: manifest, catalog: catalog)
        let titles = try await client.titles(request)
        precondition(titles.count >= 10 && Set(titles.map(\.id)).count == titles.count)
        let first = try await client.metadata(titles[0], manifest: manifest)
        precondition(!first.overview.isEmpty && first.episodes.last?.season == 2)
        request.genre = first.genres.first
        request.search = "night"
        let matches = try await client.titles(request)
        precondition(matches == [titles[0]])
        request.skip = 1
        let next = try await client.titles(request)
        precondition(next.isEmpty)
        request.genre = "Science & Fiction"
        let url = try request.endpoint()
        precondition(url.absoluteString.contains("genre=Science%20%26%20Fiction&skip=1"))
        let progress = DemoCatalog.library.compactMap(WatchProgress.init)
        precondition(progress.contains { $0.progress > 0 && $0.progress < 1 })
        precondition(progress.contains { $0.progress == 0 && $0.type == "series" })
        let raw: API.Object = ["id": "abc", "type": "movie", "name": "First"]
        var other = raw
        other["type"] = "series"
        let parsed = try NetworkAddonClient.parseTitles(["metas": [raw, raw, [:], other]])
        precondition(parsed.map(\.type) == ["movie", "series"])
        do {
            _ = try NetworkAddonClient.parseTitles([:])
            fatalError("Malformed catalog accepted")
        } catch let error as URLError {
            precondition(error.code == .cannotParseResponse)
        }
        precondition(SubtitleTrack(["url": "file:///tmp/example"]) == nil)
        precondition(SubtitleTrack(["url": "https://fixtures.invalid/test.srt", "forced": true])?.forced == true)
        let a = SessionStore(secure: MemoryStorage(), mirror: MemoryStorage())
        let b = SessionStore(secure: MemoryStorage(), mirror: MemoryStorage())
        let local = ViewerLibrary.device(a)
        let otherLocal = ViewerLibrary.device(b)
        try await local.put(DemoCatalog.library[0])
        let otherItems = try await otherLocal.items()
        precondition(otherItems.isEmpty)
        var removed = DemoCatalog.library[0]
        removed["removed"] = true
        try await local.put(removed)
        let restored = try await ViewerLibrary.device(a).items(id: titles[0].id)
        precondition(restored.count == 1 && restored.first?["removed"] as? Bool == true)
        precondition(WatchProgress(restored[0])?.progress == progress[0].progress)
        print("StremioCore tests passed")
    }
}
