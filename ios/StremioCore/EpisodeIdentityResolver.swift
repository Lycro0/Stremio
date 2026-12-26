import Foundation

/// Provider video identifiers are opaque. Only Cinemeta's exact, parent-checked
/// IMDb schema permits a coordinate fallback without provider metadata.
enum EpisodeIdentityResolver {
    struct Coordinates: Equatable {
        let season: Int
        let episode: Int
        var label: String { season == 0 ? "Special \(episode)" : "S\(season) E\(episode)" }

        init?(_ season: Int?, _ episode: Int?) {
            guard let season, let episode, season >= 0, episode >= 0 else { return nil }
            self.season = season
            self.episode = episode
        }
    }

    static func imdbParent(_ id: String) -> Bool {
        id.hasPrefix("tt") && id.count > 2 && id.dropFirst(2).allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func canonicalID(parent: String, season: Int, number: Int) -> String? {
        guard imdbParent(parent), Coordinates(season, number) != nil else { return nil }
        return "\(parent):\(season):\(number)"
    }

    static func coordinates(parent: String, videoID: String) -> Coordinates? {
        let fields = videoID.components(separatedBy: ":")
        guard fields.count == 3, fields[0] == parent, imdbParent(parent),
              let coordinate = Coordinates(Int(fields[1]), Int(fields[2])),
              canonicalID(parent: parent, season: coordinate.season, number: coordinate.episode) == videoID else { return nil }
        return coordinate
    }

    static func match(parent: String, videoID: String, explicit: Coordinates?, episodes: [Episode]) -> Episode? {
        let exact = episodes.filter { $0.id == videoID }
        if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
        guard let position = explicit ?? coordinates(parent: parent, videoID: videoID) else { return nil }
        let matches = episodes.filter { $0.season == position.season && $0.number == position.episode }
        return matches.count == 1 ? matches[0] : nil
    }

    static func completed(offset: Double, flagged: Bool, local: Bool?) -> Bool {
        offset <= 0 && (local ?? flagged)
    }

    static func next(after current: Episode, in episodes: [Episode], includeSpecials: Bool = false) -> Episode? {
        // A duplicate coordinate is not a safe automatic choice.
        let later = episodes.filter {
            ($0.season > 0 || includeSpecials) &&
            ($0.season, $0.number) > (current.season, current.number)
        }
        guard let next = later.min(by: { ($0.season, $0.number) < ($1.season, $1.number) }),
              later.filter({ $0.season == next.season && $0.number == next.number }).count == 1 else { return nil }
        return next
    }
}
