import SwiftUI

// Home tab modelled on the official Stremio / Infuse layout: a featured hero carousel,
// Continue Watching, Up Next and library rows, then one row per add-on catalog.
// Row order and visibility are user-editable ("Edit Home", AppStorage "home.rows").

private let homeAccent = Color(red:0.98, green:0.16, blue:0.24)

fileprivate struct HomeResume: Identifiable {
    let title: Title
    let progress: Double
    let watched: Date
    let label: String
    let raw: API.Object
    let upNext: Bool          // finished the last episode of a series: next one is up
    var id: String { title.id }

    init?(_ obj: API.Object) {
        guard let title = Title(obj), obj["temp"] as? Bool != true || obj["state"] != nil else { return nil }
        let state = obj["state"] as? API.Object ?? [:]
        let offset = HomeResume.number(state["timeOffset"])
        let duration = HomeResume.number(state["duration"])
        let video = state["video_id"] as? String ?? ""
        guard offset > 0 || (title.type == "series" && !video.isEmpty && video != title.id) else { return nil }
        self.title = title
        raw = obj
        upNext = title.type == "series" && offset <= 0 && !video.isEmpty && video != title.id
        progress = duration > 0 ? min(max(offset / duration, 0), 1) : 0
        let stamp = state["lastWatched"] as? String ?? obj["_mtime"] as? String ?? ""
        watched = HomeResume.date(stamp) ?? .distantPast
        let parts = video.split(separator: ":")
        if title.type == "series", parts.count >= 3, let s = Int(parts[parts.count - 2]), let e = Int(parts[parts.count - 1]) {
            label = upNext ? "Next: S\(s) E\(e + 1)" : "S\(s) E\(e)"
        } else if duration > offset, duration > 0 {
            label = "\(Int((duration - offset) / 60000)) min left"
        } else { label = "" }
    }

    static func number(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) ?? 0 }
        return 0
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
    var heading: String {
        let kind = catalog.type == "movie" ? "Movies" : catalog.type == "series" ? "Series" : catalog.type.capitalized
        return "\(catalog.name) - \(kind)"
    }
}

fileprivate struct HomeAdded: Identifiable {
    let title: Title
    let added: Date
    var id: String { title.id }
}

