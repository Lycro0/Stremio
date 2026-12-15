import AVKit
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
        let raw = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = raw.replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n\n")
        return blocks.compactMap { block -> Cue? in
            let lines = block.components(separatedBy: "\n")
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[index].split(whereSeparator: { $0.isWhitespace })
            guard times.count >= 3, times[1] == "-->", let start = seconds(String(times[0])),
                  let end = seconds(String(times[2])), start < end else { return nil }
            let text = lines.dropFirst(index + 1).joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]{1,200}>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Cue(start: start, end: end, text: text)
        }.sorted { $0.start < $1.start }
    }
}

private struct CaptionFile: Identifiable {
    let id = UUID()
    let label: String
    let url: URL
}

struct ExternalCaptions: View {
    let player: AVPlayer
    let videoID: String
    let mediaType: String
    // The player's own controls open the picker; captions sit higher while the controls are visible.
    @Binding var showing: Bool
    var lifted = false
    @EnvironmentObject private var profile: Profile
    @State private var cues: [Cue] = []
    @State private var tracks: [CaptionFile] = []
    @State private var provider: URL?
    @State private var selected: CaptionFile?
    @State private var loading = false
    @State private var message = ""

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
        guard lo > 0, time < cues[lo - 1].end else { return nil }
        return cues[lo - 1].text
    }

    var body: some View {
        ZStack {
            if !cues.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.12)) { _ in
                    if let line = caption(at: player.currentTime().seconds) {
                        Text(verbatim: line).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                            .foregroundColor(.white).shadow(color: .black, radius: 2)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55))
                            .cornerRadius(6).padding(.horizontal, 24).padding(.bottom, lifted ? 120 : 28)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .animation(.easeInOut(duration: 0.2), value: lifted)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showing, onDismiss: { selected = nil; provider = nil; tracks = []; message = ""; loading = false }) {
            NavigationStack {
                List {
                    Button("Turn off add-on subtitles") { cues = []; showing = false }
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
                    ForEach(tracks) { file in
                        Button(file.label) { selected = file }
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
                    guard let endpoint = try? Addon.endpoint(manifest,"subtitles",mediaType,videoID) else {
                        loading = false
                        message = "Invalid subtitle endpoint."
                        return
                    }
                    let result = try? await API.fetch(endpoint)
                    guard !Task.isCancelled else { return }
                    let files = result?["subtitles"] as? [API.Object] ?? []
                    tracks = files.enumerated().compactMap { index, file in
                        guard let raw = file["url"] as? String, let url = URL(string: raw),
                              url.scheme == "https", url.host != nil else { return nil }
                        let code = file["lang"] as? String ?? "und"
                        let language = Locale.current.localizedString(forLanguageCode: code) ?? code
                        return CaptionFile(label: "\(language) · \(index + 1)", url: url)
                    }
                    loading = false
                    if tracks.isEmpty { message = "No HTTPS subtitles found. Try another provider." }
                }
                .task(id: selected?.id) {
                    guard let file = selected else { return }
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
                    showing = false
                }
            }
        }
    }
}
