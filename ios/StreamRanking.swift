import Foundation

/// Port of the desktop `stream-ranking` crate's Smart mode, tuned for iPhone playback.
/// Works only on `Source.name` (the addon title text). Pure Foundation.
enum StreamRank {
    struct Parsed {
        var height: Int?
        var source: String?
        var codec: String?
        var hdr = false, dolbyVision = false
        var audio: String?
        var channels: String?
        var cached = false
        var cachedTag: String?
        var seeders: Int?
        var sizeBytes: Double?
        var suspicious = false
        var upper = ""
    }

    static func sorted(_ s: [Source]) -> [Source] {
        let lang = preferredLang
        return s.enumerated()
            .map { (i, src) in (i, src, parse(src.name)) }
            .filter { !$0.2.suspicious }
            .map { ($0.0, $0.1, $0.2, score($0.2, lang: lang)) }
            .sorted { a, b in
                if a.3 != b.3 { return a.3 > b.3 }
                if (a.2.seeders ?? -1) != (b.2.seeders ?? -1) { return (a.2.seeders ?? -1) > (b.2.seeders ?? -1) }
                if (a.2.sizeBytes ?? 0) != (b.2.sizeBytes ?? 0) { return (a.2.sizeBytes ?? 0) > (b.2.sizeBytes ?? 0) }
                return a.0 < b.0
            }
            .map { $0.1 }
    }

    static func best(_ s: [Source]) -> Source? { sorted(s).first }

    static func badges(_ s: Source) -> [String] {
        let p = parse(s.name)
        var out: [String] = []
        if let h = p.height { out.append(h >= 2160 ? "4K" : "\(h)p") }
        if p.dolbyVision { out.append("DV") } else if p.hdr { out.append("HDR") }
        if let c = p.codec { out.append(c) }
        if let a = p.audio, a.contains("Atmos") { out.append("Atmos") }
        if let ch = p.channels { out.append(ch) }
        if let src = p.source, src == "CAM" || src == "TS" { out.append(src) }
        if p.cached { out.append(p.cachedTag ?? "Cached") }
        return out
    }

    static func sizeText(_ s: Source) -> String? {
        guard let b = parse(s.name).sizeBytes, b > 0 else { return nil }
        let gb = b / 1_073_741_824
        return gb >= 1 ? String(format: "💾 %.1f GB", gb) : String(format: "💾 %.0f MB", b / 1_048_576)
    }

    // MARK: - Scoring (desktop weights, iPhone codec tweak, language bonus)

    static var preferredLang: String {
        (UserDefaults.standard.string(forKey: "player.preferredAudioLang") ?? "").lowercased()
    }

    static func score(_ p: Parsed, lang: String) -> Int {
        var s = 0
        if let h = p.height {
            s += h >= 2160 ? 50 : h >= 1440 ? 42 : h >= 1080 ? 34 : h >= 720 ? 22 : h >= 480 ? 10 : 2
        }
        switch p.source {
        case "BluRay", "REMUX": s += 18
        case "WEB-DL": s += 13
        case "WEBRip": s += 8
        case "HDTV": s += 4
        case "CAM", "TS": s -= 35
        default: break
        }
        // iPhone: HEVC/H.264 hardware decode everywhere; AV1 only on A17 Pro+.
        switch p.codec {
        case "HEVC": s += 10
        case "H.264": s += 8
        case "AV1": s += 2
        default: break
        }
        if p.dolbyVision { s += 8 } else if p.hdr { s += 6 }
        if let a = p.audio {
            s += (a.contains("Atmos") || a.contains("TrueHD")) ? 8 : a.contains("DTS") ? 6 : 2
        }
        if let n = p.seeders {
            s += n >= 500 ? 18 : n >= 100 ? 14 : n >= 25 ? 9 : n >= 5 ? 4 : n >= 1 ? 0 : -18
        }
        if let b = p.sizeBytes {
            let gib = b / 1_073_741_824
            s += gib <= 0.15 ? -10 : gib <= 8 ? 6 : gib >= 80 ? -12 : 0
        }
        if p.cached { s += 32 }
        if !lang.isEmpty, matchesLang(p.upper, lang) { s += 20 }
        return s
    }

    static let langMarkers: [String: [String]] = [
        "ja": ["JAPANESE", "JPN", "JAP", "DUAL AUDIO", "DUAL-AUDIO", "🇯🇵"],
        "en": ["ENGLISH", "ENG", "DUAL AUDIO", "DUAL-AUDIO", "🇬🇧", "🇺🇸"],
        "es": ["SPANISH", "ESPAÑOL", "SPA", "LATINO", "🇪🇸", "🇲🇽"],
        "fr": ["FRENCH", "FRANÇAIS", "FRE", "VFF", "TRUEFRENCH", "🇫🇷"],
        "de": ["GERMAN", "DEUTSCH", "GER", "🇩🇪"],
        "it": ["ITALIAN", "ITA", "🇮🇹"],
        "pt": ["PORTUGUESE", "POR", "DUBLADO", "🇧🇷", "🇵🇹"],
        "hi": ["HINDI", "HIN", "🇮🇳"],
        "ko": ["KOREAN", "KOR", "🇰🇷"],
        "zh": ["CHINESE", "MANDARIN", "CHI", "🇨🇳"],
        "ru": ["RUSSIAN", "RUS", "🇷🇺"],
        "ar": ["ARABIC", "ARA", "🇸🇦"],
    ]

