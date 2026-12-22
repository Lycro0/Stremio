import SwiftUI
import Combine

private let detailAccent = Color(red: 207.0/255, green: 16.0/255, blue: 43.0/255)

/// Extra metadata for the detail screen (hero, facts, cast, trailer, episode art).
private struct DetailMeta {
    var background: URL?
    var poster: URL?
    var logo: URL?
    var description = ""
    var releaseInfo = ""
    var runtime = ""
    var rating = ""
    var genres = [String]()
    var cast = [String]()
    /// Character names keyed by actor, when the add-on provides them (e.g. TMDB `credits_cast`).
    var characters = [String: String]()
    var directors = [String]()
    var writers = [String]()
    var certification = ""
    var released = ""
    var trailer: URL?
    var trailerID: String?
    var videos = [String: DetailVideo]()

    init() {}

    init(_ meta: API.Object) {
        func url(_ key: String) -> URL? {
            guard let raw = meta[key] as? String, let value = URL(string: raw), value.scheme == "https" else { return nil }
            return value
        }
        func text(_ key: String) -> String {
            if let value = meta[key] as? String { return value }
            if let value = meta[key] as? NSNumber { return value.stringValue }
            return ""
        }
        background = url("background")
        poster = url("poster")
        logo = url("logo")
        description = text("description")
        releaseInfo = text("releaseInfo")
        if releaseInfo.isEmpty, let year = meta["year"] { releaseInfo = "\(year)" }
        runtime = text("runtime")
        rating = text("imdbRating")
        genres = meta["genres"] as? [String] ?? meta["genre"] as? [String] ?? []
        cast = meta["cast"] as? [String] ?? []
        let links = meta["links"] as? [API.Object] ?? []
        if genres.isEmpty {
            genres = links.filter { ($0["category"] as? String) == "Genres" }.compactMap { $0["name"] as? String }
        }
        if cast.isEmpty {
            cast = links.filter { ($0["category"] as? String) == "Cast" }.compactMap { $0["name"] as? String }
        }
        for credit in meta["credits_cast"] as? [API.Object] ?? [] {
            guard let name = credit["name"] as? String, !name.isEmpty else { continue }
            if !cast.contains(name) { cast.append(name) }
            if let role = credit["character"] as? String, !role.isEmpty { characters[name] = role }
        }
        func people(_ key: String, _ category: String) -> [String] {
            if let list = meta[key] as? [String], !list.isEmpty { return list }
            if let single = meta[key] as? String, !single.isEmpty {
                return single.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            return links.filter { ($0["category"] as? String)?.lowercased() == category }.compactMap { $0["name"] as? String }
        }
        directors = people("director", "directors")
        writers = people("writer", "writers")
        certification = text("certification")
        if certification.isEmpty { certification = text("ageRating") }
        released = (meta["released"] as? String).map { String($0.prefix(10)) } ?? ""
        let ytID = (meta["trailerStreams"] as? [API.Object])?.compactMap { $0["ytId"] as? String }.first
            ?? (meta["trailers"] as? [API.Object])?.compactMap { $0["source"] as? String }.first
        if let ytID, let clean = TrailerPlayer.extractID(ytID) {
            trailerID = clean
            trailer = URL(string: "https://www.youtube.com/watch?v=" + clean)
        }
        for item in meta["videos"] as? [API.Object] ?? [] {
            guard let id = item["id"] as? String else { continue }
            var thumb: URL?
            if let raw = item["thumbnail"] as? String, let value = URL(string: raw), value.scheme == "https" { thumb = value }
            let released = (item["released"] as? String).map { String($0.prefix(10)) } ?? ""
            let name = (item["name"] as? String ?? item["title"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            videos[id] = DetailVideo(thumbnail: thumb, title: name, overview: item["overview"] as? String ?? item["description"] as? String ?? "",
                                     released: released)
        }
    }
}

private struct DetailVideo {
    let thumbnail: URL?
    let title: String
    let overview: String
    let released: String
}

/// AsyncImage that walks a list of URLs, moving to the next one when a load fails.
private struct FallbackImage: View {
    let urls: [URL]
    @State private var index = 0

    var body: some View {
        if index < urls.count {
            AsyncImage(url: urls[index]) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: placeholder.onAppear { index += 1 }
                default: placeholder
                }
            }
            .id(urls[index])
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(white: 0.08)
            Image(systemName: "film").foregroundColor(.white.opacity(0.25))
        }
    }
}

private struct DetailTrailer: Identifiable {
    let id: String
}

private struct DetailStreamGroup: Identifiable {
    let order: Int
    let addon: String
    let sources: [Source]
    var id: Int { order }
}

private enum DetailProgress {
    static func watched(_ id: String) -> Bool { ViewerPrefs.current.bool(forKey: "watched." + id) }
    static func setWatched(_ id: String, _ value: Bool) {
        ViewerPrefs.current.set(value, forKey: "watched." + id)
        if value { ViewerPrefs.current.removeObject(forKey: "resume." + id) }
    }
    /// 0...1 when partially watched, nil otherwise.
    static func fraction(_ id: String) -> Double? {
        let position = ViewerPrefs.current.double(forKey: "resume." + id)
        let duration = ViewerPrefs.current.double(forKey: "duration." + id)
        guard position > 0, duration > 0 else { return nil }
        return min(max(position / duration, 0), 1)
    }
}

struct Detail: View {
    let title: Title
    var openSources = false
    @EnvironmentObject private var profile: Profile
    @Environment(\.openURL) private var openURL
    @State private var episodes = [Episode]()
    @State private var season = 1
    @State private var selected: Episode?
    @State private var streams = [Source]()
    @State private var groups = [DetailStreamGroup]()
    @State private var addonFilter: Int?
    @State private var playing: Source?
    @State private var finished: Source?
    @State private var preferred: Source?
    @State private var loading = true
    @State private var resolving = false
    @State private var failed = false
    @State private var meta = DetailMeta()
    @State private var progressTick = 0
    @State private var expandedDescription = false
    @State private var trailerItem: DetailTrailer?
    @AppStorage("player.autoNext") private var autoNext = true
    @ObservedObject private var downloads = DownloadManager.shared

