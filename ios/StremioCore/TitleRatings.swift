import Foundation
import CoreFoundation

struct TitleRatings: Equatable {
    enum Source: String, CaseIterable {
        case imdb = "IMDb", tomatoes = "Rotten Tomatoes", audience = "Popcornmeter"
        case metacritic = "Metacritic", tmdb = "TMDB", trakt = "Trakt", letterboxd = "Letterboxd"
        case tvmaze = "TVmaze", anime = "MyAnimeList", ebert = "Roger Ebert", users = "Metacritic users"

        init?(key: String) {
            switch key.lowercased().filter(\.isLetter) {
            case "imdb", "internetmoviedatabase": self = .imdb
            case "tomatoes", "rottentomatoes": self = .tomatoes
            case "audience", "popcornmeter": self = .audience
            case "metacritic", "metascore": self = .metacritic
            case "metacriticuser": self = .users
            case "tmdb", "themoviedatabase": self = .tmdb
            case "trakt": self = .trakt
            case "letterboxd": self = .letterboxd
            case "tvmaze": self = .tvmaze
            case "myanimelist", "mal": self = .anime
            case "rogerebert": self = .ebert
            default: return nil
            }
        }

        var scale: Int {
            switch self {
            case .imdb, .tmdb, .trakt, .tvmaze, .anime, .users: return 10
            case .letterboxd: return 5
            case .ebert: return 4
            default: return 100
            }
        }
    }

    typealias Object = [String: Any]
    var scores = [Source: String]()
    var network: String?
    var attribution: URL?

    mutating func merge(_ other: Self) {
        scores.merge(other.scores) { existing, _ in existing }
        network = network ?? other.network
        attribution = attribution ?? other.attribution
    }

    private mutating func add(_ source: Source, _ raw: Any?, percent: Bool = false) {
        guard scores[source] == nil, let raw else { return }
        if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return }
        let value = String(describing: raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 20 else { return }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        let suffix = value.hasSuffix("%")
        let scale = percent || suffix ? 100 : source.scale
        guard parts.count == 1 || (parts.count == 2 && !suffix && Int(parts[1]) == scale),
              let n = Double(suffix ? String(value.dropLast()) : String(parts[0])),
              n.isFinite, n >= 0, n <= Double(scale), n != 0 || scale == 100 else { return }
        let display = n.rounded() == n ? String(Int(n)) : String(format: "%.1f", n)
        scores[source] = display + (scale == 100 && source != .metacritic ? "%" : "/\(scale)")
    }

    static func addon(_ raw: Object) -> Self {
        var result = Self()
        result.add(.imdb, raw["imdbRating"])
        result.add(.tmdb, raw["tmdbRating"])
        result.add(.metacritic, raw["Metascore"] ?? raw["metascore"])
        result.add(.tomatoes, raw["tomatoMeter"])
        for key in ["ratings", "Ratings"] {
            for row in (raw[key] as? [Object] ?? []).prefix(48) {
                if let name = (row["source"] ?? row["Source"]) as? String, let source = Source(key: name) {
                    result.add(source, row["value"] ?? row["Value"])
                }
            }
            if let entries = raw[key] as? Object {
                for (name, value) in entries.prefix(48) {
                    if let source = Source(key: name) { result.add(source, value) }
                }
            }
        }
        return result
    }

    static func omdb(_ raw: Object, id: String, series: Bool) -> Self {
        guard raw["imdbID"] as? String == id, raw["Type"] as? String == (series ? "series" : "movie"),
              raw["Response"] as? String == "True" else { return Self() }
        return addon(raw)
    }

    static func mdbList(_ raw: Object, id: String, series: Bool) -> Self {
        var result = Self()
        guard (raw["ids"] as? Object)?["imdb"] as? String == id,
              raw["type"] as? String == (series ? "show" : "movie") else { return result }
        for entry in (raw["ratings"] as? [Object] ?? []).prefix(48) {
            guard let key = entry["source"] as? String, let source = Source(key: key),
                  let value = entry["value"], !(value is NSNull) else { continue }
            // Media Info's value and bulk ratings have different units. Use the explicit
            // normalized score for providers whose native scale varies by endpoint.
            switch source {
            case .imdb, .metacritic, .ebert: result.add(source, value)
            default: result.add(source, entry["score"], percent: true)
            }
        }
        return result
    }

    static func tvmaze(_ raw: Object, id: String) -> Self {
        var result = Self()
        guard (raw["externals"] as? Object)?["imdb"] as? String == id,
              let number = raw["id"] as? Int, number > 0 else { return result }
        result.add(.tvmaze, (raw["rating"] as? Object)?["average"])
        for key in ["webChannel", "network"] {
            if let name = (raw[key] as? Object)?["name"] as? String, !name.isEmpty {
                result.network = String(name.prefix(50))
                break
            }
        }
        result.attribution = URL(string: "https://www.tvmaze.com/shows/\(number)")
        return result
    }
}
