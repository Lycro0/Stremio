import SwiftUI

// Discover: browse add-on catalogs by type, catalog and genre, like the official app.

fileprivate let discoverAccent = Color(red:207.0/255, green:16.0/255, blue:43.0/255)

fileprivate struct DiscoverCatalog: Identifiable, Hashable {
    let addonName: String
    let manifest: URL
    let catalog: Addon.Catalog
    var type: String { catalog.browseType }
    var name: String { catalog.name }
    var genres: [String] { catalog.genres }
    var genreRequired: Bool { catalog.required.contains("genre") }
    var supportsSkip: Bool { catalog.supported.contains("skip") }
    var id: String { manifest.absoluteString + "|" + catalog.type + "|" + catalog.key }
    var label: String { name == addonName ? name : "\(name) · \(addonName)" }
    var priority: Int {
        let value = name.lowercased()
        if value.contains("recommend") { return 0 }
        if value.contains("trending") || value.contains("popular") || catalog.key == "top" { return 1 }
        if value.contains("history") || value.contains("watchlist") { return 3 }
        return 2
    }

    static func == (a: DiscoverCatalog, b: DiscoverCatalog) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func feeds(for addon: Addon, catalogs: [Addon.Catalog]) -> [DiscoverCatalog] {
        guard let url = addon.manifest else { return [] }
        return catalogs.filter(\.canBrowse).map { DiscoverCatalog(addonName: addon.name, manifest: url, catalog: $0) }
    }
}

fileprivate func discoverTypeName(_ type: String) -> String {
    switch type {
    case "all": return "All"
    case "mixed": return "Lists"
    case "movie": return "Movies"
    case "series": return "Series"
    case "channel": return "Channels"
    case "tv": return "TV Channels"
    default: return type.capitalized
    }
}

fileprivate func discoverNumber(_ value: Any?) -> Double {
    if let n = value as? NSNumber { return n.doubleValue }
    if let s = value as? String { return Double(s.trimmingCharacters(in:.whitespaces)) ?? 0 }
    return 0
}

/// A catalog meta plus the fields Discover filters and sorts on.
fileprivate struct DiscoverMeta: Identifiable {
    let title: Title
    let year: Int?
    let rating: Double?
    let order: Int
    var id: String { title.type + "|" + title.id }

    init?(_ obj: API.Object, order: Int) {
        guard let title = Title(obj) else { return nil }
        self.title = title
        self.order = order
        let rating = discoverNumber(obj["imdbRating"])
        self.rating = rating > 0 ? rating : nil
        var found: Int?
        for key in ["year", "releaseInfo", "released"] {
            if let n = obj[key] as? NSNumber, n.intValue > 1800 { found = n.intValue; break }
            if let text = obj[key] as? String {
                let digits = text.prefix { $0.isNumber }
                if digits.count == 4, let y = Int(digits), y > 1800 { found = y; break }
            }
        }
        year = found
    }
}

fileprivate enum DiscoverSort: String, CaseIterable, Identifiable {
    case catalog, rating, year, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .catalog: return "Catalog order"
        case .rating: return "Rating"
        case .year: return "Year"
        case .name: return "Name"
        }
    }
}

fileprivate let discoverDecades = [2020, 2010, 2000, 1990, 1980, 1970]
fileprivate let discoverRatings = [5, 6, 7, 8]

/// Minimal library access for Discover (hide watched, add to library).
enum DiscoverLibrary {
    static func stamp() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    static func fetch(_ key: String) async -> [API.Object] {
        (try? await API.account("datastoreGet",
            ["authKey":key, "collection":"libraryItem", "ids":[], "all":true]) as? [API.Object]) ?? []
    }