    private var seasons: [Int] { Set(episodes.map(\.season)).sorted() }
    private var isSeries: Bool { title.type == "series" }
    @State private var updatingList = false
    @State private var listError = false
    private var inLibrary: Bool { profile.library.contains { $0.id == title.id } }
    private var shareURL: URL {
        URL(string: "https://web.stremio.com/#/detail/\(title.type)/\(title.id)") ?? URL(string: "https://www.stremio.com")!
    }

    /// True for placeholder names like "Episode 3", "Ep. 3", "E3" or an empty string.
    private static func isGenericName(_ name: String, number: Int) -> Bool {
        let lower = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.isEmpty || lower == "\(number)" { return true }
        for prefix in ["episode", "ep.", "ep", "e"] where lower.hasPrefix(prefix) {
            let rest = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty, rest.allSatisfy(\.isNumber) { return true }
        }
        return false
    }

    /// The real title of an episode (from meta.videos, then the episode list), or nil if only generic.
    private func episodeTitle(_ episode: Episode) -> String? {
        let candidates = [meta.videos[episode.id]?.title ?? "", episode.name].map(stripShowPrefix)
        return candidates.first { !$0.isEmpty && !Self.isGenericName($0, number: episode.number) && $0 != title.name }
    }

    /// Drops a leading "Show – " / "Show: " / "Show - " so the episode line never repeats the show name.
    private func stripShowPrefix(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let show = title.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !show.isEmpty, trimmed.count > show.count,
              trimmed.lowercased().hasPrefix(show.lowercased()) else { return trimmed }
        let rest = trimmed.dropFirst(show.count)
        for sep in [" – ", " — ", " - ", ": ", " : ", " | "] where rest.hasPrefix(sep) {
            let stripped = rest.dropFirst(sep.count).trimmingCharacters(in: .whitespaces)
            return stripped.isEmpty ? trimmed : stripped
        }
        return trimmed
    }

    /// The episode after the selected one in list order (what auto-next will play).
    private var nextEpisode: Episode? {
        guard isSeries, let current = selected,
              let index = episodes.firstIndex(where: { $0.id == current.id }),
              episodes.indices.contains(index + 1) else { return nil }
        return episodes[index + 1]
    }

