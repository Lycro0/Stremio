import SwiftUI
import CryptoKit
import AVFoundation

private let homeAccent = NetflixTheme.accent

fileprivate struct HomeResume: Identifiable {
    let title: Title
    let progress: Double
    let watched: Date
    var label: String
    var targetID: String?
    var checked = false
    var thumbnail: URL?
    var episodeName = ""
    var remaining = ""
    var canOpen: Bool { title.type != "series" || targetID != nil }
    let raw: API.Object
    let upNext: Bool          // finished the last episode of a series: next one is up
    var id: String { title.id }

    init?(_ obj: API.Object) {
        var playable = obj
        if obj["temp"] as? Bool == true { playable["removed"] = false }
        guard let title = Title(playable) else { return nil }
        let state = obj["state"] as? API.Object ?? [:]
        let offset = HomeResume.number(state["timeOffset"])
        let duration = HomeResume.number(state["duration"])
        let video = state["video_id"] as? String ?? ""
        let completed = EpisodeIdentityResolver.completed(offset: offset,
            flagged: HomeResume.number(state["flaggedWatched"]) > 0,
            local: ViewerPrefs.current.object(forKey: "watched." + video) as? Bool)
        guard offset > 0 || (completed && title.type == "series" && !video.isEmpty && video != title.id) else { return nil }
        if duration > offset && offset > 0 { remaining = WatchValues.remaining(milliseconds: duration - offset) }
        self.title = title
        raw = obj
        upNext = title.type == "series" && offset <= 0 && !video.isEmpty && video != title.id
        progress = duration > 0 ? min(max(offset / duration, 0), 1) : 0
        let stamp = state["lastWatched"] as? String ?? obj["_mtime"] as? String ?? ""
        watched = HomeResume.date(stamp) ?? .distantPast
        if title.type == "series" {
            let coord = EpisodeIdentityResolver.coordinates(parent: title.id, videoID: video)
            targetID = !upNext && coord != nil ? video : nil
            label = upNext ? "Choose episode" : (coord?.label ?? "Choose episode")
        } else if duration > offset, duration > 0 {
            label = WatchValues.remaining(milliseconds: duration - offset)
        } else { label = "" }
    }

    static func number(_ value: Any?) -> Double {
        WatchValues.number(value)
    }

    static func date(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = full.date(from: text) { return d }
        return ISO8601DateFormatter().date(from: text)
    }
}

fileprivate struct HomeRow: Identifiable {
    let id: String
    let addon: String
    let catalog: Addon.Catalog
    let manifest: URL
    var titles: [Title] = []
    var loaded = false
    var failed = false
    var trakt = false
    var heading: String {
        let kind = catalog.type == "movie" ? "Movies" : catalog.type == "series" ? "Series" : catalog.type.capitalized
        return catalog.browseType == "mixed" ? catalog.name : "\(catalog.name) · \(kind)"
    }
}

fileprivate struct HomeAdded: Identifiable {
    let title: Title
    let added: Date
    var id: String { title.id }
}

fileprivate enum HomeLoader {
    @MainActor static func destination(_ profile: Profile) -> ViewerLibrary? { profile.viewerLibrary }

    struct LibrarySnapshot {
        let resume: [HomeResume]
        let added: [HomeAdded]
        let saved: Set<String>
        let viewed: Set<String>
    }

    static func library(_ token: ViewerLibrary) async -> LibrarySnapshot? {
        guard let items = try? await token.items(), !Task.isCancelled else { return nil }
        let saved = Set(items.filter { $0["temp"] as? Bool != true && $0["removed"] as? Bool != true }
            .compactMap { ($0["_id"] ?? $0["id"]) as? String })
        let viewed = Set(items.compactMap { item -> String? in
            let state = item["state"] as? API.Object ?? [:]
            guard ["timeOffset", "timesWatched", "flaggedWatched", "timeWatched"].contains(where: {
                (state[$0] as? NSNumber)?.doubleValue ?? 0 > 0
            }) else { return nil }
            return (item["_id"] ?? item["id"]) as? String
        })
        return LibrarySnapshot(resume: resume(items), added: recentlyAdded(items), saved: saved, viewed: viewed)
    }

    static func resume(_ items: [API.Object]) -> [HomeResume] {
        var seen = Set<String>()
        return items.compactMap(HomeResume.init).sorted { $0.watched > $1.watched }
            .filter { seen.insert($0.id).inserted }
    }

    static func recentlyAdded(_ items: [API.Object]) -> [HomeAdded] {
        var seen = Set<String>()
        return items.compactMap { obj -> HomeAdded? in
            guard obj["temp"] as? Bool != true, obj["removed"] as? Bool != true, let title = Title(obj) else { return nil }
            let stamp = obj["_ctime"] as? String ?? obj["_mtime"] as? String ?? ""
            return HomeAdded(title: title, added: HomeResume.date(stamp) ?? .distantPast)
        }
        .sorted { $0.added > $1.added }
        .filter { seen.insert($0.id).inserted }
        .prefix(20).map { $0 }
    }

    static func stamp() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    static func rowID(_ key: String) -> String {
        // A configured manifest URL can contain credentials. Keep it out of saved layouts.
        guard key.hasPrefix("https://") else { return key }
        return "feed:" + SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format:"%02x", $0) }.joined()
    }

    static func updates(_ addons: [Addon]) async -> [UUID: [Addon.Catalog]] {
        await withTaskGroup(of: (UUID, [Addon.Catalog]).self) { group in
            for addon in addons where addon.isTrakt {
                group.addTask { (addon.id, await addon.refreshedCatalogs()) }
            }
            var updates = [UUID: [Addon.Catalog]]()
            for await (id, entries) in group { updates[id] = entries }
            return updates
        }
    }

    @MainActor static func rows(_ profile: Profile, updates: [UUID: [Addon.Catalog]] = [:]) -> [HomeRow] {
        var result = [HomeRow]()
        var seen = Set<String>()
        for addon in profile.installed {
            guard let manifest = addon.manifest else { continue }
            let entries = updates[addon.id] ?? addon.catalogs
            for catalog in entries where catalog.canBrowse {
                // Keep genre-required browsing in Discover, except for configured lists.
                if catalog.defaultGenre != nil && !addon.isTrakt { continue }
                let key = rowID(manifest.absoluteString + "|" + catalog.type + "|" + catalog.key)
                guard seen.insert(key).inserted else { continue }
                result.append(HomeRow(id: key, addon: addon.name, catalog: catalog, manifest: manifest,
                                      trakt: addon.isTrakt || catalog.isMixed))
            }
        }
        if result.isEmpty, let cinema = URL(string: "https://v3-cinemeta.strem.io/manifest.json") {
            for (type, name) in [("movie", "Popular"), ("series", "Popular")] {
                if let catalog = Addon.Catalog(["type": type, "id": "top", "name": name, "genres": ["Action", "Adventure", "Animation", "Comedy", "Crime", "Drama", "Fantasy", "Horror", "Mystery", "Romance", "Sci-Fi", "Thriller"]]) {
                    result.append(HomeRow(id: "cinemeta|" + type, addon: "Cinemeta", catalog: catalog, manifest: cinema))
                }
            }
        }
        return result
    }
}

