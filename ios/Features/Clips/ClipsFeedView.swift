import SwiftUI
import AVFoundation
import Combine

/// Preview requests have a shorter lifetime than a full detail or playback request.
enum PreviewCatalog {
    static func metadata(_ title: Title, from manifest: URL) async throws -> MetaItem {
        if !Parental.enabled, let cached = CatalogPreviews.read(title, from: manifest) { return cached }
        return try await bounded { try await StremioServices.client.metadata(title, manifest: manifest) }
    }

    static func bounded<Value>(_ fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask { try await fetch() }
            group.addTask {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw CancellationError() }
            return value
        }
    }
}

struct ClipPreview {
    var background: URL?
    var poster: URL?
    var direct: URL?
    var tags = ""
    var caption = ""
    var restricted = false
    var year = ""
    var metadataName = ""
    var ratings = TitleRatings()
    var review = ReviewPage()

    mutating func enrich(_ title: Title) async {
        guard !restricted, !ViewerPrefs.current.bool(forKey: "preview.disableIndex") else { return }
        let series = title.type == "series"
        review = await PreviewIndex.shared.lookup(title.name, series: series, year: year, id: title.id)
        if review.trailer == nil, direct == nil, !metadataName.isEmpty, metadataName != title.name,
           !Task.isCancelled {
            let alternate = await PreviewIndex.shared.lookup(metadataName, series: series, year: year, id: title.id)
            if alternate.trailer != nil { review = alternate }
        }
        if Parental.allows(certification: review.certificate, genres: []) == false && review.certificate != nil {
            self = ClipPreview(restricted: true)
            return
        }
        direct = direct ?? review.trailer
    }


    static func https(_ value: Any?) -> URL? {
        guard let string = value as? String, let url = URL(string: string),
              url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    mutating func merge(_ item: MetaItem) {
        let raw = item.raw
        for field in ["releaseInfo", "year", "released"] {
            guard let value = raw[field] else { continue }
            let date = String(String(describing: value).prefix(4))
            if date.count == 4, Int(date) != nil { year = date; break }
        }
        if let name = raw["name"] as? String, !name.isEmpty { metadataName = name }
        ratings.merge(.addon(raw))
        let certification = (raw["certification"] ?? raw["ageRating"]) as? String
        guard Parental.allows(certification: certification, genres: item.genres) else {
            self = ClipPreview(restricted: true)
            return
        }
        if caption.isEmpty { caption = item.overview }
        if tags.isEmpty { tags = item.genres.prefix(3).joined(separator: " • ") }
        background = background ?? Self.https(raw["background"]) ?? Self.https(raw["backdrop"])
        poster = poster ?? Self.https(raw["poster"])
        let streams = raw["trailerStreams"] as? [API.Object] ?? []
        let links = raw["trailers"] as? [API.Object] ?? []
        let extra: [API.Object] = [["url": raw["trailer"] ?? ""]]
        for source in streams + links + extra {
            for key in ["url", "source"] {
                guard let value = source[key] as? String else { continue }
                if let url = Self.https(value), let host = url.host?.lowercased(),
                          !host.contains("youtube"), !host.hasSuffix("youtu.be"),
                          key == "url" || ["mp4", "mov", "m4v", "m3u8"].contains(url.pathExtension.lowercased()) {
                    direct = direct ?? url
                }
            }
        }
    }
}

/// Only two native items are retained. The next one buffers while paused and
/// the player behind the current page is released at the page boundary.
@MainActor final class ClipPlayback: ObservableObject {
    @Published private(set) var players = [URL: AVPlayer]()
    @Published private(set) var failed = Set<URL>()
    private var observations = [URL: AnyCancellable]()

    private var resolving = [URL: Task<Void, Never>]()
    private var activeURL: URL?
    private var watchdog: Task<Void, Never>?