fileprivate enum HomeLoader {
    @MainActor static func authKey(_ profile: Profile) -> String? { profile.authKey }

    static func library(_ token: String) async -> [API.Object] {
        let body: API.Object = ["authKey": token, "collection": "libraryItem", "ids": [], "all": true]
        return (try? await API.account("datastoreGet", body) as? [API.Object]) ?? []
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
    static func markWatched(_ item: HomeResume, token: String) async {
        var obj = item.raw
        var state = obj["state"] as? API.Object ?? [:]
        state["flaggedWatched"] = Int64(1)
        state["timesWatched"] = Int64(HomeResume.number(state["timesWatched"])) + 1
        state["timeOffset"] = Int64(0)
        obj["state"] = state
        obj["_mtime"] = stamp()
        _ = try? await API.account("datastorePut", ["authKey": token, "collection": "libraryItem", "changes": [obj]])
    }

    /// Drop from Continue Watching: reset the resume point (and the series cursor).
    static func dismiss(_ item: HomeResume, token: String) async {
        var obj = item.raw
        var state = obj["state"] as? API.Object ?? [:]
        state["timeOffset"] = Int64(0)
        if item.title.type == "series" { state["video_id"] = NSNull() }
        obj["state"] = state
        obj["_mtime"] = stamp()
        _ = try? await API.account("datastorePut", ["authKey": token, "collection": "libraryItem", "changes": [obj]])
    }

    @MainActor static func rows(_ profile: Profile) -> [HomeRow] {
        var result = [HomeRow]()
        var seen = Set<String>()
        for addon in profile.installed {
            guard let manifest = addon.manifest else { continue }
            for catalog in addon.catalogs where catalog.required.isEmpty
                && ["movie", "series"].contains(catalog.type) {
                let key = manifest.absoluteString + "|" + catalog.type + "|" + catalog.key
                guard seen.insert(key).inserted else { continue }
                result.append(HomeRow(id: key, addon: addon.name, catalog: catalog, manifest: manifest))
            }
        }
        if result.isEmpty, let cinema = URL(string: "https://v3-cinemeta.strem.io/manifest.json") {
            for (type, name) in [("movie", "Popular"), ("series", "Popular")] {
                if let catalog = Addon.Catalog(["type": type, "id": "top", "name": name]) {
                    result.append(HomeRow(id: "cinemeta|" + type, addon: "Cinemeta", catalog: catalog, manifest: cinema))
                }
            }
        }
        return result
    }
}

/// Extra metadata used by the hero carousel and the "Because you watched" row.
fileprivate struct HomeMeta {
    var background: URL?
    var logo: URL?
    var year = ""
    var genres = [String]()

    init(_ meta: API.Object) {
        func url(_ key: String) -> URL? {
            guard let raw = meta[key] as? String, let value = URL(string: raw), value.scheme == "https" else { return nil }
            return value
        }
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
        for manifest in providers {
            if Task.isCancelled { return nil }
            guard let url = try? Addon.endpoint(manifest, "meta", title.type, title.id),
                  let json = try? await API.fetch(url),
                  let object = json["meta"] as? API.Object else { continue }
            let parsed = HomeMeta(object)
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
    private let heroTimer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(visibleSections, id: \.self) { id in section(id) }
                    if loading && rows.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(40) }
                }
                .padding(.vertical, 12)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Board")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                        .tint(homeAccent).accessibilityLabel("Edit Home")
                }
            }
            .sheet(isPresented: $editing) {
                HomeEditSheet(entries: allSections.map { ($0, label($0)) }, layoutJSON: $layoutJSON)
            }
            .onReceive(heroTimer) { _ in
                guard heroItems.count > 1, Date().timeIntervalSince(heroTouched) >= 5 else { return }
                withAnimation(.easeInOut(duration: 0.5)) { heroIndex = (heroIndex + 1) % heroItems.count }
            }
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .navigationDestination(for: HomeSeeAll.self) { HomeCatalogGrid(target: $0) }
            .refreshable {
                await profile.refresh()
                await reload()
            }
            .task(id: "\(profile.signedIn)-\(profile.installed.count)") { await reload() }
        }
    }

    // MARK: Sections / layout

    private var layout: HomeLayout {
        guard let data = layoutJSON.data(using: .utf8),
              let value = try? JSONDecoder().decode(HomeLayout.self, from: data) else { return HomeLayout() }
        return value
    }

    private var allSections: [String] {
        let known = HomeSection.fixed + rows.map(\.id)
        let set = Set(known)
        var result = [String]()
        for id in layout.order where set.contains(id) && !result.contains(id) { result.append(id) }
        for id in known where !result.contains(id) { result.append(id) }
        return result
    }

    private var visibleSections: [String] {
        let hidden = Set(layout.hidden)
        return allSections.filter { !hidden.contains($0) }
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
            guard let row = rows.first(where: { $0.id == id }) else { return id }
            return "\(row.heading) (\(row.addon))"
        }
    }

    @ViewBuilder private func section(_ id: String) -> some View {
        switch id {
        case HomeSection.hero: if !heroItems.isEmpty { heroCarousel }
        case HomeSection.continuing: if !continuing.isEmpty { resumeRow("Continue Watching", continuing) }
        case HomeSection.upNext: if !upNext.isEmpty { resumeRow("Up Next", upNext) }
        case HomeSection.downloads: if !downloads.items.isEmpty { downloadedRow }
        case HomeSection.added: if !added.isEmpty { addedRow }
        case HomeSection.because: if let because, !because.titles.isEmpty { becauseRow(because.source, because.titles) }
        default: if let row = rows.first(where: { $0.id == id }) { catalogRow(row) }
        }
    }

    // MARK: Hero

    private var heroItems: [Title] {
        guard let row = rows.first(where: { $0.loaded && !$0.titles.isEmpty }) else { return [] }
        return Array(row.titles.prefix(5))
    }

    private var heroCarousel: some View {
        let items = heroItems
        return VStack(spacing: 10) {
            TabView(selection: $heroIndex) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, title in
                    HomeHeroCard(title: title, meta: heroMeta[title.id]).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 470)
            .onChange(of: heroIndex) { _ in heroTouched = Date() }
            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { index in
                    Capsule().fill(index == heroIndex ? homeAccent : Color.white.opacity(0.3))
                        .frame(width: index == heroIndex ? 18 : 6, height: 6)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: heroIndex)
        }
    }

    private func becauseRow(_ source: Title, _ titles: [Title]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Because you watched \(source.name)").font(.title3.bold()).lineLimit(1).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(titles) { title in
                        NavigationLink(value: title) { HomePosterCard(title: title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    private var continuing: [HomeResume] { resume.filter { !$0.upNext } }
    private var upNext: [HomeResume] { resume.filter { $0.upNext } }

    private func resumeRow(_ heading: String, _ items: [HomeResume]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        NavigationLink(value: item.title) { HomeResumeCard(item: item) }.buttonStyle(.plain)
                            .contextMenu {
                                Button { act(item, watched: true) } label: { Label("Mark as Watched", systemImage: "checkmark.circle") }
                                Button(role: .destructive) { act(item, watched: false) } label: {
                                    Label("Remove from \(heading)", systemImage: "xmark.circle")
                                }
                            }
                    }
                }.padding(.horizontal)
            }
        }
    }

    private var downloadedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Downloaded").font(.title3.bold())
                Spacer()
                NavigationLink { DownloadsView() } label: {
                    HStack(spacing: 3) { Text("See All"); Image(systemName: "chevron.right") }
                        .font(.subheadline.weight(.semibold)).foregroundColor(homeAccent)
                }
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(downloads.items.sorted { $0.added > $1.added }) { item in
                        NavigationLink { DownloadsView() } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color(white: 0.075).aspectRatio(2/3, contentMode: .fit)
                                    .overlay {
                                        AsyncImage(url: item.poster) { image in image.resizable().scaledToFill() }
                                        placeholder: { Image(systemName: "arrow.down.circle").foregroundColor(.gray) }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: item.finished ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                                            .foregroundColor(item.finished ? .white : homeAccent).padding(6)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                Text(item.title).font(.caption.weight(.semibold)).lineLimit(2, reservesSpace: true)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(width: 112)
                        }
                        .buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    private var addedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recently Added to Library").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(added) { entry in
                        NavigationLink(value: entry.title) { HomePosterCard(title: entry.title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    private func act(_ item: HomeResume, watched: Bool) {
        guard let token = HomeLoader.authKey(profile) else { return }
        withAnimation { resume.removeAll { $0.id == item.id } }
        Task {
            if watched { await HomeLoader.markWatched(item, token: token) }
            else { await HomeLoader.dismiss(item, token: token) }
            await profile.refresh()
        }
    }

    private func catalogRow(_ row: HomeRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.heading).font(.title3.bold()).lineLimit(1)
                    Text(row.addon).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                NavigationLink(value: HomeSeeAll(row: row)) {
                    HStack(spacing: 3) { Text("See All"); Image(systemName: "chevron.right") }
                        .font(.subheadline.weight(.semibold)).foregroundColor(homeAccent)
                }
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    if !row.loaded {
                        ForEach(0..<6, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.075)).frame(width: 112, height: 168)
                        }
                    } else if row.titles.isEmpty {
                        Text("Nothing to show.").foregroundStyle(.secondary).frame(height: 60)
                    }
                    ForEach(row.titles) { title in
                        NavigationLink(value: title) { HomePosterCard(title: title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    @MainActor private func reload() async {
        loading = true
        defer { loading = false }
        var recent: Title?
        if let token = HomeLoader.authKey(profile), profile.signedIn {
            let items = await HomeLoader.library(token)
            resume = HomeLoader.resume(items)
            added = HomeLoader.recentlyAdded(items)
            recent = resume.first?.title ?? added.first?.title
        } else { resume = []; added = []; because = nil }
        var fresh = HomeLoader.rows(profile)
        for i in fresh.indices {
            if let old = rows.first(where: { $0.id == fresh[i].id }), old.loaded {
                fresh[i].titles = old.titles
                fresh[i].loaded = true
            }
        }
        rows = fresh
        let jobs = fresh.map { ($0.id, $0.catalog, $0.manifest) }
        await withTaskGroup(of: (String, [Title]).self) { group in
            for (id, catalog, manifest) in jobs {
                group.addTask {
                    let titles = (try? await catalog.load(manifest, search: "")) ?? []
                    return (id, Array(titles.prefix(20)))
                }
            }
            for await (id, titles) in group {
                if let index = rows.firstIndex(where: { $0.id == id }) {
                    rows[index].titles = titles
                    rows[index].loaded = true
                }
            }
        }
        async let hero: Void = loadHeroMeta()
        async let similar: Void = loadBecause(recent)
        _ = await (hero, similar)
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
            for await (id, meta) in group { if let meta { heroMeta[id] = meta } }
        }
    }

    /// "Because you watched X": genre of the most recent library item, via a genre-filterable catalog.
    @MainActor private func loadBecause(_ source: Title?) async {
        guard let source else { because = nil; return }
        if because?.source.id == source.id { return }
        guard let meta = await HomeLoader.meta(source, providers: HomeLoader.metaProviders(profile, source)),
              let genre = meta.genres.first else { because = nil; return }
        var manifests = profile.installed.filter { addon in addon.catalogs.contains { $0.type == source.type } }
            .compactMap(\.manifest)
        let cinema = API.cinema.appendingPathComponent("manifest.json")
        if !manifests.contains(cinema) { manifests.append(cinema) }
        guard let url = await HomeLoader.genreCatalog(manifests, type: source.type, genre: genre),
              let json = try? await API.fetch(url) else { because = nil; return }
        let seen = Set(resume.map(\.id) + added.map(\.id) + [source.id])
        let titles = (json["metas"] as? [API.Object] ?? []).compactMap(Title.init).filter { !seen.contains($0.id) }
        because = titles.isEmpty ? nil : (source, Array(titles.prefix(20)))
    }
}

fileprivate struct HomeSeeAll: Hashable {
    let row: HomeRow
    static func == (a: HomeSeeAll, b: HomeSeeAll) -> Bool { a.row.id == b.row.id }
    func hash(into hasher: inout Hasher) { hasher.combine(row.id) }
}

fileprivate struct HomeCatalogGrid: View {
    let target: HomeSeeAll
    @State private var titles = [Title]()
    @State private var loading = true

    var body: some View {
        ScrollView {
            if loading { ProgressView().padding() }
            else if titles.isEmpty { Text("Nothing to show.").foregroundStyle(.secondary).padding() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 18) {
                ForEach(titles) { title in
                    NavigationLink(value: title) { HomePosterCard(title: title, width: nil) }.buttonStyle(.plain)
                }
            }.padding()
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(target.row.heading)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            titles = (try? await target.row.catalog.load(target.row.manifest, search: "")) ?? []
            loading = false
        }
    }
}

fileprivate struct HomePosterCard: View {
    let title: Title
    var width: CGFloat? = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color(white: 0.075).aspectRatio(2/3, contentMode: .fit)
                .overlay {
                    AsyncImage(url: title.poster) { image in image.resizable().scaledToFill() }
                    placeholder: { Image(systemName: "film").foregroundColor(.gray) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(title.name).font(.caption.weight(.semibold)).lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .frame(width: width)
    }
}

fileprivate struct HomeResumeCard: View {
    let item: HomeResume

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                Color(white: 0.075)
                AsyncImage(url: item.title.poster) { image in image.resizable().scaledToFill() }
                placeholder: { Image(systemName: "film").foregroundColor(.gray) }
                    .frame(width: 240, height: 135).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                Image(systemName: "play.circle.fill").font(.system(size: 38)).foregroundColor(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if item.progress > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.25))
                            Rectangle().fill(homeAccent).frame(width: geo.size.width * item.progress)
                        }
                    }.frame(height: 3)
                }
            }
            .frame(width: 240, height: 135)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.title.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            if !item.label.isEmpty { Text(item.label).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(width: 240, alignment: .leading)
    }
}

