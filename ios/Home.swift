import SwiftUI
import CryptoKit

private let homeAccent = NetflixTheme.accent

fileprivate struct HomeResume: Identifiable {
    let title: Title
    let progress: Double
    let watched: Date
    var label: String
    var targetID: String?
    var checked = false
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

    static func library(_ token: ViewerLibrary) async -> [API.Object] {
        return (try? await token.items()) ?? []
    }

    static func resume(_ items: [API.Object]) -> [HomeResume] {
        items.compactMap(HomeResume.init).sorted { $0.watched > $1.watched }
    }

    static func recentlyAdded(_ items: [API.Object]) -> [HomeAdded] {
        items.compactMap { obj -> HomeAdded? in
            guard obj["temp"] as? Bool != true, obj["removed"] as? Bool != true, let title = Title(obj) else { return nil }
            let stamp = obj["_ctime"] as? String ?? obj["_mtime"] as? String ?? ""
            return HomeAdded(title: title, added: HomeResume.date(stamp) ?? .distantPast)
        }
        .sorted { $0.added > $1.added }
        .prefix(20).map { $0 }
    }

    static func stamp() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    /// Mark the item's current video watched (same fields Player uses when flagging).
    static func markWatched(_ item: HomeResume, token: ViewerLibrary) async {
        try? await token.mutate(LibraryMutation(id:item.id,name:item.title.name,type:item.title.type,action:.watched(true)))
    }

    /// Drop from Continue Watching: reset the resume point (and the series cursor).
    static func dismiss(_ item: HomeResume, token: ViewerLibrary) async {
        try? await token.mutate(LibraryMutation(id:item.id,name:item.title.name,type:item.title.type,action:.dismissResume))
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
    var genres = [String]()

    init(_ meta: API.Object) {
        func url(_ key: String) -> URL? {
            guard let raw = meta[key] as? String, let value = URL(string: raw), value.scheme == "https" else { return nil }
            return value
        }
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
    static let added = "added", because = "because"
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
        for manifest in providers {
            if Task.isCancelled { return nil }
            guard let item = try? await StremioServices.client.metadata(title, manifest: manifest) else { continue }
            let parsed = HomeMeta(item.raw)
            if parsed.background == nil && parsed.genres.isEmpty && parsed.logo == nil { continue }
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
    @State private var loading = false
    @State private var heroMeta = [String: HomeMeta]()
    @State private var heroIndex = 0
    @State private var heroTouched = Date()
    @State private var because: (source: Title, titles: [Title])?
    @State private var editing = false
    @AppStorage("home.rows") private var layoutJSON = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    private let heroTimer = Timer.publish(every: 9, on: .main, in: .common).autoconnect()

    @EnvironmentObject private var shell: AppShellState
    @Environment(\.displayScale) private var scale
    @State private var path = NavigationPath()
    @State private var genre: String?
    @State private var pickingGenre = false
    @State private var activity = false
    @State private var ambient = Color.black
    @State private var scrollStep = 0
    @State private var collapsed = false
    @State private var gutter: CGFloat = 12
    @State private var filtered = [HomeRow]()
    @State private var filtering = false
    private var currentRows: [HomeRow] { genre == nil ? rows : filtered }
    private var genres: [String] { Array(Set(rows.flatMap { $0.catalog.genres })).sorted() }

    var body: some View {
        NavigationStack(path: $path) {
            feed
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $activity) { NotificationsCalendarView() }
            .sheet(isPresented: $choosingProfile) { ViewerPicker() }
            .sheet(isPresented: $editing, onDismiss: { Task { await reload() } }) {
                HomeEditSheet(entries: allSections.map { ($0, label($0)) }, layoutJSON: $layoutJSON)
            }
            .onReceive(heroTimer) { _ in
                guard shell.tab == 0, shell.detailDepth == 0, path.isEmpty, !activity, !pickingGenre, !reduceMotion, !voiceOver, !editing, !choosingProfile, heroItems.count > 1, Date().timeIntervalSince(heroTouched) >= 5 else { return }
                withAnimation(.easeInOut(duration: 0.5)) { heroIndex = (heroIndex + 1) % heroItems.count }
            }
            .navigationDestination(for: HomePlay.self) { Detail(title: $0.title, openSources: $0.open, episodeID: $0.targetID) }
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .navigationDestination(for: HomeSeeAll.self) { HomeCatalogGrid(target: $0) }
            .refreshable {
                if !DemoCatalog.enabled { await profile.refresh() }
                await reload()
                refreshGenre += 1
            }
            .task(id: heroItems.map(\.id)) { await loadHeroMeta() }
            .onChange(of: profile.library) { titles in
                if !DemoCatalog.enabled { saved = Set(titles.map(\.id)) }
            }
            .task(id: installationKey) { await reload() }
            .onChange(of: selection) { _ in
                heroIndex = 0
                heroTouched = Date()

            }
            .onAppear {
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
        return heroMeta[title.id]?.poster ?? title.poster ?? heroMeta[title.id]?.background
    }

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 102).id("top")
                        .onGeometryChange(for: Int.self) { geo in
                            Int(-geo.frame(in: .named("feed")).minY / 16)
                        } action: { step in
                            if step > scrollStep && step > 4 { collapsed = true }
                            if step < scrollStep || step < 2 { collapsed = false }
                            scrollStep = step
                        }
                    LazyVStack(alignment: .leading, spacing: CinemaLayout.shelfGap) {
                        ForEach(visibleSections, id: \.self) { id in section(id) }
                        if filtering || (loading && rows.isEmpty) {
                            PosterSkeleton().aspectRatio(0.8, contentMode: .fit).padding(.horizontal, gutter)
                        } else if !loading && currentRows.allSatisfy({ $0.titles.filter(matches).isEmpty }) {
                            Text("No titles here. Try another category or pull down to retry.")
                                .foregroundColor(NetflixTheme.secondary).padding()
                        }
                    }.padding(.bottom, 36)
                }
            }
            .coordinateSpace(name: "feed")
            .onGeometryChange(for: CGFloat.self) { CinemaLayout.gutter($0.size.width) } action: { gutter = $0 }
            .onChange(of: shell.homeReset) { _ in
                path = NavigationPath()
                genre = nil
                selection = "All"
                heroIndex = 0
                collapsed = false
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
                if !collapsed { categories.transition(.move(edge: .top).combined(with: .opacity)) }
            }
            .background {
                NetflixTheme.canvas.opacity(0.8).background(.ultraThinMaterial)
                    .opacity(min(1, Double(max(0, scrollStep)) / 5)).ignoresSafeArea(edges: .top)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: collapsed)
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
        await withTaskGroup(of: (Int, HomeRow).self) { group in
            for (index, row) in jobs.enumerated() {
                group.addTask {
                    var result = row
                    let request = CatalogRequest(manifest: row.manifest, catalog: row.catalog, genre: genre)
                    let titles = try? await StremioServices.client.titles(request)
                    result.titles = Array((titles ?? []).prefix(20))
                    result.loaded = true
                    result.failed = titles == nil
                    return (index, result)
                }
            }
            var result = [Int: HomeRow]()
            for await (i, row) in group {
                guard !Task.isCancelled else { return }
                result[i] = row
                filtered = result.keys.sorted().compactMap { result[$0] }
                filtering = filtered.isEmpty
            }
        }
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
        HomeHeaderView(tab: $shell.tab, choosingProfile: $choosingProfile, notifications: $activity, gutter: gutter)
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(label).font(CinemaType.chip).foregroundColor(.white)
                .padding(.horizontal, 14).frame(height: CinemaLayout.chipHeight)
                .background(NetflixTheme.input.opacity(0.94), in: Capsule())
                .overlay(Capsule().strokeBorder(active ? homeAccent : NetflixTheme.hairline, lineWidth: 1))
                .frame(height: 44)
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    @AppStorage("home.hideServerIcons") private var hideServers = false
    @ObservedObject private var mediaServers = MediaServerStore.shared
    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["Series", "Movies"], id: \.self) { name in
                    chip(name == "Series" ? "Shows" : name, active: selection == name) {
                        selection = selection == name ? "All" : name
                    }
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
        }.dynamicTypeSize(...DynamicTypeSize.large)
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
        let known = (genre == nil ? HomeSection.fixed : [HomeSection.hero]) + currentRows.map(\.id)
        let set = Set(known)
        var result = [String]()
        for id in layout.order where set.contains(id) && !result.contains(id) { result.append(id) }
        for id in known where !result.contains(id) { result.append(id) }
        return result
    }

    private var visibleSections: [String] {
        let hidden = Set(layout.hidden)
        return allSections.filter { id in
            if hidden.contains(id) { return false }
            if let row = currentRows.first(where: { $0.id == id }) {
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
        case HomeSection.hero:
            if !heroItems.isEmpty { heroCarousel.transition(.opacity) }
            else if currentRows.contains(where: { !$0.loaded && matchesRow($0) }) {
                PosterSkeleton().aspectRatio(0.8, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaLayout.hero))
                    .frame(maxWidth: 430).frame(maxWidth: .infinity).padding(.horizontal, gutter)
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

    private var heroItems: [Title] {
        let hidden = Set(layout.hidden)
        for row in currentRows where !hidden.contains(row.id) && matchesRow(row) {
            guard row.loaded else { return [] }
            var seen = Set<String>()
            let titles = row.titles.filter { matches($0) && seen.insert($0.id).inserted }
            if !titles.isEmpty { return Array(titles.prefix(5)) }
        }
        return []
    }

    private var heroCarousel: some View {
        let items = heroItems
        return Color.clear.aspectRatio(0.8, contentMode: .fit)
            .overlay {
                TabView(selection: $heroIndex) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, title in
                        HomeHeroCard(title: title, meta: heroMeta[title.id], saved: $saved).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .clipShape(RoundedRectangle(cornerRadius: CinemaLayout.hero, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: CinemaLayout.hero, style: .continuous).strokeBorder(NetflixTheme.hairline, lineWidth: 1))
            .frame(maxWidth: 430).frame(maxWidth: .infinity)
            .billboardStretch(reduceMotion: reduceMotion)
            .padding(.horizontal, gutter)
            .onChange(of: items.map(\.id)) { _ in heroIndex = 0 }
            .onAppear { if !items.indices.contains(heroIndex) { heroIndex = 0 } }
            .onChange(of: heroIndex) { _ in heroTouched = Date() }
    }

    private func becauseRow(_ source: Title, _ titles: [Title]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Because You Watched \(source.name)").font(CinemaType.shelf).tracking(-0.3).lineLimit(1).padding(.horizontal, gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(titles) { title in
                        TitleLink(title: title) { HomePosterCard(title: title) }.buttonStyle(.plain)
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
                                    Image(systemName: "info.circle").frame(width: 52, height: 44)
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
                        }.clipShape(RoundedRectangle(cornerRadius: CinemaLayout.poster))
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
                        TitleLink(title: entry.title) { HomePosterCard(title: entry.title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, gutter)
            }
        }
    }

    private func act(_ item: HomeResume, watched: Bool) {
        if DemoCatalog.enabled { resume.removeAll { $0.id == item.id }; return }
        guard let token = HomeLoader.destination(profile) else { return }
        withAnimation { resume.removeAll { $0.id == item.id } }
        Task {
            if watched { await HomeLoader.markWatched(item, token: token) }
            else { await HomeLoader.dismiss(item, token: token) }
            await profile.refresh()
        }
    }

    private func catalogRow(_ row: HomeRow) -> some View {
        let titles = row.titles.filter(matches)
        let ranked = titles.count >= 10 && (DemoCatalog.enabled || row.catalog.key == "top" ||
            ["popular", "trending", "top 10"].contains(where: { row.catalog.name.lowercased().contains($0) }))
        let heading = ranked ? "Top 10 · " + row.heading + " · " + row.addon : row.heading
        let position = currentRows.firstIndex(where: { $0.id == row.id }) ?? 0
        let nextPosters: [URL] = currentRows.dropFirst(position + 1).prefix(2).flatMap { $0.titles.prefix(4).compactMap(\.poster) }
        let cards = Array(titles.prefix(ranked ? 10 : titles.count).enumerated())
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                NavigationLink(value: HomeSeeAll(row: row, genre: genre)) {
                    HStack(spacing: 5) {
                        Text(heading).font(CinemaType.shelf).tracking(-0.3)
                            .multilineTextAlignment(.leading).lineLimit(2)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        Spacer()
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
                    ForEach(cards, id: \.offset) { index, title in
                        TitleLink(title: title) {
                            HStack(alignment: .bottom, spacing: -9) {
                                if ranked {
                                    RankNumber(value: index + 1)
                                        .frame(width: index == 9 ? 114 : 74, height: 125)
                                        .offset(y: 11)
                                }
                                HomePosterCard(title: title)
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
        var recent: Title?
        if let auth = HomeLoader.destination(profile) {
            let items = await HomeLoader.library(auth)
            guard token == generation, !Task.isCancelled else { return }
            resume = HomeLoader.resume(items)
            added = HomeLoader.recentlyAdded(items)
            saved = Set(items.filter { $0["temp"] as? Bool != true && $0["removed"] as? Bool != true }
                .compactMap { ($0["_id"] ?? $0["id"]) as? String })
            recent = resume.first?.title ?? added.first?.title
        } else { resume = []; added = []; because = nil; saved = [] }
        // Display the cached manifests first and only request newly discovered rows again.
        let initial = HomeLoader.rows(profile)
        await display(initial, token: token, newOnly: false)
        let latest = await updates
        guard token == generation, !Task.isCancelled else { return }
        if !latest.isEmpty {
            let fresh = HomeLoader.rows(profile, updates: latest)
            await display(fresh, token: token, newOnly: true)
        }
        guard token == generation, !Task.isCancelled else { return }
        if selection == "Trakt" && !rows.contains(where: \.trakt) { selection = "All" }
        await loadBecause(recent, token: token)
    }

    @MainActor private func display(_ fresh: [HomeRow], token: Int, newOnly: Bool) async {
        guard token == generation, !Task.isCancelled else { return }
        var next = fresh
        for i in next.indices {
            if let old = rows.first(where: { $0.id == next[i].id }), old.loaded {
                next[i].titles = old.titles
                next[i].loaded = true
                next[i].failed = old.failed
            }
        }
        rows = next
        let hidden = Set(layout.hidden)
        let jobs = next.filter { !hidden.contains($0.id) && (!newOnly || !$0.loaded) }
        await withTaskGroup(of: (String, [Title]?).self) { group in
            for row in jobs {
                group.addTask {
                    let titles = try? await StremioServices.client.titles(CatalogRequest(manifest: row.manifest, catalog: row.catalog))
                    return (row.id, titles.map { Array($0.prefix(20)) })
                }
            }
            for await (id, titles) in group {
                guard token == generation, !Task.isCancelled else { group.cancelAll(); return }
                if let index = rows.firstIndex(where: { $0.id == id }) {
                    if let titles { rows[index].titles = titles }
                    rows[index].failed = titles == nil
                    rows[index].loaded = true
                }
            }
        }
    }

    /// Fetch meta (backdrop, logo, year, genres) for the hero items concurrently.
    @MainActor private func loadHeroMeta() async {
        let items = heroItems
        if heroIndex >= max(items.count, 1) { heroIndex = 0 }
        let jobs = items.filter { heroMeta[$0.id] == nil }.map { ($0, HomeLoader.metaProviders(profile, $0)) }
        await withTaskGroup(of: (String, HomeMeta?).self) { group in
            for (title, providers) in jobs {
                group.addTask { (title.id, await HomeLoader.meta(title, providers: providers)) }
            }
            for await (id, meta) in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if let meta { heroMeta[id] = meta }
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
        let seen = Set(resume.map(\.id) + added.map(\.id) + [source.id])
        let titles = (json["metas"] as? [API.Object] ?? []).compactMap(Title.init).filter { !seen.contains($0.id) }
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
                ForEach(titles) { title in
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

    var body: some View {
        PosterTile(url: item.title.poster, name: item.title.name)
            .frame(width: 110)
            .overlay {
                Image(systemName: "play.fill").foregroundColor(.white).frame(width: 42, height: 42)
                    .background(.black.opacity(0.48), in: Circle()).overlay(Circle().stroke(.white, lineWidth: 1.5))
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Text(item.label.replacingOccurrences(of: "Next: ", with: ""))
                            .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    }.foregroundColor(.white).shadow(radius: 2)
                    if item.progress > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                NetflixTheme.track
                                homeAccent.frame(width: geo.size.width * item.progress)
                            }
                        }.frame(height: 3)
                    }
                }
                .padding(.bottom, item.progress > 0 ? 0 : 7)
                .frame(maxWidth: .infinity).padding(.top, 22)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.94)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(item.title.name + ", " + item.label))
    }
}

fileprivate struct HomeHeroCard: View {
    let title: Title
    let meta: HomeMeta?
    @Binding var saved: Set<String>
    @EnvironmentObject private var profile: Profile
    @State private var saving = false
    @State private var failed = false

    @State private var logoFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var posters: [URL] {
        var choices: [URL] = []
        for case let url? in [meta?.poster, title.poster] where url.scheme == "https" {
            if !choices.contains(url) { choices.append(url) }
        }
        return choices
    }

    @State private var attempt = 0

    @ViewBuilder private var artwork: some View {
        let choices = posters
        if choices.indices.contains(attempt) {
            let index = attempt
            CachedArtwork(url: choices[index], name: "", slot: .billboard, mediaID: title.id, onFailure: {
                if attempt == index { attempt += 1 }
            })
        } else if let background = meta?.background {
            ZStack {
                CachedArtwork(url: background, name: "", slot: .backdrop, mediaID: title.id).blur(radius: 24).opacity(0.45)
                CachedArtwork(url: background, name: "", slot: .backdrop, mediaID: title.id, fit: true).padding(.bottom, 100)
            }
        } else {
            LinearGradient(colors: [Color(hue: Double(title.name.utf8.count % 10) / 10,
                                           saturation: 0.65, brightness: 0.52), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TitleLink(title: title) {
                NetflixTheme.surface.overlay { artwork }
                    .onChange(of: posters) { _ in attempt = 0 }
                    .onChange(of: meta?.logo) { _ in logoFailed = false }
                    .animation(reduced ? nil : .easeOut(duration: 0.22), value: attempt)
                    .clipped().contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(Text(title.name))
            CinemaGradient.scrim.allowsHitTesting(false)
            VStack(spacing: 11) {
                Group {
                    if let logo = meta?.logo, !logoFailed {
                        CachedArtwork(url: logo, name: "", slot: .logo, mediaID: title.id, fit: true, onFailure: { logoFailed = true })
                            .frame(height: 92)
                    } else {
                        Text(title.name.uppercased()).font(CinemaType.wordmark).tracking(-0.5)
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.54)
                            .foregroundColor(.white)
                    }
                }.frame(maxWidth: 265).shadow(radius: 4).allowsHitTesting(false)
                Text(info).font(CinemaType.metadata).foregroundColor(.white)
                    .lineLimit(1).minimumScaleFactor(0.76).allowsHitTesting(false)
                HStack(spacing: 9) {
                    TitleLink(title: title, openSources: true) {
                        Label("Play", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(.white, in: RoundedRectangle(cornerRadius: CinemaLayout.action))
                            .foregroundColor(.black)
                    }.accessibilityHint("Choose a stream")
                    if profile.viewerLibrary != nil || DemoCatalog.enabled {
                        Button { Task { await toggleList() } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: saved.contains(title.id) ? "checkmark" : "plus")
                                    .scaleEffect(saving ? 0.65 : 1)
                                    .animation(reduced ? nil : .spring(response: 0.3, dampingFraction: 0.62), value: saving)
                                Text("My List")
                            }.frame(maxWidth: .infinity, minHeight: 44)
                                .background(NetflixTheme.secondaryAction, in: RoundedRectangle(cornerRadius: CinemaLayout.action))
                                .foregroundColor(.white)
                        }.disabled(saving)
                        .accessibilityLabel(saved.contains(title.id) ? "Remove from My List" : "Add to My List")
                        .alert("Couldn’t update My List", isPresented: $failed) { Button("OK") {} }
                    } else {
                        TitleLink(title: title) {
                            Label("Details", systemImage: "info.circle").frame(maxWidth: .infinity, minHeight: 44)
                                .background(NetflixTheme.secondaryAction, in: RoundedRectangle(cornerRadius: 6))
                                .foregroundColor(.white)
                        }
                    }
                }.buttonStyle(.plain).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
            }.padding(14)
        }.clipped()
        .onChange(of: posters) { _ in attempt = 0 }
        .onChange(of: meta?.logo) { _ in logoFailed = false }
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

    private var info: String {
        var parts = [String]()
        parts.append(title.type == "series" ? "Series" : "Movie")
        if let genres = meta?.genres, !genres.isEmpty { parts.append(contentsOf: genres.prefix(3)) }
        return parts.joined(separator: "  \u{00B7}  ")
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