    private var nextEpisodeTitle: String? {
        guard let next = nextEpisode else { return nil }
        if let real = episodeTitle(next) { return real }
        return next.season == 0 ? "Special \(next.number)" : "Episode \(next.number)"
    }

    /// Mirrors desktop `format_player_title`: "Show - Title (SxE)", specials show just their real title.
    private var presenceTitle: String {
        guard isSeries, let episode = selected else { return title.name }
        let real = episodeTitle(episode)
        if episode.season == 0 {
            return real.map { "\(title.name) - \($0)" } ?? "\(title.name) - Special \(episode.number)"
        }
        if let real { return "\(title.name) - \(real) (\(episode.season)x\(episode.number))" }
        return "\(title.name) (\(episode.season)x\(episode.number))"
    }

    private var selectedEpisodeTitle: String? {
        guard isSeries, let episode = selected else { return nil }
        return episodeTitle(episode) ?? (episode.season == 0 ? "Special \(episode.number)" : "Episode \(episode.number)")
    }

    private func thumbnailURLs(_ episode: Episode) -> [URL] {
        var urls = [URL]()
        if let thumb = meta.videos[episode.id]?.thumbnail { urls.append(thumb) }
        if title.id.hasPrefix("tt"), episode.season > 0,
           let hub = URL(string: "https://episodes.metahub.space/\(title.id)/\(episode.season)/\(episode.number)/w780.jpg") {
            urls.append(hub)
        }
        for fallback in [meta.background, meta.poster, title.poster] {
            if let fallback, !urls.contains(fallback) { urls.append(fallback) }
        }
        return urls
    }

    // Surface the next playable episode before the credits and cast.
    private var suggested: Episode? {
        if !isSeries { return episodes.first }
        let regular = episodes.filter { $0.season > 0 }
        let list = regular.isEmpty ? episodes : regular
        return list.last { !DetailProgress.watched($0.id) && DetailProgress.fraction($0.id) != nil }
            ?? list.first { !DetailProgress.watched($0.id) } ?? list.first
    }

