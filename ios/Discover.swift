import SwiftUI

// Discover: browse add-on catalogs by type, catalog and genre, like the official app.

fileprivate let discoverAccent = Color(red:0.98, green:0.16, blue:0.24)

fileprivate struct DiscoverCatalog: Identifiable, Hashable {
    let addonName: String
    let manifest: URL
    let type: String
    let key: String
    let name: String
    let genres: [String]
    let genreRequired: Bool
    let supportsSkip: Bool
    var id: String { manifest.absoluteString + "|" + type + "|" + key }
    var label: String { name == addonName ? name : "\(name) · \(addonName)" }

    static func == (a: DiscoverCatalog, b: DiscoverCatalog) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    func url(genre: String?, skip: Int) throws -> URL {
        guard var parts = URLComponents(url:manifest, resolvingAgainstBaseURL:false),
              parts.percentEncodedPath.hasSuffix("manifest.json") else { throw URLError(.badURL) }
        let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters:allowed) ?? "" }
        var path = String(parts.percentEncodedPath.dropLast("manifest.json".count))
        path += "catalog/\(encode(type))/\(encode(key))"
        var extras = [String]()
        if let genre, !genre.isEmpty { extras.append("genre=" + encode(genre)) }
        if skip > 0 { extras.append("skip=\(skip)") }
        if !extras.isEmpty { path += "/" + extras.joined(separator:"&") }
        parts.percentEncodedPath = path + ".json"
        guard let url = parts.url else { throw URLError(.badURL) }
        return url
    }

    static func parse(manifest: URL, json: API.Object) -> [DiscoverCatalog] {
        let addonName = json["name"] as? String ?? "Add-on"
        return (json["catalogs"] as? [API.Object] ?? []).compactMap { data in
            guard let type = data["type"] as? String, ["movie","series"].contains(type),
                  let key = data["id"] as? String else { return nil }
            let extra = data["extra"] as? [API.Object] ?? []
            var required = data["extraRequired"] as? [String] ?? []
            required += extra.compactMap { $0["isRequired"] as? Bool == true ? $0["name"] as? String : nil }
            // Search-only or other required filters can't be browsed.
            if required.contains(where: { $0 != "genre" }) { return nil }
            let names = Set(extra.compactMap { $0["name"] as? String } + (data["extraSupported"] as? [String] ?? []))
            let genreEntry = extra.first { $0["name"] as? String == "genre" }
            let genres = genreEntry?["options"] as? [String] ?? data["genres"] as? [String] ?? []
            let genreRequired = required.contains("genre")
            if genreRequired && genres.isEmpty { return nil }
            return DiscoverCatalog(addonName:addonName, manifest:manifest, type:type, key:key,
                                   name:data["name"] as? String ?? key.capitalized,
                                   genres:genres, genreRequired:genreRequired,
                                   supportsSkip:names.contains("skip"))
        }
    }
}

