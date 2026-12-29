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

fileprivate let searchAccent = NetflixTheme.accent

struct SearchView: View {
    @EnvironmentObject private var profile: Profile
    @EnvironmentObject private var shell: AppShellState
    @AppStorage("search.remember") private var keepHistory = true
    @State private var discover = false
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
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { discover = true } label: { Label("Discover", systemImage: "safari") }
                }
            }
            .sheet(isPresented: $discover) { DiscoverView().presentationDragIndicator(.visible) }
            .onChange(of: shell.focusSearch) { _ in fieldFocused = true }
            .onChange(of: keepHistory) { enabled in
                if !enabled { recents = []; SearchRecents.save([]) }
            }
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(for: Title.self) { Detail(title: $0) }
        }
        .preferredColorScheme(.dark)
        .tint(searchAccent)
        .task(id: profile.installed.map(\.catalogRevision)) {
            feeds = Self.discoverFeeds(profile.installed)
            await loadSuggestions()
        }
        .task(id: query) {
            // Debounce typing.
            let text = searchText
            if text.isEmpty { submitted = ""; resultsFor = ""; rows = []; return }
            guard text != submitted else { return }
            // Cancel immediately, even during the debounce interval.
            submitted = ""
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            guard !Task.isCancelled, text == searchText else { return }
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
            TextField("Title, IMDb ID or link", text: $query)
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
        .padding(.leading, 16).frame(minHeight: 48)
        .background(NetflixTheme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(fieldFocused ? .white : NetflixTheme.hairline))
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
        if (!keepHistory || recents.isEmpty) && suggestions.isEmpty {
            emptyState(icon: "magnifyingglass", title: "Search Stremio",
                       message: "Find movies and series from all your installed add-ons.")
        } else {
            List {
                if keepHistory && !recents.isEmpty {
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
            HStack(spacing: 8) {
                Text(row.label).font(CinemaType.shelf).accessibilityAddTraits(.isHeader)
                Spacer()
                if !row.loading {
                    Text(String(row.titles.count)).font(CinemaType.metadata)
                        .foregroundStyle(NetflixTheme.secondary).accessibilityLabel("\(row.titles.count) titles")
                }
            }.padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    if row.loading && row.titles.isEmpty {
                        ForEach(0..<5, id: \.self) { _ in
                            PosterSkeleton().frame(width: 110, height: 165)
                        }
                    } else {
                        ForEach(row.titles, id: \.catalogIdentity) { title in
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
        let text = Browse.imdbID(raw) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard keepHistory, !text.isEmpty, text.count <= 200, !text.contains("://") else { return }
        var list = recents.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        list.insert(text, at: 0)
        recents = Array(list.prefix(12))
        SearchRecents.save(recents)
    }

    private func runSearch(_ text: String) async {
        guard !Task.isCancelled, text == submitted else { return }
        guard !text.isEmpty else { rows = []; resultsFor = ""; return }
        let identifier = Browse.imdbID(text)
        let active = identifier != nil || feeds.isEmpty ? Self.fallbackFeeds : feeds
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
        await Browse.load(requests, fetch: { feed -> [Title]? in
            do {
                #if targetEnvironment(simulator)
                if DemoCatalog.enabled {
                    return DemoCatalog.titles.filter { $0.type == feed.type && $0.name.localizedCaseInsensitiveContains(text) }
                }
                #endif
                if let identifier {
                    let manifest = API.cinema.appendingPathComponent("manifest.json")
                    let url = try Addon.endpoint(manifest, "meta", feed.type, identifier)
                    let payload = try await API.fetch(url)
                    guard let raw = payload["meta"] as? API.Object, let title = Title(raw),
                          title.id == identifier, title.type == feed.type else { return [] }
                    return [title]
                }
                if let manifest = feed.manifest, let catalog = feed.catalog {
                    return try await catalog.load(manifest, search: text)
                }
                guard let fallback = Addon.Catalog(["type": feed.type, "id": "top"]) else { return nil }
                return try await fallback.load(API.cinema.appendingPathComponent("manifest.json"), search: text)
            } catch AccountFailure.http(404) where identifier != nil { return [] }
            catch { return nil }
        }, receive: { feed, titles in
            guard submitted == text, text == searchText,
                  let index = rows.firstIndex(where: { $0.id == feed.id }) else { return }
            rows[index].titles = titles ?? []
            rows[index].failed = titles == nil
            rows[index].loading = false
        })
    }

    private static let fallbackFeeds: [SearchFeed] = [
        SearchFeed(id: "builtin.movie", label: "Cinemeta - Movies", manifest: nil, type: "movie"),
        SearchFeed(id: "builtin.series", label: "Cinemeta - Series", manifest: nil, type: "series"),
    ]

    private func loadSuggestions() async {
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled { suggestions = DemoCatalog.titles; return }
        #endif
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