    private func enableSound() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback)
        try? audio.setActive(true)
    }

    private func watchStart(_ url: URL) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
            guard let self, self.activeURL == url, let player = self.players[url],
                  ClipSelection.stalledAtStart(seconds: player.currentTime().seconds) else { return }
            if let asset = player.currentItem?.asset as? AVURLAsset, asset.url != url {
                self.install(url, master: url, player: player)
            } else { self.failed.insert(url) }
        }
    }

    private func install(_ stream: URL, master: URL, player: AVPlayer) {
        let item = AVPlayerItem(url: stream)
        item.preferredForwardBufferDuration = 4
        // Keep the original master as the player identity and retry it adaptively
        // if a selected URL has expired or the connection cannot sustain HD.
        player.replaceCurrentItem(with: item)
        observations[master] = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main).sink { [weak self, weak player, weak item] status in
                guard let self, let player, let item, self.players[master] === player,
                      player.currentItem === item else { return }
                if status == .failed {
                    if stream != master { self.install(master, master: master, player: player) }
                    else { self.failed.insert(master) }
                } else if status == .readyToPlay && player.rate == 0 && master != self.activeURL {
                    player.preroll(atRate: 1) { _ in }
                }
            }
        if master == activeURL {
            watchStart(master)
            player.play()
        }
    }

    func configure(current: URL?, next: URL?, playing: Bool, muted: Bool) {
        let selected = playing ? current : nil
        if activeURL != selected {
            watchdog?.cancel()
            activeURL = selected
            if let selected { watchStart(selected) }
        }
        let keep = Set([current, ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : next].compactMap { $0 }).subtracting(failed)
        for url in Set(players.keys).subtracting(keep) {
            resolving.removeValue(forKey: url)?.cancel()
            players[url]?.pause()
            observations[url] = nil
            players[url] = nil
        }
        for url in keep {
            if players[url] == nil {
                let player = AVPlayer()
                player.isMuted = true
                players[url] = player
                resolving[url] = Task { [weak self, weak player] in
                    let stream = await TrailerRenditions.shared.resolve(url)
                    guard !Task.isCancelled, let self, let player, self.players[url] === player else { return }
                    self.resolving[url] = nil
                    self.install(stream, master: url, player: player)
                }
            }
            guard let player = players[url] else { continue }
            if playing && url == current && player.isMuted && !muted { enableSound() }
            player.isMuted = muted || url != current || !playing
            if playing && url == current {
                if player.currentItem != nil && player.rate == 0 {
                    player.cancelPendingPrerolls()
                    if player.currentItem?.isPlaybackBufferEmpty == false && player.status == .readyToPlay { player.playImmediately(atRate: 1) }
                    else { player.play() }
                }
            } else { player.pause() }
        }
    }
}

final class ClipLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var observer: NSKeyValueObservation?
}

struct ClipLayer: UIViewRepresentable {
    let player: AVPlayer
    var fill = false
    func makeUIView(context: Context) -> ClipLayerView { ClipLayerView() }
    func updateUIView(_ view: ClipLayerView, context: Context) {
        guard let layer = view.layer as? AVPlayerLayer else { return }
        // Mask the artwork only when the first video frame is ready,
        // including the letterbox area around non-16:9 trailers.
        layer.backgroundColor = UIColor.black.cgColor
        layer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        guard layer.player !== player else { return }
        view.observer = nil
        view.alpha = 0
        layer.player = player
        let start = ProcessInfo.processInfo.systemUptime
        view.observer = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak view] layer, _ in
            DispatchQueue.main.async {
                guard layer.isReadyForDisplay, let view, view.alpha == 0 else { return }
                #if targetEnvironment(simulator)
                print("Native trailer frame ready, muted=\(layer.player?.isMuted == true), layer seconds=\(ProcessInfo.processInfo.systemUptime - start)")
                fflush(stdout)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak view] in
                    if let layer = view?.layer as? AVPlayerLayer, let player = layer.player,
                       player.currentTime().seconds > 1, layer.isReadyForDisplay {
                        let size = player.currentItem?.presentationSize ?? .zero
                        print("Native picture \(Int(size.width))x\(Int(size.height))")
                        print("Native preview advancing, seconds=\(player.currentTime().seconds)")
                        fflush(stdout)
                    }
                }
                #endif
                UIView.animate(withDuration: 0.16) { view.alpha = 1 }
            }
        }
    }
    static func dismantleUIView(_ view: ClipLayerView, coordinator: ()) {
        view.observer = nil
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}