    static func add(_ title: Title, key: String) async throws {
        let now = stamp()
        let found = try await API.account("datastoreGet",
            ["authKey":key, "collection":"libraryItem", "ids":[title.id], "all":false]) as? [API.Object]
        var item: API.Object = found?.first ?? [
            "_id": title.id, "name": title.name, "type": title.type,
            "poster": (title.poster?.absoluteString as Any?) ?? NSNull(), "posterShape": "poster",
            "_ctime": now, "behaviorHints": API.Object(),
            "state": [
                "lastWatched": NSNull(), "timeWatched": Int64(0), "timeOffset": Int64(0), "overallTimeWatched": Int64(0),
                "timesWatched": Int64(0), "flaggedWatched": Int64(0), "duration": Int64(0), "watched": NSNull(),
                "noNotif": false
            ] as API.Object
        ]
        item["removed"] = false
        item["temp"] = false
        item["_mtime"] = now
        _ = try await API.account("datastorePut",
            ["authKey":key, "collection":"libraryItem", "changes":[item]])
    }
}

struct DiscoverView: View {
    @EnvironmentObject private var profile: Profile
    @State private var catalogs = [DiscoverCatalog]()
    @State private var type = "all"
    @State private var showFilters = false
    @State private var catalogID = ""
    @State private var genre: String?
    @State private var titles = [DiscoverMeta]()
    @State private var decade: Int?
    @State private var minRating: Int?
    @State private var hideWatched = false
    @State private var sort = DiscoverSort.catalog
    @State private var watchedIDs = Set<String>()
    @State private var libraryIDs = Set<String>()
    @State private var path = [Title]()
    @State private var autoFill = 0
    @AppStorage("discover.columns") private var columnCount = 3
    @State private var seen = Set<String>()
    @State private var offsets = [String:Int]()
    @State private var ended = Set<String>()
    @State private var hasMore = true
    @State private var loading = false
    @State private var loadingCatalogs = true
    @State private var message = ""
    @State private var generation = 0