fileprivate func discoverTypeName(_ type: String) -> String {
    switch type {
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
    let raw: API.Object
    var id: String { title.id }

    init?(_ obj: API.Object, order: Int) {
        guard let title = Title(obj) else { return nil }
        self.title = title
        self.order = order
        self.raw = obj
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
fileprivate enum DiscoverLibrary {
    static func stamp() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    static func fetch(_ key: String) async -> [API.Object] {
        (try? await API.account("datastoreGet",
            ["authKey":key, "collection":"libraryItem", "ids":[], "all":true]) as? [API.Object]) ?? []
    }

    static func add(_ meta: DiscoverMeta, key: String) async throws {
        let now = stamp()
        let found = try? await API.account("datastoreGet",
            ["authKey":key, "collection":"libraryItem", "ids":[meta.title.id], "all":false]) as? [API.Object]
        var item: API.Object = found?.first ?? [
            "_id": meta.title.id, "name": meta.title.name, "type": meta.title.type,
            "poster": meta.raw["poster"] ?? NSNull(), "posterShape": "poster",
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
    @State private var type = "movie"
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
    @State private var skip = 0
    @State private var hasMore = true
    @State private var loading = false
    @State private var loadingCatalogs = true
    @State private var message = ""
    @State private var generation = 0

    private var types: [String] {
        let present = Set(catalogs.map(\.type))
        return ["movie","series"].filter(present.contains)
    }
    private var typeCatalogs: [DiscoverCatalog] { catalogs.filter { $0.type == type } }
    private var current: DiscoverCatalog? { typeCatalogs.first { $0.id == catalogID } ?? typeCatalogs.first }
    private var manifestKey: String {
        profile.installed.compactMap { $0.resources.contains("catalog") ? $0.manifest?.absoluteString : nil }.joined(separator:",")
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
            if hideWatched && watchedIDs.contains(meta.id) { return false }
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
                                    if libraryIDs.contains(meta.id) {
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
                    if !loading && !loadingCatalogs && hasMore && !titles.isEmpty && visible.isEmpty {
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
            .navigationDestination(for: Title.self) { Detail(title:$0) }
            .refreshable { await reset() }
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
                            catalogID = typeCatalogs.first?.id ?? ""
                            genre = nil
                            Task { await reset() }
                        }
                    }
                }
                .padding(.horizontal)
            }
            HStack(spacing:8) {
                Menu {
                    ForEach(typeCatalogs) { item in
                        Button {
                            catalogID = item.id
                            genre = item.genreRequired ? item.genres.first : nil
                            Task { await reset() }
                        } label: {
                            if item.id == current?.id { Label(item.label, systemImage:"checkmark") } else { Text(item.label) }
                        }
                    }
                } label: { DiscoverMenuLabel(text:current?.label ?? "Catalog") }
                if let current, !current.genres.isEmpty {
                    Menu {
                        if !current.genreRequired {
                            Button { genre = nil; Task { await reset() } } label: {
                                if genre == nil { Label("All genres", systemImage:"checkmark") } else { Text("All genres") }
                            }
                        }
                        ForEach(current.genres, id:\.self) { item in
                            Button { genre = item; Task { await reset() } } label: {
                                if genre == item { Label(item, systemImage:"checkmark") } else { Text(item) }
                            }
                        }
                    } label: { DiscoverMenuLabel(text:genre ?? "All genres") }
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
            try await DiscoverLibrary.add(meta, key:key)
            libraryIDs.insert(meta.id)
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
        var manifests = profile.installed.compactMap { $0.resources.contains("catalog") ? $0.manifest : nil }
        if manifests.isEmpty { manifests = [API.cinema.appendingPathComponent("manifest.json")] }
        let found = await withTaskGroup(of:(Int,[DiscoverCatalog]).self) { group -> [DiscoverCatalog] in
            for (index, url) in manifests.enumerated() {
                group.addTask {
                    guard let json = try? await API.fetch(url) else { return (index, []) }
                    return (index, DiscoverCatalog.parse(manifest:url, json:json))
                }
            }
            var parts = [(Int,[DiscoverCatalog])]()
            for await part in group { parts.append(part) }
            return parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
        if Task.isCancelled { return }
        var unique = Set<String>()
        catalogs = found.filter { unique.insert($0.id).inserted }
        loadingCatalogs = false
        if !types.contains(type) { type = types.first ?? "movie" }
        if !typeCatalogs.contains(where: { $0.id == catalogID }) {
            catalogID = typeCatalogs.first?.id ?? ""
            genre = current?.genreRequired == true ? current?.genres.first : nil
        }
        await reset()
    }

    private func reset() async {
        generation += 1
        titles = []
        seen = []
        autoFill = 0
        skip = 0
        hasMore = true
        loading = false
        message = ""
        await loadPage()
    }

    private func loadPage() async {
        guard !loading, hasMore, !loadingCatalogs else { return }
        guard let catalog = current else {
            message = catalogs.isEmpty ? "No catalogs available. Install add-ons with catalogs." : "No catalogs for this type."
            return
        }
        let token = generation
        loading = true
        defer { if token == generation { loading = false } }
        do {
            let url = try catalog.url(genre:genre, skip:skip)
            let json = try await API.fetch(url)
            guard token == generation else { return }
            let raw = json["metas"] as? [API.Object] ?? []
            let base = titles.count
            let page = raw.enumerated().compactMap { DiscoverMeta($0.element, order:base + $0.offset) }
                .filter { seen.insert($0.id).inserted }
            titles += page
            skip += raw.count
            hasMore = catalog.supportsSkip && !raw.isEmpty && !page.isEmpty
            message = titles.isEmpty ? "Nothing here yet." : ""
            if !page.isEmpty { loading = false; await fillIfNeeded() }
        } catch {
            guard token == generation else { return }
            hasMore = false
            message = titles.isEmpty ? "Couldn’t load this catalog. Pull down to retry." : ""
        }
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
