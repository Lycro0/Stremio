import SwiftUI
import AVFoundation
import Combine
import WebKit

struct ClipPreview {
    var background: URL?
    var poster: URL?
    var direct: URL?
    var youtube: String?
    var tags = ""
    var caption = ""
    var restricted = false

    static func https(_ value: Any?) -> URL? {
        guard let string = value as? String, let url = URL(string: string),
              url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    mutating func merge(_ item: MetaItem) {
        let raw = item.raw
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
            for key in ["ytId", "url", "source"] {
                guard let value = source[key] as? String else { continue }
                if let id = TrailerPlayer.extractID(value), id.count == 11 {
                    youtube = youtube ?? id
                } else if let url = Self.https(value), let host = url.host?.lowercased(),
                          !host.contains("youtube"), host != "youtu.be",
                          key == "url" || ["mp4", "mov", "m4v", "m3u8"].contains(url.pathExtension.lowercased()) {
                    direct = direct ?? url
                }
            }
        }
    }
}

/// Only two native items are retained. The next one buffers while paused and
/// the player behind the current page is released at the page boundary.
@MainActor private final class ClipPlayback: ObservableObject {
    @Published private(set) var players = [URL: AVPlayer]()
    @Published private(set) var failed = Set<URL>()
    private var observations = [URL: AnyCancellable]()

    func configure(current: URL?, next: URL?, playing: Bool, muted: Bool) {
        let keep = Set([current, ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : next].compactMap { $0 }).subtracting(failed)
        for url in Set(players.keys).subtracting(keep) {
            players[url]?.pause()
            observations[url] = nil
            players[url] = nil
        }
        for url in keep {
            if players[url] == nil {
                let item = AVPlayerItem(url: url)
                item.preferredForwardBufferDuration = 4
                let player = AVPlayer(playerItem: item)
                player.isMuted = true
                players[url] = player
                observations[url] = item.publisher(for: \.status)
                    .receive(on: DispatchQueue.main).sink { [weak self] status in
                        if status == .failed { self?.failed.insert(url) }
                    }
            }
            guard let player = players[url] else { continue }
            player.isMuted = muted || url != current
            if playing && url == current { player.play() } else { player.pause() }
        }
    }
}

private final class ClipLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
}
private struct ClipLayer: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> ClipLayerView { ClipLayerView() }
    func updateUIView(_ view: ClipLayerView, context: Context) {
        let layer = view.layer as? AVPlayerLayer
        layer?.videoGravity = .resizeAspect
        layer?.player = player
    }
    static func dismantleUIView(_ view: ClipLayerView, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}