/// Extra metadata used by the hero carousel and the "Because you watched" row.
fileprivate struct HomeMeta {
    var poster: URL?
    var background: URL?
    var logo: URL?
    var year = ""
    var runtime = ""
    var tagline = ""
    var count = ""
    var preview = ClipPreview()
    var synopsis = ""
    var genres = [String]()

    init(_ meta: API.Object) {
        func url(_ key: String) -> URL? {
            guard let raw = meta[key] as? String, let value = URL(string: raw), value.scheme == "https" else { return nil }
            return value
        }
        runtime = meta["runtime"] as? String ?? ""
        tagline = meta["tagline"] as? String ?? ""
        if let n = meta["catalogSeasons"] as? Int, let total = meta["catalogEpisodes"] as? Int, n > 0 {
            count = "\(n) season" + (n == 1 ? "" : "s") + "  ·  \(total) episodes"
        } else if let videos = meta["videos"] as? [API.Object] {
            let seasons = videos.compactMap { $0["season"] as? Int }.filter { $0 > 0 }
            let n = Set(seasons).count
            if n > 0 { count = "\(n) season" + (n == 1 ? "" : "s") + "  ·  \(seasons.count) episodes" }
        }
        synopsis = (meta["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        poster = url("poster")
        background = url("background")
        logo = url("logo")
        if let text = meta["releaseInfo"] as? String { year = text }
        else if let value = meta["year"] { year = "\(value)" }
        genres = meta["genres"] as? [String] ?? meta["genre"] as? [String] ?? []
        if genres.isEmpty {
            let links = meta["links"] as? [API.Object] ?? []
            genres = links.filter { ($0["category"] as? String) == "Genres" }.compactMap { $0["name"] as? String }
        }
    }
}

/// User row order / visibility, stored as JSON in AppStorage "home.rows".
fileprivate struct HomeLayout: Codable {
    var order = [String]()
    var hidden = [String]()
}

fileprivate enum HomeSection {
    static let hero = "hero", continuing = "continue", upNext = "upnext", downloads = "downloads"
    static let added = "added", because = "because", spotlight = "spotlight"
    static let fixed = [hero, continuing, upNext, downloads, added, because]
}

extension HomeLoader {
    @MainActor static func metaProviders(_ profile: Profile, _ title: Title) -> [URL] {
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var providers = profile.installed.filter { $0.supports("meta", title.type, title.id) }.compactMap(\.manifest)
        if title.id.hasPrefix("tt") && !providers.contains(fallback) { providers.append(fallback) }
        return providers
    }

    static func meta(_ title: Title, providers: [URL]) async -> HomeMeta? {
        if DemoCatalog.enabled { return HomeMeta(DemoCatalog.meta(title)) }
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        let providers = providers.contains(fallback) ? [fallback] + providers.filter { $0 != fallback } : providers
        for manifest in providers.prefix(2) {
            if Task.isCancelled { return nil }
            guard let item = try? await PreviewCatalog.metadata(title, from: manifest) else { continue }
            var parsed = HomeMeta(item.raw)
            parsed.preview.merge(item)
            if parsed.preview.restricted { return nil }
            if parsed.background == nil && parsed.poster == nil && parsed.genres.isEmpty && parsed.logo == nil && parsed.synopsis.isEmpty { continue }
            return parsed
        }
        return nil
    }

    static func encode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    /// Catalog endpoint with a genre extra (`.../catalog/{type}/{id}/genre=X.json`).
    static func genreURL(_ manifest: URL, type: String, key: String, genre: String) -> URL? {
        guard var parts = URLComponents(url: manifest, resolvingAgainstBaseURL: false),
              parts.percentEncodedPath.hasSuffix("manifest.json") else { return nil }
        var path = String(parts.percentEncodedPath.dropLast("manifest.json".count))
        path += "catalog/\(encode(type))/\(encode(key))/genre=\(encode(genre))"
        parts.percentEncodedPath = path + ".json"
        return parts.url
    }

    /// First catalog (installed add-ons, then Cinemeta) of `type` that accepts a genre filter for `genre`.
    static func genreCatalog(_ manifests: [URL], type: String, genre: String) async -> URL? {
        for manifest in manifests {
            if Task.isCancelled { return nil }
            guard let json = try? await API.fetch(manifest) else { continue }
            for data in json["catalogs"] as? [API.Object] ?? [] {
                guard data["type"] as? String == type, let key = data["id"] as? String else { continue }
                let extra = data["extra"] as? [API.Object] ?? []
                var required = data["extraRequired"] as? [String] ?? []
                required += extra.compactMap { $0["isRequired"] as? Bool == true ? $0["name"] as? String : nil }
                if required.contains(where: { $0 != "genre" }) { continue }
                let names = extra.compactMap { $0["name"] as? String } + (data["extraSupported"] as? [String] ?? [])
                guard names.contains("genre") else { continue }
                let options = extra.first { $0["name"] as? String == "genre" }?["options"] as? [String] ?? []
                if !options.isEmpty && !options.contains(genre) { continue }
                if let url = genreURL(manifest, type: type, key: key, genre: genre) { return url }
            }
        }
        return nil
    }
}

struct HomeView: View {
    @EnvironmentObject private var profile: Profile
    @EnvironmentObject private var viewers: ViewerDirectory
    @State private var choosingProfile = false
    @State private var selection = "All"
    @State private var generation = 0
    @State private var refreshGenre = 0
    @State private var saved = Set<String>()
    @State private var resume = [HomeResume]()
    @State private var added = [HomeAdded]()
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var rows = [HomeRow]()
    @State private var loading = true
    @State private var heroMeta = [String: HomeMeta]()
    @State private var heroIndex = 0
    @StateObject private var trailers = ClipPlayback()
    @AppStorage("clips.muted") private var heroMuted = false
    @State private var previewSelection: String?
    @AppStorage("home.preload") private var warmNext = true
    @AppStorage("preview.disableIndex") private var disableIndex = false
    @State private var seed = Int.random(in: 0..<Int.max)
    @State private var viewed = Set<String>()
    @State private var heroVisible = false
    @AppStorage("home.shuffle") private var shuffleHome = true
    @AppStorage("home.autoplay") private var autoplay = true
    @AppStorage("home.rotate") private var rotate = true
    @Environment(\.scenePhase) private var scene
    @State private var mutationFailed = false
    @State private var savingResume = Set<String>()
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var because: (source: Title, titles: [Title])?
    @State private var editing = false
    @AppStorage("home.rows") private var layoutJSON = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var shell: AppShellState
    @Environment(\.displayScale) private var scale
    @State private var path = NavigationPath()
    @State private var genre: String?
    @State private var pickingGenre = false
    @State private var activity = false
    @State private var ambient = Color.black
    @State private var scrollStep = 0
    @State private var heroItems = [Title]()
    @AppStorage("home.personalize") private var personalize = true
    @State private var gutter: CGFloat = 12
    @State private var tileWidth: CGFloat = 102
    @State private var filtered = [HomeRow]()
    @State private var filtering = false
    private var currentRows: [HomeRow] { genre == nil ? rows : filtered }
    private var genres: [String] { Array(Set(rows.flatMap { $0.catalog.genres })).sorted() }

    var body: some View {
        NavigationStack(path: $path) {
            feed
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $spotlightOpen) { HomeSpotlight(titles: spotlight) }
            .sheet(isPresented: $activity) { NotificationsCalendarView() }
            .sheet(isPresented: $choosingProfile) { ViewerPicker() }
            .sheet(isPresented: $editing, onDismiss: { Task { await reload() } }) {
                HomeEditSheet(entries: allSections.map { ($0, label($0)) }, layoutJSON: $layoutJSON)
            }
            .alert("Couldn’t confirm this change. Pull down to refresh.", isPresented: $mutationFailed) {
                Button("OK") {}
            }
            .navigationDestination(for: HomePlay.self) { Detail(title: $0.title, openSources: $0.open, episodeID: $0.targetID) }
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .navigationDestination(for: HomeSeeAll.self) { HomeCatalogGrid(target: $0) }
            .task(id: heroInputs) { rebuildFeatures() }
            .task(id: upcoming.map(\.catalogIdentity) + [String(disableIndex)]) { await loadHeroMeta() }
            .onChange(of: profile.library) { titles in
                if !DemoCatalog.enabled { saved = Set(titles.map(\.id)) }
            }
            .task(id: installationKey) { await reload() }
            .onAppear {
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-StremioDetails"), path.isEmpty,
                   let demo = Title(["id": "tt0903747", "type": "series", "name": "Breaking Bad"]) {
                    path.append(AppShellState.previewSample ?? demo)
                }
                if ProcessInfo.processInfo.arguments.contains("-StremioSwitcher") { choosingProfile = true }
                if ProcessInfo.processInfo.arguments.contains("-StremioSeries") { selection = "Series" }
                #endif
                if layoutJSON.contains("https:") {
                    if let data = try? JSONEncoder().encode(layout) { layoutJSON = String(decoding: data, as: UTF8.self) }
                }
            }
        }
    }

    private var featuredURL: URL? {
        let items = heroItems
        guard items.indices.contains(heroIndex), visibleSections.contains(HomeSection.hero) else { return nil }
        let title = items[heroIndex]
        return heroMeta[title.catalogIdentity]?.poster ?? title.poster ?? heroMeta[title.catalogIdentity]?.background
    }

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 109).id("top")
                        .onGeometryChange(for: Int.self) { geo in
                            Int(-geo.frame(in: .named("feed")).minY / 16)
                        } action: { step in
                            scrollStep = step
                        }
                    LazyVStack(alignment: .leading, spacing: CinemaLayout.shelfGap) {
                        ForEach(visibleSections, id: \.self) { id in section(id) }
                        if (filtering && filtered.isEmpty) || (loading && rows.isEmpty) {
                            PosterSkeleton().frame(height: 430)
                        } else if !loading && !filtering && currentRows.allSatisfy({ $0.titles.filter(matches).isEmpty }) {
                            Text("No titles here. Try another category or pull down to retry.")
                                .foregroundColor(NetflixTheme.secondary).padding()
                        }
                    }.padding(.bottom, 36)
                }
            }
            .refreshable {
                seed = Int.random(in: 0..<Int.max)
                if !DemoCatalog.enabled { await profile.refresh() }
                await reload()
                refreshGenre += 1
            }
            .coordinateSpace(name: "feed")
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                gutter = CinemaLayout.gutter(width)
                tileWidth = min(124, max(82, (width - gutter - 24) / 3.65))
            }
            .onChange(of: selection) { _ in
                proxy.scrollTo("top", anchor: .top)
            }
            .onChange(of: genre) { _ in
                proxy.scrollTo("top", anchor: .top)
            }
            .onChange(of: shell.homeReset) { _ in
                path = NavigationPath()
                genre = nil
                selection = "All"
                heroIndex = 0
                DispatchQueue.main.async {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.32)) { proxy.scrollTo("top", anchor: .top) }
                }
            }
        }
        .background {
            Color.black.overlay(alignment: .top) {
                CinemaGradient.ambient(ambient).frame(height: 420)
                    .opacity(1 - min(1, Double(max(0, scrollStep)) / 18))
            }.ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            VStack(spacing: 2) {
                homeBar
                // Keep refresh scoped to the vertical feed. A diagonal swipe on
                // this strip must never install or pull a UIRefreshControl.
                categories.frame(height: 44)
            }
            .background {
                if opaque {
                    NetflixTheme.canvas.ignoresSafeArea(edges: .top)
                } else {
                    NetflixTheme.canvas.opacity(0.8).background(.ultraThinMaterial)
                        .opacity(min(1, Double(max(0, scrollStep)) / 5)).ignoresSafeArea(edges: .top)
                }
            }
        }
        .overlay {
            if pickingGenre {
                HomeGenres(genres: genres, selected: $genre, close: { pickingGenre = false })
                    .transition(.opacity).zIndex(1)
            }
        }
        .task(id: featuredURL) {
            let color = await CachedArtwork.ambient(featuredURL)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.38)) { ambient = color }
        }
        .task(id: String(refreshGenre) + (genre ?? "") + rows.map(\.id).joined()) { await applyGenre() }
    }

    @MainActor private func applyGenre() async {
        filtered = []
        filtering = false
        guard let genre else { return }
        filtering = true
        let jobs = rows.filter { $0.catalog.genres.contains(genre) && !layout.hidden.contains($0.id) }
        filtered = jobs.map { row in
            var slot = row
            slot.loaded = false
            slot.failed = false
            slot.titles = []
            return slot
        }
        await Browse.load(jobs, fetch: { row -> [Title]? in
            let request = CatalogRequest(manifest: row.manifest, catalog: row.catalog, genre: genre)
            guard let titles = try? await StremioServices.client.titles(request) else { return nil }
            return Array(titles.prefix(100))
        }, receive: { row, titles in
            guard self.genre == genre, let index = filtered.firstIndex(where: { $0.id == row.id }) else { return }
            filtered[index].titles = titles ?? []
            filtered[index].loaded = true
            filtered[index].failed = titles == nil
        })
        if !Task.isCancelled { filtering = false }
    }

    private var installationKey: String {
        let keys = profile.installed.map { addon -> String in
            let entries = addon.catalogs.map { [$0.type, $0.key, $0.name].joined(separator: ":") }
            return addon.transportUrl + "|" + entries.joined(separator: "|")
        }
        return "\(profile.signedIn)" + keys.joined(separator: ";")
    }

    private var homeBar: some View {
        let filter = selection == "All" ? genre : (selection == "Movies" ? "Films" : selection)
        return HomeHeaderView(filter: filter, reset: { genre = nil; selection = "All" }, choosingProfile: $choosingProfile, notifications: $activity, gutter: gutter)
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(label).font(CinemaType.chip).foregroundColor(active ? .black : .white)
                .padding(.horizontal, 14).frame(height: CinemaLayout.chipHeight)
                .background(active ? Color.white : Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .frame(height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    @AppStorage("home.hideServerIcons") private var hideServers = false
    @ObservedObject private var mediaServers = MediaServerStore.shared
    @State private var spotlightOpen = false
    private var spotlight: [Title] {
        var seen = Set<String>()
        let hidden = Set(layout.hidden)
        let eligible = currentRows.filter { !hidden.contains($0.id) && matchesRow($0) }
        let newRows = eligible.filter { row in
            ["new", "premiere", "popular", "latest", "trending"].contains { row.heading.localizedCaseInsensitiveContains($0) }
        }
        var result = [Title]()
        for row in newRows + eligible {
            for title in row.titles.lazy.filter({ self.matches($0) }).prefix(6) where seen.insert(title.catalogIdentity).inserted {
                result.append(title)
                if result.count == 18 { return result }
            }
        }
        return result
    }

    @ViewBuilder private var categories: some View {
        if (selection == "Series" || selection == "Movies") && !genres.isEmpty {
            chip((genre ?? "Categories") + " ▾", active: genre != nil) { pickingGenre = true }
                .frame(maxWidth: .infinity)
        } else {
            categoryStrip
        }
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if selection != "All" || genre != nil {
                    chip("All", active: false) { genre = nil; selection = "All" }
                }
                ForEach(["Series", "Movies"], id: \.self) { name in
                    chip(name == "Series" ? name : "Films", active: selection == name) {
                        selection = selection == name ? "All" : name
                    }
                }
                if !spotlight.isEmpty {
                    chip("New & Hot", active: spotlightOpen) { spotlightOpen = true }
                }
                if !genres.isEmpty {
                    chip((genre ?? "Categories") + " ▾", active: genre != nil) {
                        if selection == "Trakt" { selection = "All" }
                        pickingGenre = true
                    }
                }
                if rows.contains(where: \.trakt) {
                    chip("Trakt", active: selection == "Trakt") {
                        genre = nil
                        selection = selection == "Trakt" ? "All" : "Trakt"
                    }
                }
                if !hideServers && !mediaServers.servers.isEmpty {
                    NavigationLink { MediaServersView() } label: {
                        Image(systemName:"server.rack").frame(width:44,height:44)
                    }.accessibilityLabel("Media servers").tint(.white)
                }
                chip("Edit Home", active: false) { genre = nil; editing = true }
            }.padding(.horizontal, gutter)
        }.frame(height: 44).clipped().dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func matches(_ title: Title) -> Bool {
        if selection == "Movies" { return title.type == "movie" }
        if selection == "Series" { return title.type == "series" }
        return true
    }

    private func matchesRow(_ row: HomeRow) -> Bool {
        if selection == "Trakt" { return row.trakt }
        if selection == "All" { return true }
        if row.catalog.browseType == "mixed" { return !row.loaded || row.titles.contains(where: matches) }
        return row.catalog.type == (selection == "Movies" ? "movie" : "series")
    }

    // MARK: Sections / layout

    private var layout: HomeLayout {
        guard let data = layoutJSON.data(using: .utf8),
              let value = try? JSONDecoder().decode(HomeLayout.self, from: data) else { return HomeLayout() }
        return HomeLayout(order: value.order.map(HomeLoader.rowID), hidden: value.hidden.map(HomeLoader.rowID))
    }

    private var allSections: [String] {
        var known = (genre == nil ? HomeSection.fixed : [HomeSection.hero]) + currentRows.map(\.id)
        if genre == nil {
            known.insert(HomeSection.spotlight, at: min(HomeSection.fixed.count + 2, known.count))
        }
        var remaining = Set(known)
        let ordered = layout.order.filter { remaining.remove($0) != nil }
        return ordered + known.filter { remaining.remove($0) != nil }
    }

    private var visibleSections: [String] {
        let hidden = Set(layout.hidden)
        let indexed = Dictionary(currentRows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return allSections.filter { id in
            if hidden.contains(id) { return false }
            if let row = indexed[id] {
                return matchesRow(row) && (!row.loaded || !row.titles.isEmpty || row.failed || row.trakt)
            }
            if selection == "Trakt" { return false }
            if selection != "All" && (id == HomeSection.downloads || id == HomeSection.because) { return false }
            return true
        }
    }

    private func label(_ id: String) -> String {
        switch id {
        case HomeSection.hero: return "Featured"
        case HomeSection.spotlight: return "New & Hot"
        case HomeSection.continuing: return "Continue Watching"
        case HomeSection.upNext: return "Up Next"
        case HomeSection.downloads: return "Downloaded"
        case HomeSection.added: return "Recently Added to Library"
        case HomeSection.because: return "Because You Watched"
        default:
            guard let row = currentRows.first(where: { $0.id == id }) else { return "Collection" }
            return "\(row.heading) (\(row.addon))"
        }
    }

    @ViewBuilder private func section(_ id: String) -> some View {
        switch id {
        case HomeSection.spotlight:
            if !spotlight.isEmpty { SpotlightPanel(titles: spotlight, expanded: false) }
        case HomeSection.hero:
            if !heroItems.isEmpty { heroCarousel.transition(.opacity) }
            else if currentRows.contains(where: { !$0.loaded && !layout.hidden.contains($0.id) && matchesRow($0) }) {
                PosterSkeleton().frame(height: 430)
            }
        case HomeSection.continuing: if !continuing.isEmpty { resumeRow("Continue Watching", continuing) }
        case HomeSection.upNext: if !upNext.isEmpty { resumeRow("Up Next", upNext) }
        case HomeSection.downloads: if !downloads.items.isEmpty { downloadedRow }
        case HomeSection.added: if added.contains(where: { matches($0.title) }) { addedRow }
        case HomeSection.because: if let because, !because.titles.isEmpty { becauseRow(because.source, because.titles) }
        default: if let row = currentRows.first(where: { $0.id == id }) { catalogRow(row) }
        }
    }

    // MARK: Hero

    private struct FeatureInputs: Equatable {
        let rows: [[Title]]
        let known: Set<String>
        let seed: Int
        let shuffle, personalize: Bool
    }

    private var heroInputs: FeatureInputs {
        let hidden = Set(layout.hidden)
        let sources = currentRows.filter { $0.loaded && !hidden.contains($0.id) && matchesRow($0) }
        return FeatureInputs(rows: sources.map { $0.titles.filter(matches) },
                             known: saved.union(viewed), seed: seed,
                             shuffle: shuffleHome && !DemoCatalog.enabled, personalize: personalize)
    }

    @MainActor private func rebuildFeatures(restart: Bool = false) {
        #if targetEnvironment(simulator)
        if let sample = AppShellState.previewSample { heroItems = [sample]; return }
        #endif
        let input = heroInputs
        let rows = input.rows.filter { !$0.isEmpty }
        let all = rows.flatMap { $0 }
        let byID = Dictionary(all.map { ($0.catalogIdentity, $0) }, uniquingKeysWith: { first, _ in first })
        let current = heroItems.indices.contains(heroIndex) ? heroItems[heroIndex] : nil
        var picks: [Title]
        if input.shuffle {
            let known = Set(all.lazy.filter { input.known.contains($0.id) }.map(\.catalogIdentity))
            let ids = HomeRotation.order(rows: rows.map { $0.map(\.catalogIdentity) },
                                         known: known, personalized: input.personalize) { key in
                var hash = Hasher()
                hash.combine(input.seed)
                hash.combine(key)
                return hash.finalize()
            }
            picks = ids.compactMap { byID[$0] }
        } else {
            var seen = Set<String>()
            picks = all.filter { seen.insert($0.catalogIdentity).inserted }
        }
        // Keep the selected page and back history stable as slower lists arrive.
        if !restart, let current, byID[current.catalogIdentity] != nil {
            let prefix = heroItems.prefix(heroIndex + 1).filter {
                byID[$0.catalogIdentity] != nil && ($0 == current || !input.shuffle || !input.known.contains($0.id))
            }
            let held = Set(prefix.map(\.catalogIdentity))
            picks = Array(prefix) + picks.filter { !held.contains($0.catalogIdentity) }
            heroIndex = prefix.count - 1
        } else {
            if restart, picks.count > 1, picks.first == current { picks.swapAt(0, 1) }
            heroIndex = 0
        }
        heroItems = picks
    }

    private var upcoming: [Title] {
        HomeRotation.window(index: heroIndex, total: heroItems.count).map { heroItems[$0] }
    }

    private var heroActive: Bool {
        heroVisible && shell.tab == 0 && shell.detailDepth == 0 && path.isEmpty && scene == .active && !reduceMotion
            && !DemoCatalog.enabled && !editing && !choosingProfile && !pickingGenre
            && !spotlightOpen && !activity
    }

    private func trailer(_ index: Int) -> URL? {
        let items = heroItems
        guard heroActive, autoplay, items.indices.contains(index),
              let url = heroMeta[items[index].catalogIdentity]?.preview.direct, !trailers.failed.contains(url)
        else { return nil }
        return url
    }

    private func syncTrailers() {
        let current = trailer(heroIndex)
        let next = warmNext ? trailer((heroIndex + 1) % max(1, heroItems.count)) : nil
        let ready = heroItems.indices.contains(heroIndex) && previewSelection == heroItems[heroIndex].catalogIdentity
        trailers.configure(current: current, next: next, playing: current != nil && ready, muted: heroMuted)
    }

    private struct RotationKey: Equatable {
        let id: String
        let url: URL?
        let enabled: Bool
    }

    @MainActor private func rotateFeature(_ key: RotationKey) async {
        guard key.enabled else { return }
        var clock = PreviewClock()
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard !Task.isCancelled, heroActive, rotate, heroItems.count > 1,
                  heroItems.indices.contains(heroIndex), heroItems[heroIndex].catalogIdentity == key.id,
                  trailer(heroIndex) == key.url else { return }
            let position = key.url.map { trailers.players[$0]?.currentTime().seconds ?? 0 }
            if clock.tick(position: position, seconds: 0.25) {
                if heroIndex + 1 == heroItems.count {
                    seed = Int.random(in: 0..<Int.max)
                    rebuildFeatures(restart: true)
                } else {
                    // Prefer a title with a native stream without dropping the rest of the queue.
                    let end = min(heroIndex + 4, heroItems.count)
                    if let playable = ((heroIndex + 1)..<end).first(where: { trailer($0) != nil }) {
                        heroItems.swapAt(heroIndex + 1, playable)
                    }
                    heroIndex += 1
                }
                return
            }
        }
    }

    private var heroCarousel: some View {
        let items = heroItems
        let current = trailer(heroIndex)
        let next = warmNext ? trailer((heroIndex + 1) % max(1, items.count)) : nil
        let key = RotationKey(id: items.indices.contains(heroIndex) ? items[heroIndex].catalogIdentity : "",
                              url: current, enabled: heroActive && rotate && items.count > 1)
        return VStack(spacing: 12) {
            Color.clear.frame(height: min(530, max(420, UIScreen.main.bounds.width * 1.17)))
                .overlay {
                    // Only the selected card owns a layer. Appending new catalogs
                    // must never recycle the visible page or its playback clock.
                    ZStack {
                        if items.indices.contains(heroIndex) {
                            let title = items[heroIndex]
                            HomeHeroCard(title: title, meta: heroMeta[key.id],
                                         resume: resume.first { $0.title.catalogIdentity == key.id && !$0.upNext },
                                         player: previewSelection == key.id ? current.flatMap { trailers.players[$0] } : nil,
                                         index: heroIndex, total: items.count, muted: $heroMuted, saved: $saved)
                                .id(key.id)
                        }
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 18).onEnded { value in
                        guard let step = HomeRotation.swipe(x: Double(value.translation.width),
                                                           y: Double(value.translation.height)), items.count > 1 else { return }
                        heroIndex = (heroIndex + step + items.count) % items.count
                    })
                    .accessibilityAdjustableAction { direction in
                        guard items.count > 1 else { return }
                        heroIndex = (heroIndex + (direction == .increment ? 1 : -1) + items.count) % items.count
                    }
                    .onGeometryChange(for: Bool.self) { geo in
                        let rect = geo.frame(in: .named("feed"))
                        return rect.midY > 60 && rect.midY < UIScreen.main.bounds.height - 65
                    } action: { heroVisible = $0 }
                    .onDisappear {
                        heroVisible = false
                        previewSelection = nil
                        trailers.configure(current: nil, next: nil, playing: false, muted: true)
                    }
                    .task(id: key) { await rotateFeature(key) }
                    .task(id: heroActive && autoplay ? key.id : "") {
                        previewSelection = nil
                        syncTrailers()
                        guard heroActive, autoplay, !key.id.isEmpty else { return }
                        do { try await Task.sleep(nanoseconds: HomeRotation.dwell) } catch { return }
                        guard !Task.isCancelled, heroActive, heroItems.indices.contains(heroIndex),
                              key.id == heroItems[heroIndex].catalogIdentity else { return }
                        previewSelection = key.id
                        syncTrailers()
                    }
                    .onChange(of: heroMuted) { _ in syncTrailers() }
                    .onChange(of: [current, next]) { _ in syncTrailers() }
                    .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { event in
                        if let url = trailer(heroIndex), let player = trailers.players[url],
                           let item = event.object as? AVPlayerItem, item === player.currentItem {
                            player.seek(to: .zero)
                            player.play()
                        }
                    }
                }
                .clipped()
        }
    }

    private func becauseRow(_ source: Title, _ titles: [Title]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Because You Watched \(source.name)").font(CinemaType.shelf).tracking(-0.3).lineLimit(1).padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(titles, id: \.catalogIdentity) { title in
                        TitleLink(title: title) { HomePosterCard(title: title, width: tileWidth) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, gutter)
            }
        }
    }

    private var continuing: [HomeResume] { resume.filter { !$0.upNext && matches($0.title) } }
    private var upNext: [HomeResume] { resume.filter { $0.upNext && matches($0.title) } }

    // Resolve only visible cards. Never turn a provider ID component into a season.
    @MainActor private func resolveResume(_ item: HomeResume, token: Int) async {
        guard item.title.type == "series", !item.checked,
              let state = item.raw["state"] as? API.Object,
              let id = state["video_id"] as? String else { return }
        var list = [Episode]()
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled {
            list = (try? await DemoCatalog().metadata(item.title, manifest: DemoCatalog.manifest))?.episodes ?? []
        }
        #endif
        if !DemoCatalog.enabled {
            list = (try? await API.episodes(item.title, addons: profile.installed)) ?? []
        }
        guard token == generation, !Task.isCancelled,
              let index = resume.firstIndex(where: { $0.id == item.id && $0.watched == item.watched }),
              let current = EpisodeIdentityResolver.match(parent: item.id, videoID: id,
                explicit: EpisodeIdentityResolver.Coordinates(state["season"] as? Int, state["episode"] as? Int), episodes: list) else { return }
        let candidate = item.upNext
            ? EpisodeIdentityResolver.next(after: current, in: list, includeSpecials: current.season == 0)
            : current
        guard let candidate else {
            resume.remove(at: index)
            return
        }
        var result = item
        result.checked = true
        result.thumbnail = candidate.thumbnail
        result.episodeName = candidate.name
        result.targetID = candidate.isAvailable ? candidate.id : nil
        if let air = candidate.releaseDate, !candidate.isAvailable {
            result.label = air.formatted(date: .abbreviated, time: .omitted)
        } else {
            result.label = EpisodeIdentityResolver.Coordinates(candidate.season, candidate.number)?.label ?? "Choose episode"
        }
        resume[index] = result
    }

    private func resumeRow(_ heading: String, _ items: [HomeResume]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(CinemaType.shelf).tracking(-0.3).padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: CinemaLayout.resumeGap) {
                    ForEach(items) { item in
                        VStack(spacing: 0) {
                            TitleLink(title: item.title, openSources: item.canOpen, episodeID: item.targetID) {
                                HomeResumeCard(item: item)
                            }.buttonStyle(.plain)
                            HStack(spacing: 0) {
                                TitleLink(title: item.title) {
                                    Label("Details", systemImage: "info.circle").font(.footnote)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }.accessibilityLabel("Details for " + item.title.name)
                                Menu {
                                    Button(item.canOpen ? "View Sources" : "Choose episode") {
                                        path.append(HomePlay(title: item.title, targetID: item.targetID, open: item.canOpen))
                                    }
                                    if !item.upNext { Button("Mark as Watched") { act(item, watched: true) } }
                                    Button("Remove from " + heading, role: .destructive) { act(item, watched: false) }
                                } label: {
                                    Image(systemName: "ellipsis").frame(width: 58, height: 44)
                                }.accessibilityLabel("More options for " + item.title.name)
                            }.foregroundColor(.white).background(NetflixTheme.sheet)
                        }.frame(width: 224)
                        .background(NetflixTheme.sheet)
                        .disabled(savingResume.contains(item.id))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaLayout.poster))
                        .task(id: generation) { await resolveResume(item, token: generation) }
                    }
                }.padding(.horizontal, gutter)
            }
        }
    }

    private var downloadedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Downloaded").font(CinemaType.shelf).tracking(-0.3)
                Spacer()
                NavigationLink { DownloadsView() } label: {
                    HStack(spacing: 3) { Text("See All"); Image(systemName: "chevron.right") }
                        .font(.subheadline.weight(.semibold)).foregroundColor(homeAccent)
                }
            }.padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(downloads.items.sorted { $0.added > $1.added }) { item in
                        NavigationLink { DownloadsView() } label: {
                            PosterTile(url: item.poster, name: item.title)
                                .frame(width: 110)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: item.finished ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                                        .foregroundColor(.white).shadow(radius: 2).padding(6)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }.padding(.horizontal, gutter)
            }
        }
    }

    private var addedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recently Added").font(CinemaType.shelf).tracking(-0.3).padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(added.filter { matches($0.title) }) { entry in
                        TitleLink(title: entry.title) { HomePosterCard(title: entry.title, width: tileWidth) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, gutter)
            }
        }
    }

    private func act(_ item: HomeResume, watched: Bool) {
        if DemoCatalog.enabled { resume.removeAll { $0.id == item.id }; return }
        guard let token = HomeLoader.destination(profile) else { return }
        guard savingResume.insert(item.id).inserted else { return }
        let viewer = viewers.active.id
        Task { @MainActor in
            defer { savingResume.remove(item.id) }
            let action: LibraryMutation.Action = watched ? .watched(true) : .dismissResume
            do {
                try await token.mutate(LibraryMutation(id: item.id, name: item.title.name,
                                                       type: item.title.type, action: action))
                guard viewer == viewers.active.id else { return }
                if watched, let id = item.targetID ?? (item.title.type == "movie" ? item.title.id : nil) {
                    ViewerPrefs.current.set(true, forKey: "watched." + id)
                    ViewerPrefs.current.removeObject(forKey: "resume." + id)
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    resume.removeAll { $0.id == item.id && $0.watched == item.watched }
                }
                await profile.refresh()
            } catch { mutationFailed = true }
        }
    }

    private func catalogRow(_ row: HomeRow) -> some View {
        let titles = row.titles.filter(matches)
        let ranked = titles.count >= 10 && genre == nil && selection == "All"
            && Browse.isChart(name: row.catalog.name, key: row.catalog.key)
        let heading = row.heading
        let position = currentRows.firstIndex(where: { $0.id == row.id }) ?? 0
        let nextPosters: [URL] = currentRows.dropFirst(position + 1).prefix(2).flatMap { $0.titles.prefix(4).compactMap(\.poster) }
        let cards = Array(titles.prefix(ranked ? 10 : 20).enumerated())
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                NavigationLink(value: HomeSeeAll(row: row, genre: genre)) {
                    HStack(spacing: 5) {
                        Text(heading).font(CinemaType.shelf).tracking(-0.3)
                            .multilineTextAlignment(.leading).lineLimit(2)
                        Spacer()
                        Label("See all", systemImage: "chevron.right").labelStyle(.iconOnly)
                            .font(.caption.bold()).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("See all from " + row.addon)
            }.padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    if !row.loaded {
                        ForEach(0..<6, id: \.self) { _ in
                            PosterSkeleton().frame(width: 110, height: 165)
                        }
                    } else if row.titles.isEmpty {
                        Text(row.failed ? "Couldn’t load this collection. Pull down to retry." : "This collection is empty.").font(.subheadline).foregroundStyle(.secondary).frame(height: 40)
                    }
                    ForEach(cards, id: \.element.catalogIdentity) { index, title in
                        TitleLink(title: title) {
                            HStack(alignment: .bottom, spacing: -9) {
                                if ranked {
                                    RankNumber(value: index + 1)
                                        .frame(width: index == 9 ? 114 : 74, height: 125)
                                        .offset(y: 11)
                                }
                                HomePosterCard(title: title, width: tileWidth)
                            }
                        }.buttonStyle(.plain)
                        .accessibilityLabel((ranked ? "\(index + 1), " : "") + title.name)
                        .task(id: title.poster) {
                            if index.isMultiple(of: 3) {
                                let upcoming = titles.dropFirst(index + 3).prefix(5).compactMap(\.poster)
                                await CachedArtwork.prefetch(upcoming, size: CGSize(width: 110, height: 165), scale: scale)
                            }
                        }
                    }
                }.padding(.horizontal, gutter)
            }
            .task(id: nextPosters) {
                await CachedArtwork.prefetch(nextPosters, size: CGSize(width: 110, height: 165), scale: scale)
            }
        }
    }

    @MainActor private func reload() async {
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled {
            loading = false
            rows = [HomeRow(id: "demo", addon: "Offline", catalog: DemoCatalog.catalog,
                            manifest: DemoCatalog.manifest, titles: DemoCatalog.titles, loaded: true)]
            resume = HomeLoader.resume(DemoCatalog.library)
            added = HomeLoader.recentlyAdded(DemoCatalog.library)
            return
        }
        #endif
        generation += 1
        let token = generation
        loading = true
        defer { if token == generation { loading = false } }
        let installed = profile.installed
        async let updates = HomeLoader.updates(installed)
        // A slow library provider must never block first artwork.
        let initial = HomeLoader.rows(profile)
        async let browse: Void = display(initial, token: token, newOnly: false)
        if let auth = HomeLoader.destination(profile) {
            let snapshot = await HomeLoader.library(auth)
            guard token == generation, !Task.isCancelled else { return }
            if let snapshot {
                resume = snapshot.resume
                added = snapshot.added
                saved = snapshot.saved
                viewed = snapshot.viewed
            } else {
                saved = Set(profile.library.map(\.id))
            }
        } else { resume = []; added = []; because = nil; saved = []; viewed = [] }
        await browse
        let latest = await updates
        guard token == generation, !Task.isCancelled else { return }
        if !latest.isEmpty {
            let fresh = HomeLoader.rows(profile, updates: latest)
            await display(fresh, token: token, newOnly: true)
        }
        guard token == generation, !Task.isCancelled else { return }
        if selection == "Trakt" && !rows.contains(where: \.trakt) { selection = "All" }
        await loadBecause(resume.first?.title, token: token)
    }

    @MainActor private func display(_ fresh: [HomeRow], token: Int, newOnly: Bool) async {
        guard token == generation, !Task.isCancelled else { return }
        var next = fresh
        let oldRows = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in next.indices {
            if let old = oldRows[next[i].id], old.loaded {
                next[i].titles = old.titles
                next[i].loaded = true
                next[i].failed = old.failed
            }
        }
        rows = next
        let hidden = Set(layout.hidden)
        let jobs = next.filter { !hidden.contains($0.id) && (!newOnly || !$0.loaded) }
        let positions = Dictionary(next.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        await Browse.load(jobs, fetch: { row -> [Title]? in
            let request = CatalogRequest(manifest: row.manifest, catalog: row.catalog)
            guard let titles = try? await StremioServices.client.titles(request) else { return nil }
            return Array(titles.prefix(100))
        }, receive: { row, titles in
            guard token == generation, let index = positions[row.id],
                  rows.indices.contains(index), rows[index].id == row.id else { return }
            if let titles { rows[index].titles = titles }
            rows[index].failed = titles == nil
            rows[index].loaded = true
        })
    }

    /// Fetch meta (backdrop, logo, year, genres) for the hero items concurrently.
    @MainActor private func loadHeroMeta() async {
        let items = upcoming
        let active = Set(items.map(\.catalogIdentity))
        heroMeta = heroMeta.filter { active.contains($0.key) && (!disableIndex || $0.value.preview.review.page == nil) }
        let jobs = items.map { ($0, HomeLoader.metaProviders(profile, $0), heroMeta[$0.catalogIdentity]) }
        var requested = Set<String>()
        await withTaskGroup(of: (String, HomeMeta?).self) { group in
            for (title, providers, known) in jobs {
                group.addTask {
                    if let known { return (title.catalogIdentity, known) }
                    return (title.catalogIdentity, await HomeLoader.meta(title, providers: providers))
                }
            }
            for await (id, meta) in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if let meta {
                    if meta.preview.restricted { heroMeta[id] = nil; continue }
                    heroMeta[id] = meta
                    if let title = items.first(where: { $0.catalogIdentity == id }), !disableIndex, !DemoCatalog.enabled,
                       meta.preview.review.page == nil, !meta.preview.year.isEmpty, requested.insert(id).inserted {
                        group.addTask {
                            var updated = meta
                            await updated.preview.enrich(title)
                            return (id, updated)
                        }
                    }
                }
            }
        }
    }

    /// "Because you watched X": genre of the most recent library item, via a genre-filterable catalog.
    @MainActor private func loadBecause(_ source: Title?, token: Int) async {
        guard token == generation, !Task.isCancelled else { return }
        guard let source else { because = nil; return }
        if because?.source.id == source.id { return }
        because = nil
        let meta = await HomeLoader.meta(source, providers: HomeLoader.metaProviders(profile, source))
        guard token == generation, !Task.isCancelled, let genre = meta?.genres.first else { return }
        var manifests = profile.installed.filter { addon in addon.catalogs.contains { $0.type == source.type } }
            .compactMap(\.manifest)
        let cinema = API.cinema.appendingPathComponent("manifest.json")
        if !manifests.contains(cinema) { manifests.append(cinema) }
        guard let url = await HomeLoader.genreCatalog(manifests, type: source.type, genre: genre),
              token == generation, !Task.isCancelled,
              let json = try? await API.fetch(url), token == generation, !Task.isCancelled else { return }
        var seen = Set(resume.map(\.id) + added.map(\.id) + [source.id])
        let titles = (json["metas"] as? [API.Object] ?? []).compactMap(Title.init).filter { seen.insert($0.id).inserted }
        because = titles.isEmpty ? nil : (source, Array(titles.prefix(20)))
    }
}

