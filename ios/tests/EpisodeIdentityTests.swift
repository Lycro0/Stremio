import Foundation

@main enum EpisodeIdentityTests {
    static func main() {
        typealias R = EpisodeIdentityResolver
        let anime = Episode(id: "kitsu:43801:1", name: "first", season: 1, number: 1)
        let s2 = Episode(id: "opaque", name: "second", season: 2, number: 1)
        let future = Episode(id: "future", name: "future", season: 2, number: 3, releaseDate: Date.distantFuture)
        let episodes = [s2, future, anime]
        precondition(R.coordinates(parent: "kitsu:43801", videoID: anime.id) == nil)
        precondition(R.coordinates(parent: "tt12", videoID: "tt123:1:2") == nil)
        precondition(R.coordinates(parent: "tt12", videoID: "tt12:0:2")?.label == "Special 2")
        precondition(R.match(parent: "kitsu:43801", videoID: anime.id, explicit: R.Coordinates(2, 1), episodes: episodes)?.id == anime.id)
        precondition(R.match(parent: "tt12", videoID: "tt12:2:1", explicit: nil, episodes: episodes)?.id == s2.id)
        precondition(R.match(parent: "tt12", videoID: "alt", explicit: R.Coordinates(2, 1), episodes: episodes + [s2]) == nil)
        precondition(R.next(after: anime, in: episodes)?.id == s2.id)
        precondition(R.next(after: s2, in: episodes)?.isAvailable == false)
        precondition(R.next(after: future, in: episodes) == nil)
        precondition(!R.completed(offset: 0, flagged: false, local: nil))
        precondition(!R.completed(offset: 12, flagged: true, local: true))
        precondition(R.completed(offset: 0, flagged: false, local: true))
        print("Episode identity tests passed (12)")
    }
}