fileprivate struct HomeHeroCard: View {
    let title: Title
    let meta: HomeMeta?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            Color.clear
                .overlay {
                    AsyncImage(url: meta?.background ?? title.poster) { image in image.resizable().scaledToFill() }
                    placeholder: { Color(white: 0.06) }
                }
                .clipped()
            LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.15), .black.opacity(0.85), .black],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 10) {
                if let logo = meta?.logo {
                    AsyncImage(url: logo) { image in image.resizable().scaledToFit() }
                    placeholder: { titleText }
                        .frame(maxWidth: 260, maxHeight: 90)
                } else { titleText }
                if !info.isEmpty {
                    Text(info).font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                }
                HStack(spacing: 12) {
                    NavigationLink(value: title) {
                        Label("Play", systemImage: "play.fill").font(.subheadline.weight(.bold))
                            .frame(width: 130, height: 42).background(homeAccent).foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    NavigationLink(value: title) {
                        Label("Details", systemImage: "info.circle").font(.subheadline.weight(.bold))
                            .frame(width: 130, height: 42).background(Color.white.opacity(0.16)).foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .clipped()
    }

    private var titleText: some View {
        Text(title.name).font(.largeTitle.bold()).multilineTextAlignment(.center).lineLimit(2)
            .foregroundColor(.white).shadow(radius: 6)
    }

    private var info: String {
        var parts = [String]()
        if let year = meta?.year, !year.isEmpty { parts.append(year) }
        parts.append(title.type == "series" ? "Series" : "Movie")
        if let genres = meta?.genres, !genres.isEmpty { parts.append(genres.prefix(3).joined(separator: ", ")) }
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
                } footer: { Text("Drag to reorder. Switch off rows you don't want on the Board.") }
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

    private func name(_ id: String) -> String { entries.first { $0.0 == id }?.1 ?? id }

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
