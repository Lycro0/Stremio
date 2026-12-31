import SwiftUI
import Compression

// MARK: - Pure parsing pipeline
// bytes -> SubtitleDecode.unpack (gzip/zip) -> SubtitleDecode.text (encoding) -> SubtitleParse.parse (format) -> [Cue]
// Every step is a pure static function so each can be reasoned about (and tested) in isolation.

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
    static func load(_ url: URL, lang: String = "") async throws -> CaptionTimeline {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("gzip, deflate", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await API.session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SubtitleError.http(http.statusCode)
        }
        guard response.expectedContentLength <= SubtitleDecode.maxDownload else { throw SubtitleError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < SubtitleDecode.maxDownload else { throw SubtitleError.tooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try CaptionTimeline(sorted: decode(data, lang: lang))
    }
}

private struct CaptionFile: Identifiable {
    let id = UUID()
    let label: String
    let lang: String
    let originalLanguage: String
    let release: String?
    let url: URL
}

struct ExternalCaptions: View {
    let time: () -> Double
    let videoID: String
    let mediaType: String
    let sourceDescription: String
    @Binding var rate: CaptionRate
    @Binding var titleDelay: Double
    // The player's own controls open the picker; captions sit higher while the controls are visible.
    @Binding var showing: Bool
    var lifted = false
    let enabled: Bool
    let autoSelect: Bool
    let policy: SubtitlePreference
    let audio: String
    let claim: (Bool) -> Bool
    let disable: () -> Void
    /// Optional hints forwarded to subtitle add-ons (OpenSubtitles matches by hash/size/filename).
    var videoHash: String? = nil
    var videoSize: Int64? = nil
    var filename: String? = nil
    @EnvironmentObject private var profile: Profile
    @AppStorage("sub.delay") private var delay = 0.0
    @AppStorage("player.preferredSubLang") private var preferredLang = "en"
    @State private var cues = CaptionTimeline()
    @State private var tracks: [CaptionFile] = []
    @State private var provider: URL?
    @State private var providerName = ""
    @State private var selected: CaptionFile?
    @State private var activeURL: URL?
    @State private var loading = false
    @State private var message = ""
    @State private var userChose = false

    private var providers: [Addon] {
        profile.installed.filter { $0.supports("subtitles",mediaType,videoID) && ($0.legacyTransport != nil || $0.subtitleManifest != nil) }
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
            if let release = sub.release { label += "\n" + release }
            if !addon.isEmpty { label += " · \(addon)" }
            return CaptionFile(label: label, lang: SubLang.normalize(code), originalLanguage: code, release: sub.release, url: sub.url)
        }
    }

    private func fetch(_ addons: [Addon], name: String = "") async -> [CaptionFile] {
        let subs = await API.subtitles(addons: addons, type: mediaType, id: videoID,
                                       videoHash: videoHash, videoSize: videoSize, filename: filename)
        return Self.files(from: subs, addon: name)
    }

    private func autoPick() async {
        guard autoSelect, policy != .off, !preferredLang.isEmpty else { return }
        guard !providers.isEmpty else { return }
        let files = await fetch(providers)
        let match = CaptionMatch(videoID: videoID, description: sourceDescription)
        let candidates = files.enumerated().compactMap { i, file -> SubtitleCandidate? in
            guard let bonus = match.bonus(for: file.release) else { return nil }
            return SubtitleCandidate(index: Int32(i), language: file.originalLanguage,
                                     title: file.release ?? "", external: true, releaseBonus: bonus)
        }
        for index in SubtitleCandidate.ranked(candidates, language: preferredLang, audio: audio, mode: policy).prefix(5) {
            let file = files[Int(index)]
            guard !Task.isCancelled, !userChose, cues.isEmpty else { return }
            if let parsed = try? await Cue.load(file.url, lang: file.lang), !parsed.isEmpty, !userChose, !Task.isCancelled, claim(false) {
                rate = .original
                cues = parsed
                activeURL = file.url
                return
            }
        }
    }

    var body: some View {
        ZStack {
            if enabled && !cues.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    if let line = cues.caption(at: rate.cueTime(video: time(), delay: delay + titleDelay)) {
                        SubtitleText(line, lifted: lifted)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: autoSelect ? videoID + "|" + audio : nil) {
            guard autoSelect else { return }
            cues = CaptionTimeline(); activeURL = nil; userChose = false
            await autoPick()
        }
        .sheet(isPresented: $showing, onDismiss: { selected = nil; provider = nil; tracks = []; message = ""; loading = false }) {
            NavigationStack {
                List {
                    Section {
                        Button("Turn off add-on subtitles") { userChose = true; disable(); cues = CaptionTimeline(); activeURL = nil; showing = false }
                            .disabled(!enabled || cues.isEmpty)
                        NavigationLink("Style & delay") { SubtitleSettingsPanel(titleDelay: $titleDelay) }
                    }
                    Section {
                        Picker("Subtitle → video", selection: $rate) {
                            ForEach(CaptionRate.allCases, id: \.self) { rate in Text(rate.rawValue).tag(rate) }
                        }
                        .disabled(!enabled || cues.isEmpty)
                    } header: {
                        Text("Correct timing drift")
                    } footer: {
                        Text("For add-on tracks that drift further out of sync over time, match the frame rates. For a constant offset, adjust delay instead. Changing tracks resets the rate.")
                    }
                    Section("Choose a provider") {
                        if providers.isEmpty {
                            Text("No installed add-on provides subtitles for this title.").foregroundColor(.secondary)
                        }
                        ForEach(providers) { addon in
                            Button(addon.name) { selected = nil; provider = addon.manifest; providerName = addon.name }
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
                                        if enabled && file.url == activeURL { Image(systemName: "checkmark") }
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
                    let parsed: CaptionTimeline
                    do {
                        parsed = try await Cue.load(file.url, lang: file.lang)
                    } catch {
                        guard !Task.isCancelled else { return }
                        loading = false
                        message = (error as? SubtitleError)?.errorDescription ?? "Couldn’t load this track. Try another or check your connection."
                        selected = nil
                        return
                    }
                    guard !Task.isCancelled, selected?.id == file.id else { return }
                    loading = false
                    guard !parsed.isEmpty, claim(true) else { message = "No usable captions found."; return }
                    let code = SubLang.normalize(file.lang)
                    if PlayerPrefs.remember && code.count == 2 { preferredLang = code }
                    rate = .original
                    cues = parsed
                    activeURL = file.url
                    message = "Loaded \(parsed.count) lines."
                    showing = false
                }
            }
        }
    }
}