struct NativeTrailer: View {
    let url: URL
    let muted: Bool
    let playing: Bool
    var failure: () -> Void
    @StateObject private var playback = ClipPlayback()
    var body: some View {
        ZStack {
            if let player = playback.players[url] { ClipLayer(player: player) }
        }
        .onAppear { sync() }
        .onChange(of: url) { _ in sync() }
        .onChange(of: playing) { _ in sync() }
        .onChange(of: muted) { _ in sync() }
        .onChange(of: playback.failed) { if $0.contains(url) { failure() } }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { event in
            guard let player = playback.players[url], let item = event.object as? AVPlayerItem,
                  item === player.currentItem, playing else { return }
            player.seek(to: .zero)
            player.play()
        }
        .onDisappear { playback.configure(current: nil, next: nil, playing: false, muted: true) }
    }
    private func sync() { playback.configure(current: url, next: nil, playing: playing, muted: muted) }
}

private struct ClipArtwork: View {
    let background: URL?
    let poster: URL?
    @State private var backdropFailed = false
    @State private var posterFailed = false

    var body: some View {
        Group {
            if let background, !backdropFailed {
                CachedArtwork(url: background, name: "", slot: .backdrop, onFailure: { backdropFailed = true })
            } else if let poster, !posterFailed {
                CachedArtwork(url: poster, name: "", slot: .detailPoster, onFailure: { posterFailed = true })
            } else {
                Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
    }
}

@MainActor struct ClipsFeed: View {
    @EnvironmentObject private var profile: Profile
    @EnvironmentObject private var shell: AppShellState
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var playback = ClipPlayback()
    @State private var titles = [Title]()
    @State private var previews = [String: ClipPreview]()
    @State private var loading = true
    @State private var attempt = 0
    @State private var sources = [CatalogRequest]()
    @State private var pending = [Title]()
    @State private var seen = Set<String>()
    @State private var initialized = false
    @State private var exhausted = false
    @State private var index = 0
    @AppStorage("clips.muted") private var muted = false
    @AppStorage("clips.autoplay") private var autoplay = true
    @AppStorage("clips.preload") private var preload = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var started: String?
    @State private var paused = false
    @State private var visible = false
    @State private var presentingDetail = false
    @AppStorage("clips.fill") private var fill = false
    @AppStorage("clips.loop") private var loop = false
    @State private var finished = false
    @State private var completedID: String?

    private var active: Bool { visible && !presentingDetail && shell.tab == 1 && phase == .active }
    private var canPreload: Bool {
        let info = ProcessInfo.processInfo
        return preload && !info.isLowPowerModeEnabled && info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }
    private var current: Title? { titles.indices.contains(index) ? titles[index] : nil }
    private var preview: ClipPreview? { current.flatMap { previews[$0.catalogIdentity] } }
    private func direct(_ offset: Int) -> URL? {
        guard titles.indices.contains(offset), let url = previews[titles[offset].catalogIdentity]?.direct,
              !playback.failed.contains(url) else { return nil }
        return url
    }
    private var hasTrailer: Bool { direct(index) != nil }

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
                    pager(bounds.size).clipped()
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .background { ambient }
                }
            }
            .background(Color.black.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { visible = true }
            .onDisappear { visible = false; stop() }
            .task(id: active ? "\(attempt)/\(index)/\(playback.failed.count)" : nil) {
                if active { await load() }
            }
            .task(id: active ? current?.catalogIdentity : nil) {
                guard active, let current else { stop(); return }
                paused = reduceMotion || !autoplay
                started = paused ? nil : current.catalogIdentity
                finished = false
                completedID = nil
                sync()
                let upcoming = Array(titles.dropFirst(index).prefix(canPreload ? 2 : 1))
                await withTaskGroup(of: Void.self) { group in
                    for title in upcoming {
                        group.addTask { await loadPreview(title) }
                    }
                }
                guard !Task.isCancelled, active, self.current == current else { return }
                sync()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                sync(allowPreload: false)
                // Retain lightweight URLs so scrolling backwards still works.
            }
            .onChange(of: muted) { _ in sync() }
            .onChange(of: playback.failed) { failures in
                let retained = titles.filter { title in
                    guard let url = previews[title.catalogIdentity]?.direct else { return true }
                    return !failures.contains(url)
                }
                index = ClipSelection.afterRemoval(ids: titles.map(\.catalogIdentity), index: index,
                                                   retained: retained.map(\.catalogIdentity))
                titles = retained
                sync()
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { event in
                guard let item = event.object as? AVPlayerItem, let url = direct(index),
                      playback.players[url]?.currentItem === item else { return }
                if loop, active, !paused, let player = playback.players[url] {
                    player.seek(to: .zero)
                    player.play()
                    return
                }
                guard active, !paused else { return }
                finished = true
                paused = true
                completedID = current?.catalogIdentity
            }
        }
    }

