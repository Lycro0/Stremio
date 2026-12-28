import SwiftUI

/// One add-on catalog that accepts the "search" extra.
fileprivate struct SearchFeed: Identifiable {
    let id: String
    let label: String
    let manifest: URL?     // nil = built-in Cinemeta fallback via API.catalog
    let type: String
    var catalog: Addon.Catalog? = nil
}

fileprivate struct SearchRowResult: Identifiable {
    let id: String
    let label: String
    var titles: [Title]
    var loading: Bool
    var failed: Bool
}

fileprivate enum SearchRecents {
    static let storageKey = "search.recent"
    static func load() -> [String] { ViewerPrefs.current.stringArray(forKey: storageKey) ?? [] }
    static func save(_ list: [String]) { ViewerPrefs.current.set(list, forKey: storageKey) }
}

fileprivate let searchAccent = Color(red: 207.0/255, green: 16.0/255, blue: 43.0/255)

struct SearchView: View {
    @EnvironmentObject private var profile: Profile
    @State private var query = ""
    @State private var submitted = ""
    @State private var resultsFor = ""
    @State private var retryRevision = 0
    @State private var retryIDs = Set<String>()
    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    @State private var recents = SearchRecents.load()
    @State private var feeds: [SearchFeed] = []
    @State private var rows: [SearchRowResult] = []
    @State private var suggestions = [Title]()
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                content
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(for: Title.self) { Detail(title: $0) }
        }
        .preferredColorScheme(.dark)
        .tint(searchAccent)
        .task(id: profile.installed.map { $0.id.uuidString }.joined()) {
            feeds = Self.discoverFeeds(profile.installed)
            await loadSuggestions()
        }
        .task(id: query) {
            // Debounce typing.
            let text = searchText
            if text.isEmpty { submitted = ""; resultsFor = ""; rows = []; return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            submitted = text
        }
        .task(id: String(retryRevision) + "|" + submitted + "|" + feeds.map(\.id).joined(separator: ",")) {
            await runSearch(submitted)
        }
    }

    // MARK: Field
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.gray)
            TextField("Search movies & series", text: $query)
                .focused($fieldFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    submitted = searchText
                    remember(searchText)
                    fieldFocused = false
                }
                .foregroundColor(.white)
            if !query.isEmpty {
                Button { query = ""; fieldFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.gray)
                }
                .frame(width: 44, height: 44)
                .accessibilityLabel("Clear search")
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 12).frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1)))
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    // MARK: Content
    @ViewBuilder private var content: some View {
        switch SearchPresentation.resolve(input: searchText, submitted: submitted, resultsFor: resultsFor,
                                          hasRows: !rows.isEmpty, loading: rows.contains(where: \.loading),
                                          hasTitles: rows.contains { !$0.titles.isEmpty },
                                          failed: rows.contains(where: \.failed)) {
        case .recent:
            recentList
        case .searching:
            ProgressView("Searching…").tint(searchAccent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable:
            retryPanel.frame(maxWidth: .infinity, maxHeight: .infinity)
        case .empty:
            emptyState(icon: "film.stack", title: "No results",
                       message: "Nothing matched “\(submitted)”.")
        case .results:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(rows.filter { $0.loading || !$0.titles.isEmpty }) { row in
                        resultRow(row)
                    }
                    if rows.contains(where: \.failed) && !rows.contains(where: \.loading) {
                        retryPanel.frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 12)
            }
            .id(submitted)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var retryPanel: some View {
        VStack(spacing: 12) {
            Text(rows.allSatisfy(\.failed) ? "Search unavailable" : "Some add-ons didn’t respond")
                .foregroundColor(.white).multilineTextAlignment(.center)
            Button("Retry") {
                retryIDs = Set(rows.filter { $0.failed }.map { $0.id })
                retryRevision += 1
            }
                .buttonStyle(.borderedProminent).tint(searchAccent)
        }.padding()
    }

    @ViewBuilder private var recentList: some View {
        if recents.isEmpty && suggestions.isEmpty {
            emptyState(icon: "magnifyingglass", title: "Search Stremio",
                       message: "Find movies and series from all your installed add-ons.")
        } else {
            List {
                if !recents.isEmpty {
                    Section {
                        ForEach(recents, id: \.self) { item in
                            Button { query = item; submitted = item; remember(item) } label: {
                                HStack {
                                    Image(systemName: "clock.arrow.circlepath").foregroundColor(.gray)
                                    Text(item).foregroundColor(.white)
                                    Spacer()
                                    Image(systemName: "arrow.up.left").foregroundColor(.gray).font(.caption)
                                }
                            }
                            .listRowBackground(Color.black)
                        }
                        .onDelete { offsets in
                            recents.remove(atOffsets: offsets)
                            SearchRecents.save(recents)
                        }
                    } header: {
                        HStack {
                            Text("Recent searches")
                            Spacer()
                            Button("Clear") { recents = []; SearchRecents.save([]) }
                                .font(.caption).foregroundColor(searchAccent)
                        }
                    }
                }
                if !suggestions.isEmpty {
                    Section("Popular now") {
                        ForEach(suggestions) { title in
                            TitleLink(title: title) {
                                HStack(spacing: 14) {
                                    CachedArtwork(url: title.poster, name: title.name, slot: .poster, mediaID: title.id, fit: true)
                                    .frame(width: 52, height: 74)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(title.name).font(.headline).foregroundColor(.white).lineLimit(2)
                                        Text(title.type == "series" ? "Series" : "Movie")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.listRowBackground(Color.black)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func resultRow(_ row: SearchRowResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.label)
                .font(.headline).foregroundColor(.white)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    if row.loading && row.titles.isEmpty {
                        ForEach(0..<5, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08))
                                .frame(width: 110, height: 155)
                        }
                    } else {
                        ForEach(row.titles) { title in
                            TitleLink(title: title) { posterCell(title) }
                                .buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { remember(submitted); fieldFocused = false })
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func posterCell(_ title: Title) -> some View {
        PosterTile(url: title.poster, name: title.name).frame(width: 110)
    }

    private func emptyState(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon).font(.system(size: 44)).foregroundColor(.gray)
            Text(title).font(.title3.bold()).foregroundColor(.white)
            Text(message).font(.subheadline).foregroundColor(.gray)
                .multilineTextAlignment(.center).padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { fieldFocused = false }
    }

    // MARK: Logic
    private func remember(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var list = recents.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        list.insert(text, at: 0)
        recents = Array(list.prefix(12))
        SearchRecents.save(recents)
    }

    private func runSearch(_ text: String) async {
        guard !Task.isCancelled, text == submitted else { return }
        guard !text.isEmpty else { rows = []; resultsFor = ""; return }
        let active = feeds.isEmpty ? Self.fallbackFeeds : feeds
        let retrying = resultsFor == text && !retryIDs.isEmpty && rows.map(\.id) == active.map(\.id)
        let requests = retrying ? active.filter { retryIDs.contains($0.id) } : active
        if retrying {
            for index in rows.indices where retryIDs.contains(rows[index].id) {
                rows[index].failed = false
                rows[index].loading = true
            }
        } else {
            rows = active.map { SearchRowResult(id: $0.id, label: $0.label, titles: [], loading: true, failed: false) }
        }
        retryIDs.removeAll()
        resultsFor = text
        await withTaskGroup(of: (String, [Title]?).self) { group in
            for feed in requests {
                group.addTask {
                    do {
                        if let manifest = feed.manifest {
                            guard let catalog = feed.catalog else { return (feed.id, nil) }
                            return (feed.id, try await catalog.load(manifest, search: text))
                        }
                        return (feed.id, try await API.catalog(feed.type, text))
                    } catch { return (feed.id, nil) }
                }
            }
            for await (id, titles) in group {
                guard !Task.isCancelled, submitted == text else { return }
                if let index = rows.firstIndex(where: { $0.id == id }) {
                    var seen = Set<String>()
                    rows[index].titles = (titles ?? []).filter { seen.insert($0.id).inserted }
                    rows[index].failed = titles == nil
                    rows[index].loading = false
                }
            }
        }
    }

    private static let fallbackFeeds: [SearchFeed] = [
        SearchFeed(id: "builtin.movie", label: "Cinemeta - Movies", manifest: nil, type: "movie"),
        SearchFeed(id: "builtin.series", label: "Cinemeta - Series", manifest: nil, type: "series"),
    ]

    private func loadSuggestions() async {
        async let movies = try? API.catalog("movie", "")
        async let series = try? API.catalog("series", "")
        let (films, shows) = await (movies, series)
        let lanes = [films ?? [], shows ?? []]
        guard !Task.isCancelled else { return }
        var seen = Set<String>()
        suggestions = Array(Addon.Catalog.interleave(lanes).filter { seen.insert($0.id).inserted }.prefix(12))
    }

    // Use the account manifest, so opening Search doesn't fetch every add-on
    // (including every subtitle provider) before the first query can run.
    private static func discoverFeeds(_ addons: [Addon]) -> [SearchFeed] {
        var result = [SearchFeed]()
        var seen = Set<String>()
        for addon in addons {
            guard let manifest = addon.manifest else { continue }
            for entry in addon.catalogs where entry.canSearch {
                let id = "\(manifest.absoluteString)|\(entry.type)|\(entry.key)"
                guard seen.insert(id).inserted else { continue }
                let typeName = entry.browseType == "mixed" ? entry.name : (entry.type == "movie" ? "Movies" : "Series")
                result.append(SearchFeed(id: id, label: "\(addon.name) · \(typeName)",
                                         manifest: manifest, type: entry.type, catalog: entry))
            }
        }
        return result
    }
}
