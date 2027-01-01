import SwiftUI
import Combine
import AVFoundation

private let detailAccent = NetflixTheme.accent

/// Extra metadata for the detail screen (hero, facts, cast, trailer, episode art).
private struct DetailMeta {
    var background: URL?
    var poster: URL?
    var logo: URL?
    var description = ""
    var releaseInfo = ""
    var runtime = ""
    var ratings = TitleRatings()
    var genres = [String]()
    var cast = [String]()
    /// Character names keyed by actor, when the add-on provides them (e.g. TMDB `credits_cast`).
    var characters = [String: String]()
    var directors = [String]()
    var writers = [String]()
    var certification = ""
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
        ratings = TitleRatings.addon(meta)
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
        for item in meta["videos"] as? [API.Object] ?? [] {
            guard let id = item["id"] as? String else { continue }
            var thumb: URL?
            if let raw = item["thumbnail"] as? String, let value = URL(string: raw), value.scheme == "https" { thumb = value }
            let released = (item["released"] as? String).map { String($0.prefix(10)) } ?? ""
            let name = (item["name"] as? String ?? item["title"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            videos[id] = DetailVideo(thumbnail: thumb, title: name, overview: item["overview"] as? String ?? item["description"] as? String ?? "",
                                     released: released, runtime: item["runtime"] as? String ?? "")
        }
    }
}

private struct DetailVideo {
    let thumbnail: URL?
    let title: String
    let overview: String
    let released: String
    let runtime: String
}

private struct FallbackImage: View {
    let urls: [URL]
    @State private var index = 0
    var body: some View {
        if urls.indices.contains(index) {
            CachedArtwork(url: urls[index], name: "", slot: .episode, onFailure: { index += 1 })
        } else {
            NetflixTheme.card.overlay { Image(systemName: "film").foregroundStyle(.secondary) }
        }
    }
}

private struct DetailTrailer: Identifiable {
    let id: String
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

// A related title can be presented over a sheet without dismissing it.
@MainActor private final class DetailPreviews: ObservableObject {
    static let shared = DetailPreviews()
    @Published var stack = [UUID]()
}

struct Detail: View {
    @ObservedObject private var owners = DetailPreviews.shared
    @State private var owner = UUID()
    let title: Title
    var openSources = false
    var episodeID: String? = nil
    var release: LibraryRelease? = nil
    @State private var people = [CinemaCredit]()
    @State private var reaction = 0
    private var reactionKey: String { "reaction." + title.type + "." + title.id }
    @State private var unavailableEpisode = false
    @EnvironmentObject private var profile: Profile
    @State private var episodes = [Episode]()
    @State private var season = 1
    @State private var selected: Episode?
    @State private var groups = [DetailStreamGroup]()
    @State private var providers = [Addon]()
    @State private var outcomes = [Int: ProviderOutcome]()
    @State private var jobs = [Int]()
    @State private var playing: Source?
    @State private var finished: Source?
    @State private var preferred: Source?
    @State private var loading = true
    @State private var resolving = false
    @State private var failed = false
    @State private var meta = DetailMeta()
    @State private var progressTick = 0
    @State private var episodeQuery = ""
    @State private var suggestedInSeries: Episode?
    @AppStorage("browse.portraits") private var portraits = true
    @AppStorage("browse.hideSpoilers") private var hideSpoilers = false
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
              let next = EpisodeIdentityResolver.next(after: current, in: episodes, includeSpecials: current.season == 0),
              next.isAvailable else { return nil }
        return next
    }