// Use the embed player for YouTube IDs. Never pass a watch-page URL to AVPlayer.
struct ClipEmbed: UIViewRepresentable {
    let id: String
    let muted: Bool
    let playing: Bool
    var started: (() -> Void)? = nil
    let failure: () -> Void

    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onStart: (() -> Void)?
        var onFailure: (() -> Void)?
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            if message.body as? String == "playing" { onStart?() } else { onFailure?() }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onFailure?() }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onFailure?() }
    }

    func makeCoordinator() -> Bridge { Bridge() }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(context.coordinator, name: "clipFailure")
        let view = WKWebView(frame: .zero, configuration: config)
        context.coordinator.onStart = started
        context.coordinator.onFailure = failure
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body,#player{margin:0;width:100%;height:100%;background:#000}</style>
        <div id="player"></div><script>
        var player, ready=false, muted=\(muted), playing=\(playing);
        function sync(m,p){ muted=m; playing=p; if(!ready)return;
          m ? player.mute() : player.unMute(); p ? player.playVideo() : player.pauseVideo(); }
        function fail(){window.webkit.messageHandlers.clipFailure.postMessage(1);}
        function onYouTubeIframeAPIReady(){
          player=new YT.Player('player',{host:'https://www.youtube-nocookie.com',videoId:'\(id)',
            playerVars:{playsinline:1,rel:0},events:{
              onReady:function(){ready=true;sync(muted,playing);},onError:fail,
              onStateChange:function(e){if(e.data===1)window.webkit.messageHandlers.clipFailure.postMessage('playing');}
            }});
        }
        setTimeout(function(){if(!ready)fail();},15000);
        </script><script src="https://www.youtube.com/iframe_api" onerror="fail()"></script>
        """
        view.loadHTMLString(html, baseURL: URL(string: "https://net.lycro.stremiooled/"))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onFailure = failure
        view.evaluateJavaScript("if(window.sync) sync(\(muted),\(playing));")
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Bridge) {
        coordinator.onStart = nil
        coordinator.onFailure = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "clipFailure")
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }
}

/// Render a single muted trailer only after the selected card settles.
struct FeaturedTrailer: View {
    let preview: ClipPreview
    @StateObject private var playback = ClipPlayback()
    @State private var ready = false
    @State private var failed = false
    @State private var settled = false

    var body: some View {
        ZStack {
            if settled, !failed {
                if let url = preview.direct, !playback.failed.contains(url) {
                    if let player = playback.players[url] {
                        ClipLayer(player: player)
                            .onReceive(player.publisher(for: \.timeControlStatus)) { state in
                                if state == .playing { ready = true }
                            }
                    }
                } else if let id = preview.youtube {
                    ClipEmbed(id: id, muted: true, playing: true, started: { ready = true }) {
                        failed = true
                    }
                }
            }
        }
        .opacity(ready && !failed ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: ready)
        .allowsHitTesting(false).accessibilityHidden(true)
        .task {
            do { try await Task.sleep(nanoseconds: 750_000_000) } catch { return }
            settled = true
            playback.configure(current: preview.direct, next: nil, playing: true, muted: true)
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            if !ready { failed = true; stop() }
        }
        .onDisappear { stop() }
    }

    private func stop() {
        settled = false
        ready = false
        playback.configure(current: nil, next: nil, playing: false, muted: true)
    }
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
    @State private var index = 0
    @AppStorage("clips.muted") private var muted = true
    @AppStorage("clips.autoplay") private var autoplay = true
    @AppStorage("clips.preload") private var preload = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var started: String?
    @State private var paused = false
    @State private var visible = false
    @State private var presentingDetail = false
    @State private var failedEmbeds = Set<String>()
    @State private var finished = false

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
    private var youtube: String? {
        guard direct(index) == nil, let id = preview?.youtube, !failedEmbeds.contains(id) else { return nil }
        return id
    }
    private var hasTrailer: Bool { direct(index) != nil || youtube != nil }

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
            .task(id: attempt) { if titles.isEmpty { await load() } }
            .task(id: active ? current?.catalogIdentity : nil) {
                guard active, let current else { stop(); return }
                paused = reduceMotion || !autoplay
                started = paused ? nil : current.catalogIdentity
                finished = false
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
                previews = previews.filter { $0.key == current?.catalogIdentity }
            }
            .onChange(of: playback.failed) { _ in sync() }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { event in
                guard let item = event.object as? AVPlayerItem, let url = direct(index),
                      playback.players[url]?.currentItem === item else { return }
                finished = true
                paused = true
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
        if finished, let url = direct(index) { playback.players[url]?.seek(to: .zero); finished = false }
        started = current?.catalogIdentity
        paused.toggle()
        sync()
    }

    private func controls(_ title: Title, selected: Bool) -> some View {
        VStack(spacing: 12) {
            if selected && hasTrailer {
                Button { muted.toggle(); sync() } label: {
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
                        .clipped()
                        .onGeometryChange(for: Bool.self) { geo in
                            let frame = geo.frame(in: .named("clips"))
                            return frame.minY <= size.height / 2 && frame.maxY > size.height / 2
                        } action: { centered in
                            if centered && index != offset { index = offset }
                        }
                }
            }
        }.coordinateSpace(name: "clips")
        if #available(iOS 17, *) { feed.scrollTargetBehavior(.paging) }
        else { feed }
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
            ZStack {
                if selected && active && started == title.catalogIdentity, let url = direct(index), let player = playback.players[url] {
                    ClipLayer(player: player)
                } else if selected && active && started == title.catalogIdentity, let id = youtube {
                    ClipEmbed(id: id, muted: muted, playing: !paused) { failedEmbeds.insert(id) }
                        .id(id).aspectRatio(16.0 / 9, contentMode: .fit)
                } else {
                    let url = info.background ?? info.poster ?? title.poster
                    if url?.host != nil {
                        ClipArtwork(background: info.background, poster: info.poster ?? title.poster)
                    } else {
                        Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
            }.frame(width: bounds.size.width, height: bounds.size.height)
                .clipped()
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
        for provider in providers {
            if Task.isCancelled { return }
            guard let item = try? await StremioServices.client.metadata(title, manifest: provider) else { continue }
            found = true
            result.merge(item)
            if result.restricted || result.direct != nil || result.youtube != nil { break }
        }
        guard !Task.isCancelled else { return }
        if !found { result.restricted = !Parental.allows(certification: nil, genres: []) }
        previews[title.catalogIdentity] = result
        sync()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        #if targetEnvironment(simulator)
        if DemoCatalog.enabled { titles = DemoCatalog.titles; return }
        #endif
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
        titles = candidates.filter { seen.insert($0.catalogIdentity).inserted }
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
