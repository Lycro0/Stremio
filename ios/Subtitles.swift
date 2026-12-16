import SwiftUI
import Compression

// MARK: - Pure parsing pipeline
// bytes -> SubtitleDecode.unpack (gzip/zip) -> SubtitleDecode.text (encoding) -> SubtitleParse.parse (format) -> [Cue]
// Every step is a pure static function so each can be reasoned about (and tested) in isolation.

struct Cue {
    let start: Double   // seconds
    let end: Double     // seconds
    let text: String
}

enum SubtitleError: LocalizedError {
    case http(Int), tooLarge, zip, badGzip, empty, unrecognized

    var errorDescription: String? {
        switch self {
        case .http(let code): return "Server returned HTTP \(code)."
        case .tooLarge: return "Subtitle file is too large."
        case .zip: return "ZIP archives aren’t supported. Try another track."
        case .badGzip: return "Couldn’t decompress this file."
        case .empty: return "The file is empty."
        case .unrecognized: return "Unrecognised subtitle format (SRT, WebVTT, ASS/SSA, MicroDVD supported)."
        }
    }
}

enum SubtitleDecode {
    static let maxDownload = 4_000_000
    static let maxUnpacked = 12_000_000

    /// Detects gzip / zip by magic bytes; returns plain bytes.
    static func unpack(_ data: Data) throws -> Data {
        let b = [UInt8](data.prefix(4))
        if b.count >= 4, b[0] == 0x50, b[1] == 0x4B, b[2] == 0x03, b[3] == 0x04 { throw SubtitleError.zip }
        if b.count >= 2, b[0] == 0x1F, b[1] == 0x8B { return try gunzip(data) }
        return data
    }