    private var types: [String] {
        let present = Set(catalogs.map(\.type))
        return ["all"] + ["movie","series","mixed"].filter(present.contains)
    }
    private var typeCatalogs: [DiscoverCatalog] { catalogs.filter { type == "all" || $0.type == type } }
    private var current: DiscoverCatalog? { typeCatalogs.first { $0.id == catalogID } }
    private var selectedFeeds: [DiscoverCatalog] {
        if let current { return [current] }
        // Cap simultaneous work, keep both formats represented, and keep catalog
        // selection available for every list, even ones outside the default mix.
        let kinds = type == "all" ? ["movie","series","mixed"] : [type]
        let lanes = kinds.map { kind -> [DiscoverCatalog] in
            let candidates = catalogs.filter { $0.type == kind }
            let sorted = candidates.enumerated().sorted {
                ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset)
            }
            return Array(sorted.prefix(type == "all" ? 2 : 5).map(\.element))
        }
        return Addon.Catalog.interleave(lanes)
    }
    private var manifestKey: String {
        profile.installed.map { $0.id.uuidString }.joined()
    }
    private var columns: [GridItem] {
        Array(repeating:GridItem(.flexible(), spacing:10), count:min(max(columnCount, 3), 5))
    }
    private var filterKey: String {
        "\(decade ?? 0)|\(minRating ?? 0)|\(hideWatched)|\(watchedIDs.count)"
    }
    private var visible: [DiscoverMeta] {
        let filtered = titles.filter { meta in
            if let decade {
                guard let year = meta.year, year >= decade, year < decade + 10 else { return false }
            }
            if let minRating {
                guard let rating = meta.rating, rating >= Double(minRating) else { return false }
            }
            if hideWatched && watchedIDs.contains(meta.title.id) { return false }
            return true
        }
        switch sort {
        case .catalog: return filtered
        case .rating: return filtered.sorted { ($0.rating ?? 0, -$0.order) > ($1.rating ?? 0, -$1.order) }
        case .year: return filtered.sorted { ($0.year ?? 0, -$0.order) > ($1.year ?? 0, -$1.order) }
        case .name: return filtered.sorted { $0.title.name.localizedCaseInsensitiveCompare($1.title.name) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack(path:$path) {
            ScrollView {
                VStack(alignment:.leading, spacing:14) {
                    filters
                    LazyVGrid(columns:columns, spacing:16) {
                        let shown = visible
                        ForEach(shown) { meta in
                            NavigationLink(value:meta.title) {
                                DiscoverPoster(title:meta.title, rating:meta.rating, year:meta.year,
                                               compact:columnCount >= 5)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { path.append(meta.title) } label: { Label("Open", systemImage:"arrow.up.forward.app") }
                                if profile.signedIn {
                                    if libraryIDs.contains(meta.title.id) {
                                        Label("In library", systemImage:"checkmark")
                                    } else {
                                        Button { Task { await addToLibrary(meta) } } label: {
                                            Label("Add to library", systemImage:"plus")
                                        }
                                    }
                                }
                            }
                            .onAppear { if meta.id == shown.last?.id { Task { await loadPage() } } }
                        }
                    }
                    .padding(.horizontal)
                    if !loading && !loadingCatalogs && hasMore && !titles.isEmpty {
                        Button("Load more") { Task { await loadPage() } }
                            .frame(maxWidth:.infinity).padding()
                    }
                    if loading || loadingCatalogs {
                        ProgressView().tint(discoverAccent).frame(maxWidth:.infinity).padding()
                    } else if !message.isEmpty {
                        Text(message).foregroundStyle(.secondary).frame(maxWidth:.infinity).padding()
                    }
                }
                .padding(.vertical)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Discover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.navigationBarTrailing) {
                    Button { withAnimation { showFilters.toggle() } } label: {
                        Image(systemName:showFilters ? "slider.horizontal.3" : "line.3.horizontal.decrease.circle")
                    }.accessibilityLabel(showFilters ? "Hide filters" : "Show filters")
                }
            }
            .navigationDestination(for: Title.self) { Detail(title:$0) }
            .refreshable { await loadCatalogs() }
            .task(id:manifestKey) { await loadCatalogs() }
            .task(id:profile.signedIn) { await loadLibrary() }
            .onChange(of:filterKey) { _ in autoFill = 0; Task { await fillIfNeeded() } }
        }
        .tint(discoverAccent)
    }

    private var filters: some View {
        VStack(alignment:.leading, spacing:10) {
            ScrollView(.horizontal, showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(types, id:\.self) { item in
                        DiscoverChip(text:discoverTypeName(item), selected:item == type) {
                            guard item != type else { return }
                            type = item
                            catalogID = ""
                            genre = nil
                            Task { await reset() }
                        }
                    }
                }
                .padding(.horizontal)
            }
            if showFilters || type == "mixed" || current != nil {
                collectionMenus
            }
            if showFilters {
                filterChips
            }
            if decade != nil || minRating != nil || hideWatched || sort != .catalog || genre != current?.catalog.defaultGenre {
                Button("Clear filters") {
                    decade = nil
                    minRating = nil
                    hideWatched = false
                    sort = .catalog
                    genre = current?.catalog.defaultGenre
                    Task { await reset() }
                }.font(.subheadline).padding(.horizontal)
            }
        }
    }

    private var collectionMenus: some View {
            HStack(spacing:8) {
                Menu {
                    Button("All collections") {
                        catalogID = ""
                        genre = nil
                        Task { await reset() }
                    }
                    ForEach(typeCatalogs) { item in
                        Button {
                            catalogID = item.id
                            genre = item.genreRequired ? item.genres.first : nil
                            Task { await reset() }
                        } label: {
                            if item.id == current?.id { Label(item.label, systemImage:"checkmark") } else { Text(item.label) }
                        }
                    }
                } label: { DiscoverMenuLabel(text:current?.label ?? "All collections") }
                if let current, !current.genres.isEmpty {
                    Menu {
                        if !current.genreRequired {
                            Button { genre = nil; Task { await reset() } } label: {
                                if genre == nil { Label(current.type == "mixed" ? "Default order" : "All genres", systemImage:"checkmark") } else { Text(current.type == "mixed" ? "Default order" : "All genres") }
                            }
                        }
                        ForEach(current.genres, id:\.self) { item in
                            Button { genre = item; Task { await reset() } } label: {
                                if genre == item { Label(item, systemImage:"checkmark") } else { Text(item) }
                            }
                        }
                    } label: { DiscoverMenuLabel(text:genre ?? (current.type == "mixed" ? "Default order" : "All genres")) }
                }
                Spacer(minLength:0)
                Menu {
                    Picker("Sort", selection:$sort) {
                        ForEach(DiscoverSort.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Grid", selection:$columnCount) {
                        ForEach([3, 4, 5], id:\.self) { Text("\($0) columns").tag($0) }
                    }
                } label: {
                    Image(systemName:"arrow.up.arrow.down.circle").font(.title3).foregroundStyle(.white)
                }
            }
            .padding(.horizontal)
    }

    private var filterChips: some View {
            ScrollView(.horizontal, showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(discoverDecades, id:\.self) { item in
                        DiscoverChip(text:"\(item)s", selected:decade == item) { decade = decade == item ? nil : item }
                    }
                    Divider().frame(height:20).overlay(Color(white:0.25))
                    ForEach(discoverRatings, id:\.self) { item in
                        DiscoverChip(text:"★ \(item)+", selected:minRating == item) { minRating = minRating == item ? nil : item }
                    }
                    if profile.signedIn {
                        Divider().frame(height:20).overlay(Color(white:0.25))
                        DiscoverChip(text:"Hide watched", selected:hideWatched) { hideWatched.toggle() }
                    }
                }
                .padding(.horizontal)
            }
    }

    private func loadLibrary() async {
        guard profile.signedIn, let key = profile.authKey else {
            watchedIDs = []; libraryIDs = []; hideWatched = false
            return
        }
        let items = await DiscoverLibrary.fetch(key)
        if Task.isCancelled { return }
        var watched = Set<String>(), library = Set<String>()
        for obj in items {
            guard let id = (obj["_id"] ?? obj["id"]) as? String else { continue }
            let state = obj["state"] as? API.Object ?? [:]
            if discoverNumber(state["flaggedWatched"]) > 0 || discoverNumber(state["timesWatched"]) > 0 { watched.insert(id) }
            if obj["removed"] as? Bool != true && obj["temp"] as? Bool != true { library.insert(id) }
        }
        watchedIDs = watched
        libraryIDs = library
    }

    private func addToLibrary(_ meta: DiscoverMeta) async {
        guard let key = profile.authKey else { return }
        do {
            try await DiscoverLibrary.add(meta.title, key:key)
            libraryIDs.insert(meta.title.id)
        } catch {
            message = "Couldn’t add to library."
        }
    }

    /// Filters can hide a whole page; keep fetching (bounded) so the grid isn't empty.
    private func fillIfNeeded() async {
        guard visible.count < 3 * columnCount, hasMore, !loading, !loadingCatalogs, autoFill < 6 else { return }
        autoFill += 1
        await loadPage()
    }

    private func loadCatalogs() async {
        loadingCatalogs = true
        loading = false
        generation += 1
        let token = generation
        var installed = profile.installed.filter { $0.manifest != nil && ($0.isTrakt || !$0.catalogs.isEmpty) }
        if !installed.contains(where: { $0.catalogs.contains(where: \.canBrowse) }) {
            let url = API.cinema.appendingPathComponent("manifest.json")
            let cinemas: [API.Object] = ["movie", "series"].map {
                ["id":"top", "name":"Popular", "type":$0, "extraSupported":["search","skip"]]
            }
            installed.append(Addon(["manifest":["name":"Cinemeta","catalogs":cinemas] as API.Object, "transportUrl":url.absoluteString]))
        }
        // The account provides an instant snapshot. Refresh the configurable
        // Trakt manifests in parallel without waiting on subtitle/stream hosts.
        let snapshot = installed.flatMap { DiscoverCatalog.feeds(for:$0, catalogs:$0.catalogs) }
        if catalogs.isEmpty { catalogs = snapshot }
        let found = await withTaskGroup(of:(Int,[DiscoverCatalog]).self) { group -> [DiscoverCatalog] in
            for (index, addon) in installed.enumerated() {
                group.addTask {
                    let entries = await addon.refreshedCatalogs()
                    return (index, DiscoverCatalog.feeds(for:addon, catalogs:entries))
                }
            }
            var parts = [(Int,[DiscoverCatalog])]()
            for await part in group { parts.append(part) }
            return parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
        guard token == generation, !Task.isCancelled else { return }
        var unique = Set<String>()
        catalogs = (found.isEmpty ? snapshot : found).filter { unique.insert($0.id).inserted }
        loadingCatalogs = false
        if !types.contains(type) { type = "all" }
        if current == nil { catalogID = ""; genre = nil }
        else if let selected = genre, current?.genres.contains(selected) == false { genre = current?.catalog.defaultGenre }
        await reset()
    }

    private func reset() async {
        guard !loadingCatalogs else { return }
        generation += 1
        titles = []
        seen = []
        autoFill = 0
        offsets = [:]
        ended = []
        hasMore = true
        loading = false
        message = ""
        await loadPage()
    }

    private func loadPage() async {
        guard !loading, hasMore, !loadingCatalogs else { return }
        let available = selectedFeeds.filter { !ended.contains($0.id) }
        guard !available.isEmpty else {
            hasMore = false
            if titles.isEmpty { message = "No collections available. Pull down to refresh." }
            return
        }
        let token = generation
        let chosenGenre = genre
        loading = true
        let starts = offsets
        let responses = await withTaskGroup(of: (Int, [API.Object]?).self) { group -> [(Int, [API.Object]?)] in
            for (index, feed) in available.enumerated() {
                group.addTask {
                    do {
                        let url = try feed.catalog.url(feed.manifest, genre: chosenGenre, skip: starts[feed.id] ?? 0)
                        let json = try await API.fetch(url)
                        return (index, json["metas"] as? [API.Object])
                    } catch { return (index, nil) }
                }
            }
            var results = [(Int, [API.Object]?)]()
            for await value in group { results.append(value) }
            return results.sorted { $0.0 < $1.0 }
        }
        guard token == generation else { return }
        loading = false
        guard !Task.isCancelled else { return }
        var lanes = [[API.Object]]()
        var failed = 0
        for (index, raw) in responses {
            let feed = available[index]
            guard let raw else { failed += 1; ended.insert(feed.id); continue }
            if !feed.supportsSkip || raw.isEmpty { ended.insert(feed.id) }
            offsets[feed.id, default: 0] += raw.count
            lanes.append(raw)
        }
        let base = titles.count
        for obj in Addon.Catalog.interleave(lanes) {
            if let meta = DiscoverMeta(obj, order:titles.count), seen.insert(meta.id).inserted {
                titles.append(meta)
            }
        }
        hasMore = selectedFeeds.contains { !ended.contains($0.id) } && titles.count > base
        message = titles.isEmpty ? (failed > 0 ? "Some collections couldn’t load. Pull down to retry." : "Nothing here yet.") : ""
        if hasMore { await fillIfNeeded() }
    }
}

