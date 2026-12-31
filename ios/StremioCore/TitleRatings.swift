import Foundation
import CoreFoundation

struct TitleRatings: Equatable {
    enum Source: String, CaseIterable {
        case imdb = "IMDb", tomatoes = "Rotten Tomatoes", audience = "Popcornmeter"
        case metacritic = "Metacritic", tmdb = "TMDB", trakt = "Trakt", letterboxd = "Letterboxd"
        case kitsu = "Kitsu"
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
            case "kitsu": self = .kitsu
            case "tvmaze": self = .tvmaze
            case "myanimelist", "mal": self = .anime
            case "rogerebert": self = .ebert
            default: return nil
            }
        }

        func icon(for score: String) -> String {
            let positive = (Double(score.prefix { $0.isNumber || $0 == "." }) ?? 0) >= 60
            switch self {
            case .tomatoes: return positive ? "critics-positive" : "critics-negative"
            case .audience: return positive ? "audience-positive" : "audience-negative"
            case .users, .metacritic: return "metacritic"
            case .anime: return "anime"
            default: return rawValue.lowercased()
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
    var movieDB: Int?
    var premiere: String?
    var network: String?
    var language: String?
    var facts = [String]()
    var attribution: URL?

    mutating func merge(_ other: Self) {
        scores.merge(other.scores) { existing, _ in existing }
        movieDB = movieDB ?? other.movieDB
        premiere = premiere ?? other.premiere
        network = network ?? other.network
        language = language ?? other.language
        for fact in other.facts where !facts.contains(fact) { facts.append(fact) }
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

    // Preserve the provider's calendar day, independent of the viewer's time zone.
    static func releaseDay(_ raw: Object) -> String? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.isLenient = false
        for key in ["released", "release_date", "first_air_date", "releaseDate", "premiered",
                    "startDate", "Released", "releaseInfo"] {
            guard let text = raw[key] as? String, (10...64).contains(text.count) else { continue }
            let omdb = key == "Released"
            parser.dateFormat = omdb ? "dd MMM yyyy" : "yyyy-MM-dd"
            let day = omdb ? text : String(text.prefix(10))
            guard omdb || text.count == 10 || text.dropFirst(10).hasPrefix("T") || text.dropFirst(10).hasPrefix(" "),
                  let date = parser.date(from: day), parser.string(from: date) == day else { continue }
            parser.locale = .current
            parser.setLocalizedDateFormatFromTemplate("MMMMdy")
            return parser.string(from: date)
        }
        return nil
    }

    static func addon(_ raw: Object) -> Self {
        var result = Self()
        result.premiere = releaseDay(raw)
        if let rawLanguage = (raw["original_language"] ?? raw["language"] ?? raw["Language"]) as? String {
            result.language = rawLanguage.split(separator: ",").first.map { String($0.prefix(45)) }
        }
        if let n = raw["moviedb_id"] as? Int, n > 0 { result.movieDB = n }
        for key in ["country", "status", "awards"] {
            if let text = raw[key] as? String, !text.isEmpty, text != "N/A" { result.facts.append(String(text.prefix(100))) }
        }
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
        result.premiere = releaseDay(raw)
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

    static func animeID(_ id: String) -> String? {
        guard id.hasPrefix("kitsu:") else { return nil }
        let code = id.dropFirst(6)
        guard (1...10).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return String(code)
    }

    static func kitsu(_ raw: Object, id: String) -> Self {
        guard let expected = animeID(id), let data = raw["data"] as? Object,
              data["id"] as? String == expected, data["type"] as? String == "anime",
              let attributes = data["attributes"] as? Object else { return Self() }
        var result = Self()
        result.add(.kitsu, attributes["averageRating"])
        result.attribution = URL(string: "https://kitsu.io/anime/" + expected)
        if let count = attributes["episodeCount"] as? Int, count > 0 { result.facts.append("\(count) episodes") }
        if let minutes = attributes["episodeLength"] as? Int, minutes > 0 { result.facts.append("\(minutes) min") }
        result.premiere = releaseDay(attributes)
        for key in ["ageRating", "status"] {
            if let text = attributes[key] as? String, !text.isEmpty { result.facts.append(String(text.prefix(32))) }
        }
        return result
    }

    static func tvmaze(_ raw: Object, id: String) -> Self {
        var result = Self()
        guard (raw["externals"] as? Object)?["imdb"] as? String == id,
              let number = raw["id"] as? Int, number > 0 else { return result }
        result.premiere = releaseDay(raw)
        result.language = raw["language"] as? String
        if let status = raw["status"] as? String { result.facts.append(String(status.prefix(32))) }
        if let schedule = raw["schedule"] as? Object, raw["status"] as? String == "Running",
           let days = schedule["days"] as? [String], !days.isEmpty {
            result.facts.append(days.prefix(7).map { String($0.prefix(3)) }.joined(separator: ", "))
        }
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
