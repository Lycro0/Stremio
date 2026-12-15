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

struct DiscoverView: View {
    @EnvironmentObject private var profile: Profile
    @State private var catalogs = [DiscoverCatalog]()
    @State private var type = "movie"
    @State private var catalogID = ""
    @State private var genre: String?
    @State private var titles = [Title]()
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
    private let columns = [GridItem(.adaptive(minimum:105, maximum:160), spacing:12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading, spacing:14) {
                    filters
                    LazyVGrid(columns:columns, spacing:16) {
                        ForEach(titles) { title in
                            NavigationLink(value:title) { DiscoverPoster(title:title) }
                                .buttonStyle(.plain)
                                .onAppear { if title.id == titles.last?.id { Task { await loadPage() } } }
                        }
                    }
                    .padding(.horizontal)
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
            }
            .padding(.horizontal)
        }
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
            let page = raw.compactMap(Title.init).filter { seen.insert($0.id).inserted }
            titles += page
            skip += raw.count
            hasMore = catalog.supportsSkip && !raw.isEmpty && !page.isEmpty
            message = titles.isEmpty ? "Nothing here yet." : ""
        } catch {
            guard token == generation else { return }
            hasMore = false
            message = titles.isEmpty ? "Couldn’t load this catalog. Pull down to retry." : ""
        }
    }
}

fileprivate struct DiscoverPoster: View {
    let title: Title
    var body: some View {
        VStack(alignment:.leading, spacing:6) {
            AsyncImage(url:title.poster) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color(white:0.08)
                    Image(systemName:"film").foregroundStyle(.secondary)
                }
            }
            .aspectRatio(2/3, contentMode:.fit)
            .clipShape(RoundedRectangle(cornerRadius:10, style:.continuous))
            Text(title.name).font(.caption).lineLimit(1).foregroundStyle(.white)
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