    @ViewBuilder private var ambient: some View {
        if !reduceTransparency, let source = preview?.background ?? preview?.poster ?? current?.poster, preview?.restricted == false {
            CachedArtwork(url: source, name: "", slot: .ambient).blur(radius: 36).opacity(0.42)
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom))
                .ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
        }
    }

    private func togglePreview() {
        if finished, let url = direct(index) { playback.players[url]?.seek(to: .zero); finished = false; completedID = nil }
        started = current?.catalogIdentity
        paused.toggle()
        sync()
    }

    private func controls(_ title: Title, selected: Bool) -> some View {
        VStack(spacing: 12) {
            if selected && hasTrailer {
                Button { fill.toggle() } label: {
                    Image(systemName: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel(fill ? "Fit trailer" : "Fill screen")
                Button { muted.toggle() } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel(muted ? "Unmute trailer" : "Mute trailer")
            }
            if profile.viewerLibrary != nil { ClipLibraryButton(title: title) }
            if let url = URL(string: "https://web.stremio.com/#/detail/" + title.type + "/" + title.id) {
                ShareLink(item: url) {
                    Image(systemName: "paperplane").frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel("Share " + title.name)
            }
            TitleLink(title: title, onPresentation: { presentingDetail = $0 }) {
                CachedArtwork(url: title.poster, name: title.name, slot: .portrait)
                    .frame(width: 58, height: 58).clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.6)))
            }.accessibilityLabel("Details for " + title.name)
        }.buttonStyle(.plain).font(.title3)
    }

    @ViewBuilder private func pager(_ size: CGSize) -> some View {
        let feed = ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(Array(titles.enumerated()), id: \.element.catalogIdentity) { offset, title in
                    page(title, offset: offset, compact: size.height < 330)
                        .frame(width: size.width, height: size.height)
                        .id(title.catalogIdentity)
                        .clipped()
                        .onGeometryChange(for: Bool.self) { geo in
                            let frame = geo.frame(in: .named("clips"))
                            return frame.minY <= size.height / 2 && frame.maxY > size.height / 2
                        } action: { centered in
                            if centered, index != offset, titles.indices.contains(offset),
                               titles[offset].catalogIdentity == title.catalogIdentity { index = offset }
                        }
                }
            }
        }.coordinateSpace(name: "clips")
        ScrollViewReader { proxy in
            Group {
                if #available(iOS 17, *) { feed.scrollTargetBehavior(.paging) }
                else { feed }
            }
            .onChange(of: completedID) { _ in advanceIfReady(proxy) }
            .onChange(of: titles.count) { _ in advanceIfReady(proxy) }
        }
    }

    private func advanceIfReady(_ proxy: ScrollViewProxy) {
        guard let completedID, finished, current?.catalogIdentity == completedID,
              let next = ClipSelection.successor(index: index, count: titles.count, active: active,
                                                  autoplay: autoplay, reduceMotion: reduceMotion) else { return }
        self.completedID = nil
        proxy.scrollTo(titles[next].catalogIdentity, anchor: .top)
    }

    @ViewBuilder private func page(_ title: Title, offset: Int, compact: Bool) -> some View {
        if let info = previews[title.catalogIdentity] {
            if info.restricted {
                Label("Preview restricted", systemImage: "lock.fill")
            } else {
                ZStack(alignment: .bottom) {
                    media(title, info: info, selected: offset == index)
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.95)],
                                   startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            if offset == index && hasTrailer {
                                Button(action: togglePreview) {
                                    Image(systemName: paused ? "play.fill" : "pause.fill")
                                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                                }.accessibilityLabel(paused ? "Play trailer" : "Pause trailer")
                            }
                            TitleLink(title: title, openSources: true, onPresentation: { presentingDetail = $0 }) {
                                Label(title.name, systemImage: "play.fill")
                                    .font(.headline.bold()).lineLimit(2).multilineTextAlignment(.leading)
                                    .frame(minHeight: 44)
                            }.accessibilityLabel("Play " + title.name)
                            if !compact {
                                if offset == index { RatingStrip(addon: info.ratings, title: title, review: info.review, compact: true) }
                                Text(info.tags).font(.caption.bold()).lineLimit(1)
                                Text(info.caption).font(.subheadline).lineLimit(3)
                                if offset == index, let url = direct(index), let player = playback.players[url] {
                                    ClipPosition(player: player).id(url)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        controls(title, selected: offset == index)
                    }.buttonStyle(.plain).padding(14)
                }
            }
        } else {
            ProgressView().tint(NetflixTheme.accent).accessibilityLabel("Loading preview")
        }
    }

    private func media(_ title: Title, info: ClipPreview, selected: Bool) -> some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            let height = fill ? bounds.size.height : min(bounds.size.height, width * 9 / 16)
            ZStack {
                ClipArtwork(background: info.background, poster: info.poster ?? title.poster)
                    .frame(width: width, height: height).clipped()
                if selected && active && started == title.catalogIdentity, let url = direct(index), let player = playback.players[url] {
                    ClipLayer(player: player, fill: fill)
                        .frame(width: width, height: height)
                        .contentShape(Rectangle()).onTapGesture { togglePreview() }
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .position(x: width / 2, y: bounds.size.height * (fill ? 0.5 : 0.41))
            .frame(width: width, height: bounds.size.height)
            .overlay(alignment: .topLeading) {
                HStack {
                    Text("Clips").font(.title2.bold())
                    Spacer()
                    Text(info.review.duration ?? info.year).font(.caption.bold().monospacedDigit())
                }.padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sync(allowPreload: Bool = true) {
        guard active, let started, started == current?.catalogIdentity else { stop(); return }
        let next = allowPreload && canPreload && !paused ? direct(index + 1) : nil
        playback.configure(current: direct(index), next: next, playing: !paused, muted: muted)
    }

    private func stop() {
        playback.configure(current: nil, next: nil, playing: false, muted: true)
    }

    @MainActor private func loadPreview(_ title: Title) async {
        guard previews[title.catalogIdentity] == nil else { return }
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var providers = profile.installed.filter { $0.supports("meta", title.type, title.id) }.compactMap(\.manifest)
        if title.id.hasPrefix("tt") && !providers.contains(fallback) { providers.append(fallback) }
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled { providers = [DemoCatalog.manifest] }
        #endif
        var result = ClipPreview()
        var found = false
        if let index = providers.firstIndex(of: fallback) {
            providers.remove(at: index)
            providers.insert(fallback, at: 0)
        }
        for provider in providers.prefix(2) {
            if Task.isCancelled { return }
            guard let item = try? await PreviewCatalog.metadata(title, from: provider) else { continue }
            found = true
            result.merge(item)
            if result.restricted || result.direct != nil || !result.year.isEmpty { break }
        }
        guard !Task.isCancelled else { return }
        if !found { result.restricted = !Parental.allows(certification: nil, genres: []) }
        if result.direct != nil { previews[title.catalogIdentity] = result; sync() }
        await result.enrich(title)
        guard !Task.isCancelled else { return }
        previews[title.catalogIdentity] = result
        sync()
    }

    @MainActor private func load() async {
        #if targetEnvironment(simulator)
        if let sample = AppShellState.previewSample { titles = [sample]; loading = false; return }
        if DemoCatalog.enabled { titles = DemoCatalog.titles; loading = false; return }
        #endif
        if !initialized || (titles.isEmpty && exhausted) {
            initialized = true
            exhausted = false
            seen.removeAll()
            let fallback = API.cinema.appendingPathComponent("manifest.json")
            for kind in ["movie", "series"] {
                for addon in profile.installed {
                    guard let manifest = addon.manifest else { continue }
                    for catalog in addon.catalogs where catalog.type == kind && catalog.canBrowse && catalog.defaultGenre == nil {
                        sources.append(CatalogRequest(manifest: manifest, catalog: catalog))
                    }
                }
                if !sources.contains(where: { $0.catalog.type == kind }),
                   let popular = Addon.Catalog(["type": kind, "id": "top", "name": "Popular", "extraSupported": ["skip"]]) {
                    sources.append(CatalogRequest(manifest: fallback, catalog: popular))
                }
            }
        }
        loading = titles.isEmpty
        defer { if !Task.isCancelled { loading = false } }
        // Only advance the cursor after the request succeeds. A swipe cancels
        // the task and leaves unfinished work at the head of the queue.
        while !Task.isCancelled && titles.count - index < (canPreload ? 6 : 3) {
            if pending.isEmpty {
                guard let request = sources.first else { exhausted = true; return }
                let page = try? await PreviewCatalog.bounded { try await StremioServices.client.titles(request) }
                guard !Task.isCancelled else { return }
                sources.removeFirst()
                guard let page else { continue }
                pending = page.filter { seen.insert($0.catalogIdentity).inserted }.shuffled()
                if !pending.isEmpty && request.catalog.supported.contains("skip") {
                    var next = request
                    next.skip += page.count
                    sources.append(next)
                }
            }
            let batch = Array(pending.prefix(3))
            await withTaskGroup(of: Title.self) { group in
                for title in batch { group.addTask { await loadPreview(title); return title } }
                for await title in group {
                    guard !Task.isCancelled, let info = previews[title.catalogIdentity], !info.restricted,
                          let url = info.direct, !playback.failed.contains(url),
                          !titles.contains(where: { $0.catalogIdentity == title.catalogIdentity }) else { continue }
                    titles.append(title)
                    loading = false
                }
            }
            if Task.isCancelled { return }
            pending.removeFirst(batch.count)
            sync()
        }
    }
}

private struct ClipLibraryButton: View {
    @EnvironmentObject private var profile: Profile
    @State private var saving = false
    @State private var failed = false
    let title: Title

    var body: some View {
        let saved = profile.library.contains { $0.catalogIdentity == title.catalogIdentity }
        Button {
            guard let key = profile.viewerLibrary, !saving else { return }
            saving = true
            Task { @MainActor in
                defer { saving = false }
                do {
                    try await DiscoverLibrary.add(title, key: key, removing: saved)
                    await profile.refresh()
                } catch { failed = true }
            }
        } label: {
            ZStack {
                if saving { ProgressView() }
                else { Image(systemName: saved ? "checkmark" : "plus") }
            }.frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
        }
        .disabled(saving)
        .accessibilityLabel(saved ? "Remove from library" : "Add to library")
        .alert("Couldn’t update your library. Try again.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }
}

private struct ClipPosition: View {
    let player: AVPlayer
    @State private var fraction = 0.0
    @State private var scrubbing = false
    @State private var duration = 0.0
    var body: some View {
        Slider(value: $fraction, in: 0...1, onEditingChanged: { editing in
            scrubbing = editing
            if !editing && duration > 0 {
                player.seek(to: CMTime(seconds: duration * fraction, preferredTimescale: 600))
            }
        })
        .tint(.white).accessibilityLabel("Trailer position").opacity(duration > 0 ? 1 : 0)
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            guard !scrubbing, let length = player.currentItem?.duration.seconds, length.isFinite, length > 0 else { return }
            duration = length
            let position = player.currentTime().seconds
            if position.isFinite { fraction = min(1, max(0, position / length)) }
        }
    }
}