fileprivate struct HomePlay: Hashable { let title: Title; let targetID: String?; let open: Bool }

fileprivate struct HomeSeeAll: Hashable {
    let row: HomeRow
    var genre: String? = nil
    static func == (a: HomeSeeAll, b: HomeSeeAll) -> Bool { a.row.id == b.row.id }
    func hash(into hasher: inout Hasher) { hasher.combine(row.id) }
}

fileprivate struct HomeCatalogGrid: View {
    let target: HomeSeeAll
    @State private var titles = [Title]()
    @State private var loading = false
    @State private var hasMore = true
    @State private var failed = false
    @State private var skip = 0

    var body: some View {
        ScrollView {
            if !loading && !failed && titles.isEmpty && !hasMore { Text("This collection is empty.").foregroundStyle(.secondary).padding() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(titles, id: \.catalogIdentity) { title in
                    TitleLink(title: title) { HomePosterCard(title: title, width: nil) }.buttonStyle(.plain)
                }
            }.padding()
            if loading { ProgressView().padding() }
            else if hasMore {
                Button(failed ? "Retry" : "Load more") { Task { await nextPage() } }
                    .buttonStyle(.bordered).tint(homeAccent).padding()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(target.row.heading)
        .navigationBarTitleDisplayMode(.inline)
        .task { if titles.isEmpty { await nextPage() } }
    }

    @MainActor private func nextPage() async {
        guard hasMore, !loading else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let catalog = target.row.catalog
            if DemoCatalog.enabled {
                titles = target.row.titles
                hasMore = false
                return
            }
            let url = try catalog.url(target.row.manifest, genre: target.genre, skip: skip)
            let response = try await API.fetch(url)
            guard !Task.isCancelled else { return }
            let raw = response["metas"] as? [API.Object] ?? []
            var seen = Set(titles.map { $0.type + "|" + $0.id })
            let page = raw.compactMap(Title.init).filter { seen.insert($0.type + "|" + $0.id).inserted }
            skip += raw.count
            titles += page
            hasMore = catalog.supported.contains("skip") && !page.isEmpty
        } catch { failed = !Task.isCancelled }
    }
}

/// One stable frame for artwork, loading and missing covers across all poster shelves.
struct PosterTile: View {
    let url: URL?
    let name: String

    var body: some View {
        NetflixTheme.card.aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { CachedArtwork(url: url, name: name) }
            .clipShape(RoundedRectangle(cornerRadius: CinemaLayout.poster, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel(Text(name))
    }
}

fileprivate struct HomePosterCard: View {
    let title: Title
    var width: CGFloat? = 110
    var body: some View {
        PosterTile(url: title.poster, name: title.name).frame(width: width)
    }
}

fileprivate struct HomeResumeCard: View {
    let item: HomeResume

    @AppStorage("browse.hideSpoilers") private var hideSpoilers = false

    var body: some View {
        let hide = hideSpoilers && item.upNext
        let art = hide ? nil : item.thumbnail
        let detail = hide ? "" : item.episodeName
        let context = [item.label, item.title.type == "series" ? item.remaining : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            NetflixTheme.surface.frame(height: 126)
                .overlay {
                    CachedArtwork(url: art ?? item.title.poster, name: "", slot: .episode,
                                  mediaID: item.targetID ?? item.id)
                }
                .overlay {
                    Image(systemName: item.canOpen ? "play.fill" : "info.circle")
                        .foregroundColor(.white).frame(width: 44, height: 44)
                        .background(.black.opacity(0.6), in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                }
                .overlay(alignment: .bottom) {
                    if item.progress > 0 {
                        ProgressView(value: item.progress).tint(homeAccent).background(NetflixTheme.track)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title.name).font(.headline)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundColor(NetflixTheme.synopsis) }
                Text(context).font(.caption.monospacedDigit()).foregroundColor(NetflixTheme.secondary)
            }.lineLimit(1).padding(.horizontal, 12).padding(.top, 12)
        }
        .frame(width: 224).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title.name, detail, context].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

fileprivate struct HomeHeroCard: View {
    let title: Title
    let meta: HomeMeta?
    let resume: HomeResume?
    let player: AVPlayer?
    let index: Int
    let total: Int
    @Binding var muted: Bool
    @AppStorage("home.synopsis") private var showSynopsis = true
    @AppStorage("home.scores") private var showScores = true
    @Binding var saved: Set<String>
    @EnvironmentObject private var profile: Profile
    @State private var saving = false
    @State private var failed = false

    @State private var needsProfile = false
    @State private var showSettings = false
    @State private var logoFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var facts: String {
        guard let meta else { return title.type == "series" ? "Series" : "Film" }
        return [meta.year, meta.preview.review.certificate ?? "", meta.count, meta.runtime,
                meta.preview.review.service ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    private var identity: some View {
        Group {
            if let logo = meta?.logo, !logoFailed {
                CachedArtwork(url: logo, name: title.name, slot: .logo, mediaID: title.id,
                              fit: true, onFailure: { logoFailed = true })
                    .frame(width: 176, height: 56)
            } else {
                Text(title.name).font(.system(size: 33, weight: .heavy)).tracking(-0.7)
                    .lineLimit(2).minimumScaleFactor(0.65)
            }
        }.foregroundColor(.white).shadow(radius: 5)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            TitleLink(title: title) { identity }.accessibilityLabel("Details for " + title.name)
            if let meta {
                if !meta.tagline.isEmpty {
                    Text(meta.tagline).italic().font(.subheadline.bold()).lineLimit(1)
                }
                if showScores {
                    RatingStrip(addon: meta.preview.ratings, title: title, review: meta.preview.review, compact: true)
                        .frame(height: 22)
                }
                Text(facts).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1).minimumScaleFactor(0.76)
                HStack(spacing: 5) {
                    ForEach(Array(meta.genres.prefix(4)), id: \.self) { name in
                        Text(name).font(.caption2.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.33)))
                    }
                }
                if showSynopsis && !meta.synopsis.isEmpty {
                    TitleLink(title: title) {
                        Text(meta.synopsis).font(.footnote).foregroundStyle(.white.opacity(0.86))
                            .multilineTextAlignment(.leading).lineLimit(2)
                    }
                }
            }
            if let resume, resume.progress > 0 { ProgressView(value: resume.progress).tint(homeAccent) }
            heroActions.padding(.top, 4)
        }.padding(.horizontal, 18).padding(.bottom, 9)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Color.black
                TitleLink(title: title) {
                    ZStack {
                        CachedArtwork(url: meta?.background ?? title.landscapeArtwork ?? title.poster,
                                      name: "", slot: .backdrop, mediaID: title.id)
                        if let player { ClipLayer(player: player, fill: true).allowsHitTesting(false) }
                        LinearGradient(colors: [.black.opacity(0.42), .clear, .clear, .black.opacity(0.83), .black],
                                       startPoint: .top, endPoint: .bottom)
                        LinearGradient(colors: [.black.opacity(0.52), .clear], startPoint: .bottomLeading, endPoint: .topTrailing)
                    }.frame(width: geo.size.width, height: geo.size.height * 0.72).clipped()
                }.frame(maxHeight: .infinity, alignment: .top).accessibilityLabel("Details for " + title.name)
                details
                HStack(spacing: 5) {
                    ForEach(0..<min(5, total), id: \.self) { i in
                        Capsule().fill(i == index % 5 ? Color.white : Color.white.opacity(0.4))
                            .frame(width: i == index % 5 ? 19 : 5, height: 5)
                    }
                    Spacer()
                    if player != nil {
                        Button { muted.toggle() } label: {
                            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                        }.accessibilityLabel(muted ? "Unmute trailer" : "Mute trailer")
                    }
                }.frame(height: 44).padding(.horizontal, 18).padding(.top, 8)
                    .frame(maxHeight: .infinity, alignment: .top)
            }.foregroundColor(.white)
        }.clipped().onChange(of: meta?.logo) { _ in logoFailed = false }
    }

    private var heroActions: some View {
        let available = profile.viewerLibrary != nil || DemoCatalog.enabled
        let canPlay = resume?.canOpen ?? true
        return HStack(spacing: 8) {
            TitleLink(title: title, openSources: canPlay, episodeID: resume?.targetID) {
                Label(resume == nil ? "Watch now" : (canPlay ? "Resume" : "Episodes"), systemImage: "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundColor(.black)
            }.accessibilityHint(canPlay ? "Choose a stream" : "Choose an episode")
            Button {
                if available { Task { await toggleList() } }
                else { needsProfile = true }
            } label: {
                HStack(spacing: 6) {
                    if saving { ProgressView().controlSize(.small).tint(.white) }
                    else { Image(systemName: saved.contains(title.id) ? "checkmark" : "plus") }
                    Text("My List")
                }.frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.white.opacity(0.23), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundColor(.white)
            }.disabled(saving)
                .accessibilityLabel(saved.contains(title.id) ? "Remove from My List" : "Add to My List")
                .alert("Couldn’t update My List", isPresented: $failed) { Button("OK") {} }
                .alert("Save to My List", isPresented: $needsProfile) {
                    Button("Settings") { showSettings = true }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Sign in or create a device-only profile to keep your list on this iPhone.")
                }
                .sheet(isPresented: $showSettings) { SettingsView() }
            TitleLink(title: title) {
                Image(systemName: "info.circle").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("More information")
        }.buttonStyle(.plain).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
    }

    @MainActor private func toggleList() async {
        guard !saving else { return }
        let removing = saved.contains(title.id)
        saving = true
        defer { saving = false }
        do {
            if !DemoCatalog.enabled {
                guard let key = profile.viewerLibrary else { failed = true; return }
                try await DiscoverLibrary.add(title, key: key, removing: removing)
            }
            if removing { saved.remove(title.id) } else { saved.insert(title.id) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if !DemoCatalog.enabled { await profile.refresh() }
        } catch { failed = true }
    }


}

/// "Edit Home": drag to reorder rows, toggle to show or hide them.
fileprivate struct HomeEditSheet: View {
    let entries: [(String, String)]
    @Binding var layoutJSON: String
    @Environment(\.dismiss) private var dismiss
    @State private var order = [String]()
    @State private var hidden = Set<String>()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order, id: \.self) { id in
                        Toggle(isOn: Binding(get: { !hidden.contains(id) },
                                             set: { on in if on { hidden.remove(id) } else { hidden.insert(id) } })) {
                            Text(name(id)).lineLimit(1)
                        }
                        .tint(homeAccent)
                    }
                    .onMove { from, to in order.move(fromOffsets: from, toOffset: to) }
                } footer: { Text("Drag to reorder. Switch off rows you don't want on Home.") }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Edit Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Reset") { order = entries.map { $0.0 }; hidden = [] }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { save(); dismiss() }.bold().tint(homeAccent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            order = entries.map { $0.0 }
            if let data = layoutJSON.data(using: .utf8), let stored = try? JSONDecoder().decode(HomeLayout.self, from: data) {
                hidden = Set(stored.hidden)
            }
        }
    }

    private func name(_ id: String) -> String { entries.first { $0.0 == id }?.1 ?? "Collection" }

    private func save() {
        // Keep hidden ids of rows that are temporarily missing (e.g. add-on offline).
        var stored = HomeLayout()
        if let data = layoutJSON.data(using: .utf8), let old = try? JSONDecoder().decode(HomeLayout.self, from: data) { stored = old }
        let current = Set(order)
        stored.order = order + stored.order.filter { !current.contains($0) }
        stored.hidden = Array(hidden) + stored.hidden.filter { !current.contains($0) }
        if let data = try? JSONEncoder().encode(stored), let text = String(data: data, encoding: .utf8) { layoutJSON = text }
    }
}

