import SwiftUI

enum RatingKeys: String, CaseIterable {
    case mdb = "MDBList", omdb = "OMDb"

    private func vault(_ viewer: String) -> KeychainStorage {
        KeychainStorage(service: ViewerPrefs.suite(viewer) + ".ratings")
    }

    func read(_ viewer: String) -> String {
        vault(viewer).data(rawValue).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func save(_ key: String, for viewer: String) -> Bool {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        vault(viewer).set(value.isEmpty ? nil : Data(value.utf8), rawValue)
        return read(viewer) == value
    }
}

struct RatingSettings: View {
    @AppStorage("ratings.kitsu") private var kitsu = true
    @AppStorage("ratings.tvmaze") private var tvmaze = true

    var body: some View {
        Form {
            Section {
                Toggle("TVmaze ratings, language and schedule", isOn: $tvmaze)
                Toggle("Kitsu anime ratings and details", isOn: $kitsu)
                Link("TVmaze · CC BY-SA", destination: URL(string: "https://www.tvmaze.com/api")!)
            } footer: {
                Text("TVmaze receives the IMDb ID of series you open. No key needed.")
            }
            ForEach(RatingKeys.allCases, id: \.self) { provider in
                ProviderField(provider: provider)
            }
            Section {
                Text("Add-on scores appear first. Connected services receive the IMDb ID of each title you open and your API key. Keys stay in this profile’s Keychain. Some scores are normalized to percentages by MDBList.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("Title ratings").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProviderField: View {
    let provider: RatingKeys
    @State private var key = ""
    @State private var saved = false
    @State private var failed = false
    @EnvironmentObject private var viewers: ViewerDirectory

    private func update(_ value: String) {
        failed = !provider.save(value, for: viewers.active.id)
        if !failed { saved = !value.isEmpty; key = "" }
    }

    var body: some View {
        Section {
            SecureField(saved ? "Replace API key" : "API key", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Save key") { update(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || key.count > 512)
            if saved { Button("Remove saved key", role: .destructive) { update("") } }
            if failed { Text("Couldn’t update Keychain. Please try again.").foregroundStyle(.orange) }
            Link("Get a key", destination: URL(string: provider == .mdb ? "https://mdblist.com/preferences/" : "https://www.omdbapi.com/apikey.aspx")!)
        } header: { Text(provider.rawValue + (saved ? " · Key saved" : "")) }
          footer: { Text(provider == .mdb ? "Letterboxd, Trakt, TMDB, Rotten Tomatoes and more when available." : "IMDb, Rotten Tomatoes and Metacritic when available.") }
        .onAppear { saved = !provider.read(viewers.active.id).isEmpty }
    }
}

private final class RatingsRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Only TVmaze's documented same-host lookup redirect is needed.
        if request.url?.scheme == "https", request.url?.host == "api.tvmaze.com",
           task.originalRequest?.url?.host == "api.tvmaze.com" { completionHandler(request) }
        else { completionHandler(nil) }
    }
}

actor RatingsClient {
    static let shared = RatingsClient()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config, delegate: RatingsRedirects(), delegateQueue: nil)
    }()

    private var cache: [String: (Date, TitleRatings)] = [:]

    func load(title: Title, viewer: String, maze: Bool, kitsu: Bool) async -> TitleRatings {
        let id = title.id
        if let number = TitleRatings.animeID(id) {
            return await request(kitsu, "https://kitsu.io/api/edge/anime/" + number, [:], viewer, id) {
                .kitsu($0, id: id)
            }
        }
        guard CinemaCredit.supports(title.type, id), !Task.isCancelled else { return TitleRatings() }
        let series = title.type == "series"
        let mdb = RatingKeys.mdb.read(viewer)
        let omdb = RatingKeys.omdb.read(viewer)
        async let network = request(maze && series, "https://api.tvmaze.com/lookup/shows", ["imdb": id], viewer, id) {
            .tvmaze($0, id: id)
        }
        async let extended = request(!mdb.isEmpty, "https://api.mdblist.com/imdb/" + (series ? "show/" : "movie/") + id,
                                     ["apikey": mdb], viewer, id) {
            .mdbList($0, id: id, series: series)
        }
        async let extra = request(!omdb.isEmpty, "https://www.omdbapi.com/", ["apikey": omdb, "i": id], viewer, title.type + id) {
            .omdb($0, id: id, series: series)
        }
        var result = await network
        result.merge(await extended)
        result.merge(await extra)
        return result
    }

    private func request(_ enabled: Bool, _ endpoint: String, _ params: [String: String], _ viewer: String, _ id: String,
                         parse: @Sendable (TitleRatings.Object) -> TitleRatings) async -> TitleRatings {
        guard enabled, !Task.isCancelled, var components = URLComponents(string: endpoint) else { return TitleRatings() }
        let key = viewer + endpoint + id
        if let (date, cached) = cache[key], date.timeIntervalSinceNow > -1800 { return cached }
        if !params.isEmpty { components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components.url else { return TitleRatings() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            let limit = 512 * 1024
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  response.expectedContentLength <= limit else { return TitleRatings() }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit, !Task.isCancelled else { bytes.task.cancel(); return TitleRatings() }
                data.append(byte)
            }
            guard let raw = try JSONSerialization.jsonObject(with: data) as? TitleRatings.Object else { return TitleRatings() }
            let result = parse(raw)
            if !result.scores.isEmpty || result.network != nil {
                if cache.count >= 120, let first = cache.keys.first { cache.removeValue(forKey: first) }
                cache[key] = (Date(), result)
            }
            return result
        } catch { return TitleRatings() }
    }
}

@MainActor enum OriginalLanguage {
    private static var languages = [String: String]()
    static func remember(_ language: String?, id: String) {
        guard let language, !language.isEmpty else { return }
        if languages.count >= 128, let first = languages.keys.first { languages[first] = nil }
        languages[ViewerPrefs.selectedID + "/" + id] = SubLang.normalize(language)
    }
    static func get(_ id: String) -> String {
        languages[ViewerPrefs.selectedID + "/" + id] ?? ""
    }
}

struct RatingStrip: View {
    @AppStorage("ratings.kitsu") private var kitsu = true
    let addon: TitleRatings
    let title: Title
    @AppStorage("ratings.tvmaze") private var maze = true
    @State private var extras = TitleRatings()