    /// gzip = header + raw DEFLATE + 8-byte trailer. Compression's ZLIB algorithm decodes raw DEFLATE.
    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[2] == 8 else { throw SubtitleError.badGzip }
        let flags = bytes[3]
        var i = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard i + 2 <= bytes.count else { throw SubtitleError.badGzip }
            i += 2 + Int(bytes[i]) + Int(bytes[i + 1]) << 8
        }
        if flags & 0x08 != 0 { while i < bytes.count, bytes[i] != 0 { i += 1 }; i += 1 } // FNAME
        if flags & 0x10 != 0 { while i < bytes.count, bytes[i] != 0 { i += 1 }; i += 1 } // FCOMMENT
        if flags & 0x02 != 0 { i += 2 } // FHCRC
        guard i < bytes.count else { throw SubtitleError.badGzip }
        return try inflate(Array(bytes[i...]))
    }

    static func inflate(_ input: [UInt8]) throws -> Data {
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { throw SubtitleError.badGzip }
        defer { compression_stream_destroy(streamPtr) }
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var output = Data()
        try input.withUnsafeBufferPointer { src in
            streamPtr.pointee.src_ptr = src.baseAddress!
            streamPtr.pointee.src_size = src.count
            while true {
                streamPtr.pointee.dst_ptr = buffer
                streamPtr.pointee.dst_size = chunk
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                output.append(buffer, count: chunk - streamPtr.pointee.dst_size)
                guard output.count <= maxUnpacked else { throw SubtitleError.tooLarge }
                if status == COMPRESSION_STATUS_END { break }
                // Trailing gzip CRC/size bytes make no difference once the deflate stream ends.
                guard status == COMPRESSION_STATUS_OK else {
                    if !output.isEmpty { break }
                    throw SubtitleError.badGzip
                }
                if streamPtr.pointee.src_size == 0 && streamPtr.pointee.dst_size > 0 { break }
            }
        }
        return output
    }

    private static func cf(_ e: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue)))
    }

    /// Legacy code pages most likely for a language (2-letter code), tried before the generic fallbacks.
    static func legacyEncodings(for lang: String) -> [String.Encoding] {
        switch lang {
        case "ru", "uk", "bg", "sr", "mk", "be": return [.windowsCP1251]
        case "cs", "pl", "hu", "hr", "sl", "sk", "ro", "bs", "sq": return [.windowsCP1250, .isoLatin2]
        case "el": return [.windowsCP1253, cf(.isoLatinGreek)]
        case "tr": return [.windowsCP1254]
        case "he": return [cf(.windowsHebrew), cf(.isoLatinHebrew)]
        case "ar", "fa": return [cf(.windowsArabic), cf(.isoLatinArabic)]
        case "ja": return [.shiftJIS, .japaneseEUC]
        case "zh": return [cf(.GB_18030_2000), cf(.big5)]
        case "ko": return [cf(.EUC_KR)]
        case "th": return [cf(.dosThai)]
        case "vi": return [cf(.windowsVietnamese)]
        default: return []
        }
    }

    /// BOM first, then strict UTF-8, then language-specific code pages, then Windows-1252 (never fails).
    static func text(_ data: Data, lang: String = "") -> String {
        let b = [UInt8](data.prefix(3))
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF,
           let s = String(data: data.dropFirst(3), encoding: .utf8) { return s }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE, let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) { return s }
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF, let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) { return s }
        // BOM-less UTF-16: lots of zero bytes in alternating positions.
        let sample = [UInt8](data.prefix(400))
        if sample.count >= 4 {
            let evenZeros = stride(from: 0, to: sample.count, by: 2).filter { sample[$0] == 0 }.count
            let oddZeros = stride(from: 1, to: sample.count, by: 2).filter { sample[$0] == 0 }.count
            let half = sample.count / 2
            if oddZeros > half / 2, let s = String(data: data, encoding: .utf16LittleEndian) { return s }
            if evenZeros > half / 2, let s = String(data: data, encoding: .utf16BigEndian) { return s }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        for encoding in legacyEncodings(for: lang) + [.windowsCP1252, .isoLatin1] {
            if let s = String(data: data, encoding: encoding) { return s }
        }
        return String(decoding: data, as: UTF8.self)
    }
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
        return result
    }

    /// Parses a "start --> end [settings]" line.
    static func timing(_ line: String) -> (Double, Double)? {
        guard line.contains("-->") else { return nil }
        let sides = line.components(separatedBy: "-->")
        guard sides.count == 2,
              let startField = sides[0].split(whereSeparator: { $0.isWhitespace }).last,
              let endField = sides[1].split(whereSeparator: { $0.isWhitespace }).first,
              let start = seconds(String(startField)), let end = seconds(String(endField)) else { return nil }
        return (start, max(end, start + 0.1))
    }

    /// Line-based SRT / WebVTT: tolerates missing index lines, missing blank separators, VTT headers/NOTE/STYLE.
    static func parseSRT(_ raw: String) -> [Cue] {
        var cues: [Cue] = []
        var current: (Double, Double)?
        var body: [String] = []
        var collecting = false
        func flush() {
            if case let (s, e)? = current {
                var lines = body
                // Without blank separators the next cue's numeric index ends up in this body.
                while let last = lines.last, last.trimmingCharacters(in: .whitespaces).allSatisfy(\.isNumber),
                      !last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
                let text = clean(lines.joined(separator: "\n"))
                if !text.isEmpty { cues.append(Cue(start: s, end: e, text: text)) }
            }
            current = nil; body = []
        }
        for line in raw.components(separatedBy: "\n") {
            if let t = timing(line) {
                flush()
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
            if !text.isEmpty, end > start { cues.append(Cue(start: start, end: end, text: text)) }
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
            if !text.isEmpty, end > start { cues.append(Cue(start: start, end: end, text: text)) }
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

extension Cue {
    /// Pure: raw bytes -> cues. Throws a user-presentable SubtitleError.
    static func decode(_ data: Data, lang: String = "") throws -> [Cue] {
        guard !data.isEmpty else { throw SubtitleError.empty }
        let plain = try SubtitleDecode.unpack(data)
        let text = SubtitleDecode.text(plain, lang: lang)
        let cues = SubtitleParse.parse(text)
        guard !cues.isEmpty else { throw SubtitleError.unrecognized }
        return cues
    }

    /// Downloads (redirects followed by URLSession; http and https allowed) and decodes.
    static func load(_ url: URL, lang: String = "") async throws -> [Cue] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("gzip, deflate", forHTTPHeaderField: "Accept-Encoding")
        let (data, response) = try await API.session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SubtitleError.http(http.statusCode)
        }
        guard data.count <= SubtitleDecode.maxDownload else { throw SubtitleError.tooLarge }
        return try decode(data, lang: lang)
    }
}

private struct CaptionFile: Identifiable {
    let id = UUID()
    let label: String
    let lang: String
    let url: URL
}

/// Normalises language codes/names ("eng", "en", "en-US", "English", "pob") to a 2-letter code when known.
private enum SubLang {
    static let map: [String: String] = [
        "eng": "en", "spa": "es", "fre": "fr", "fra": "fr", "ger": "de", "deu": "de", "ita": "it",
        "por": "pt", "pob": "pt", "pb": "pt", "dut": "nl", "nld": "nl", "rus": "ru", "pol": "pl",
        "tur": "tr", "ara": "ar", "heb": "he", "jpn": "ja", "kor": "ko", "chi": "zh", "zho": "zh",
        "ze": "zh", "swe": "sv", "nor": "no", "nob": "no", "dan": "da", "fin": "fi", "gre": "el",
        "ell": "el", "hun": "hu", "cze": "cs", "ces": "cs", "rum": "ro", "ron": "ro", "bul": "bg",
        "hrv": "hr", "srp": "sr", "ukr": "uk", "vie": "vi", "tha": "th", "ind": "id", "may": "ms",
        "msa": "ms", "hin": "hi", "per": "fa", "fas": "fa", "slv": "sl", "slo": "sk", "slk": "sk"
    ]

    static func normalize(_ value: String) -> String {
        let lower = value.lowercased().trimmingCharacters(in: .whitespaces)
        let base = String(lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
        if let code = map[base] { return code }
        if base.count == 2 { return base }
        // Full names such as "English".
        for code in Locale.isoLanguageCodes where
            Locale(identifier: "en").localizedString(forLanguageCode: code)?.lowercased() == lower {
            return code
        }
        return base
    }

    static func display(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: normalize(code)) ?? code
    }
}

struct ExternalCaptions: View {
    let time: () -> Double
    let videoID: String
    let mediaType: String
    // The player's own controls open the picker; captions sit higher while the controls are visible.
    @Binding var showing: Bool
    var lifted = false
    /// Automatically load the first add-on subtitle in `player.preferredSubLang`.
    var autoSelect = true
    /// Optional hints forwarded to subtitle add-ons (OpenSubtitles matches by hash/size/filename).
    var videoHash: String? = nil
    var videoSize: Int64? = nil
    var filename: String? = nil
    @EnvironmentObject private var profile: Profile
    @AppStorage("sub.delay") private var delay = 0.0
    @AppStorage("player.preferredSubLang") private var preferredLang = "en"
    @State private var cues: [Cue] = []
    @State private var tracks: [CaptionFile] = []
    @State private var provider: URL?
    @State private var providerName = ""
    @State private var selected: CaptionFile?
    @State private var activeURL: URL?
    @State private var loading = false
    @State private var message = ""
    @State private var userChose = false
    @State private var toast = ""

    private var providers: [Addon] {
        profile.installed.filter { $0.supports("subtitles",mediaType,videoID) && ($0.legacyTransport != nil || $0.subtitleManifest != nil) }
    }

    private func caption(at time: Double) -> String? {
        var lo = 0
        var hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= time { lo = mid + 1 } else { hi = mid }
        }
        // Overlapping cues: show every cue active at this time, earliest first.
        var lines: [String] = []
        var i = lo - 1
        while i >= 0, i >= lo - 8 {
            if time < cues[i].end { lines.insert(cues[i].text, at: 0) }
            i -= 1
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Maps add-on results (v3 and legacy OpenSubtitles shapes are handled by `API.subtitles`) to picker rows.
    private static func files(from subs: [AddonSubtitle], addon: String) -> [CaptionFile] {
        var seen = Set<String>()
        return subs.enumerated().compactMap { index, sub in
            guard let scheme = sub.url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  sub.url.host != nil, seen.insert(sub.url.absoluteString).inserted else { return nil }
            let code = sub.lang.isEmpty ? "und" : sub.lang
            let extra = sub.label.flatMap { $0.isEmpty ? nil : $0 }
            var label = "\(SubLang.display(code)) · \(extra ?? "#\(index + 1)")"
            if !addon.isEmpty { label += " · \(addon)" }
            return CaptionFile(label: label, lang: SubLang.normalize(code), url: sub.url)
        }
    }

    private func fetch(_ addons: [Addon], name: String = "") async -> [CaptionFile] {
        let subs = await API.subtitles(addons: addons, type: mediaType, id: videoID,
                                       videoHash: videoHash, videoSize: videoSize, filename: filename)
        return Self.files(from: subs, addon: name)
    }

    private func flash(_ text: String) {
        toast = text
        let shown = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toast == shown { toast = "" }
        }
    }

    private func autoPick() async {
        guard autoSelect, cues.isEmpty, !preferredLang.isEmpty else { return }
        let want = SubLang.normalize(preferredLang)
        guard !providers.isEmpty else { return }
        for file in await fetch(providers) where file.lang == want {
            guard !Task.isCancelled, !userChose, cues.isEmpty else { return }
            if let parsed = try? await Cue.load(file.url, lang: file.lang), !parsed.isEmpty, !userChose {
                cues = parsed
                activeURL = file.url
                flash("Subtitles: loaded \(parsed.count) lines")
                return
            }
        }
    }

    var body: some View {
        ZStack {
            if !cues.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    if let line = caption(at: time() - delay) {
                        SubtitleText(line, lifted: lifted)
                    }
                }
            }
            if !toast.isEmpty {
                VStack {
                    Text(toast)
                        .font(.footnote.weight(.semibold)).foregroundColor(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .padding(.top, 12)
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: videoID) {
            cues = []; activeURL = nil; userChose = false; toast = ""
            await autoPick()
        }
        .sheet(isPresented: $showing, onDismiss: { selected = nil; provider = nil; tracks = []; message = ""; loading = false }) {
            NavigationStack {
                List {
                    Section {
                        Button("Turn off add-on subtitles") { userChose = true; cues = []; activeURL = nil; showing = false }
                            .disabled(cues.isEmpty)
                        NavigationLink("Style & delay") { SubtitleSettingsPanel() }
                    }
                    Section("Choose a provider") {
                        if providers.isEmpty {
                            Text("No installed add-on provides subtitles for this title.").foregroundColor(.secondary)
                        }
                        ForEach(providers) { addon in
                            Button(addon.name) { provider = addon.manifest; providerName = addon.name }
                        }
                        Text("Only the title or episode ID and media type are requested. Embedded captions remain available in the player controls.")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    if loading { ProgressView() }
                    if !message.isEmpty { Text(message).foregroundColor(message.hasPrefix("Loaded") ? .green : .orange) }
                    if !tracks.isEmpty {
                        Section("Subtitles") {
                            ForEach(tracks) { file in
                                Button {
                                    selected = file
                                } label: {
                                    HStack {
                                        Text(file.label)
                                        Spacer()
                                        if file.url == activeURL { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Add-on subtitles")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showing = false } }
                .task(id: provider) {
                    guard let manifest = provider else { return }
                    tracks = []
                    loading = true
                    message = ""
                    let chosen = providers.filter { $0.manifest == manifest }
                    guard !chosen.isEmpty else {
                        loading = false
                        message = "Invalid subtitle provider."
                        return
                    }
                    let found = await fetch(chosen)
                    guard !Task.isCancelled else { return }
                    // Preferred language first, then the rest in add-on order.
                    let want = SubLang.normalize(preferredLang)
                    tracks = found.filter { $0.lang == want } + found.filter { $0.lang != want }
                    loading = false
                    if tracks.isEmpty { message = "No subtitles found from \(providerName.isEmpty ? "this provider" : providerName). Try another provider." }
                }
                .task(id: selected?.id) {
                    guard let file = selected else { return }
                    userChose = true
                    loading = true
                    message = ""
                    let parsed: [Cue]
                    do {
                        parsed = try await Cue.load(file.url, lang: file.lang)
                    } catch {
                        guard !Task.isCancelled else { return }
                        loading = false
                        message = "Couldn’t load this track: \(error.localizedDescription)"
                        selected = nil
                        return
                    }
                    guard !Task.isCancelled else { return }
                    loading = false
                    cues = parsed
                    activeURL = file.url
                    message = "Loaded \(parsed.count) lines."
                    flash("Subtitles: loaded \(parsed.count) lines")
                    showing = false
                }
            }
        }
    }
}
