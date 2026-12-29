import Foundation

/// Normalises language codes/names ("eng", "en", "en-US", "English", "pob") to a 2-letter code when known.
enum SubLang {
    static let map: [String: String] = [
        "eng": "en", "spa": "es", "fre": "fr", "fra": "fr", "ger": "de", "deu": "de", "ita": "it",
        "por": "pt", "pob": "pt", "pb": "pt", "dut": "nl", "nld": "nl", "rus": "ru", "pol": "pl",
        "tur": "tr", "ara": "ar", "heb": "he", "jpn": "ja", "kor": "ko", "chi": "zh", "zho": "zh",
        "ze": "zh", "swe": "sv", "nor": "no", "nob": "no", "dan": "da", "fin": "fi", "gre": "el",
        "ell": "el", "hun": "hu", "cze": "cs", "ces": "cs", "rum": "ro", "ron": "ro", "bul": "bg",
        "hrv": "hr", "srp": "sr", "ukr": "uk", "vie": "vi", "tha": "th", "ind": "id", "may": "ms",
        "msa": "ms", "hin": "hi", "per": "fa", "fas": "fa", "slv": "sl", "slo": "sk", "slk": "sk"
    ]

    // Resolve full language names once, instead of scanning every locale
    // for every subtitle candidate and reranking pass.
    private static let names: [String: String] = {
        let english = Locale(identifier: "en")
        var names: [String: String] = [:]
        if #available(macOS 13, iOS 16, *) {
            for language in Locale.LanguageCode.isoLanguageCodes {
                let code = language.identifier
                if let name = english.localizedString(forLanguageCode: code)?.lowercased() {
                    if code.count == 2 || names[name] == nil { names[name] = map[code] ?? code }
                }
            }
        }
        return names
    }()

    static func normalize(_ value: String) -> String {
        let lower = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let base = String(lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
        guard !base.isEmpty else { return "" }
        if let code = map[base] { return code }
        if base.count == 2 { return base }
        return names[lower] ?? base
    }

    static func matches(_ preference: String, code: String) -> Bool {
        let wanted = normalize(preference)
        return !wanted.isEmpty && wanted == normalize(code)
    }

    static func display(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: normalize(code)) ?? code
    }
}

enum SubtitlePreference: String {
    case full, preferSDH, forcedOnly, off
}

struct SubtitleCandidate {
    let index: Int32
    let language: String
    let title: String
    var forced: Bool? = nil
    var isDefault = false
    var hearingImpaired = false
    var external = false
    var releaseBonus = 0

    private static func canonical(_ value: String) -> String {
        let pieces = value.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-")
        return ([SubLang.normalize(value)] + pieces.dropFirst().map(String.init)).joined(separator: "-")
    }

    func score(language wanted: String, audio: String, mode: SubtitlePreference) -> Int? {
        guard mode != .off, !wanted.isEmpty, SubLang.normalize(language) == SubLang.normalize(wanted) else { return nil }
        let lower = title.lowercased()
        let words = Set(lower.split(whereSeparator: { !$0.isLetter }).map(String.init))
        let namedForced = words.contains("forced") || words.contains("signs") || words.contains("foreign")
        let forcedOnly = forced ?? (namedForced && !words.contains("full"))
        if mode == .forcedOnly {
            guard forcedOnly, SubLang.normalize(audio) == SubLang.normalize(wanted) else { return nil }
        } else if forcedOnly { return nil }

        var value = Self.canonical(language) == Self.canonical(wanted) ? 100 : 80
        if words.contains("full") { value += 30 }
        if isDefault { value += 15 }
        let sdh = hearingImpaired || words.contains("sdh") || words.contains("cc") || lower.contains("hearing impaired")
        if sdh { value += mode == .preferSDH ? 20 : -10 }
        if !external { value += 5 }
        return value + releaseBonus
    }

    static func ranked(_ options: [Self], language: String, audio: String, mode: SubtitlePreference) -> [Int32] {
        options.compactMap { option -> (Int32, Int)? in
            guard let score = option.score(language: language, audio: audio, mode: mode) else { return nil }
            return (option.index, score)
        }.sorted { a, b in a.1 == b.1 ? a.0 < b.0 : a.1 > b.1 }.map { $0.0 }
    }
}

/// A user selection is authoritative even if an earlier automatic load finishes late.
struct CaptionCoordinator: Equatable {
    // A stream refresh can shrink the option list after a user selects a track.
    static func safeSelection(_ index: Int32, count: Int) -> Int32 {
        index >= 0 && Int(index) < count ? index : -1
    }
    enum Owner: Equatable { case off, embedded(Int32), external }
    private(set) var owner = Owner.off
    private(set) var manual = false

    @discardableResult mutating func choose(_ next: Owner, user: Bool) -> Bool {
        guard user || !manual else { return false }
        if !user, owner != .off, next == .external { return false }
        owner = next
        manual = user
        return true
    }
}

/// Conservative evidence for automatic selection. Only an explicit mismatch
/// excludes a candidate. Manual selection always lists every valid link.
struct CaptionMatch {
    private static let episodePattern = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[^a-z0-9])S(\d{1,3})[ ._-]*E(\d{1,4})(?!\d)"#)
    private let season: Int?
    private let episode: Int?
    private let source: Set<String>

    init(videoID: String, description: String) {
        let fields = videoID.split(separator: ":")
        season = fields.count == 3 ? Int(fields[1]) : nil
        episode = fields.count == 3 ? Int(fields[2]) : nil
        source = Self.tokens(description)
    }

    private static func tokens(_ value: String) -> Set<String> {
        Set(value.uppercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    func bonus(for release: String?) -> Int? {
        guard let release else { return 0 }
        var bonus = 0
        if let season, let episode,
           let match = Self.episodePattern.firstMatch(in: release, range: NSRange(release.startIndex..., in: release)) {
            let text = release as NSString
            guard Int(text.substring(with: match.range(at: 1))) == season,
                  Int(text.substring(with: match.range(at: 2))) == episode else { return nil }
            bonus += 12
        }
        let markers: Set<String> = ["WEBRIP", "WEBDL", "BLURAY", "REMUX", "AMZN", "NF", "HDTV", "DSNP", "ATVP"]
        let common = source.intersection(Self.tokens(release))
        bonus += min(2, common.intersection(markers).count) * 4
        return bonus
    }
}