    private func color(_ source: TitleRatings.Source) -> Color {
        switch source {
        case .imdb: return .yellow
        case .tomatoes, .trakt: return .orange
        case .tmdb, .metacritic: return .mint
        case .letterboxd: return .green
        default: return .cyan
        }
    }

    var body: some View {
        var combined = addon
        combined.merge(extras)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(TitleRatings.Source.allCases, id: \.self) { source in
                    if let score = combined.scores[source] {
                        let badge = HStack(spacing: 4) {
                            Text(source.rawValue).foregroundColor(color(source))
                            Text(score).foregroundColor(.white)
                        }.accessibilityElement(children: .combine)
                        if source == .tvmaze || source == .kitsu, let url = combined.attribution {
                            Link(destination: url) { badge }
                        } else { badge }
                    }
                }
                if let language = combined.language { Text(SubLang.display(language)) }
                ForEach(combined.facts, id: \.self) { fact in Text(fact).foregroundStyle(.secondary) }
                if let name = combined.network, let url = combined.attribution {
                    Link(destination: url) {
                        Text(combined.scores[.tvmaze] == nil ? "TVmaze · " + name : name)
                    }
                }
            }.font(.caption.bold().monospacedDigit())
        }
        .task(id: title.catalogIdentity + String(maze) + String(kitsu)) {
            extras = TitleRatings()
            OriginalLanguage.remember(addon.language, id: title.id)
            let ratings = await RatingsClient.shared.load(title: title, viewer: ViewerPrefs.selectedID, maze: maze, kitsu: kitsu)
            if !Task.isCancelled {
                extras = ratings
                OriginalLanguage.remember(addon.language ?? ratings.language, id: title.id)
            }
        }
    }
}
