import SwiftUI

private struct Cue {
    let start: Double
    let end: Double
    let text: String

    private static func seconds(_ field: String) -> Double? {
        let parts = field.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var result = 0.0
        for part in parts {
            guard let value = Double(part), value.isFinite, value >= 0 else { return nil }
            result = result * 60 + value
        }
        return result
    }

    static func load(_ url: URL) async throws -> [Cue] {
        let request = URLRequest(url: url, timeoutInterval: 15)
        let (bytes, response) = try await API.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
        return parse(decoded)
    }

    static func clean(_ text: String) -> String {
        var t = text
            .replacingOccurrences(of: "\\{[^}]{0,300}\\}", with: "", options: .regularExpression) // ASS overrides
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

    /// Parses SRT and WebVTT (header, NOTE/STYLE blocks, cue settings, short timestamps).
    static func parse(_ text: String) -> [Cue] {
        var raw = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if raw.hasPrefix("\u{FEFF}") { raw.removeFirst() }
        let blocks = raw.components(separatedBy: "\n\n")
        return blocks.compactMap { block -> Cue? in
            let lines = block.components(separatedBy: "\n")
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[index].replacingOccurrences(of: "-->", with: " --> ")
                .split(whereSeparator: { $0.isWhitespace })
            guard times.count >= 3, times[1] == "-->", let start = seconds(String(times[0])),
                  let end = seconds(String(times[2])), start < end else { return nil }
            let text = clean(lines.dropFirst(index + 1).joined(separator: "\n"))
            return text.isEmpty ? nil : Cue(start: start, end: end, text: text)
        }.sorted { $0.start < $1.start }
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
    @EnvironmentObject private var profile: Profile
    @AppStorage("sub.delay") private var delay = 0.0
    @AppStorage("player.preferredSubLang") private var preferredLang = "en"
    @State private var cues: [Cue] = []
    @State private var tracks: [CaptionFile] = []
    @State private var provider: URL?
    @State private var selected: CaptionFile?
    @State private var activeURL: URL?
    @State private var loading = false
    @State private var message = ""
    @State private var userChose = false

    private var providers: [Addon] {
        profile.installed.filter { $0.supports("subtitles",mediaType,videoID) && $0.manifest != nil }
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

    /// Reads an add-on `subtitles` response (Stremio / OpenSubtitles v3 shape: id, url, lang, optional label).
    private static func files(from result: API.Object?, addon: String) -> [CaptionFile] {
        let files = result?["subtitles"] as? [API.Object] ?? []
        var seen = Set<String>()
        return files.enumerated().compactMap { index, file in
            guard let raw = file["url"] as? String, let url = URL(string: raw),
                  url.scheme == "https", url.host != nil, seen.insert(raw).inserted else { return nil }
            let code = file["lang"] as? String ?? "und"
            let extra = (file["label"] as? String) ?? (file["title"] as? String)
            var label = "\(SubLang.display(code)) · \(extra ?? "#\(index + 1)")"
            if !addon.isEmpty { label += " · \(addon)" }
            return CaptionFile(label: label, lang: SubLang.normalize(code), url: url)
        }
    }

    private func fetch(_ manifest: URL, name: String = "") async -> [CaptionFile] {
        guard let endpoint = try? Addon.endpoint(manifest,"subtitles",mediaType,videoID) else { return [] }
        let result = try? await API.fetch(endpoint)
        return Self.files(from: result, addon: name)
    }

    private func autoPick() async {
        guard autoSelect, cues.isEmpty, !preferredLang.isEmpty else { return }
        let want = SubLang.normalize(preferredLang)
        for addon in providers {
            guard let manifest = addon.manifest, !Task.isCancelled, !userChose else { return }
            for file in await fetch(manifest) where file.lang == want {
                guard !Task.isCancelled, !userChose, cues.isEmpty else { return }
                if let parsed = try? await Cue.load(file.url), !parsed.isEmpty, !userChose {
                    cues = parsed
                    activeURL = file.url
                    return
                }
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
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: videoID) {
            cues = []; activeURL = nil; userChose = false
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
                            Button(addon.name) { provider = addon.manifest }
                        }
                        Text("Only the title or episode ID and media type are requested. Embedded captions remain available in the player controls.")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    if loading { ProgressView() }
                    if !message.isEmpty { Text(message) }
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
                    guard (try? Addon.endpoint(manifest,"subtitles",mediaType,videoID)) != nil else {
                        loading = false
                        message = "Invalid subtitle endpoint."
                        return
                    }
                    let found = await fetch(manifest)
                    guard !Task.isCancelled else { return }
                    // Preferred language first, then the rest in add-on order.
                    let want = SubLang.normalize(preferredLang)
                    tracks = found.filter { $0.lang == want } + found.filter { $0.lang != want }
                    loading = false
                    if tracks.isEmpty { message = "No HTTPS subtitles found. Try another provider." }
                }
                .task(id: selected?.id) {
                    guard let file = selected else { return }
                    userChose = true
                    loading = true
                    let parsed = try? await Cue.load(file.url)
                    guard !Task.isCancelled else { return }
                    loading = false
                    guard let parsed, !parsed.isEmpty else {
                        message = "Couldn’t read this file. Try another SRT or WebVTT track."
                        selected = nil
                        return
                    }
                    cues = parsed
                    activeURL = file.url
                    showing = false
                }
            }
        }
    }
}