private struct HomeSpotlight: View {
    let titles: [Title]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { SpotlightPanel(titles: titles, expanded: true) }
                .navigationTitle("New & Hot").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                    }
                }
        }.tint(.white)
    }
}

/// Moving between posters cancels the previous metadata request.
private struct SpotlightPanel: View {
    let titles: [Title]
    let expanded: Bool
    @EnvironmentObject private var profile: Profile
    @State private var selected: Title?
    @State private var preview: (title: Title, info: ClipPreview)?
    @State private var trailer = false

    var body: some View {
        if let title = selected.flatMap({ titles.contains($0) ? $0 : nil }) ?? titles.first {
            let info = preview?.title == title ? preview?.info : nil
            VStack(alignment: .leading, spacing: 10) {
                if !expanded { Text("New & Hot").font(CinemaType.shelf).padding(.horizontal, 12) }
                if info?.restricted == true {
                    Label("Preview restricted", systemImage: "lock.fill").padding()
                } else {
                    Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                        .overlay {
                            CachedArtwork(url: info?.background ?? title.landscapeArtwork, name: title.name,
                                          slot: .backdrop, mediaID: title.id)
                            if info?.direct != nil {
                                Button { trailer = true } label: {
                                    Image(systemName: "play.circle").font(.system(size: 48)).shadow(radius: 4)
                                }.accessibilityLabel("Play trailer")
                            }
                        }
                    TitleLink(title: title) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(title.name).font(.subheadline.bold())
                                Image(systemName: "chevron.right").font(.caption)
                            }
                            if let info, !info.tags.isEmpty { Text(info.tags).font(.caption).foregroundStyle(.secondary) }
                        }.multilineTextAlignment(.leading).frame(minHeight: 44)
                    }.padding(.horizontal, 12)
                    if expanded, let info, !info.caption.isEmpty {
                        Text(info.caption).font(.subheadline).lineLimit(4).padding(.horizontal, 12)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(titles, id: \.catalogIdentity) { other in
                            Button { selected = other } label: {
                                CachedArtwork(url: other.landscapeArtwork, name: other.name, slot: .backdrop, mediaID: other.id)
                                    .frame(width: 158, height: 89)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(title == other ? .white : .clear, lineWidth: 2))
                            }.accessibilityAddTraits(title == other ? .isSelected : [])
                        }
                    }.padding(.horizontal, 10)
                }
            }
            .buttonStyle(.plain)
            .task(id: title.catalogIdentity) {
                var result = ClipPreview()
                var found = false
                for url in HomeLoader.metaProviders(profile, title) {
                    guard !Task.isCancelled else { return }
                    guard let item = try? await StremioServices.client.metadata(title, manifest: url) else { continue }
                    found = true
                    result.merge(item)
                    if result.restricted || result.direct != nil { break }
                }
                if !found { result.restricted = !Parental.allows(certification: nil, genres: []) }
                await result.enrich(title)
                if !Task.isCancelled { preview = (title, result) }
            }
            .fullScreenCover(isPresented: $trailer) {
                TrailerPlayer(direct: info?.direct)
            }
        }
    }
}

extension Title {
    var landscapeArtwork: URL? {
        guard CinemaCredit.supports(type, id), poster?.host == "images.metahub.space" else { return poster }
        return URL(string: "https://images.metahub.space/background/medium/" + id + "/img")
    }
}
