import SwiftUI
import CryptoKit

// Home tab modelled on the official Stremio / Infuse layout: a featured hero carousel,
// Continue Watching, Up Next and library rows, then one row per add-on catalog.
// Row order and visibility are user-editable ("Edit Home", AppStorage "home.rows").

private let homeAccent = Color(red:207.0/255, green:16.0/255, blue:43.0/255)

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
    @EnvironmentObject private var viewers: ViewerDirectory
    @State private var choosingProfile = false
    @State private var selection = "All"
    @State private var generation = 0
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

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    categories
                    ForEach(visibleSections, id: \.self) { id in section(id) }
                    if loading && rows.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(40) }
                }
                .padding(.top, 6).padding(.bottom, 36)
            }
            .safeAreaInset(edge: .top, spacing: 0) { homeBar }
            .background { ambientBackdrop }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $choosingProfile) { ViewerPicker() }
            .sheet(isPresented: $editing, onDismiss: { Task { await reload() } }) {
                HomeEditSheet(entries: allSections.map { ($0, label($0)) }, layoutJSON: $layoutJSON)
            }
            .onReceive(heroTimer) { _ in
                guard !reduceMotion, !voiceOver, !editing, !choosingProfile, heroItems.count > 1, Date().timeIntervalSince(heroTouched) >= 5 else { return }
                withAnimation(.easeInOut(duration: 0.5)) { heroIndex = (heroIndex + 1) % heroItems.count }
            }
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .navigationDestination(for: HomeSeeAll.self) { HomeCatalogGrid(target: $0) }
            .refreshable {
                await profile.refresh()
                await reload()
            }
            .task(id: heroItems.map(\.id)) { await loadHeroMeta() }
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

    private var installationKey: String {
        let keys = profile.installed.map { addon -> String in
            let entries = addon.catalogs.map { [$0.type, $0.key, $0.name].joined(separator: ":") }
            return addon.transportUrl + "|" + entries.joined(separator: "|")
        }
        return "\(profile.signedIn)" + keys.joined(separator: ";")
    }

    private var homeBar: some View {
        HStack(spacing: 9) {
            Button { choosingProfile = true } label: {
                ViewerAvatar(viewer: viewers.active, size: 34)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 0.75))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("Switch profile, " + viewers.active.name)
            Text("Home").font(.title2.weight(.bold)).tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            NavigationLink { DownloadsView() } label: {
                Image(systemName: "arrow.down.to.line").frame(width: 44, height: 44)
            }.accessibilityLabel("Downloads")
            Button { editing = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
            }.accessibilityLabel("Edit Home")
        }
        .font(.title3.weight(.medium)).foregroundColor(.white).buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.vertical, 3)
        .background(.ultraThinMaterial)
    }

    private var ambientBackdrop: some View {
        let items = heroItems
        return Color.black.overlay(alignment: .top) {
            if items.indices.contains(heroIndex), visibleSections.contains(HomeSection.hero) {
                let title = items[heroIndex]
                Color.clear.frame(height: 580).overlay {
                    AsyncImage(url: title.poster) { image in
                        image.resizable().scaledToFill().blur(radius: 56).opacity(0.36)
                    } placeholder: { Color.clear }
                }
                .clipped()
                .mask(LinearGradient(colors: [.white, .white.opacity(0.65), .clear],
                                     startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }

    private var categories: some View {
        let items = ["All", "Movies", "Series"] + (rows.contains(where: \.trakt) ? ["Trakt"] : [])
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { name in
                    Button { selection = name } label: {
                        Text(name).font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16).frame(minHeight: 40)
                            .background(selection == name ? homeAccent : Color.white.opacity(0.13),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.1), lineWidth: 0.6))
                    }.buttonStyle(.plain).accessibilityAddTraits(selection == name ? .isSelected : [])
                }
            }.padding(.horizontal)
        }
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
        let known = HomeSection.fixed + rows.map(\.id)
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
            if let row = rows.first(where: { $0.id == id }) {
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
            guard let row = rows.first(where: { $0.id == id }) else { return "Collection" }
            return "\(row.heading) (\(row.addon))"
        }
    }

    @ViewBuilder private func section(_ id: String) -> some View {
        switch id {
        case HomeSection.hero: if !heroItems.isEmpty { heroCarousel }
        case HomeSection.continuing: if !continuing.isEmpty { resumeRow("Continue Watching", continuing) }
        case HomeSection.upNext: if !upNext.isEmpty { resumeRow("Up Next", upNext) }
        case HomeSection.downloads: if !downloads.items.isEmpty { downloadedRow }
        case HomeSection.added: if added.contains(where: { matches($0.title) }) { addedRow }
        case HomeSection.because: if let because, !because.titles.isEmpty { becauseRow(because.source, because.titles) }
        default: if let row = rows.first(where: { $0.id == id }) { catalogRow(row) }
        }
    }

    // MARK: Hero

    private var heroItems: [Title] {
        let hidden = Set(layout.hidden)
        for row in rows where row.loaded && !hidden.contains(row.id) && matchesRow(row) {
            let titles = row.titles.filter(matches)
            if !titles.isEmpty { return Array(titles.prefix(5)) }
        }
        return []
    }

    private var heroCarousel: some View {
        let items = heroItems
        return Color.clear.aspectRatio(0.70, contentMode: .fit)
            .overlay {
                TabView(selection: $heroIndex) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, title in
                        HomeHeroCard(title: title, meta: heroMeta[title.id], saved: $saved).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.21), lineWidth: 1))
            .frame(maxWidth: 430).frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .onChange(of: heroIndex) { _ in heroTouched = Date() }
    }

    private func becauseRow(_ source: Title, _ titles: [Title]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Because You Watched \(source.name)").font(.headline.weight(.bold)).tracking(-0.3).lineLimit(1).padding(.horizontal, 11)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(titles) { title in
                        NavigationLink(value: title) { HomePosterCard(title: title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 11)
            }
        }
    }

    private var continuing: [HomeResume] { resume.filter { !$0.upNext && matches($0.title) } }
    private var upNext: [HomeResume] { resume.filter { $0.upNext && matches($0.title) } }

    private func resumeRow(_ heading: String, _ items: [HomeResume]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.headline.weight(.bold)).tracking(-0.3).padding(.horizontal, 11)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(items) { item in
                        NavigationLink(value: item.title) { HomeResumeCard(item: item) }.buttonStyle(.plain)
                            .contextMenu {
                                Button { act(item, watched: true) } label: { Label("Mark as Watched", systemImage: "checkmark.circle") }
                                Button(role: .destructive) { act(item, watched: false) } label: {
                                    Label("Remove from \(heading)", systemImage: "xmark.circle")
                                }
                            }
                    }
                }.padding(.horizontal, 11)
            }
        }
    }

    private var downloadedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Downloaded").font(.headline.weight(.bold)).tracking(-0.3)
                Spacer()
                NavigationLink { DownloadsView() } label: {
                    HStack(spacing: 3) { Text("See All"); Image(systemName: "chevron.right") }
                        .font(.subheadline.weight(.semibold)).foregroundColor(homeAccent)
                }
            }.padding(.horizontal, 11)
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
                }.padding(.horizontal, 11)
            }
        }
    }

    private var addedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recently Added").font(.headline.weight(.bold)).tracking(-0.3).padding(.horizontal, 11)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(added.filter { matches($0.title) }) { entry in
                        NavigationLink(value: entry.title) { HomePosterCard(title: entry.title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 11)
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
                NavigationLink(value: HomeSeeAll(row: row)) {
                    HStack(spacing: 5) {
                        Text(row.heading).font(.headline.weight(.bold)).tracking(-0.3)
                            .multilineTextAlignment(.leading).lineLimit(2)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("See all from " + row.addon)
            }.padding(.horizontal, 11)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    if !row.loaded {
                        ForEach(0..<6, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.075)).frame(width: 110, height: 155)
                        }
                    } else if row.titles.isEmpty {
                        Text(row.failed ? "Couldn’t load this collection. Pull down to retry." : "This collection is empty.").font(.subheadline).foregroundStyle(.secondary).frame(height: 40)
                    }
                    ForEach(row.titles.filter(matches)) { title in
                        NavigationLink(value: title) { HomePosterCard(title: title) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 11)
            }
        }
    }

    @MainActor private func reload() async {
        generation += 1
        let token = generation
        loading = true
        defer { if token == generation { loading = false } }
        let installed = profile.installed
        async let updates = HomeLoader.updates(installed)
        var recent: Title?
        if let auth = HomeLoader.authKey(profile), profile.signedIn {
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
        await loadBecause(recent)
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
                    let titles = try? await row.catalog.load(row.manifest, search: "")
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
    @State private var loading = false
    @State private var hasMore = true
    @State private var failed = false
    @State private var skip = 0

    var body: some View {
        ScrollView {
            if !loading && !failed && titles.isEmpty && !hasMore { Text("This collection is empty.").foregroundStyle(.secondary).padding() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(titles) { title in
                    NavigationLink(value: title) { HomePosterCard(title: title, width: nil) }.buttonStyle(.plain)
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
            let url = try catalog.url(target.row.manifest, skip: skip)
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
        Color(white: 0.075).aspectRatio(0.71, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil || url?.host == nil {
                        Text(name).font(.subheadline.bold()).multilineTextAlignment(.center)
                            .foregroundColor(.white).lineLimit(4).padding(6)
                    } else {
                        Color(white: 0.095)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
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
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill").font(.system(size: 10))
                        Text(item.label.replacingOccurrences(of: "Next: ", with: ""))
                            .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    }.foregroundColor(.white).shadow(radius: 2)
                    if item.progress > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Color.white.opacity(0.36)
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

    // Keep the printed title on portrait key art. Only draw a separate title on a backdrop.
    private var posters: [URL] {
        var choices: [URL] = []
        for case let url? in [meta?.poster, title.poster] where url.scheme == "https" {
            if url.host == "image.tmdb.org", var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let path = parts.path
                for small in ["/w92/", "/w154/", "/w185/", "/w342/", "/w500/"] where path.contains(small) {
                    parts.path = path.replacingOccurrences(of: small, with: "/w780/")
                    if let large = parts.url, !choices.contains(large) { choices.append(large) }
                }
            }
            if !choices.contains(url) { choices.append(url) }
        }
        return choices
    }

    @State private var attempt = 0

    private var fallback: some View {
        ZStack(alignment: .bottom) {
            Color(white: 0.08).overlay {
                AsyncImage(url: meta?.background) { image in image.resizable().scaledToFill() }
                    placeholder: { Color.clear }
            }.clipped()
            Group {
                if let logo = meta?.logo {
                    AsyncImage(url: logo) { image in image.resizable().scaledToFit() }
                        placeholder: { titleText }
                } else { titleText }
            }.frame(maxWidth: 280, maxHeight: 105).padding(.bottom, 118).padding(.horizontal, 18)
        }
    }

    @ViewBuilder private var artwork: some View {
        let urls = posters
        if urls.indices.contains(attempt) {
            let index = attempt
            AsyncImage(url: urls[index]) { phase in
                switch phase {
                case .success(let cover):
                    GeometryReader { geo in
                        let h = max(1, geo.size.height - 58)
                        ZStack(alignment: .top) {
                            cover.resizable().scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped().blur(radius: 24).opacity(0.62)
                            cover.resizable().scaledToFill()
                                .frame(width: geo.size.width, height: h, alignment: UnitPoint(x: 0.5, y: 0.72))
                                .clipped()
                                .mask(LinearGradient(stops: [
                                    .init(color: .white, location: 0.92),
                                    .init(color: .clear, location: 1)
                                ], startPoint: .top, endPoint: .bottom))
                        }.clipped()
                    }
                case .failure:
                    Color(white: 0.06).task(id: urls[index]) {
                        if !Task.isCancelled && attempt == index { attempt += 1 }
                    }
                default:
                    Color(white: 0.06).overlay { ProgressView().tint(.white) }
                }
            }
        } else { fallback }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationLink(value: title) {
                Color.black.overlay { artwork }.clipped().contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(Text(title.name))
            LinearGradient(stops: [
                .init(color: .clear, location: 0.67),
                .init(color: .black.opacity(0.16), location: 0.77),
                .init(color: .black.opacity(0.65), location: 1)
            ], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            VStack(spacing: 12) {
                Text(info).font(.caption.weight(.semibold)).foregroundColor(.white)
                    .lineLimit(1).minimumScaleFactor(0.82).shadow(radius: 2)
                HStack(spacing: 9) {
                    NavigationLink(value: title) {
                        Label(title.type == "series" ? "Watch Series" : "Watch Film", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(.white, in: Capsule()).foregroundColor(.black)
                    }.accessibilityHint("Opens details and stream options")
                    if profile.signedIn {
                        Button { Task { await add() } } label: {
                            Label(saved.contains(title.id) ? "Saved" : "My List",
                                  systemImage: saved.contains(title.id) ? "checkmark" : "plus")
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(.ultraThinMaterial, in: Capsule())
                                .background(Color.white.opacity(0.17), in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.75))
                                .foregroundColor(.white)
                        }
                        .disabled(saving || saved.contains(title.id))
                        .alert("Couldn’t save this title", isPresented: $failed) { Button("OK") {} }
                    }
                }
                .buttonStyle(.plain).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.72)
            }
            .padding(.horizontal, 15).padding(.bottom, 15)
        }
        .clipped()
        .onChange(of: posters) { _ in attempt = 0 }
    }

    @MainActor private func add() async {
        guard !saving, let auth = profile.authKey else { return }
        saving = true
        defer { saving = false }
        do {
            try await DiscoverLibrary.add(title, key: auth)
            saved.insert(title.id)
            await profile.refresh()
        } catch { failed = true }
    }

    private var titleText: some View {
        Text(title.name).font(.largeTitle.bold()).multilineTextAlignment(.center).lineLimit(2)
            .foregroundColor(.white).shadow(radius: 6)
    }

    private var info: String {
        var parts = [String]()
        if let year = meta?.year, !year.isEmpty { parts.append(year) }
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