fileprivate struct DiscoverPoster: View {
    let title: Title
    var rating: Double? = nil
    var year: Int? = nil
    var compact = false
    var body: some View {
        VStack(alignment:.leading, spacing:4) {
            AsyncImage(url:title.poster) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color(white:0.08)
                    Image(systemName:"film").foregroundStyle(.secondary)
                }
            }
            .aspectRatio(2/3, contentMode:.fit)
            .frame(maxWidth:.infinity)
            .clipShape(RoundedRectangle(cornerRadius:compact ? 6 : 10, style:.continuous))
            .overlay(alignment:.topTrailing) {
                if let rating, !compact {
                    Text(String(format:"%.1f", rating)).font(.caption2.weight(.bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .foregroundStyle(.white).padding(4)
                }
            }
            Text(title.name).font(compact ? .caption2 : .caption).lineLimit(1).foregroundStyle(.white)
            if let year, !compact {
                Text(String(year)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

fileprivate struct DiscoverChip: View {
    let text: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            Text(text).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
                .background(Capsule().fill(selected ? discoverAccent : Color(white:0.12)))
        }
        .buttonStyle(.plain)
    }
}

fileprivate struct DiscoverMenuLabel: View {
    let text: String
    var body: some View {
        HStack(spacing:6) {
            Text(text).lineLimit(1)
            Image(systemName:"chevron.down").font(.caption2.weight(.bold))
        }
        .font(.subheadline)
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Capsule().stroke(Color(white:0.25)))
    }
}
