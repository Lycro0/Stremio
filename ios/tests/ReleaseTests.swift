import Foundation

@main struct ReleaseTests {
    static func main() async throws {
        let raw: API.Object = ["_id": "tt1", "name": "Fixture", "type": "series"]
        var removed = raw, temp = raw
        removed["removed"] = true
        temp["temp"] = true
        let movie: API.Object = ["_id": "tt2", "type": "movie", "name": "Feature"]
        precondition(ReleaseSource.series([removed, temp, movie]).isEmpty)
        let series = ReleaseSource.series([raw, raw])
        precondition(series.count == 1)
        let show = series[0]
        let now = LibraryEntry.parseDate("2026-03-29T01:00:00Z")!
        let videos: [API.Object] = [
            ["season": 1, "episode": 1, "released": "2026-03-01T00:00:00Z"],
            ["season": 1, "episode": 2, "released": "2026-03-29T01:00:00.000Z", "id": "custom-id"],
            ["season": 1, "episode": 2, "released": "2026-03-29T01:00:00.000Z"],
            ["season": 1, "episode": 3, "released": "2026-03-29T02:15:00+01:00", "thumbnail": "http://example.org/x"],
            ["season": 2, "episode": 1, "released": "invalid"],
            ["season": 2, "episode": 2]
        ]
        let detail = MetaItem(title: show, raw: ["videos": videos])
        precondition(detail.episodes.contains { $0.id == "tt1:1:3" })
        precondition(detail.episodes.contains { $0.id == "custom-id" })
        let parsed = ReleaseSource.videos(["videos": videos], show: show, now: now)
        let encoded = try JSONEncoder().encode(ReleaseSource.Record(fetched: now, videos: parsed))
        let restored = try JSONDecoder().decode(ReleaseSource.Record.self, from: encoded)
        let all = restored.videos.map { $0.release(for: show) }
        precondition(all.count == 3 && all[1].episodeID == "custom-id")
        precondition(all[2].episodeID == "tt1:1:3" && all[2].thumbnail == nil)
        let initial = ReleaseSource.split(all, now: now, days: 30, read: []) { _ in false }
        precondition(initial.unread == 2 && initial.updates.map(\.episode) == [2, 1])
        precondition(initial.upcoming.map(\.episode) == [3] && all[2].released.timeIntervalSince(now) == 900)
        let read = Set(initial.updates.map(\.id))
        let again = ReleaseSource.split(all, now: now, days: 7, read: read) { _ in false }
        precondition(again.updates.count == 1 && again.unread == 0)
        let later = ReleaseSource.split(all, now: now.addingTimeInterval(900), days: 30, read: read) {
            $0.episodeID == "custom-id"
        }
        precondition(later.unread == 1 && later.updates.map(\.episode) == [3, 1] && later.upcoming.isEmpty)
        let fixture = DemoCatalog.titles[0]
        let data = ReleaseSource.fixture(fixture, now: now)
        let sample = ReleaseSource.videos(data, show: fixture, now: now)
        precondition(sample.contains { $0.released > now } && sample.contains { $0.released <= now })
        print("Library episode release tests passed")
    }
}
