import SwiftUI

// Library tab modeled on the official Stremio Library layout: type filter, sort menu,
// poster grid with watch progress, pull-to-refresh, and remove-from-library.

fileprivate let libAccent = Color(red:0.98, green:0.16, blue:0.24)

fileprivate struct LibEntry: Identifiable {
    let title: Title
    let raw: API.Object
    let progress: Double      // 0...1
    let lastWatched: Date?
    let modified: Date?
    let timesWatched: Int
    var id: String { title.id }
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
        if let n = any as? NSNumber { return n.doubleValue }
        return 0
    }

    @MainActor static func authKey(_ profile: Profile) -> String? { profile.authKey }

    static func fetch(_ key: String) async throws -> [LibEntry] {
        let items = try await API.account("datastoreGet",
            ["authKey":key, "collection":"libraryItem", "ids":[], "all":true]) as? [API.Object] ?? []
        return items.compactMap { obj -> LibEntry? in
            guard let title = Title(obj) else { return nil }
            let state = obj["state"] as? API.Object ?? [:]
            let offset = number(state["timeOffset"]), duration = number(state["duration"])
            let progress = duration > 0 ? min(max(offset / duration, 0), 1) : 0
            return LibEntry(title: title, raw: obj, progress: progress,
                            lastWatched: parseDate(state["lastWatched"]),
                            modified: parseDate(obj["_mtime"]),
                            timesWatched: Int(number(state["timesWatched"])))
        }
    }

    static func remove(_ entry: LibEntry, key: String) async throws {
        var item = entry.raw
        item["removed"] = true
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        item["_mtime"] = f.string(from: Date())
        _ = try await API.account("datastorePut",
            ["authKey":key, "collection":"libraryItem", "changes":[item]])
    }
}

struct LibraryView: View {
    @EnvironmentObject private var profile: Profile
    @State private var entries = [LibEntry]()
    @State private var type = "all"
    @State private var sort = LibSort.lastWatched
    @State private var loading = false
    @State private var failed = false

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    private var types: [String] {
        ["all"] + Set(entries.map(\.title.type)).sorted()
    }

    private var shown: [LibEntry] {
        let filtered = entries.filter { type == "all" || $0.title.type == type }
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
                if !profile.signedIn { signedOut } else { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Library")
            .toolbar {
                if profile.signedIn {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Picker("Sort", selection: $sort) {
                                ForEach(LibSort.allCases) { Text($0.rawValue).tag($0) }
                            }
                        } label: { Image(systemName: "arrow.up.arrow.down") }
                    }
                }
            }
            .navigationDestination(for: Title.self) { Detail(title: $0) }
        }
        .tint(libAccent)
        .preferredColorScheme(.dark)
        .task(id: profile.signedIn) { await load() }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(types, id: \.self) { t in
                            Button { type = t } label: {
                                Text(label(t)).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .foregroundColor(type == t ? .white : .gray)
                                    .background(Capsule().fill(type == t ? libAccent : Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
                if shown.isEmpty {
                    Text(loading ? "Loading…" : failed ? "Couldn’t load your library. Pull to retry." : "Nothing here yet.")
                        .foregroundColor(.gray).frame(maxWidth: .infinity).padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(shown) { entry in
                            NavigationLink(value: entry.title) { poster(entry) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        Task { await remove(entry) }
                                    } label: { Label("Remove from library", systemImage: "trash") }
                                }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical, 8)
        }
        .refreshable { await profile.refresh(); await load() }
    }

    private func poster(_ entry: LibEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.white.opacity(0.06)
                .aspectRatio(2/3, contentMode: .fit)
                .overlay(
                    AsyncImage(url: entry.title.poster) { $0.resizable().scaledToFill() } placeholder: {
                        Image(systemName: "film").foregroundColor(.gray)
                    }
                )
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
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(entry.title.name).font(.caption).foregroundColor(.white).lineLimit(1)
        }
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
        guard profile.signedIn, let key = LibStore.authKey(profile) else {
            entries = []
            return
        }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await LibStore.fetch(key)
            entries = fresh
            failed = false
            if type != "all" && !fresh.contains(where: { $0.title.type == type }) { type = "all" }
        } catch {
            // Fall back to the basic list Profile already has (no progress info).
            if entries.isEmpty {
                entries = profile.library.map {
                    LibEntry(title: $0, raw: [:], progress: 0, lastWatched: nil, modified: nil, timesWatched: 0)
                }
            }
            failed = entries.isEmpty
        }
    }

    @MainActor private func remove(_ entry: LibEntry) async {
        guard let key = LibStore.authKey(profile), !entry.raw.isEmpty else { return }
        do {
            try await LibStore.remove(entry, key: key)
            entries.removeAll { $0.id == entry.id }
            await profile.refresh()
        } catch {
            failed = entries.isEmpty
        }
    }
}