    static func matchesLang(_ upper: String, _ lang: String) -> Bool {
        let code = String(lang.prefix(2))
        let markers = langMarkers[code] ?? [lang.uppercased()]
        let words = Set(upper.components(separatedBy: CharacterSet.alphanumerics.inverted))
        return markers.contains { m in
            m.count <= 3 && m.allSatisfy(\.isLetter) ? words.contains(m) : upper.contains(m)
        } || upper.contains("MULTI")
    }

    // MARK: - Parsing

    static func parse(_ text: String) -> Parsed {
        var p = Parsed()
        let u = " " + text.uppercased().replacingOccurrences(of: "\n", with: " ") + " "
        p.upper = u
        let tokens = Set(u.components(separatedBy: CharacterSet.alphanumerics.inverted))

        p.height = [4320, 2160, 1440, 1080, 720, 576, 540, 480, 360].first { h in
            u.contains("\(h)P") || (h == 2160 && (u.contains("4K") || u.contains("UHD"))) || (h == 4320 && u.contains("8K"))
        }
        let sources: [(String, String)] = [("REMUX", "REMUX"), ("BLURAY", "BluRay"), ("BLU-RAY", "BluRay"),
            ("WEB-DL", "WEB-DL"), ("WEBDL", "WEB-DL"), ("WEBRIP", "WEBRip"), ("HDTV", "HDTV"),
            ("HDCAM", "CAM"), ("CAMRIP", "CAM"), ("TELESYNC", "TS"), ("HDTS", "TS"), ("SCREENER", "TS"), ("DVDSCR", "TS")]
        p.source = sources.first { u.contains($0.0) }?.1
            ?? (tokens.contains("CAM") ? "CAM" : tokens.contains("TS") || tokens.contains("SCR") ? "TS" : nil)
        let codecs: [([String], String)] = [(["AV1", "AV01"], "AV1"), (["HEVC", "H265", "H.265", "X265"], "HEVC"),
            (["H264", "H.264", "X264", "AVC"], "H.264")]
        p.codec = codecs.first { $0.0.contains { u.contains($0) } }?.1
        p.dolbyVision = u.contains("DOLBY VISION") || u.contains("DOVI") || tokens.contains("DV")
        p.hdr = p.dolbyVision || ["HDR10+", "HDR10", "HDR", "HLG"].contains { u.contains($0) }
        p.audio = ["TRUEHD ATMOS", "ATMOS", "TRUEHD", "DTS-HD", "DTS", "EAC3", "DDP", "AAC"]
            .first { u.contains($0) }.map { $0.contains("ATMOS") ? "Atmos" : $0 }
        p.channels = ["7.1", "5.1", "2.0"].first { u.contains($0) }

        for tag in ["RD+", "AD+", "PM+", "TB+", "DL+", "ED+", "OC+", "PK+"] where u.contains("[\(tag)]") || u.contains(tag) {
            p.cached = true; p.cachedTag = tag; break
        }
        if !p.cached, u.contains("⚡") || u.contains("[CACHED]") || u.contains("INSTANT") {
            p.cached = true; p.cachedTag = "⚡"
        }
        p.seeders = firstNumber(after: ["👤", "👥", "SEEDERS:", "SEEDS:"], in: u)
        p.sizeBytes = parseSize(after: "💾", in: text) ?? parseSize(after: nil, in: text)
        p.suspicious = ["PASSWORD", "PASSW0RD", "CLICK HERE", "FREE BITCOIN", "INSTALL CODEC", "EXE INCLUDED", "SCAM", "FAKE"]
            .contains { u.contains($0) }
        return p
    }

    private static func firstNumber(after markers: [String], in u: String) -> Int? {
        for m in markers {
            guard let r = u.range(of: m) else { continue }
            let digits = u[r.upperBound...].drop(while: { $0 == " " }).prefix { $0.isNumber || $0 == "," }
            if let n = Int(digits.filter(\.isNumber)) { return n }
        }
        return nil
    }

    private static let units: [String: Double] = [
        "TB": 1_099_511_627_776, "TIB": 1_099_511_627_776, "GB": 1_073_741_824, "GIB": 1_073_741_824,
        "MB": 1_048_576, "MIB": 1_048_576, "KB": 1024, "KIB": 1024,
    ]

    private static func parseSize(after marker: String?, in text: String) -> Double? {
        var t = text.uppercased()
        if let marker {
            guard let r = t.range(of: marker) else { return nil }
            t = String(t[r.upperBound...])
        }
        let words = t.split(whereSeparator: \.isWhitespace).map {
            $0.trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".,")).inverted)
        }
        for (i, w) in words.enumerated() {
            let w = w.replacingOccurrences(of: ",", with: ".")
            // "4.2GB"
            if let idx = w.firstIndex(where: \.isLetter), idx != w.startIndex,
               let n = Double(w[..<idx]), let m = units[String(w[idx...])] { return n * m }
            // "4.2 GB"
            if let n = Double(w), i + 1 < words.count, let m = units[words[i + 1]] { return n * m }
        }
        return nil
    }
}
