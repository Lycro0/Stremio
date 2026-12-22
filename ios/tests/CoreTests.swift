import Foundation

@main struct CoreTests {
    static func main() async throws {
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
        print("StremioCore tests passed")
    }
}
