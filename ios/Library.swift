import SwiftUI

// Library tab modeled on the official Stremio Library layout: type filter, sort menu,
// poster grid or list with watch progress, search, local favorites, watched filters,
// pull-to-refresh, and a context menu (favorite, mark watched, remove).

fileprivate let libAccent = NetflixTheme.accent

fileprivate struct LibEntry: Identifiable {
    let title: Title
    let raw: API.Object
    let progress: Double      // 0...1
    let lastWatched: Date?
    let modified: Date?
    let timesWatched: Int
    let flagged: Bool
    var id: String { title.id }
    var watched: Bool { timesWatched > 0 || flagged }
}

fileprivate enum LibFilter: String, CaseIterable, Identifiable {
    case all = "All", inProgress = "In progress", favorites = "Favorites", watched = "Watched", unwatched = "Unwatched"
    var id: String { rawValue }
}

/// Local-only favorites (not synced to Stremio).
fileprivate enum LibFavorites {
    static let key = "library.favorites"
    static func load() -> Set<String> { Set(ViewerPrefs.current.stringArray(forKey: key) ?? []) }
    static func save(_ ids: Set<String>) { ViewerPrefs.current.set(Array(ids).sorted(), forKey: key) }
}

fileprivate enum LibSort: String, CaseIterable, Identifiable {
    case lastWatched = "Last watched", nameAZ = "Name A-Z", nameZA = "Name Z-A", watched = "Watched"
    var id: String { rawValue }
}