    private var nextEpisodeTitle: String? {
        guard let next = nextEpisode else { return nil }
        if !hideSpoilers, let real = episodeTitle(next) { return real }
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

    private var requestedEpisode: Episode? {
        guard let id = episodeID else { return nil }
        return EpisodeIdentityResolver.match(parent: title.id, videoID: id,
            explicit: release.flatMap { EpisodeIdentityResolver.Coordinates($0.season, $0.episode) }, episodes: episodes)
    }

    private var suggested: Episode? {
        if !isSeries { return episodes.first }
        if episodeID != nil { return requestedEpisode }
        return suggestedInSeries
    }

    // Do not reopen a viewer defaults suite or walk a whole series on each
    // keystroke, image load or download progress update.
    private func refreshSuggestion() {
        guard isSeries, episodeID == nil else { return }
        let prefs = ViewerPrefs.current
        let available = episodes.filter { $0.isAvailable }
        let regular = available.filter { $0.season > 0 }
        let list = regular.isEmpty ? available : regular
        suggestedInSeries = list.last {
            prefs.double(forKey: "resume." + $0.id) > 0 && prefs.double(forKey: "duration." + $0.id) > 0
                && !prefs.bool(forKey: "watched." + $0.id)
        } ?? list.first { !prefs.bool(forKey: "watched." + $0.id) } ?? list.first
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("player.autoBest") private var autoBest = false
    @Namespace private var selectionBar
    @State private var showPicker = false
    @State private var downloading = false
    @State private var previewing = false
    @StateObject private var detailPlayers = ClipPlayback()
    private var previewURL: URL? {
        eligibleForPreview && (previewing || (autoplay && !reduceMotion)) ? nativePreview.direct : nil
    }
    private func syncPreview() {
        let url = previewURL
        detailPlayers.configure(current: url, next: nil, playing: previewing && url != nil, muted: previewMuted)
    }
    @AppStorage("clips.muted") private var previewMuted = false
    @AppStorage("home.autoplay") private var autoplay = true
    @State private var onScreen = false
    private var eligibleForPreview: Bool {
        onScreen && owners.stack.last == owner && !blocked && !previewFailed && scenePhase == .active && !showPicker && playing == nil && trailerItem == nil
    }
    @State private var previewFailed = false
    @State private var nativePreview = ClipPreview()
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingSource: Source?
    @State private var automatic = false
    @State private var request = 0
    @State private var related = [Title]()
    @State private var findingRelated = false
    @State private var relatedRequest = 0
    @State private var tab: DetailTab?
    @State private var blocked = false
    @State private var metadataReady = false

    private enum DetailTab: String, CaseIterable {
        case episodes = "Episodes", collection = "Collection", similar = "More Like This", trailers = "Trailers & More"
    }
    private var activeTab: DetailTab { tab ?? (isSeries ? .episodes : .similar) }

    var body: some View {
        page
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 36, height: 36)
                        .background(NetflixTheme.glass, in: Circle()).frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Close details").padding(8)
            }
            .foregroundColor(.white)
            .background(Color.black.ignoresSafeArea())
            .alert("This episode isn’t available from your metadata add-ons.", isPresented: $unavailableEpisode) {
                Button("OK") {}
            }
            .onAppear {
                if !owners.stack.contains(owner) { owners.stack.append(owner) }
                onScreen = true
            }
            .onDisappear {
                onScreen = false
                previewing = false
                detailPlayers.configure(current: nil, next: nil, playing: false, muted: true)
                owners.stack.removeAll { $0 == owner }
            }
            .task(id: eligibleForPreview && autoplay && !reduceMotion) {
                previewing = false
                syncPreview()
                guard eligibleForPreview, autoplay, !reduceMotion else { return }
                do { try await Task.sleep(nanoseconds: HomeRotation.dwell) } catch { return }
                if !Task.isCancelled && eligibleForPreview {
                    previewing = true
                    syncPreview()
                }
            }
            .onAppear { reaction = ViewerPrefs.current.integer(forKey: reactionKey) }
            .task { if !metadataReady { await load() } }
            .task(id: title.catalogIdentity + String(portraits)) { await loadPeople() }
            .task(id: metadataReady) {
                guard metadataReady, !blocked else { return }
                var updated = nativePreview
                await updated.enrich(title)
                if !Task.isCancelled { nativePreview = updated }
            }
            .task(id: request) { if request > 0 { await resolve() } }
            .sheet(isPresented: $showPicker, onDismiss: {
                if resolving {
                    resolving = false
                    request += 1
                }
                if let pendingSource { playing = pendingSource; self.pendingSource = nil }
            }) {
                if let selected {
                    StreamPickerSheet(videoID: selected.id, parentID: title.id, mediaType: title.type, showName: title.name, title: presenceTitle, poster: meta.poster ?? title.poster,
                        signedIn: profile.signedIn && !DemoCatalog.enabled, downloadOnly: downloading, resolving: resolving,
                        groups: groups, providerNames: providers.map(\.name), outcomes: outcomes,
                        retry: { retryFailed() }, choose: { source in
                            pendingSource = source
                            showPicker = false
                        })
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
            Cinema(source: source, videoID: selected?.id, parentID: title.id, mediaTitle: presenceTitle, mediaType: title.type,
                   showName: title.name, episodeTitle: selectedEpisodeTitle, poster: meta.poster ?? title.poster,
                   nextTitle: nextEpisodeTitle, nextThumbnail: hideSpoilers ? nil : nextEpisode?.thumbnail) {
                if let id = selected?.id { DetailProgress.setWatched(id, true) }
                finished = source
                playing = nil
            }
        }
        .onChange(of: progressTick) { _ in refreshSuggestion() }
        .onChange(of: season) { _ in episodeQuery = "" }
        .onChange(of: playing?.id) { _ in progressTick += 1 }
        .fullScreenCover(item: $trailerItem) { _ in TrailerPlayer(direct: nativePreview.direct) }
    }

    @ViewBuilder private var page: some View {
        if blocked {
            VStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.title)
                Text("Restricted by parental controls")
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if !textSize.isAccessibilitySize && verticalSize != .compact { preview }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if textSize.isAccessibilitySize || verticalSize == .compact { preview }
                        VStack(alignment: .leading, spacing: 10) {
                            Text(title.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            facts
                            if let episode = suggested {
                                if let air = episode.releaseDate, !episode.isAvailable {
                                    Text("S\(episode.season) E\(episode.number) · \(air.formatted())")
                                } else { primaryActions(episode) }
                            }
                            else if loading { ProgressView().tint(detailAccent).frame(maxWidth: .infinity) }
                            else if failed || episodes.isEmpty {
                                Button("No episodes available. Retry") { Task { await load() } }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            if !meta.description.isEmpty {
                                Button {
                                    withAnimation(reduceMotion ? nil : .easeInOut) { expandedDescription.toggle() }
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(meta.description).font(CinemaType.synopsis).lineSpacing(4)
                                            .foregroundColor(NetflixTheme.synopsis).multilineTextAlignment(.leading)
                                            .lineLimit(expandedDescription ? nil : 3)
                                        if meta.description.count > 110 {
                                            Text(expandedDescription ? "Show less" : "Read more").font(.caption.bold())
                                        }
                                    }
                                }.accessibilityHint(expandedDescription ? "Collapse description" : "Expand description")
                            }
                            if people.isEmpty {
                                if !meta.cast.isEmpty { creditLine("Cast", meta.cast) }
                                if !meta.directors.isEmpty || !meta.writers.isEmpty { creditsView }
                            } else {
                                portraitRow
                                if !people.contains(where: { $0.role == "Director" }) && !meta.directors.isEmpty {
                                    creditLine("Director", meta.directors)
                                }
                                if !meta.writers.isEmpty { creditLine("Writer", meta.writers) }
                            }
                            actions
                            tabBar
                        }.padding(.horizontal, 10).padding(.top, 10)
                        tabContent.padding(.horizontal, 10)
                    }.padding(.bottom, 32)
                }
            }.buttonStyle(.plain)
        }
    }

    private var preview: some View {
        let trailer = nativePreview.direct
        return hero
            .overlay {
                if let id = trailer, !previewFailed {
                    if previewing, eligibleForPreview, let player = detailPlayers.players[id] {
                        ClipLayer(player: player).allowsHitTesting(false)
                    }
                    if !previewing {
                        Button {
                            previewing = true
                            syncPreview()
                        } label: {
                            Image(systemName: "play.circle").font(.system(size: 46)).shadow(radius: 3)
                        }.accessibilityLabel("Preview trailer")
                    }
                }
            }
            .onChange(of: previewURL) { _ in syncPreview() }
            .onChange(of: previewMuted) { _ in syncPreview() }
            .onChange(of: previewing) { _ in syncPreview() }
            .onChange(of: detailPlayers.failed) { failures in
                if let trailer, failures.contains(trailer) {
                    previewing = false
                    previewFailed = true
                    syncPreview()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { event in
                guard previewing, let url = previewURL, let player = detailPlayers.players[url],
                      let item = event.object as? AVPlayerItem, item === player.currentItem else { return }
                player.seek(to: .zero)
                player.play()
            }
            .overlay(alignment: .bottomTrailing) {
                if previewing && trailer != nil && !previewFailed {
                    Button { previewMuted.toggle() } label: {
                        Image(systemName: previewMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.footnote).frame(width: 32, height: 32)
                            .background(NetflixTheme.glass, in: Circle()).frame(width: 44, height: 44)
                    }.accessibilityLabel(previewMuted ? "Unmute trailer" : "Mute trailer")
                }
            }
    }

    private var hero: some View {
        NetflixTheme.card.aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let background = meta.background {
                    CachedArtwork(url: background, name: title.name, slot: .backdrop, mediaID: title.id)
                } else {
                    CachedArtwork(url: meta.poster ?? title.poster, name: title.name, slot: .detailPoster, mediaID: title.id, fit: true)
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .clear, NetflixTheme.surface], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                if let logo = meta.logo, meta.background != nil {
                    CachedArtwork(url: logo, name: "", slot: .logo, mediaID: title.id, fit: true).frame(width: 170, height: 64).padding(16)
                }
            }
            .clipped().accessibilityHidden(true)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if let day = meta.ratings.premiere { Text(day) }
                    else if !meta.releaseInfo.isEmpty { Text(meta.releaseInfo) }
                    if !meta.certification.isEmpty { FormatBadge(text: meta.certification) }
                    let count = seasons.filter { $0 > 0 }.count
                    if isSeries && count > 0 { Text(count == 1 ? "1 Season" : "\(count) Seasons") }
                    if !meta.runtime.isEmpty { Text(meta.runtime) }
                }.font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            if metadataReady && !blocked { RatingStrip(addon: meta.ratings, title: title, review: nativePreview.review) }
            if !meta.genres.isEmpty { Text(meta.genres.prefix(5).joined(separator: " • ")).font(.footnote) }
        }.foregroundColor(NetflixTheme.secondary)
    }

    private func primaryActions(_ episode: Episode) -> some View {
        let progress = DetailProgress.watched(episode.id) ? nil : DetailProgress.fraction(episode.id)
        let play = (progress == nil ? "Play" : "Resume") + (isSeries ? " S\(episode.season):E\(episode.number)" : "")
        return VStack(spacing: 8) {
            if let progress {
                ProgressView(value: progress).tint(detailAccent)
                    .accessibilityLabel("Watch progress")
            }
            Button { begin(episode, play: true) } label: {
                Label(automatic && resolving ? "Finding streams…" : play, systemImage: "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 44).foregroundColor(.black)
                    .background(.white, in: Capsule())
            }.disabled(automatic && resolving)
            downloadControl(episode, compact: false)
        }.font(.headline)
    }

    private func downloadControl(_ episode: Episode, compact: Bool) -> some View {
        let state = downloads.state(for: episode.id)
        let text = state == .done ? "Downloaded" : "Download" + (isSeries ? " S\(episode.season):E\(episode.number)" : "")
        return Button { begin(episode, download: true) } label: {
            HStack(spacing: 8) {
                if case .downloading(let fraction) = state {
                    ProgressView(value: fraction).progressViewStyle(.circular).tint(.white)
                    if !compact { Text(fraction, format: .percent.precision(.fractionLength(0))) }
                } else {
                    Image(systemName: state == .done ? "checkmark.circle" : "arrow.down.to.line")
                    if !compact { Text(text) }
                }
            }
            .frame(minWidth: 44, maxWidth: compact ? 44 : .infinity, minHeight: 44)
            .background(compact ? Color.clear : NetflixTheme.input, in: Capsule())
        }.disabled(!episode.isAvailable || (state != .none && state != .failed))
            .accessibilityLabel(text).accessibilityHint("Choose a downloadable source")
    }

    private func quick(_ text: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3)
            Text(text).font(.caption).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button(action: toggleLibrary) {
                quick(inLibrary ? "In My List" : "My List", inLibrary ? "checkmark" : "plus")
            }.disabled(updatingList)
                .alert(profile.viewerLibrary == nil ? "Sign in to save titles" : "Couldn’t update My List", isPresented: $listError) {
                    Button("OK") {}
                }
            Menu {
                Button("Like") { rate(1) }
                Button("Dislike") { rate(-1) }
                if reaction != 0 { Button("Clear rating") { rate(0) } }
            } label: {
                quick(reaction == 0 ? "Rate" : (reaction > 0 ? "Liked" : "Disliked"),
                      reaction == 0 ? "hand.thumbsup" : (reaction > 0 ? "hand.thumbsup.fill" : "hand.thumbsdown.fill"))
            }.accessibilityHint("Only saved for this profile on this device")
            ShareLink(item: shareURL, subject: Text(title.name)) { quick("Share", "square.and.arrow.up") }
            if let episode = suggested {
                Button { begin(episode) } label: { quick("Sources", "rectangle.stack") }
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func rate(_ value: Int) {
        reaction = value
        LikedTitles.update(title, liked: value == 1)
        ViewerPrefs.current.set(value, forKey: reactionKey)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(DetailTab.allCases.filter { isSeries || $0 != .episodes }, id: \.self) { item in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84)) { tab = item }
                    } label: {
                        Text(item.rawValue).font(.subheadline.bold()).lineLimit(1)
                            .foregroundColor(activeTab == item ? .white : NetflixTheme.secondary)
                            .frame(minHeight: 44)
                            .overlay(alignment: .top) {
                                if activeTab == item {
                                    detailAccent.frame(height: 3).matchedGeometryEffect(id: "tab", in: selectionBar)
                                }
                            }
                    }.accessibilityAddTraits(activeTab == item ? .isSelected : [])
                }
            }
        }.background(alignment: .top) { NetflixTheme.hairline.frame(height: 1) }
    }

    @ViewBuilder private var tabContent: some View {
        switch activeTab {
        case .episodes:
            if !episodes.isEmpty {
                seasonBar
                episodeList
            }
        case .collection:
            TitleCollections(title: title)
        case .similar:
            VStack {
                if findingRelated || !metadataReady { ProgressView().tint(detailAccent).padding() }
                else if related.isEmpty {
                    Text("No related titles found.").foregroundStyle(.secondary)
                    Button("Try again") { relatedRequest += 1 }.frame(minHeight: 44)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(related) { candidate in
                        TitleLink(title: candidate) { PosterTile(url: candidate.poster, name: candidate.name) }
                    }
                }
            }.task(id: String(relatedRequest) + String(metadataReady)) {
                if metadataReady && related.isEmpty { await loadRelated() }
            }
        case .trailers:
            if nativePreview.direct != nil && !previewFailed {
                Button { trailerItem = DetailTrailer(id: title.id) } label: {
                    Label("Play full trailer", systemImage: "play.circle.fill").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(NetflixTheme.card, in: RoundedRectangle(cornerRadius: 8))
                }
            } else { Text("No trailers available.").foregroundStyle(.secondary) }
        }
    }

    @MainActor private func loadPeople() async {
        people = []
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled { return }
        #endif
        guard portraits, CinemaCredit.supports(title.type, title.id),
              let manifest = URL(string: "https://cinemeta-live.strem.io/manifest.json"),
              let item = try? await StremioServices.client.metadata(title, manifest: manifest),
              !Task.isCancelled else { return }
        people = CinemaCredit.read(item.raw, kind: title.type, id: title.id)
    }

    private var portraitRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cast & crew").font(.subheadline.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(people) { person in
                        VStack(spacing: 4) {
                            ZStack {
                                Circle().fill(.white.opacity(0.12))
                                Text(person.initials).font(.headline)
                                if let photo = person.photo {
                                    CachedArtwork(url: photo, name: "", slot: .portrait)
                                }
                            }.frame(width: 66, height: 66).clipShape(Circle()).accessibilityHidden(true)
                            Text(person.name).font(.caption.bold()).lineLimit(2)
                            if !person.role.isEmpty {
                                Text(person.role).font(.caption2).foregroundColor(NetflixTheme.secondary).lineLimit(2)
                            }
                        }.frame(width: 92).multilineTextAlignment(.center).accessibilityElement(children: .combine)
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

    private var episodeList: some View {
        let inSeason = episodes.filter { $0.season == season }
        let visible = Browse.episodes(in: inSeason, matching: episodeQuery) { episode in
            if hideSpoilers && !DetailProgress.watched(episode.id) { return nil }
            return episodeTitle(episode)
        }
        return LazyVStack(alignment: .leading, spacing: 16) {
            if inSeason.count > 12 {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundColor(NetflixTheme.secondary)
                    TextField(hideSpoilers ? "Find by episode number" : "Episode number or title", text: $episodeQuery)
                        .autocorrectionDisabled().submitLabel(.search)
                    if !episodeQuery.isEmpty {
                        Button { episodeQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("Clear episode search")
                    }
                }.padding(.leading, 14).frame(minHeight: 46)
                    .background(NetflixTheme.input, in: RoundedRectangle(cornerRadius: CinemaLayout.action))
            }
            if visible.isEmpty { Text("No matching episodes").foregroundColor(NetflixTheme.secondary) }
            ForEach(visible) { episode in episodeRow(episode) }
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
                .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 7))
            }
            Spacer()
            let inSeason = episodes.filter { $0.season == season }
            let prefs = ViewerPrefs.current
            let allWatched = !inSeason.isEmpty && inSeason.allSatisfy { prefs.bool(forKey: "watched." + $0.id) }
            Menu {
                Toggle("Hide unwatched previews", isOn: $hideSpoilers)
                Toggle("Play next", isOn: $autoNext).tint(NetflixTheme.accent)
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
            .frame(width: 44, height: 44).accessibilityLabel("Season options")
        }
    }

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

    private func episodeRow(_ episode: Episode) -> some View {
        let info = meta.videos[episode.id]
        let watched = DetailProgress.watched(episode.id)
        let fraction = DetailProgress.fraction(episode.id)
        let number = "S\(episode.season):E\(episode.number)"
        let hidden = hideSpoilers && !watched
        let generic = episode.season == 0 ? "Special \(episode.number)" : "Episode \(episode.number)"
        let heading = hidden ? generic : (episodeTitle(episode) ?? generic)
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { begin(episode, play: true) } label: {
                    layout {
                        let urls = hidden ? [meta.background, meta.poster, title.poster].compactMap { $0 } : thumbnailURLs(episode)
                        FallbackImage(urls: urls).id(urls)
                            .frame(width: 116, height: 65)
                            .overlay {
                                Image(systemName: watched ? "checkmark.circle.fill" : "play.circle")
                                    .font(.title).foregroundColor(.white).shadow(radius: 3)
                            }
                            .overlay(alignment: .bottomLeading) {
                                if let fraction, !watched {
                                    GeometryReader { geo in
                                        detailAccent.frame(width: geo.size.width * CGFloat(fraction))
                                    }.frame(height: 3).background(NetflixTheme.track)
                                }
                            }.clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(heading == generic ? heading : "\(episode.number). " + heading).font(.subheadline.bold()).lineLimit(3)
                            if !episode.isAvailable {
                                Label("Coming soon", systemImage: "calendar").font(.caption)
                            } else if downloads.state(for: episode.id) == .done {
                                Label("Downloaded", systemImage: "checkmark.circle.fill").font(.caption)
                            } else if episode.id == (selected?.id ?? suggestedInSeries?.id) && !watched {
                                Label(fraction == nil ? "Up next" : "Continue watching", systemImage: "play.fill").font(.caption)
                            }
                            if let runtime = info?.runtime, !runtime.isEmpty { Text(runtime).font(.caption) }
                            if let date = info?.released, !date.isEmpty {
                                Text(date).font(.caption.monospacedDigit()).foregroundColor(NetflixTheme.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        .multilineTextAlignment(.leading)
                }.accessibilityLabel(number + ", " + heading + (watched ? ", watched" : ""))
                    .accessibilityValue(episode.isAvailable ? (downloads.state(for: episode.id) == .done ? "Downloaded" : "") : "Coming soon")
                if episode.isAvailable { downloadControl(episode, compact: true) }
            }
            if !hidden, let synopsis = info?.overview, !synopsis.isEmpty {
                Text(synopsis).font(.footnote).foregroundColor(NetflixTheme.secondary).lineLimit(3)
            }
        }
        .contextMenu {
            Button {
                DetailProgress.setWatched(episode.id, !watched)
                progressTick += 1
            } label: {
                Label(watched ? "Mark as unwatched" : "Mark as watched", systemImage: watched ? "eye.slash" : "eye")
            }
            Button("Choose source") { begin(episode) }
        }
    }

    private func begin(_ episode: Episode, play: Bool = false, download: Bool = false, matching source: Source? = nil) {
        guard !blocked else { return }
        guard episode.isAvailable else { unavailableEpisode = true; return }
        if isSeries { season = episode.season }
        previewing = false
        downloading = download
        selected = episode
        preferred = source
        groups = []
        outcomes = [:]
        providers = DemoCatalog.enabled ? [] : profile.addons.filter { $0.supports("stream", title.type, episode.id) }
        jobs = Array(providers.indices)
        automatic = (play && autoBest) || source != nil
        if play, let url = downloads.localURL(for: episode.id) {
            playing = Source(name: "Downloaded", url: url)
            return
        }
        resolving = true
        showPicker = !automatic
        request += 1
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func retryFailed() {
        guard !resolving else { return }
        let failed = providers.indices.filter { outcomes[$0]?.retryable == true }
        guard !failed.isEmpty else { return }
        jobs = failed
        for index in failed { outcomes[index] = nil }
        automatic = false
        resolving = true
        request += 1
    }

    @MainActor private func resolve() async {
        guard let current = selected, resolving else { return }
        let token = request
        let addons = providers
        let type = title.type
        await ProviderBatch.run(indices: jobs, fetch: { index in
            await API.sources(addons[index], type, current.id)
        }, receive: { index, outcome in
            guard token == request, selected?.id == current.id else { return }
            if case .playable(let raw) = outcome {
                let found = StreamRank.sorted(raw)
                if !found.isEmpty {
                    groups.removeAll { $0.order == index }
                    groups.append(DetailStreamGroup(order: index, addon: addons[index].name, sources: found))
                    groups.sort { $0.order < $1.order }
                }
                outcomes[index] = found.isEmpty ? .filtered : .playable(found)
            } else {
                outcomes[index] = outcome
            }
        })
        guard !Task.isCancelled, token == request, selected?.id == current.id else { return }
        resolving = false
        let results = StreamRank.sorted(groups.flatMap(\.sources))
        if automatic {
            automatic = false
            if let previous = preferred {
                preferred = nil
                playing = results.first { $0.url.host == previous.url.host && $0.name == previous.name }
                    ?? results.first { $0.url.host == previous.url.host }
            } else { playing = results.first }
            if playing == nil { showPicker = true }
        }
        if showPicker && results.isEmpty && profile.signedIn {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func advance() {
        defer { finished = nil }
        guard let source = finished, let next = nextEpisode else { return }
        begin(next, play: true, matching: source)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var providers = profile.installed.filter { $0.supports("meta", title.type, title.id) }.compactMap(\.manifest)
        if title.id.hasPrefix("tt") && !providers.contains(fallback) { providers.append(fallback) }
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled { providers = [DemoCatalog.manifest] }
        #endif
        if !isSeries && !Parental.enabled {
            episodes = [Episode(id: title.id, name: title.name, season: 0, number: 0)]
            if openSources, let movie = episodes.first { begin(movie, play: true) }
        }
        var haveInfo = false
        for manifest in providers {
            guard !Task.isCancelled else { return }
            guard let item = try? await StremioServices.client.metadata(title, manifest: manifest) else { continue }
            guard !Task.isCancelled else { return }
            let parsed = DetailMeta(item.raw)
            if !haveInfo || !parsed.videos.isEmpty {
                meta = parsed
                nativePreview = ClipPreview()
                nativePreview.merge(item)
                haveInfo = true
            }
            if !isSeries { break }
            var ids = Set<String>()
            let list = item.episodes.filter { ids.insert($0.id).inserted }
            if !list.isEmpty {
                episodes = list
                break
            }
        }
        guard !Task.isCancelled else { return }
        metadataReady = true
        blocked = !Parental.allows(certification: meta.certification, genres: meta.genres)
        guard !blocked else { return }
        if !isSeries {
            if episodes.isEmpty {
                episodes = [Episode(id: title.id, name: title.name, season: 0, number: 0)]
                if openSources, let movie = episodes.first { begin(movie, play: true) }
            }
            return
        }
        failed = episodes.isEmpty
        refreshSuggestion()
        // A second provider can use a different ID for the same episode.
        let target = requestedEpisode
        season = target?.season ?? suggested?.season ?? seasons.first ?? 1
        if openSources {
            if episodeID != nil {
                if let target { begin(target, play: true) }
                else if !failed { unavailableEpisode = true }
            } else if let target = suggested { begin(target, play: true) }
        }
    }

    @MainActor private func loadRelated() async {
        findingRelated = true
        defer { findingRelated = false }
        guard let genre = meta.genres.first else { return }
        var requests = [CatalogRequest]()
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled {
            requests.append(CatalogRequest(manifest: DemoCatalog.manifest, catalog: DemoCatalog.catalog, genre: genre))
        }
        #endif
        if !DemoCatalog.enabled {
            for addon in profile.installed {
                guard let manifest = addon.manifest, let catalog = addon.catalogs.first(where: {
                    $0.type == title.type && $0.canBrowse && $0.genres.contains(genre)
                }) else { continue }
                requests.append(CatalogRequest(manifest: manifest, catalog: catalog, genre: genre))
            }
            if title.id.hasPrefix("tt"),
               let cinema = Addon.Catalog(["id": "top", "type": title.type, "name": "Popular"]) {
                requests.append(CatalogRequest(manifest: API.cinema.appendingPathComponent("manifest.json"),
                                               catalog: cinema, genre: genre))
            }
        }
        for request in requests.prefix(3) {
            guard !Task.isCancelled else { return }
            guard let titles = try? await StremioServices.client.titles(request) else { continue }
            guard !Task.isCancelled else { return }
            let matches = titles.filter { $0.id != title.id && $0.type == title.type }
            if !matches.isEmpty { related = Array(matches.prefix(18)); return }
        }
    }
}

private struct TitleCollections: View {
    let title: Title
    @ObservedObject private var store = CollectionStore.shared
    @State private var viewing: MediaCollection?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AddToCollectionMenu(title: title).frame(minHeight: 44)
            ForEach(store.collections.filter { store.contains(title, in: $0.id) }) { collection in
                Button { viewing = collection } label: {
                    HStack {
                        Text(collection.name).font(.headline)
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(collection.items.compactMap(\.title).filter { $0.catalogIdentity != title.catalogIdentity }) { item in
                            TitleLink(title: item) { PosterTile(url: item.poster, name: item.name).frame(width: 108) }
                        }
                    }
                }
            }
        }
        .newCollectionPrompt()
        .sheet(item: $viewing) { collection in
            NavigationStack { CollectionDetailView(collectionId: collection.id) }.presentationDragIndicator(.visible)
        }
    }
}
