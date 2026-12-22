import SwiftUI

/// Ask for a trailer only when a card enters the lazy stack. The existing player
/// owns playback, so leaving its presentation tears down the web player.
struct ClipsFeed: View {
    @EnvironmentObject private var profile: Profile
    @State private var titles = [Title]()
    @State private var loading = true
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                if loading {
                    ProgressView().tint(NetflixTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if titles.isEmpty {
                    VStack(spacing: 18) {
                        Text("No previews available").font(.headline)
                        Button("Try Again") { attempt += 1 }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let feed = ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(titles) { title in
                                ClipCard(title: title)
                                    .frame(width: bounds.size.width, height: bounds.size.height)
                            }
                        }
                    }
                    if #available(iOS 17, *) { feed.scrollTargetBehavior(.paging) }
                    else { feed }
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationDestination(for: Title.self) { Detail(title: $0) }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: attempt) { if titles.isEmpty { await load() } }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        if DemoCatalog.enabled { titles = DemoCatalog.titles; return }
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var candidates = [Title]()
        for kind in ["movie", "series"] {
            let addon = profile.installed.first { addon in
                addon.manifest != nil && addon.catalogs.contains {
                    $0.type == kind && $0.canBrowse && $0.defaultGenre == nil
                }
            }
            let catalog = addon?.catalogs.first { $0.type == kind && $0.canBrowse && $0.defaultGenre == nil }
            guard let target = catalog ?? Addon.Catalog(["type": kind, "id": "top", "name": "Popular"]) else { continue }
            let request = CatalogRequest(manifest: addon?.manifest ?? fallback, catalog: target)
            let items = try? await StremioServices.client.titles(request)
            guard !Task.isCancelled else { return }
            candidates.append(contentsOf: (items ?? []).prefix(10))
        }
        var seen = Set<String>()
        titles = candidates.filter { seen.insert($0.id).inserted }
    }
}

private struct ClipCard: View {
    let title: Title
    @EnvironmentObject private var profile: Profile
    @State private var trailer: String?
    @State private var playing = false
    @State private var caption = ""
    @State private var tags = ""
    @State private var loaded = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.overlay {
                PosterTile(url: title.poster, name: title.name)
                    .aspectRatio(2.0 / 3, contentMode: .fill)
            }.clipped().accessibilityHidden(true)
            LinearGradient(colors: [.black.opacity(0.4), .clear, .black.opacity(0.9), .black],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(title.name).font(.title.bold()).lineLimit(2)
                if !tags.isEmpty { Text(tags).font(.caption.weight(.semibold)).lineLimit(1) }
                if !caption.isEmpty { Text(caption).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                HStack(spacing: 12) {
                    if trailer != nil {
                        Button { playing = true } label: {
                            Label("Trailer", systemImage: "play.fill").padding(.horizontal, 18).frame(height: 44)
                                .background(.white, in: Capsule()).foregroundColor(.black)
                        }
                    } else if !loaded { ProgressView().tint(NetflixTheme.accent) }
                    NavigationLink(value: title) {
                        Label("Details", systemImage: "info.circle").padding(.horizontal, 16).frame(height: 44)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                    if let trailer, let url = URL(string: "https://www.youtube.com/watch?v=" + trailer) {
                        Spacer()
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                            .accessibilityLabel("Share trailer")
                    }
                }.buttonStyle(.plain).font(.subheadline.bold())
            }.padding(20)
        }
        .fullScreenCover(isPresented: $playing) {
            if let trailer { TrailerPlayer(youtubeID: trailer) }
        }
        .task(id: title.id) { if !loaded { await load() } }
    }

    private func load() async {
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var providers = profile.installed.filter { $0.supports("meta", title.type, title.id) }.compactMap(\.manifest)
        if title.id.hasPrefix("tt") && !providers.contains(fallback) { providers.append(fallback) }
        if DemoCatalog.enabled { providers = [DemoCatalog.manifest] }
        for provider in providers {
            guard let item = try? await StremioServices.client.metadata(title, manifest: provider) else { continue }
            guard !Task.isCancelled else { return }
            let certification = (item.raw["certification"] ?? item.raw["ageRating"]) as? String
            guard Parental.allows(certification: certification, genres: item.genres) else { break }
            caption = item.overview
            tags = item.genres.prefix(3).joined(separator: " • ")
            let streams = item.raw["trailerStreams"] as? [API.Object] ?? []
            let links = item.raw["trailers"] as? [API.Object] ?? []
            let sources = streams.compactMap { $0["ytId"] as? String } + links.compactMap { $0["source"] as? String }
            if let id = sources.compactMap({ TrailerPlayer.extractID($0) }).first {
                trailer = id
                break
            }
        }
        if !Task.isCancelled { loaded = true }
    }
}
