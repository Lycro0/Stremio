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
    @AppStorage("ratings.tmdb") private var tmdb = true
    @AppStorage("ratings.tvmaze") private var tvmaze = true

    var body: some View {
        Form {
            Section {
                Toggle("TMDB audience scores", isOn: $tmdb)
                Toggle("TVmaze ratings, language and schedule", isOn: $tvmaze)
                Toggle("Kitsu anime ratings and details", isOn: $kitsu)
                Link("TVmaze · CC BY-SA", destination: URL(string: "https://www.tvmaze.com/api")!)
            } footer: {
                Text("Home, Clips and Details use the TMDB title ID and TVmaze uses the IMDb series ID. This product uses TMDB data and is not endorsed or certified by TMDB.")
            }
            ForEach(RatingKeys.allCases, id: \.self) { provider in
                ProviderField(provider: provider)
            }
            Section {
                Text("Add-on scores appear first. Connected services receive the IMDb ID of titles in Home, Clips and Details and your API key. Keys stay in this profile’s Keychain. Some scores are normalized to percentages by MDBList.")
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

    func community(_ url: URL) async -> TitleRatings {
        let key = url.absoluteString
        if let (date, cached) = cache[key], date.timeIntervalSinceNow > -1800 { return cached }
        var result = TitleRatings()
        if let (data, response) = try? await session.data(from: url), data.count < 1_000_000,
           (response as? HTTPURLResponse)?.statusCode == 200 {
            let html = String(decoding: data, as: UTF8.self)
            if let start = html.range(of: "data-percent=\""),
               let value = Double(html[start.upperBound...].prefix(while: { $0.isNumber || $0 == "." })),
               value > 0, value <= 100 { result.scores[.tmdb] = String(Int(value.rounded())) + "%" }
        }
        if cache.count >= 120, let first = cache.keys.first { cache[first] = nil }
        cache[key] = (Date(), result)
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

// XcodeGen copies these PNGs as individual resources, outside Assets.xcassets.
// Resolve them once by filename so SwiftUI never treats them as asset names.
private enum RatingArtwork {
    static let images: [String: UIImage] = {
        var images = [String: UIImage]()
        for source in TitleRatings.Source.allCases {
            for score in ["0%", "100%"] {
                let key = source.icon(for: score)
                guard images[key] == nil,
                      let path = Bundle.main.path(forResource: "rating-" + key, ofType: "png"),
                      let image = UIImage(contentsOfFile: path) else { continue }
                images[key] = image.withRenderingMode(.alwaysOriginal)
            }
        }
        return images
    }()
}

struct RatingStrip: View {
    @AppStorage("ratings.kitsu") private var kitsu = true
    let addon: TitleRatings
    let title: Title
    var review = ReviewPage()
    var compact = false
    @AppStorage("ratings.tmdb") private var tmdb = true
    @State private var community = TitleRatings()
    @AppStorage("ratings.tvmaze") private var maze = true
    @State private var extras = TitleRatings()

    private var movieURL: URL? {
        guard tmdb, let n = addon.movieDB else { return nil }
        return URL(string: "https://www.themoviedb.org/" + (title.type == "series" ? "tv/" : "movie/") + String(n))
    }

    private func link(_ source: TitleRatings.Source) -> URL? {
        func search(_ site: String, _ key: String) -> URL? {
            var parts = URLComponents(string: site)
            parts?.queryItems = [URLQueryItem(name: key, value: title.name)]
            return parts?.url
        }
        func path(_ base: String) -> URL? {
            let query = title.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            return URL(string: base + query + "/")
        }
        switch source {
        case .imdb: return CinemaCredit.supports(title.type, title.id) ? URL(string: "https://www.imdb.com/title/" + title.id + "/") : search("https://www.imdb.com/find/", "q")
        case .tomatoes, .audience: return review.page ?? search("https://www.rottentomatoes.com/search", "search")
        case .tmdb: return movieURL ?? search("https://www.themoviedb.org/search", "query")
        case .tvmaze: return extras.attribution?.host?.hasSuffix("tvmaze.com") == true ? extras.attribution : search("https://www.tvmaze.com/search", "q")
        case .kitsu: return extras.attribution?.host?.contains("kitsu.") == true ? extras.attribution : search("https://kitsu.app/explore/anime", "text")
        case .trakt: return search("https://trakt.tv/search", "query")
        case .letterboxd: return path("https://letterboxd.com/search/")
        case .users, .metacritic: return path("https://www.metacritic.com/search/")
        case .anime: return search("https://myanimelist.net/anime.php", "q")
        case .ebert: return search("https://www.rogerebert.com/search", "q")
        }
    }

    private var combined: TitleRatings {
        var info = addon
        info.merge(extras)
        info.merge(community)
        if info.scores[.tomatoes] == nil { info.scores[.tomatoes] = review.critics }
        if info.scores[.audience] == nil { info.scores[.audience] = review.audience }
        if let n = review.reviews { info.facts.append("\(n) critic reviews") }
        if let count = review.audienceCount { info.facts.append(count) }
        return info
    }

    var body: some View {
        let info = combined
        return VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 11) {
                    ForEach(TitleRatings.Source.allCases, id: \.self) { source in
                        if let score = info.scores[source] {
                            let badge = HStack(spacing: 4) {
                                if let image = RatingArtwork.images[source.icon(for: score)] {
                                    Image(uiImage: image).renderingMode(.original).resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: source == .imdb ? 34 : 19, height: 19)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                    if source == .users { Text("Users").font(.caption2) }
                                } else {
                                    Text(source.rawValue).font(.caption2.bold()).foregroundColor(.white)
                                }
                                Text(compact ? String(score.split(separator: "/").first ?? "") : score).foregroundColor(.white)
                            }.accessibilityElement(children: .ignore).accessibilityLabel(source.rawValue + " " + score)
                            if let url = link(source) { Link(destination: url) { badge } } else { badge }
                        }
                    }
                    if let name = info.network, let url = info.attribution { Link(name, destination: url) }
                }.font(.caption.bold().monospacedDigit())
            }.frame(height: 22)
            if !compact {
                if addon.premiere == nil, let day = info.premiere {
                    Text((title.type == "series" ? "Premiere · " : "Release · ") + day).font(.subheadline.weight(.medium))
                }
                let facts = [info.language.map { SubLang.display($0) }, review.service, review.certificate].compactMap { $0 } + info.facts
                if !facts.isEmpty {
                    Text(facts.joined(separator: "  ·  ")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: movieURL) {
            community = TitleRatings()
            if let movieURL {
                let score = await RatingsClient.shared.community(movieURL)
                if !Task.isCancelled { community = score }
            }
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