fileprivate enum LibStore {
    static func parseDate(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func number(_ any: Any?) -> Double {
        WatchValues.number(any)
    }

    @MainActor static func destination(_ profile: Profile) -> ViewerLibrary? { profile.viewerLibrary }

    static func fetch(_ key: ViewerLibrary) async throws -> [LibEntry] {
        let items = try await key.items()
        var seen = Set<String>()
        return items.compactMap { obj -> LibEntry? in
            guard obj["temp"] as? Bool != true, let title = Title(obj), seen.insert(title.id).inserted else { return nil }
            let state = obj["state"] as? API.Object ?? [:]
            let offset = number(state["timeOffset"]), duration = number(state["duration"])
            let progress = duration > 0 ? min(max(offset / duration, 0), 1) : 0
            return LibEntry(title: title, raw: obj, progress: progress,
                            lastWatched: parseDate(state["lastWatched"]),
                            modified: parseDate(obj["_mtime"]),
                            timesWatched: Int(number(state["timesWatched"])),
                            flagged: number(state["flaggedWatched"]) > 0)
        }
    }

    static func stamp() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    static func remove(_ entry: LibEntry, key: ViewerLibrary) async throws {
        try await key.mutate(LibraryMutation(id:entry.id,name:entry.title.name,type:entry.title.type,action:.membership(false)))
    }

    /// Same state fields Player.swift writes when it flags an item as watched.
    static func setWatched(_ entry: LibEntry, _ watched: Bool, key: ViewerLibrary) async throws {
        try await key.mutate(LibraryMutation(id:entry.id,name:entry.title.name,type:entry.title.type,action:.watched(watched)))
    }
}

struct LibraryView: View {
    @EnvironmentObject private var profile: Profile
    @State private var entries = [LibEntry]()
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var batch: Task<Void,Never>?
    @State private var batchMessage = ""
    @State private var type = "all"
    @AppStorage("library.order") private var sort = LibSort.lastWatched
    @State private var pendingRemoval: LibEntry?
    @State private var loading = false
    @State private var failed = false
    @State private var loadID = UUID()
    @State private var actionError = ""
    @State private var filter = LibFilter.all
    @State private var query = ""
    @State private var favorites = LibFavorites.load()
    @AppStorage("library.layout") private var layout = "grid"

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    private var types: [String] {
        ["all"] + Set(entries.map(\.title.type)).sorted()
    }

    private var typed: [LibEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter {
            (type == "all" || $0.title.type == type)
                && (q.isEmpty || $0.title.name.localizedCaseInsensitiveContains(q))
        }
    }

    private func matches(_ e: LibEntry, _ f: LibFilter) -> Bool {
        switch f {
        case .all: return true
        case .inProgress: return e.progress > 0 && e.progress < 1
        case .favorites: return favorites.contains(e.id)
        case .watched: return e.watched
        case .unwatched: return !e.watched
        }
    }

    private func shown(_ scoped: [LibEntry]) -> [LibEntry] {
        let filtered = scoped.filter { matches($0, filter) }
        switch sort {
        case .lastWatched:
            return filtered.sorted {
                ($0.lastWatched ?? $0.modified ?? .distantPast) > ($1.lastWatched ?? $1.modified ?? .distantPast)
            }
        case .nameAZ:
            return filtered.sorted { $0.title.name.localizedCaseInsensitiveCompare($1.title.name) == .orderedAscending }
        case .nameZA:
            return filtered.sorted { $0.title.name.localizedCaseInsensitiveCompare($1.title.name) == .orderedDescending }
        case .watched:
            return filtered.sorted { ($0.timesWatched, $0.progress) > ($1.timesWatched, $1.progress) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if profile.viewerLibrary == nil { signedOut } else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Library")
            .toolbar {
                if profile.viewerLibrary != nil {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { layout = layout == "list" ? "grid" : "list" } label: {
                            Image(systemName: layout == "list" ? "square.grid.2x2" : "list.bullet")
                        }
                        .accessibilityLabel(layout == "list" ? "Show grid" : "Show list")
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        NavigationLink { CollectionsView() } label: {
                            Image(systemName: "rectangle.stack")
                        }.accessibilityLabel("Collections")
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button(selecting ? "Finish selection" : "Select titles") {
                                selecting.toggle()
                                selected.removeAll()
                                batchMessage = ""
                            }.disabled(batch != nil)
                            Picker("Sort", selection: $sort) {
                                ForEach(LibSort.allCases) { Text($0.rawValue).tag($0) }
                            }
                        } label: { Image(systemName: "arrow.up.arrow.down") }
                        .accessibilityLabel("Sort and select titles")
                    }
                }
            }
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .searchable(text: $query, prompt: "Search library")
            .newCollectionPrompt()
        }
        .tint(libAccent)
        .preferredColorScheme(.dark)
        .task(id: profile.signedIn) { await load() }
        .alert("Library update failed", isPresented: Binding(
            get: { !actionError.isEmpty }, set: { if !$0 { actionError = "" } }
        )) { Button("OK") { actionError = "" } } message: { Text(actionError) }
        .confirmationDialog("Remove from library?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: pendingRemoval) { entry in
            Button("Remove from library", role: .destructive) { Task { await remove(entry) } }
        } message: { entry in
            Text(entry.title.name)
        }
        .onDisappear { batch?.cancel() }
        .onChange(of: profile.library) { _ in Task { await load() } }
    }

    private var signedOut: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 48)).foregroundColor(.gray)
            Text("Your library is empty").font(.headline).foregroundColor(.white)
            Text("Sign in from Settings to sync your Stremio library.")
                .font(.subheadline).foregroundColor(.gray).multilineTextAlignment(.center)
        }
        .padding(32)
    }

    private var content: some View {
        let scoped = typed
        let visibleEntries = shown(scoped)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(types, id: \.self) { t in
                            Button { type = t } label: {
                                Text("\(label(t)) \(count(t))").font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .foregroundColor(type == t ? .white : .gray)
                                    .background(Capsule().fill(type == t ? libAccent : Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain).frame(minHeight: 44)
                            .accessibilityAddTraits(type == t ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LibFilter.allCases) { f in
                            Button { filter = f } label: {
                                Text("\(f.rawValue) \(scoped.filter { matches($0, f) }.count)")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .foregroundColor(.white)
                                    .background(Capsule().fill(filter == f ? libAccent : Color.white.opacity(0.1)))
                            }
                            .buttonStyle(.plain).frame(minHeight: 44)
                            .accessibilityAddTraits(filter == f ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal)
                }
                if selecting {
                    HStack {
                        Text("\(selected.count) selected")
                        Spacer()
                        if batch != nil {
                            Button("Stop remaining") { batch?.cancel() }
                        } else {
                            Button("Watched") { beginBatch(true) }.disabled(selected.isEmpty)
                            Button("Unwatched") { beginBatch(false) }.disabled(selected.isEmpty)
                            Button("Done") { selecting = false; selected.removeAll() }
                        }
                    }.font(.footnote).padding(.horizontal)
                }
                if !batchMessage.isEmpty { Text(batchMessage).font(.footnote).padding(.horizontal) }
                if failed && !loading {
                    HStack {
                        Text(entries.isEmpty ? "Couldn’t load your library." : "Showing saved titles. Progress may be out of date.")
                            .font(.subheadline).foregroundColor(.white)
                        Spacer()
                        Button("Retry") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }.padding().background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal)
                }
                if visibleEntries.isEmpty {
                    libraryPlaceholder
                } else if layout == "list" {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleEntries) { entry in
                            selectionLink(entry) { listRow(entry) }
                                .buttonStyle(.plain)
                                .contextMenu { menu(entry) }
                        }
                    }
                    .padding(.horizontal)
                } else {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(visibleEntries) { entry in
                            selectionLink(entry) { poster(entry) }
                                .buttonStyle(.plain)
                                .contextMenu { menu(entry) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical, 8)
        }
        .refreshable { await profile.refresh(); await load() }
    }

    private var libraryPlaceholder: some View {
        VStack(spacing: 14) {
            if loading {
                ProgressView("Loading library…").tint(libAccent)
            } else if !entries.isEmpty {
                Image(systemName: "magnifyingglass").font(.largeTitle)
                Text("No matching titles").font(.headline)
                Button("Clear filters") {
                    query = ""
                    type = "all"
                    filter = .all
                }.buttonStyle(.borderedProminent)
            } else if !failed {
                Image(systemName: "books.vertical").font(.largeTitle)
                Text("Your library is empty").font(.headline)
                Text("Add a movie or series to see it here.").foregroundColor(.gray)
            }
        }.frame(maxWidth: .infinity).padding(.top, 52)
    }

    @ViewBuilder private func selectionLink<Content: View>(_ entry: LibEntry, @ViewBuilder label: @escaping () -> Content) -> some View {
        if selecting {
            Button {
                if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
            } label: {
                label().overlay(alignment:.topTrailing) {
                    Image(systemName:selected.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                        .padding(6).background(.black,in:Circle())
                }
            }.disabled(batch != nil || entry.raw.isEmpty)
        } else { TitleLink(title:entry.title) { label() } }
    }

    private func beginBatch(_ watched: Bool) {
        guard batch == nil, let key = profile.viewerLibrary else { return }
        let targets = entries.filter { selected.contains($0.id) }
        batch = Task { @MainActor in
            var completed = 0
            for target in targets {
                if Task.isCancelled { break }
                let transaction = Task { try await LibStore.setWatched(target,watched,key:key) }
                do { try await transaction.value } catch { break }
                completed += 1
                selected.remove(target.id)
            }
            batchMessage = "\(completed) of \(targets.count) confirmed."
            batch = nil
            Task { await load() }
        }
    }

    @ViewBuilder private func menu(_ entry: LibEntry) -> some View {
        let fav = favorites.contains(entry.id)
        Button { toggleFavorite(entry) } label: {
            Label(fav ? "Unfavorite" : "Favorite", systemImage: fav ? "star.slash" : "star")
        }
        AddToCollectionMenu(title: entry.title)
        if !entry.raw.isEmpty {
            Button { Task { await setWatched(entry, !entry.watched) } } label: {
                Label(entry.watched ? "Mark as Unwatched" : "Mark as Watched",
                      systemImage: entry.watched ? "eye.slash" : "checkmark.circle")
            }
        }
        if !entry.raw.isEmpty {
            Button(role: .destructive) {
                pendingRemoval = entry
            } label: { Label("Remove from library", systemImage: "trash") }
        }
    }

    private func listRow(_ entry: LibEntry) -> some View {
        HStack(spacing: 12) {
            Color.white.opacity(0.06)
                .frame(width: 56, height: 84)
                .overlay(
                    CachedArtwork(url: entry.title.poster, name: entry.title.name, slot: .poster)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.title.name).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                    if favorites.contains(entry.id) {
                        Image(systemName: "star.fill").font(.caption2).foregroundColor(libAccent)
                    }
                }
                Text(label(entry.title.type)).font(.caption).foregroundColor(.gray)
                if entry.progress > 0.01 {
                    ProgressView(value: entry.progress).tint(libAccent)
                }
            }
            Spacer()
            if entry.watched {
                Image(systemName: "checkmark.circle.fill").foregroundColor(libAccent)
            }
        }
        .contentShape(Rectangle())
    }

    private func poster(_ entry: LibEntry) -> some View {
        PosterTile(url: entry.title.poster, name: entry.title.name)
                .overlay(alignment: .bottom) {
                    if entry.progress > 0.01 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.25))
                                Rectangle().fill(libAccent).frame(width: geo.size.width * entry.progress)
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) {
                        if favorites.contains(entry.id) { Image(systemName: "star.fill") }
                        if entry.watched { Image(systemName: "checkmark.circle.fill") }
                    }
                    .font(.caption).foregroundColor(.white)
                    .padding(5)
                    .shadow(radius: 2)
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private func count(_ t: String) -> Int {
        t == "all" ? entries.count : entries.filter { $0.title.type == t }.count
    }

    private func toggleFavorite(_ entry: LibEntry) {
        if favorites.contains(entry.id) { favorites.remove(entry.id) } else { favorites.insert(entry.id) }
        LibFavorites.save(favorites)
    }

    private func label(_ t: String) -> String {
        switch t {
        case "all": return "All"
        case "movie": return "Movies"
        case "series": return "Series"
        default: return t.capitalized
        }
    }

    @MainActor private func load() async {
        let request = UUID()
        loadID = request
        guard let key = LibStore.destination(profile) else {
            loading = false
            failed = false
            selected.removeAll()
            entries = []
            return
        }
        loading = true
        defer { if request == loadID { loading = false } }
        do {
            let fresh = try await LibStore.fetch(key)
            guard request == loadID, !Task.isCancelled else { return }
            selected.formIntersection(fresh.map { $0.id })
            entries = fresh
            failed = false
            if type != "all" && !fresh.contains(where: { $0.title.type == type }) { type = "all" }
        } catch {
            guard request == loadID, !Task.isCancelled else { return }
            // Fall back to the basic list Profile already has (no progress info).
            if entries.isEmpty {
                entries = profile.library.map {
                    LibEntry(title: $0, raw: [:], progress: 0, lastWatched: nil, modified: nil, timesWatched: 0, flagged: false)
                }
            }
            failed = true
        }
    }

    @MainActor private func setWatched(_ entry: LibEntry, _ watched: Bool) async {
        guard let key = LibStore.destination(profile), !entry.raw.isEmpty else { return }
        do {
            try await LibStore.setWatched(entry, watched, key: key)
            await load()
        } catch {
            actionError = "Couldn’t confirm the watch status. Refresh your library and try again."
        }
    }

    @MainActor private func remove(_ entry: LibEntry) async {
        guard let key = LibStore.destination(profile), !entry.raw.isEmpty else { return }
        do {
            try await LibStore.remove(entry, key: key)
            loadID = UUID()
            loading = false
            selected.remove(entry.id)
            entries.removeAll { $0.id == entry.id }
            if type != "all" && !entries.contains(where: { $0.title.type == type }) { type = "all" }
            await profile.refresh()
        } catch {
            actionError = "Couldn’t confirm removal. Refresh your library and try again."
        }
    }
}
