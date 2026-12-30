import Foundation

struct Cue {
    let start: Double   // seconds
    let end: Double     // seconds
    let text: String
}

enum SubtitleFormat { case srtOrVTT, ass, microDVD }

enum SubtitleParse {
    static func normalizeNewlines(_ text: String) -> String {
        var raw = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        while raw.hasPrefix("\u{FEFF}") { raw.removeFirst() }
        return raw
    }

    /// Content sniffing (extensions/URLs are unreliable for add-on downloads).
    static func detect(_ text: String) -> SubtitleFormat? {
        let head = String(text.prefix(4000))
        if head.range(of: "[Script Info]", options: .caseInsensitive) != nil
            || head.range(of: "[Events]", options: .caseInsensitive) != nil
            || head.range(of: "(?m)^Dialogue:", options: .regularExpression) != nil { return .ass }
        if head.contains("-->") { return .srtOrVTT }
        if head.range(of: "(?m)^\\s*\\{\\d+\\}\\{\\d*\\}", options: .regularExpression) != nil { return .microDVD }
        return nil
    }

    static func parse(_ text: String) -> [Cue] {
        let raw = normalizeNewlines(text)
        let cues: [Cue]
        switch detect(raw) {
        case .ass: cues = parseASS(raw)
        case .srtOrVTT: cues = parseSRT(raw)
        case .microDVD: cues = parseMicroDVD(raw)
        case nil: cues = []
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// "01:02:03,456", "01:02:03.456", "02:03.456", "0:00:01.23" -> seconds.
    static func seconds(_ field: String) -> Double? {
        let parts = field.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var result = 0.0
        for part in parts {
            guard let value = Double(part), value.isFinite, value >= 0 else { return nil }
            result = result * 60 + value
        }
        return result.isFinite ? result : nil
    }

    /// Parses a "start --> end [settings]" line.
    static func timing(_ line: String) -> (Double, Double)? {
        guard line.contains("-->") else { return nil }
        let sides = line.components(separatedBy: "-->")
        guard sides.count == 2,
              let startField = sides[0].split(whereSeparator: { $0.isWhitespace }).last,
              let endField = sides[1].split(whereSeparator: { $0.isWhitespace }).first,
              let start = seconds(String(startField)), let end = seconds(String(endField)), end > start else { return nil }
        return (start, end)
    }

    /// Line-based SRT / WebVTT: tolerates missing index lines, missing blank separators, VTT headers/NOTE/STYLE.
    static func parseSRT(_ raw: String) -> [Cue] {
        var cues: [Cue] = []
        var current: (Double, Double)?
        var body: [String] = []
        var collecting = false
        func flush(beforeTiming: Bool = false) {
            if case let (s, e)? = current {
                var lines = body
                // Without blank separators the next cue's numeric index ends up in this body.
                if beforeTiming, collecting, lines.count > 1, let last = lines.last, last.trimmingCharacters(in: .whitespaces).allSatisfy(\.isNumber),
                      !last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
                let text = clean(lines.joined(separator: "\n"))
                if !text.isEmpty { cues.append(Cue(start: s, end: e, text: text)) }
            }
            current = nil; body = []
        }
        for line in raw.components(separatedBy: "\n") {
            if let t = timing(line) {
                flush(beforeTiming: true)
                current = t
                collecting = true
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                collecting = false
            } else if collecting {
                body.append(line)
            }
        }
        flush()
        return cues
    }

    /// ASS/SSA: reads the [Events] Format line for field order; Text is always the last field.
    static func parseASS(_ raw: String) -> [Cue] {
        var fields = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var inEvents = false
        var cues: [Cue] = []
        for line in raw.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { inEvents = trimmed.lowercased() == "[events]"; continue }
            guard inEvents || trimmed.lowercased().hasPrefix("dialogue:") else { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].lowercased()
            let value = String(trimmed[trimmed.index(after: colon)...])
            if key == "format" {
                fields = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard key == "dialogue", let startIdx = fields.firstIndex(of: "start"),
                  let endIdx = fields.firstIndex(of: "end") else { continue }
            let parts = value.split(separator: ",", maxSplits: max(fields.count - 1, 0), omittingEmptySubsequences: false)
            guard parts.count == fields.count, let start = seconds(String(parts[startIdx])),
                  let end = seconds(String(parts[endIdx])) else { continue }
            let textIdx = fields.firstIndex(of: "text") ?? fields.count - 1
            let text = clean(String(parts[textIdx]))
            if !text.isEmpty, end.isFinite, end > start { cues.append(Cue(start: start, end: end, text: text)) }
        }
        return cues
    }

    /// MicroDVD: "{startFrame}{endFrame}Line one|Line two". A leading "{1}{1}25.000" sets the frame rate.
    static func parseMicroDVD(_ raw: String, defaultFPS: Double = 23.976) -> [Cue] {
        var fps = defaultFPS
        var cues: [Cue] = []
        let pattern = try! NSRegularExpression(pattern: "^\\s*\\{(\\d+)\\}\\{(\\d*)\\}(.*)$")
        for line in raw.components(separatedBy: "\n") {
            let ns = line as NSString
            guard let m = pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                  let startFrame = Double(ns.substring(with: m.range(at: 1))) else { continue }
            let endFrame = Double(ns.substring(with: m.range(at: 2)))
            let body = ns.substring(with: m.range(at: 3))
            if cues.isEmpty, startFrame <= 1, let rate = Double(body.trimmingCharacters(in: .whitespaces)),
               rate > 1, rate < 200 { fps = rate; continue }
            let start = startFrame / fps
            let end = (endFrame ?? (startFrame + fps * 3)) / fps
            let text = clean(body.replacingOccurrences(of: "|", with: "\n"))
            if !text.isEmpty, end.isFinite, end > start { cues.append(Cue(start: start, end: end, text: text)) }
        }
        return cues
    }

    static func clean(_ text: String) -> String {
        var t = text
            .replacingOccurrences(of: "\\{[^}]{0,300}\\}", with: "", options: .regularExpression) // ASS / MicroDVD overrides
            .replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]{1,200}>", with: "", options: .regularExpression)
        for (entity, value) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&lrm;", ""), ("&rlm;", "")] {
            t = t.replacingOccurrences(of: entity, with: value)
        }
        return t.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

/// Index each subtree by its latest cue end. A long-running cue may span any
/// number of shorter lines. A seek never depends on previous clock samples.
struct CaptionTimeline {
    private let cues: [Cue]
    private let ends: [Double]
    private let leaves: Int
    var isEmpty: Bool { cues.isEmpty }
    var count: Int { cues.count }

    init(sorted cues: [Cue] = []) {
        self.cues = cues
        // Most files have no overlaps. Avoid an interval tree and string
        // allocation for these tracks, even when seeking backwards.
        if zip(cues, cues.dropFirst()).allSatisfy({ $0.end <= $1.start }) {
            leaves = 0
            ends = []
            return
        }
        var size = 1
        while size < cues.count { size *= 2 }
        leaves = size
        var index = Array(repeating: -Double.infinity, count: size * 2)
        for i in cues.indices { index[size + i] = cues[i].end }
        for i in (1..<size).reversed() { index[i] = max(index[2 * i], index[2 * i + 1]) }
        ends = index
    }

    func caption(at time: Double) -> String? {
        guard time.isFinite, time >= 0 else { return nil }
        if leaves == 0 {
            var lo = 0, hi = cues.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if cues[mid].start <= time { lo = mid + 1 } else { hi = mid }
            }
            guard lo > 0, time < cues[lo - 1].end else { return nil }
            return cues[lo - 1].text
        }
        var lines: [String] = []
        func collect(_ node: Int, _ start: Int, _ end: Int) {
            guard start < cues.count, cues[start].start <= time, ends[node] > time else { return }
            if end == start + 1 { lines.append(cues[start].text); return }
            let middle = (start + end) / 2
            collect(node * 2, start, middle)
            collect(node * 2 + 1, middle, end)
        }
        collect(1, 0, leaves)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

/// Clock correction for *external* timed text. A positive delay moves a cue
/// later. Never infer a frame rate from the video alone or stretch embedded tracks.
enum CaptionRate: String, CaseIterable {
    case original = "Original timing"
    case filmToPAL = "23.976 → 25 fps"
    case palToFilm = "25 → 23.976 fps"
    case cinemaToFilm = "24 → 23.976 fps"
    case filmToCinema = "23.976 → 24 fps"

    var multiplier: Double {
        switch self {
        case .original: return 1
        case .filmToPAL: return 25 * 1001.0 / 24000
        case .palToFilm: return 24000 / (25 * 1001.0)
        case .cinemaToFilm: return 1000 / 1001.0
        case .filmToCinema: return 1001.0 / 1000
        }
    }

    func cueTime(video: Double, delay: Double) -> Double {
        (video - delay) * multiplier
    }
}