    private func jumpButton(_ episode: Episode, _ proxy: ScrollViewProxy) -> some View {
        let progress = DetailProgress.fraction(episode.id)
        let prefix = progress != nil && !DetailProgress.watched(episode.id) ? "Resume" : "Choose stream"
        let label = isSeries ? "\(prefix) · S\(episode.season) E\(episode.number)" : prefix
        return Button {
            if isSeries { season = episode.season }
            select(episode)
            DispatchQueue.main.async {
                withAnimation { proxy.scrollTo("stream-target", anchor: .top) }
            }
        } label: {
            VStack(spacing: 0) {
                Label(label, systemImage: "play.fill")
                    .font(.headline).foregroundColor(.black)
                    .padding(.vertical, 13).frame(maxWidth: .infinity)
                if let progress {
                    GeometryReader { geo in
                        detailAccent.frame(width: geo.size.width * CGFloat(progress))
                    }.frame(height: 4).background(Color.gray)
                }
            }.background(.white, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 18) {
                    facts
                    if let episode = suggested { jumpButton(episode, proxy) }
                    actions
                    if !meta.description.isEmpty { descriptionView }
                    if !meta.cast.isEmpty { castView }
                    if !meta.directors.isEmpty || !meta.writers.isEmpty { creditsView }
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
        }
        .onChange(of: loading) { busy in
            guard openSources, !busy, let episode = suggested else { return }
            if isSeries { season = episode.season }
            select(episode)
            DispatchQueue.main.async { withAnimation { proxy.scrollTo("stream-target", anchor: .top) } }
        }
        }
        .background(Color.black.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ShareLink(item: shareURL, subject: Text(title.name)) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .tint(detailAccent)
        .task { if episodes.isEmpty { await load() } }
        .task { await loadMeta() }
        .task(id: (selected?.id ?? "") + profile.installed.map { $0.id.uuidString }.joined()) {
            guard let current = selected else { return }
            resolving = true
            streams = []
            groups = []
            let addons = profile.addons
            let type = title.type
            var collected = [DetailStreamGroup]()
            await withTaskGroup(of: (Int, [Source]).self) { group in
                for (index, addon) in addons.enumerated() {
                    group.addTask { (index, await API.sources([addon], type, current.id)) }
                }
                for await (index, found) in group where !found.isEmpty {
                    collected.append(DetailStreamGroup(order: index, addon: addons[index].name, sources: found))
                }
            }
            guard !Task.isCancelled, selected?.id == current.id else { return }
            collected.sort { $0.order < $1.order }
            collected = collected.map { DetailStreamGroup(order: $0.order, addon: $0.addon, sources: StreamRank.sorted($0.sources)) }
            let results = StreamRank.sorted(collected.flatMap(\.sources))
            groups = collected
            if let filter = addonFilter, !collected.contains(where: { $0.order == filter }) { addonFilter = nil }
            streams = results
            resolving = false
            if let previous = preferred {
                preferred = nil
                playing = results.first { $0.url.host == previous.url.host && $0.name == previous.name }
                    ?? results.first { $0.url.host == previous.url.host }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .oledPlayback)) { note in
            guard let snapshot = note.object as? PlaybackSnapshot, let id = snapshot.videoID else { return }
            if let duration = snapshot.duration, duration > 0 {
                ViewerPrefs.current.set(duration, forKey: "duration." + id)
                if snapshot.position / duration > 0.9 { DetailProgress.setWatched(id, true) }
            }
            if snapshot.phase == .stopped || snapshot.phase == .paused { progressTick += 1 }
        }
        .fullScreenCover(item: $playing, onDismiss: advance) { source in
            Cinema(source: source, videoID: selected?.id, mediaTitle: presenceTitle, mediaType: title.type,
                   showName: title.name, episodeTitle: selectedEpisodeTitle, poster: meta.poster ?? title.poster,
                   nextTitle: nextEpisodeTitle) {
                if let id = selected?.id { DetailProgress.setWatched(id, true) }
                finished = source
                playing = nil
            }
        }
        .onChange(of: playing?.id) { _ in progressTick += 1 }
        .fullScreenCover(item: $trailerItem) { item in TrailerPlayer(youtubeID: item.id) }
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: meta.background ?? title.poster) { image in
                image.resizable().scaledToFill()
            } placeholder: { Color(white: 0.06) }
            .frame(height: 380)
            .frame(maxWidth: .infinity)
            .clipped()
            LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.75), .black],
                           startPoint: .top, endPoint: .bottom)
            Group {
                if let logo = meta.logo {
                    AsyncImage(url: logo) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { titleText }
                    .frame(maxWidth: 260, maxHeight: 100, alignment: .bottomLeading)
                } else {
                    titleText
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(height: 380)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.name)
    }

    private var titleText: some View {
        Text(title.name).font(.largeTitle.bold()).foregroundColor(.white).lineLimit(3)
            .shadow(color: .black.opacity(0.6), radius: 6)
    }

    // MARK: Facts / actions

    private var facts: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if !meta.releaseInfo.isEmpty { Text(meta.releaseInfo) }
                if !meta.runtime.isEmpty { Text(meta.runtime) }
                if !meta.certification.isEmpty {
                    Text(meta.certification).font(.caption.weight(.bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.6), lineWidth: 1))
                }
                if !meta.rating.isEmpty {
                    HStack(spacing: 4) {
                        Text("IMDb").font(.caption2.weight(.heavy)).foregroundColor(.black)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 3))
                        Text(meta.rating)
                    }
                }
                if meta.releaseInfo.isEmpty && meta.runtime.isEmpty && meta.rating.isEmpty {
                    Text(isSeries ? "Series" : "Movie")
                }
            }
            .font(.subheadline.weight(.semibold)).foregroundColor(.white.opacity(0.85))
            if let date = formattedRelease {
                Text("Released \(date)").font(.footnote).foregroundColor(.white.opacity(0.55))
            }
            if !meta.genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(meta.genres.prefix(6), id: \.self) { genre in
                            Text(genre).font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                        }
                    }
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(action: toggleLibrary) {
                Label(inLibrary ? "In My List" : "My List",
                      systemImage: inLibrary ? "checkmark" : "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .foregroundColor(.white)
                    .background(inLibrary ? Color(white: 0.14) : detailAccent, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(updatingList)
            .alert(profile.viewerLibrary == nil ? "Sign in to save titles" : "Couldn’t update My List", isPresented: $listError) {
                Button("OK") {}
            }
            if let trailer = meta.trailer {
                Button {
                    if let id = meta.trailerID { trailerItem = DetailTrailer(id: id) } else { openURL(trailer) }
                } label: {
                    Label("Trailer", systemImage: "play.rectangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 12).padding(.horizontal, 16)
                        .foregroundColor(.white)
                        .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            ShareLink(item: shareURL, subject: Text(title.name)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .padding(12).foregroundColor(.white)
                    .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityLabel("Share")
        }
        .buttonStyle(.plain)
    }

    private var descriptionView: some View {
        Text(meta.description)
            .font(.callout).foregroundColor(.white.opacity(0.8))
            .lineLimit(expandedDescription ? nil : 4)
            .onTapGesture { withAnimation { expandedDescription.toggle() } }
    }

    private var castView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cast").font(.headline).foregroundColor(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(meta.cast.prefix(15), id: \.self) { name in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.footnote.weight(.semibold)).foregroundColor(.white.opacity(0.9))
                            if let role = meta.characters[name] {
                                Text(role).font(.caption2).foregroundColor(.white.opacity(0.5))
                            }
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private var creditsView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !meta.directors.isEmpty { creditLine(meta.directors.count > 1 ? "Directors" : "Director", meta.directors) }
            if !meta.writers.isEmpty { creditLine(meta.writers.count > 1 ? "Writers" : "Writer", meta.writers) }
        }
    }

    private func creditLine(_ label: String, _ names: [String]) -> some View {
        (Text(label + "  ").foregroundColor(.white.opacity(0.5)) +
         Text(names.prefix(4).joined(separator: ", ")).foregroundColor(.white.opacity(0.85)))
            .font(.footnote)
    }

    /// meta.released ("2024-05-17") as a medium date, nil if absent or unparsable.
    private var formattedRelease: String? {
        guard !meta.released.isEmpty, !isSeries else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: meta.released) else { return nil }
        let out = DateFormatter()
        out.dateStyle = .medium
        return out.string(from: date)
    }

    // MARK: Episodes / streams

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
        } else if failed {
            Button("Couldn’t load episodes. Retry") { Task { await load() } }
                .frame(maxWidth: .infinity).padding(.vertical, 16)
        } else if episodes.isEmpty {
            Text("No episodes available.").foregroundStyle(.secondary)
        } else if isSeries {
            seasonBar
            let _ = progressTick
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(episodes.filter { $0.season == season }) { episode in
                    episodeRow(episode)
                    if selected?.id == episode.id { streamSection.id("stream-target") }
                }
            }
        } else if selected != nil {
            Text("Streams").font(.title3.bold()).foregroundColor(.white).id("stream-target")
            streamSection
        }
    }

    private var seasonBar: some View {
        HStack {
            Menu {
                Picker("Season", selection: $season) {
                    ForEach(seasons, id: \.self) { value in
                        Text(value == 0 ? "Specials" : "Season \(value)").tag(value)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(season == 0 ? "Specials" : "Season \(season)").font(.headline)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color(white: 0.12), in: Capsule())
            }
            .onChange(of: season) { newSeason in
                if selected?.season != newSeason { select(nil) }
            }
            Spacer()
            let inSeason = episodes.filter { $0.season == season }
            let allWatched = !inSeason.isEmpty && inSeason.allSatisfy { DetailProgress.watched($0.id) }
            Menu {
                Button {
                    for episode in inSeason { DetailProgress.setWatched(episode.id, !allWatched) }
                    progressTick += 1
                } label: {
                    Label(allWatched ? "Mark season unwatched" : "Mark season watched",
                          systemImage: allWatched ? "eye.slash" : "eye")
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).foregroundColor(.white.opacity(0.8))
            }
            .accessibilityLabel("Season options")
            Toggle("Play next", isOn: $autoNext).fixedSize().font(.footnote).foregroundColor(.white.opacity(0.7))
        }
    }

    private func episodeRow(_ episode: Episode) -> some View {
        let info = meta.videos[episode.id]
        let watched = DetailProgress.watched(episode.id)
        let fraction = DetailProgress.fraction(episode.id)
        let isSelected = selected?.id == episode.id
        return Button { select(episode) } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    let urls = thumbnailURLs(episode)
                    FallbackImage(urls: urls).id(urls)
                        .frame(width: 128, height: 72).clipped()
                    if watched {
                        Image(systemName: "checkmark.circle.fill").font(.callout)
                            .foregroundStyle(.white, detailAccent)
                            .padding(5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                    if let fraction, !watched {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.25))
                                Rectangle().fill(detailAccent).frame(width: geo.size.width * fraction)
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(episode.number). \(episodeTitle(episode) ?? "Episode \(episode.number)")")
                        .font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(2)
                    if let released = info?.released, !released.isEmpty {
                        Text(released).font(.caption).foregroundColor(.white.opacity(0.5))
                    }
                    if let overview = info?.overview, !overview.isEmpty {
                        Text(overview).font(.caption).foregroundColor(.white.opacity(0.6)).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "chevron.down" : "play.circle")
                    .foregroundColor(isSelected ? detailAccent : .white.opacity(0.6))
                    .padding(.top, 4)
            }
            .padding(8)
            .background(isSelected ? Color(white: 0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                DetailProgress.setWatched(episode.id, !watched)
                progressTick += 1
            } label: {
                Label(watched ? "Mark as unwatched" : "Mark as watched", systemImage: watched ? "eye.slash" : "eye")
            }
        }
    }

    @ViewBuilder private var streamSection: some View {
        if !profile.signedIn {
            Text("Sign in from Account to use your stream add-ons.")
                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
        } else if resolving {
            ProgressView("Finding streams…").frame(maxWidth: .infinity).padding(.vertical, 16)
        } else if streams.isEmpty {
            Text("No direct HTTPS streams found. Try another episode or refresh your add-ons in Account.")
                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let local = selected.flatMap({ downloads.localURL(for: $0.id) }) {
                    Button { playing = Source(name: "Downloaded", url: local) } label: {
                        Label("Play downloaded", systemImage: "arrow.down.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .foregroundColor(.white)
                            .background(detailAccent, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                if groups.count > 1 { addonChips }
                ForEach(groups.filter { addonFilter == nil || $0.order == addonFilter }) { group in
                    Text(group.addon.uppercased())
                        .font(.caption.weight(.bold)).foregroundColor(.white.opacity(0.5))
                        .padding(.top, 4)
                    ForEach(group.sources) { source in streamRow(source, addon: group.addon) }
                }
            }
        }
    }

    private var addonChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", active: addonFilter == nil) { addonFilter = nil }
                ForEach(groups) { group in
                    chip(group.addon, active: addonFilter == group.order) { addonFilter = group.order }
                }
            }
        }
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.footnote.weight(.semibold)).lineLimit(1)
                .foregroundColor(active ? .black : .white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(active ? Color.white : Color(white: 0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func streamRow(_ source: Source, addon: String) -> some View {
        let parts = source.name.components(separatedBy: " · ")
        let name = parts.first ?? source.name
        let detail = parts.dropFirst().joined(separator: " · ")
        let badges = Self.badges(source.name)
        let stats = Self.stats(source.name)
        return HStack(alignment: .top, spacing: 8) {
        Button { playing = source } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(name)
                    .font(.footnote.weight(.bold)).foregroundColor(.white)
                    .multilineTextAlignment(.leading).lineLimit(3)
                    .frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    if !detail.isEmpty {
                        Text(detail).font(.caption).foregroundColor(.white.opacity(0.7))
                            .multilineTextAlignment(.leading).lineLimit(4)
                    }
                    if !stats.isEmpty {
                        Text(stats.joined(separator: "  ")).font(.caption2.weight(.semibold))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    if !badges.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(badges, id: \.self) { badge in
                                Text(badge).font(.caption2.weight(.heavy))
                                    .foregroundColor(badge == "4K" ? .black : .white)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(badge == "4K" ? Color.white : Color(white: 0.2),
                                                in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").font(.callout).foregroundColor(detailAccent).padding(.top, 2)
            }
            .padding(12)
            .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(detail), from \(addon)")
            if ["http", "https"].contains(source.url.scheme?.lowercased() ?? "") { downloadButton(source) }
        }
    }

    @ViewBuilder private func downloadButton(_ source: Source) -> some View {
        if let episode = selected {
            let state = downloads.state(for: episode.id)
            Button {
                downloads.download(url: source.url, id: episode.id, title: presenceTitle, poster: meta.poster ?? title.poster)
            } label: {
                Group {
                    switch state {
                    case .downloading(let progress):
                        ProgressView(value: progress).progressViewStyle(.circular).tint(detailAccent)
                    case .done:
                        Image(systemName: "checkmark.circle.fill").foregroundColor(detailAccent)
                    case .failed:
                        Image(systemName: "exclamationmark.arrow.circlepath").foregroundColor(.orange)
                    case .none:
                        Image(systemName: "arrow.down.circle").foregroundColor(.white.opacity(0.8))
                    }
                }
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled({ () -> Bool in if case .downloading = state { return true }; if case .done = state { return true }; return false }())
            .accessibilityLabel("Download")
        }
    }

    /// Size ("1.4 GB") and seeders ("👤 120" / "Seeders: 120") parsed from the stream description.
    private static func stats(_ text: String) -> [String] {
        var result = [String]()
        let ns = text as NSString
        if let regex = try? NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s?(GB|MB|GiB|MiB)\b"#, options: .caseInsensitive),
           let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            result.append(ns.substring(with: match.range).uppercased())
        }
        if let regex = try? NSRegularExpression(pattern: #"(?:👤|seeders?:?|seeds?:?)\s?(\d+)"#, options: .caseInsensitive),
           let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            result.append("👤 " + ns.substring(with: match.range(at: 1)))
        }
        return result
    }

    private static func badges(_ text: String) -> [String] {
        let upper = text.uppercased()
        var result = [String]()
        if upper.contains("2160") || upper.contains("4K") || upper.contains("UHD") { result.append("4K") }
        else if upper.contains("1080") { result.append("1080p") }
        else if upper.contains("720") { result.append("720p") }
        else if upper.contains("480") { result.append("480p") }
        if upper.contains("DOLBY VISION") || upper.contains(" DV ") || upper.contains("DOVI") { result.append("DV") }
        if upper.contains("HDR") { result.append("HDR") }
        if upper.contains("HEVC") || upper.contains("X265") || upper.contains("H265") { result.append("HEVC") }
        if upper.contains("ATMOS") { result.append("ATMOS") }
        return result
    }

    // MARK: Logic (stream selection / advance preserved)

    private func toggleLibrary() {
        guard let key = profile.viewerLibrary, !updatingList else { listError = true; return }
        let removing = inLibrary
        updatingList = true
        Task { @MainActor in
            defer { updatingList = false }
            do {
                try await DiscoverLibrary.add(title, key: key, removing: removing)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                await profile.refresh()
            } catch { listError = true }
        }
    }

    private func select(_ episode: Episode?, matching source: Source? = nil) {
        if selected?.id == episode?.id { return }
        preferred = source
        streams = []
        groups = []
        resolving = episode != nil
        selected = episode
    }

    private func advance() {
        defer { finished = nil }
        guard autoNext, let source = finished, let current = selected,
              let index = episodes.firstIndex(where: { $0.id == current.id }),
              episodes.indices.contains(index + 1) else { return }
        let next = episodes[index + 1]
        season = next.season
        select(next, matching: source)
    }

    private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            episodes = try await API.episodes(title, addons: profile.installed)
            if title.type == "movie" { select(episodes.first) }
            else { season = seasons.first(where: { $0 > 0 }) ?? seasons.first ?? 1 }
        } catch { failed = true }
    }

    private func loadMeta() async {
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var providers = profile.installed.filter { $0.supports("meta", title.type, title.id) }.compactMap(\.manifest)
        if title.id.hasPrefix("tt") && !providers.contains(fallback) { providers.append(fallback) }
        for manifest in providers {
            if Task.isCancelled { return }
            guard let url = try? Addon.endpoint(manifest, "meta", title.type, title.id),
                  let json = try? await API.fetch(url),
                  let object = json["meta"] as? API.Object else { continue }
            let parsed = DetailMeta(object)
            if parsed.background == nil && parsed.description.isEmpty && parsed.videos.isEmpty { continue }
            meta = parsed
            return
        }
    }
}
