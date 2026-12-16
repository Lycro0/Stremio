import SwiftUI

// Home tab modelled on the official Stremio layout: a Continue Watching row,
// then one horizontal row per catalog of the user's installed add-ons.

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

struct HomeView: View {
    @EnvironmentObject private var profile: Profile
    @State private var resume = [HomeResume]()
    @State private var added = [HomeAdded]()
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var rows = [HomeRow]()
    @State private var loading = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    if !continuing.isEmpty { resumeRow("Continue Watching", continuing) }
                    if !upNext.isEmpty { resumeRow("Up Next", upNext) }
                    if !downloads.items.isEmpty { downloadedRow }
                    if !added.isEmpty { addedRow }
                    ForEach(rows) { row in catalogRow(row) }
                    if loading && rows.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(40) }
                }
                .padding(.vertical, 12)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Board")
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .navigationDestination(for: HomeSeeAll.self) { HomeCatalogGrid(target: $0) }
            .refreshable {
                await profile.refresh()
                await reload()
            }
            .task(id: "\(profile.signedIn)-\(profile.installed.count)") { await reload() }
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
        if let token = HomeLoader.authKey(profile), profile.signedIn {
            let items = await HomeLoader.library(token)
            resume = HomeLoader.resume(items)
            added = HomeLoader.recentlyAdded(items)
        } else { resume = []; added = [] }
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
