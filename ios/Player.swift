import AVKit
import KSPlayer
import MediaPlayer
import SwiftUI

extension Notification.Name {
    static let oledPlayback = Notification.Name("net.lycro.stremiooled.playback")
}

// Only catalog metadata travels with the event. Add-on URLs may contain credentials.
struct PlaybackSnapshot {
    enum Phase { case playing, paused, buffering, stopped }
    let videoID: String?
    let mediaTitle: String
    let position: Double
    let duration: Double?
    let rate: Float
    let phase: Phase
}

// MARK: - Stremio account sync (Trakt scrobble events + library watch progress)

// Mirrors stremio-core: analytics.rs (Event -> {eventName, eventTime, eventNumber, app, ...data}),
// PlayerAnalyticsContext (libItemID/libItemType/libItemName/videoId/time/duration/hasTrakt), and
// LibraryItem/LibraryItemState (ms offsets, ISO dates). Sent to https://api.strem.io/api/{events,datastorePut}.
fileprivate final class StremioSync {
    let destination: ViewerLibrary
    let libItemID: String
    let libItemType: String
    let libItemName: String
    let videoID: String
    private var eventNumber = 0
    private var lastEvent: String?
    private var delivery: Task<Void,Never>?
    private var flagged = false

    private static let installationID: String = {
        let key = "stremio.installationId"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let fresh = UUID().uuidString.lowercased()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }()
    private static let visitID = UUID().uuidString.lowercased()

    init(destination: ViewerLibrary, videoID: String, parentID: String, mediaType: String, mediaTitle: String) {
        self.destination = destination
        self.videoID = videoID
        // Trakt events and progress use the full parent ID, including provider prefixes.
        libItemID = parentID
        libItemType = mediaType
        libItemName = mediaTitle.components(separatedBy: " · ").first ?? mediaTitle
    }

    private static func ms(_ seconds: Double) -> Int64 {
        PlaybackTime.milliseconds(seconds)
    }

    private static func iso(_ date: Date) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.string(from: date)
    }

    private static func int64(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? 0
    }

    func event(_ name: String, time: Double, duration: Double) {
        guard case .account(let authKey) = destination else { return }
        guard name != lastEvent else { return }
        lastEvent = name
        eventNumber += 1
        // Same shape as stremio-core-web: {eventName,eventTime,eventNumber,app,player:{AnalyticsContext}}.
        let app: API.Object = [
            "appType": "stremio-native-oled", "appVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
            "shellVersion": "ios", "systemLanguage": Locale.current.language.languageCode?.identifier ?? "en",
            "installationID": Self.installationID, "visitID": Self.visitID, "url": "/player"
        ]
        let player: API.Object = [
            "libItemID": libItemID, "libItemType": libItemType, "libItemName": libItemName,
            "libItemVideoID": videoID, "libItemTimeOffset": Self.ms(time), "libItemTimeDuration": Self.ms(duration),
            "deviceType": "phone", "deviceName": "iPhone", "playerDuration": Self.ms(duration),
            "playerVideoWidth": 0, "playerVideoHeight": 0, "hasTrakt": true
        ]
        let payload: API.Object = [
            "eventName": name, "eventTime": Int64(Date().timeIntervalSince1970 * 1000), "eventNumber": eventNumber,
            "app": app, "player": player
        ]
        let body: API.Object = ["authKey": authKey, "events": [payload]]
        let prior = delivery
        delivery = Task {
            await prior?.value
            do { _ = try await API.account("events", body) }
            catch let issue as API.ServerError where issue.isInvalidSession {
                await MainActor.run { NotificationCenter.default.post(name:.playbackSessionExpired,object:nil) }
            } catch { /* Avoid resending events with ambiguous receipts. */ }
        }
    }

    func saveProgress(time: Double, duration: Double, watchedDelta: Double, finished: Bool) {
        guard duration.isFinite, duration > 0 else { return }
        let shouldFlag = !flagged && (finished || time / duration > 0.9)
        if shouldFlag { flagged = true }
        let key = destination, id = libItemID, type = libItemType, name = libItemName, video = videoID
        let mutation = LibraryMutation(id:id,name:name,type:type,
            action:.progress(video, finished ? 0 : Self.ms(time), Self.ms(duration), Self.ms(watchedDelta),shouldFlag))
        Task { try? await key.mutate(mutation) }
    }
}

// MARK: - Playback session

struct TrackChoice: Hashable {
    let index: Int32
    let name: String
    let code: String
}

// Position/duration tick 4x a second. They live in their own object so only the timeline re-renders;
// rebuilding the whole Cinema body (and its Menus) every tick made menu taps get lost.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var position = 0.0
    @Published fileprivate(set) var duration = 0.0
    @Published fileprivate(set) var bufferedUntil = 0.0
}

// Player preferences shared with Settings (keys are a cross-file contract).
enum PlayerPrefs {
    static var remember: Bool { ViewerPrefs.current.object(forKey: "player.remember") as? Bool ?? true }
    static var autoNext: Bool { ViewerPrefs.current.object(forKey: "player.autoNext") as? Bool ?? true }
    static var defaultSpeed: Float {
        let value = ViewerPrefs.current.object(forKey: "player.defaultSpeed") as? Double ?? 1
        return value.isFinite && (0.1...8).contains(value) ? Float(value) : 1
    }
    static var audioLang: String { ViewerPrefs.preferredAudioLanguage }
    static var subLang: String { ViewerPrefs.current.string(forKey: "player.preferredSubLang") ?? "en" }

}

// KSPlayer engine: KSAVPlayer (AVPlayer) for compatible media, KSMEPlayer (FFmpeg) when AVPlayer fails
// (MKV, HEVC in odd containers, EAC3/DTS, ASS). KSPlayerLayer switches engines on the first error itself.
@MainActor
private final class PlaybackSession: ObservableObject, KSPlayerLayerDelegate {
    let videoID: String?
    let sourceDescription: String
    let mediaTitle: String
    let mediaType: String
    private let url: URL
    private var engine: (any PlaybackEngine)?
    private var layer: KSPlayerLayer? { (engine as? HybridPlaybackEngine)?.layer }
    private var probe: Task<Void,Never>?
    private var probeTimeout: Task<Void,Never>?
    private var remuxPlan = RemuxPlan.disabled
    private var probeID: UUID?
    private var decoderID: ObjectIdentifier?
    private var userPaused = false
    private var heldRate: Float?
    private var restoreRateOnPlay = false

    private func checkpoint() -> PlaybackCheckpoint {
        func track(_ choice: TrackChoice?) -> PlaybackCheckpoint.Track? {
            choice.map { PlaybackCheckpoint.Track(name: $0.name, language: SubLang.normalize($0.code)) }
        }
        let audio = track(audioTracks.first { $0.index == currentAudio })
        let sub = captions.manual ? track(subtitleTracks.first { $0.index == currentSubtitle }) : nil
        return PlaybackCheckpoint(seconds: position, rate: speed, paused: userPaused,
                                  audio: audio, manualSubtitle: sub, aspect: aspectMode, audioDelay: audioDelay)
    }

    private func restore(_ state: PlaybackCheckpoint) {
        func match(_ wanted: PlaybackCheckpoint.Track, in choices: [TrackChoice]) -> Int32? {
            let tracks = choices.map { TrackKey(name: $0.name, language: SubLang.normalize($0.code)) }
            guard let slot = TrackKey(name: wanted.name, language: wanted.language).match(in: tracks) else { return nil }
            return choices[slot].index
        }
        if let audio = state.audio, let index = match(audio, in: audioTracks) { selectAudio(index) }
        if let sub = state.manualSubtitle {
            // A decoder-specific index is meaningless after the backend changes.
            if let index = match(sub, in: subtitleTracks) {
                selectSubtitle(index)
            } else {
                // This decoder lacks the track. Do not persist the fallback as a manual Off.
                captions.choose(.off, user: true)
                applyRenderer()
            }
        }
        applyAspect(state.aspect)
        setAudioDelay(state.audioDelay)
        lastTick = nil
        if state.seconds > 0, pendingResume == nil {
            engine?.seek(state.seconds, resume: !state.paused) { _ in }
        }
        if state.paused { engine?.pause() } else { engine?.setRate(state.rate) }
    }
    private weak var surface: UIView?
    @Published private(set) var pictureRect: CGRect = .zero
    private let metrics = PlaybackMetrics.shared
    private var startedAt: TimeInterval?
    private var lastSample = 0.0
    private var firstDisplay: NSKeyValueObservation?
    private var videoRectObservation: NSKeyValueObservation?

    private func measurePicture() {
        guard let surface, !surface.bounds.isEmpty, let player = layer?.player,
              let view = player.view, view.superview === surface else { return }
        var frame = view.frame
        if let av = player as? KSAVPlayer, !av.playerLayer.videoRect.isEmpty {
            frame = av.playerLayer.convert(av.playerLayer.videoRect, to: surface.layer)
        } else if aspectMode == .fit, player.naturalSize.width > 0, player.naturalSize.height > 0 {
            frame = AVMakeRect(aspectRatio: player.naturalSize, insideRect: view.frame)
        }
        frame = frame.intersection(surface.bounds)
        guard !frame.isEmpty else { return }
        // Surface extends behind system chrome. Convert into the safe content origin.
        frame = frame.offsetBy(dx: -surface.safeAreaInsets.left, dy: -surface.safeAreaInsets.top)
        if pictureRect != frame { pictureRect = frame }
    }

    private let resumeStore = ViewerPrefs.current
    private var resumeKey: String? { videoID.map { "resume." + $0 } }
    private var running = false
    private var completed = false
    fileprivate var sync: StremioSync?
    private var reported: PlaybackSnapshot.Phase?
    private var lastSave = Date()
    private var lastPublish = Date.distantPast
    private var watchedSinceSave = 0.0
    private var lastTick: Double?
    private var pendingResume: Double?
    private var audioSource: [MediaPlayerTrack] = []
    private var subtitleSource: [Int32: any SubtitleInfo] = [:]
    private var avSubtitleSource: [MediaPlayerTrack] = []
    private var aspectMode = AspectMode.fit
    private var audioPrefApplied = false
    var originalLanguage = ""
    private var candidates: [SubtitleCandidate] = []
    private var dispositions: [Int32: LocalTrackFlags] = [:]
    private var avLegible: AVMediaSelectionGroup?
    private weak var legibleItem: AVPlayerItem?
    private var trackTask: Task<Void, Never>?
    private var lastTrackRetry: TimeInterval = -.infinity
    @Published private(set) var captions = CaptionCoordinator()
    @Published private(set) var tracksReady = false
    var audioLanguage: String { audioTracks.first(where: { $0.index == currentAudio })?.code ?? "" }
    var subtitlePolicy: SubtitlePreference {
        SubtitlePreference(rawValue: resumeStore.string(forKey: "player.subtitlePolicy") ?? "full") ?? .full
    }
    let presence: PresenceMeta
    let clock = PlaybackClock()
    private(set) var position = 0.0
    private(set) var duration = 0.0

    // Extension point: called on every engine tick with (position, duration). Overlays such as
    // skip intro / up next / sleep timer can hook here without making Cinema re-render.
    var tickHandlers: [(Double, Double) -> Void] = []

    // Everything below changes rarely; each is only assigned when the value actually differs.
    @Published var failed = false
    @Published var ended = false
    @Published var playing = false
    @Published var buffering = true
    @Published var speed: Float = 1
    @Published var aspect = AspectMode.fit
    // "Dolby Vision" / "HDR10" / "HLG" / "4K" chips for the header, from the enabled video track.
    @Published private(set) var videoBadges: [String] = []
    // Positive = audio later. KSMEPlayer only (applied through KSOptions.videoDelay).
    @Published private(set) var audioDelay = 0.0
    @Published var audioTracks: [TrackChoice] = []
    @Published var subtitleTracks: [TrackChoice] = []
    @Published var currentAudio: Int32 = -1
    @Published var currentSubtitle: Int32 = -1
    // Skip segments: the list is fetched once; only the active one and the near-end flag are published.
    @Published private(set) var activeSegment: SkipSegment?
    @Published private(set) var nearEnd = false
    private var segments: [SkipSegment] = []
    private var segmentTask: Task<Void, Never>?
    private var autoSkipped: Set<Double> = []
    // Lock screen / Control Center: our own remote command targets and the static Now Playing fields.
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var nowPlayingBase: [String: Any] = [:]

    init(source: Source, videoID: String?, mediaTitle: String, mediaType: String, presence: PresenceMeta) {
        self.mediaTitle = mediaTitle
        self.mediaType = mediaType
        self.videoID = videoID
        self.presence = presence
        url = source.url
        sourceDescription = source.name
        speed = PlayerPrefs.defaultSpeed
        if PlayerPrefs.remember {
            audioDelay = max(-10, min(10, resumeStore.double(forKey: "player.audioDelay")))
            aspect = AspectMode(rawValue: resumeStore.string(forKey: "player.aspect") ?? "") ?? .fit
        } else if let videoID, resumeStore.bool(forKey: "sub.off." + videoID) {
            captions.choose(.off, user: true)
        }
    }

    // Seconds from the engine's clock, for the caption overlays.
    var currentSeconds: Double {
        let time = engine?.position ?? 0
        return time.isFinite && time > 0 ? time : 0
    }

    private var totalSeconds: Double {
        let total = engine?.duration ?? 0
        return total.isFinite && total > 0 ? total : 0
    }

    var canPip: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func attach(_ view: UIView) {
        surface = view
        installView()
    }

    // KSPlayerLayer re-parents the new engine's view next to the old one when it falls back to FFmpeg;
    // this also covers the first attach and any order of makeUIView vs. start().
    private func installView() {
        guard let surface, let view = layer?.player.view, view.superview !== surface else { return }
        view.frame = surface.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.translatesAutoresizingMaskIntoConstraints = true
        surface.addSubview(view)
        firstDisplay = (layer?.player as? KSAVPlayer)?.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] observed, _ in
            guard observed.isReadyForDisplay else { return }
            Task { @MainActor in
                guard let self, self.running, let start = self.startedAt,
                      (self.layer?.player as? KSAVPlayer)?.playerLayer === observed else { return }
                self.metrics.record(.avReadyForDisplayMs, PlaybackMetrics.elapsed(start))
                self.startedAt = nil
            }
        }
        videoRectObservation = (layer?.player as? KSAVPlayer)?.playerLayer.observe(\.videoRect, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.measurePicture() }
        }
        applyContentMode()
    }

    func start() {
        guard !running else { return }
        running = true
        startedAt = ProcessInfo.processInfo.systemUptime
        metrics.record(.start)
        metrics.memory()
        if url.isFileURL {
            let file = url
            Task { @MainActor [weak self] in
                let flags = await Task.detached(priority: .utility) { LocalTrackFlags.read(file) }.value
                guard let self, self.running, !flags.isEmpty else { return }
                self.dispositions = flags
                if self.tracksReady { self.loadTracks() }
            }
        }
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback)
        try? audio.setActive(true)
        if let key = resumeKey {
            let seconds = resumeStore.double(forKey: key)
            if seconds > 0 { pendingResume = seconds }
        }
        let defaults = ViewerPrefs.current
        remuxPlan = RemuxPlan.evaluate(enabled: defaults.bool(forKey: "player.remuxPlanning"),
                                       url: url, streams: nil)
        let route = PlaybackRoute.plan(url: url, enabled: defaults.bool(forKey: "player.nativeFirst"),
                                       forceFFmpeg: defaults.bool(forKey: "player.preferFFmpeg"),
                                       requiresFilter: defaults.bool(forKey: "player.audioBoost"))
        guard route == .probe else { open(route, defaults: defaults); return }
        let id = UUID()
        probeID = id
        let asset = AVURLAsset(url: url)
        probe = Task { @MainActor [weak self] in
            let playable = try? await asset.load(.isPlayable)
            guard !Task.isCancelled, let self, self.probeID == id else { return }
            self.open(.resolve(playable: playable), defaults: defaults)
        }
        probeTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self, self.probeID == id else { return }
            asset.cancelLoading()
            self.open(.hybrid, defaults: defaults)
        }
    }

    private func cancelProbe() {
        probeID = nil
        probe?.cancel()
        probeTimeout?.cancel()
        probe = nil
        probeTimeout = nil
    }

    private func open(_ route: PlaybackRoute, defaults: UserDefaults) {
        guard running, engine == nil else { return }
        cancelProbe()
        if route == .ffmpeg {
            KSOptions.firstPlayerType = KSMEPlayer.self
            KSOptions.secondPlayerType = nil
        } else {
            KSOptions.firstPlayerType = KSAVPlayer.self
            KSOptions.secondPlayerType = KSMEPlayer.self
        }
        KSOptions.isAutoPlay = true
        // Keep playing audio when backgrounded / locked (needs UIBackgroundModes audio).
        KSOptions.canBackgroundPlay = ViewerPrefs.current.object(forKey: "player.backgroundPlay") as? Bool ?? true
        let options = KSOptions()
        options.autoSelectEmbedSubtitle = false
        options.registerRemoteControll = false // we register our own targets below
        // Forward buffer: maxBufferDuration caps read-ahead; the start threshold stays small for fast starts.
        let buffer = defaults.object(forKey: "player.bufferSeconds") as? Double ?? 30
        options.maxBufferDuration = min(max(buffer, 5), 300)
        options.preferredForwardBufferDuration = min(options.preferredForwardBufferDuration, options.maxBufferDuration)
        options.isSecondOpen = true
        options.hardwareDecode = true
        // HDR off: tone-map to SDR. On: nil lets KSPlayer output the content's own range (HDR10/HLG/DV).
        if !(defaults.object(forKey: "player.hdr") as? Bool ?? true) { options.destinationDynamicRange = .sdr }
        // Night mode style compressor + makeup gain (FFmpeg filter; KSMEPlayer only).
        if defaults.bool(forKey: "player.audioBoost") {
            options.audioFilters = ["acompressor=threshold=0.1:ratio=4:attack=20:release=250:makeup=3"]
        }
        // "player.matchFrameRate": KSOptions.updateVideo only sets AVDisplayCriteria on tvOS/visionOS;
        // iOS has no display-mode switching API, so there is nothing to apply on iPhone.
        engine = HybridPlaybackEngine(KSPlayerLayer(url: url, isAutoPlay: true, options: options, delegate: self))
        installView()
        setupNowPlaying()
        NotificationCenter.default.post(name: .oledPresenceMeta, object: presence)
        publish()
    }

    // MARK: KSPlayerLayerDelegate

    func player(layer: KSPlayerLayer, state: KSPlayerState) {
        guard running else { return }
        installView()
        switch state {
        case .readyToPlay:
            let current = ObjectIdentifier(layer.player as AnyObject)
            let saved = decoderID.flatMap { $0 == current ? nil : checkpoint() }
            decoderID = current
            engine?.setRate(speed)
            applyContentMode()
            loadTracks(restoring: saved)
            applyAudioDelay()
        case .error:
            if !failed { failed = true }
        case .playedToTheEnd:
            if !ended { ended = true }
        default: break
        }
        let isPlaying = state.isPlaying
        let isBuffering = state == .initialized || state == .preparing || state == .readyToPlay || state == .buffering
        if playing != isPlaying { playing = isPlaying }
        if isPlaying, restoreRateOnPlay {
            restoreRateOnPlay = false
            engine?.setRate(speed)
        }
        if buffering != isBuffering { buffering = isBuffering }
        if !playing { lastTick = nil }
        publish()
    }

    func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) {
        guard running else { return }
        if let decoderID, decoderID != ObjectIdentifier(layer.player as AnyObject) { return }
        let time = currentTime.isFinite && currentTime > 0 ? currentTime : 0
        let total = totalTime.isFinite && totalTime > 0 ? totalTime : 0
        if let start = startedAt, layer.player is KSMEPlayer, let info = layer.player.dynamicInfo, info.displayFPS > 0 {
            metrics.record(.ffmpegFirstDisplaySampleMs, PlaybackMetrics.elapsed(start))
            startedAt = nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSample >= 15 {
            lastSample = now
            metrics.memory()
            if let info = layer.player.dynamicInfo {
                metrics.record(.droppedFrames, Int(clamping: info.droppedVideoFrameCount))
            }
        }
        position = time
        duration = total
        if clock.position != time { clock.position = time }
        if clock.duration != total { clock.duration = total }
        // Avoid implying that gaps in an AVPlayerItem's loaded ranges are buffered.
        var buffered = 0.0
        if let item = (layer.player as? KSAVPlayer)?.player.currentItem, total > 0 {
            for value in item.loadedTimeRanges {
                let range = value.timeRangeValue
                let start = range.start.seconds
                let end = start + range.duration.seconds
                if start <= time, time < end, end.isFinite {
                    buffered = min(total, end)
                    break
                }
            }
        }
        if clock.bufferedUntil != buffered { clock.bufferedUntil = buffered }
        for handler in tickHandlers { handler(time, total) }
        if segmentTask == nil, total > 0 {
            let id = videoID, type = mediaType
            segmentTask = Task { [weak self] in
                let found = await SkipSegments.fetch(videoID: id, mediaType: type, duration: total)
                guard !Task.isCancelled, let self, self.running else { return }
                self.segments = found
            }
        }
        updateSegments(time: time, total: total)
        let isPlaying = layer.state.isPlaying
        if isPlaying, let last = lastTick, time > last, time - last < 2 { watchedSinceSave += time - last }
        lastTick = isPlaying ? time : nil
        if let resume = pendingResume, total > 0, layer.player.isReadyToPlay {
            pendingResume = nil
            if resume < total - 5 { seek(to: resume) }
        }
        if audioTracks.isEmpty, time > 0, time < 10, trackTask == nil, now - lastTrackRetry >= 1 {
            lastTrackRetry = now
            loadTracks()
        }
        if currentPhase() != reported || Date().timeIntervalSince(lastPublish) >= 5 { publish() }
    }

    private func updateSegments(time: Double, total: Double) {
        let segment = segments.first { $0.contains(time) }
        if let segment, segment.kind == .intro || segment.kind == .recap,
           ViewerPrefs.current.bool(forKey: "player.skipIntroAuto"), !autoSkipped.contains(segment.start) {
            autoSkipped.insert(segment.start)
            seek(to: segment.end)
            return
        }
        if segment != activeSegment { activeSegment = segment }
        let near = total > 0 && time > 0 && (segment?.kind == .credits || total - time <= 30)
        if near != nearEnd { nearEnd = near }
    }

    func skipActiveSegment() {
        guard let segment = activeSegment else { return }
        seek(to: segment.end)
        activeSegment = nil
    }

    // Diagnostics for the stats overlay; read on demand (1 Hz while visible).
    func statsLines() -> [String] {
        guard let layer else { return ["No player"] }
        let player = layer.player
        func fourCC(_ code: FourCharCode) -> String {
            let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
            let text = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) ?? ""
            return text.isEmpty ? "?" : text
        }
        var lines = ["Engine: " + (player is KSMEPlayer ? "FFmpeg (KSMEPlayer)" : "AVPlayer (KSAVPlayer)")]
        if remuxPlan != .disabled {
            lines.append(remuxPlan == .needsInspection
                ? "Remux: local MKV needs track inspection (inactive)"
                : "Remux: ineligible input (inactive)")
        }
        let size = player.naturalSize
        if size.width > 0, let w = Int(exactly: size.width.rounded()), let h = Int(exactly: size.height.rounded()) {
            lines.append("Resolution: \(w)x\(h)")
        }
        let video = player.tracks(mediaType: .video).first { $0.isEnabled }
        let audio = player.tracks(mediaType: .audio).first { $0.isEnabled }
        if let video {
            lines.append(String(format: "Video: %@  %.3g fps", fourCC(video.codecType), video.nominalFrameRate))
            if video.bitRate > 0 { lines.append("Video bitrate (track): \(video.bitRate / 1000) kbps") }
        }
        if let audio { lines.append("Audio: " + fourCC(audio.codecType) + (audio.bitRate > 0 ? "  \(audio.bitRate / 1000) kbps" : "")) }
        if let info = player.dynamicInfo {
            lines.append(String(format: "Display: %.1f fps  dropped: %u", info.displayFPS, info.droppedVideoFrameCount))
            if info.videoBitrate > 0 || info.audioBitrate > 0 {
                lines.append("Bitrate: video \(info.videoBitrate / 1000) kbps, audio \(info.audioBitrate / 1000) kbps")
            }
        }
        lines.append("Speed: \(String(format: "%g", speed))x")
        return lines
    }

    func player(layer: KSPlayerLayer, finish error: Error?) {
        guard running else { return }
        // KSPlayerLayer already retried with KSMEPlayer; an error here means both engines failed.
        if error != nil {
            if !failed { failed = true }
        } else if !ended {
            ended = true
        }
    }

    func player(layer: KSPlayerLayer, bufferedCount: Int, consumeTime: TimeInterval) {}

    private func currentPhase() -> PlaybackSnapshot.Phase {
        if buffering { return .buffering }
        if playing { return .playing }
        return .paused
    }

    // MARK: Tracks

    func loadTracks(restoring saved: PlaybackCheckpoint? = nil) {
        trackTask?.cancel()
        trackTask = nil
        guard running, let player = layer?.player else { return }
        guard let av = player as? KSAVPlayer, let item = av.player.currentItem else {
            projectTracks(group: nil, forcedIDs: [])
            if let saved { restore(saved) }
            return
        }

        // Load metadata without blocking the playback delegate. A late result
        // must never be applied to another player item after decoder fallback.
        trackTask = Task { @MainActor [weak self] in
            let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            var forcedIDs = Set<Int32>()
            if group?.options.isEmpty != false {
                let subtitleIDs = Set(av.tracks(mediaType: .subtitle).map { $0.trackID })
                for track in item.tracks.compactMap({ $0.assetTrack }) where subtitleIDs.contains(track.trackID) {
                    guard !Task.isCancelled else { return }
                    if let flags = try? await track.load(.mediaCharacteristics),
                       flags.contains(.containsOnlyForcedSubtitles) {
                        forcedIDs.insert(track.trackID)
                    }
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.trackTask = nil
            guard self.running, let current = self.layer?.player as? KSAVPlayer,
                  current === av, current.player.currentItem === item else { return }
            self.projectTracks(group: group, forcedIDs: forcedIDs)
            if let saved { self.restore(saved) }
        }
    }

    private func projectTracks(group: AVMediaSelectionGroup?, forcedIDs: Set<Int32>) {
        guard let player = layer?.player else { return }
        func label(_ track: MediaPlayerTrack, _ fallback: Int) -> String {
            var parts: [String] = []
            if let language = track.language, !language.isEmpty { parts.append(language) }
            if !track.name.isEmpty, track.name != track.languageCode, !parts.contains(track.name) { parts.append(track.name) }
            return parts.isEmpty ? "Track \(fallback)" : parts.joined(separator: " · ")
        }
        func code(_ track: MediaPlayerTrack) -> String { track.languageCode ?? track.language ?? "" }
        audioSource = player.tracks(mediaType: .audio)
        let audio = audioSource.enumerated().map {
            TrackChoice(index: Int32($0.offset), name: label($0.element, $0.offset + 1), code: code($0.element))
        }
        if audio != audioTracks { audioTracks = audio }
        let enabledAudio = Int32(audioSource.firstIndex(where: { $0.isEnabled }) ?? -1)
        if enabledAudio != currentAudio { currentAudio = enabledAudio }

        var subtitles: [TrackChoice] = []
        candidates.removeAll()
        avLegible = nil
        legibleItem = nil
        subtitleSource = [:]
        avSubtitleSource = []
        if let infos = player.subtitleDataSouce?.infos {
            // KSMEPlayer: decoded text/bitmap cues are pulled with search(for:) and drawn by EmbeddedCaptions.
            for (offset, info) in infos.enumerated() {
                let index = Int32(offset)
                subtitleSource[index] = info
                let track = info as? MediaPlayerTrack
                let name = track.map { label($0, offset + 1) } ?? info.name
                let flags = track.flatMap { dispositions[$0.trackID] }
                candidates.append(SubtitleCandidate(index: index, language: track.map(code) ?? "", title: name,
                                                    forced: flags?.forced, isDefault: flags?.isDefault ?? false,
                                                    hearingImpaired: flags?.hearingImpaired ?? false))
                subtitles.append(TrackChoice(index: index, name: name.isEmpty ? "Track \(offset + 1)" : name,
                                             code: track.map(code) ?? ""))
            }
        } else {
            // KSAVPlayer: AVPlayer renders enabled legible tracks itself.
            if let group, !group.options.isEmpty {
                avLegible = group
                legibleItem = (player as? KSAVPlayer)?.player.currentItem
                for (i, option) in group.options.enumerated() {
                    let language = option.extendedLanguageTag ?? option.locale?.identifier ?? ""
                    let forced = option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                    let name = option.displayName + (forced ? " · Forced" : "")
                    subtitles.append(TrackChoice(index: Int32(i), name: name, code: language))
                    candidates.append(SubtitleCandidate(index: Int32(i), language: language, title: name,
                                                        forced: forced ? true : nil, isDefault: group.defaultOption == option,
                                                        hearingImpaired: option.hasMediaCharacteristic(.transcribesSpokenDialogForAccessibility)))
                }
            } else {
                avSubtitleSource = player.tracks(mediaType: .subtitle)
                for (offset, track) in avSubtitleSource.enumerated() {
                    let name = label(track, offset + 1)
                    let forced = forcedIDs.contains(track.trackID)
                    subtitles.append(TrackChoice(index: Int32(offset), name: name, code: code(track)))
                    candidates.append(SubtitleCandidate(index: Int32(offset), language: code(track), title: name,
                                                        forced: forced ? true : nil))
                }
            }
        }
        if subtitles != subtitleTracks { subtitleTracks = subtitles }
        updateVideoBadges(player.tracks(mediaType: .video).first { $0.isEnabled })
        applyPreferences()
        if !tracksReady { tracksReady = true }
    }

    private func updateVideoBadges(_ track: MediaPlayerTrack?) {
        var badges: [String] = []
        if let track {
            switch track.dynamicRange {
            case .dolbyVision: badges.append("Dolby Vision")
            case .hdr10: badges.append("HDR10")
            case .hlg: badges.append("HLG")
            default: break
            }
        }
        let size = track?.naturalSize ?? layer?.player.naturalSize ?? .zero
        if max(size.width, size.height) >= 3200 { badges.append("4K") }
        if badges != videoBadges { videoBadges = badges }
    }

    // Once per stream, when tracks first show up: preferred audio/subtitle language from Settings.
    private func applyPreferences() {
        if !audioPrefApplied, !audioTracks.isEmpty {
            audioPrefApplied = true
            let preferOriginal = resumeStore.object(forKey: "player.preferOriginal") as? Bool ?? true
            let tracks = audioTracks.filter { !$0.name.localizedCaseInsensitiveContains("commentary") &&
                !$0.name.localizedCaseInsensitiveContains("audio description") }
            let original = tracks.first { $0.name.localizedCaseInsensitiveContains("original") }
                ?? tracks.first { SubLang.matches(originalLanguage, code: $0.code) }
            let fallback = tracks.first { SubLang.matches(PlayerPrefs.audioLang, code: $0.code) }
            if let match = (preferOriginal ? original : nil) ?? fallback, match.index != currentAudio {
                selectAudio(match.index)
            }
        }
        applyCaptionPolicy()
    }

    private func applyCaptionPolicy() {
        if captions.manual {
            applyRenderer()
            return
        }
        let index = SubtitleCandidate.ranked(candidates, language: PlayerPrefs.subLang,
                                             audio: audioLanguage, mode: subtitlePolicy).first
        if let index {
            captions.choose(.embedded(index), user: false)
        } else if captions.owner != .external {
            captions.choose(.off, user: false)
        }
        applyRenderer()
    }

    func chooseAudio(_ index: Int32) {
        audioPrefApplied = true
        selectAudio(index)
        guard PlayerPrefs.remember, let track = audioTracks.first(where: { $0.index == index }) else { return }
        let code = SubLang.normalize(track.code)
        guard code.count == 2 else { return }
        resumeStore.set(code, forKey: "player.preferredAudioLang")
        resumeStore.set(false, forKey: "player.preferOriginal")
    }

    func chooseSubtitle(_ index: Int32) {
        selectSubtitle(index)
        guard PlayerPrefs.remember else { return }
        let language = subtitleTracks.first { $0.index == index }?.code ?? ""
        let code = SubLang.normalize(language)
        if index < 0 || code.count == 2 {
            resumeStore.set(index < 0 ? "" : code, forKey: "player.preferredSubLang")
        }
    }

    func selectAudio(_ index: Int32) {
        guard let player = layer?.player, audioSource.indices.contains(Int(index)) else { return }
        // Open the existential so select(track:) gets a concrete type.
        func pick<T: MediaPlayerTrack>(_ track: T) { player.select(track: track) }
        _openExistential(audioSource[Int(index)], do: pick)
        if currentAudio != index { currentAudio = index }
        applyCaptionPolicy()
    }

    func selectSubtitle(_ index: Int32) {
        if let videoID {
            if index < 0 { resumeStore.set(true, forKey: "sub.off." + videoID) }
            else { resumeStore.removeObject(forKey: "sub.off." + videoID) }
        }
        captions.choose(index < 0 ? .off : .embedded(index), user: true)
        applyRenderer()
    }

    func requestExternal(_ user: Bool) -> Bool {
        guard running, captions.choose(.external, user: user) else { return false }
        if user, let videoID { resumeStore.removeObject(forKey: "sub.off." + videoID) }
        applyRenderer()
        return true
    }

    private func applyRenderer() {
        var index: Int32 = -1
        if case .embedded(let selected) = captions.owner, candidates.contains(where: { $0.index == selected }) {
            index = selected
        }
        if let group = avLegible, let item = (layer?.player as? KSAVPlayer)?.player.currentItem {
            guard item === legibleItem else { return }
            let options = group.options
            index = CaptionCoordinator.safeSelection(index, count: options.count)
            item.select(index >= 0 ? options[Int(index)] : nil, in: group)
        } else if !avSubtitleSource.isEmpty {
            for (offset, track) in avSubtitleSource.enumerated() { track.isEnabled = Int32(offset) == index }
        } else {
            // Text tracks need to continue decoding in KSPlayer for instant switching.
            // Only the selected track is ever read by EmbeddedCaptions.
            if let old = subtitleSource[currentSubtitle], currentSubtitle != index { old.isEnabled = false }
            subtitleSource[index]?.isEnabled = true
        }
        if currentSubtitle != index { currentSubtitle = index }
    }

    // Embedded (FFmpeg-decoded) cues for the current time.
    func embeddedCues(at time: Double) -> [SubtitlePart] {
        guard time >= 0, let info = subtitleSource[currentSubtitle] else { return [] }
        return info.search(for: time)
    }

    var showsEmbeddedCues: Bool { subtitleSource[currentSubtitle] != nil }

    // MARK: Transport

    func togglePlay() {
        guard let layer else { return }
        userPaused = layer.state.isPlaying
        if userPaused {
            engine?.pause()
        } else {
            if duration > 0, position >= duration - 0.5 { seek(to: 0) }
            engine?.play(at: speed)
        }
        let isPlaying = layer.state.isPlaying
        if playing != isPlaying { playing = isPlaying }
        publish()
    }

    func seek(to seconds: Double) {
        guard let layer else { return }
        let total = totalSeconds
        guard total > 0 else { return }
        let target = min(max(0, seconds), total)
        position = target
        clock.position = target
        lastTick = nil
        let start = ProcessInfo.processInfo.systemUptime
        engine?.seek(target, resume: !userPaused && (layer.state.isPlaying || layer.state == .readyToPlay)) { ok in
            Task { @MainActor in
                PlaybackMetrics.shared.record(ok ? .seekCompletionMs : .seekCancelled, PlaybackMetrics.elapsed(start))
            }
        }
        publish()
    }

    func skip(_ delta: Double) { seek(to: position + delta) }

    func remotePlay() { if layer?.state.isPlaying == false { togglePlay() } }
    func remotePause() { if layer?.state.isPlaying == true { togglePlay() } }

    // Press-and-hold speed: changes the engine rate only; `speed` stays the rate to return to.
    func setTemporaryRate(_ rate: Float?) {
        // A held rate is transient. Releasing while paused must not resume AVPlayer.
        guard let layer else { return }
        if let rate {
            guard layer.state.isPlaying else { return }
            heldRate = rate
        } else {
            guard heldRate != nil else { return }
            heldRate = nil
            restoreRateOnPlay = !layer.state.isPlaying
            guard !restoreRateOnPlay else { return }
        }
        engine?.setRate(rate ?? speed)
        updateNowPlaying(time: currentSeconds, total: totalSeconds, rate: rate ?? speed)
    }

    // MARK: Now Playing / remote commands

    private func setupNowPlaying() {
        var base: [String: Any] = [MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue]
        if let episode = presence.episodeLine, !episode.isEmpty {
            base[MPMediaItemPropertyTitle] = episode
            base[MPMediaItemPropertyArtist] = presence.showName
            base[MPMediaItemPropertyAlbumTitle] = presence.showName
        } else {
            base[MPMediaItemPropertyTitle] = presence.showName
        }
        nowPlayingBase = base
        if let poster = presence.poster {
            Task { [weak self] in
                guard let image = await CachedArtwork.nowPlaying(poster) else { return }
                guard let self, self.running else { return }
                self.nowPlayingBase[MPMediaItemPropertyArtwork] =
                    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlaying(time: self.currentSeconds, total: self.totalSeconds)
            }
        }

        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlaybackSession, MPRemoteCommandEvent) -> Void) {
            command.isEnabled = true
            let target = command.addTarget { [weak self] event in
                guard self != nil else { return .commandFailed }
                Task { @MainActor [weak self] in if let self { action(self, event) } }
                return .success
            }
            remoteTargets.append((command, target))
        }
        add(center.playCommand) { s, _ in s.remotePlay() }
        add(center.pauseCommand) { s, _ in s.remotePause() }
        add(center.togglePlayPauseCommand) { s, _ in s.togglePlay() }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        add(center.skipForwardCommand) { s, _ in s.skip(10) }
        add(center.skipBackwardCommand) { s, _ in s.skip(-10) }
        add(center.changePlaybackPositionCommand) { s, event in
            if let e = event as? MPChangePlaybackPositionCommandEvent { s.seek(to: e.positionTime) }
        }
        updateNowPlaying(time: 0, total: 0)
    }

    private func updateNowPlaying(time: Double, total: Double, rate: Float? = nil) {
        guard running else { return }
        var info = nowPlayingBase
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = time
        if total > 0 { info[MPMediaItemPropertyPlaybackDuration] = total }
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? Double(rate ?? heldRate ?? speed) : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func teardownNowPlaying() {
        for (command, target) in remoteTargets { command.removeTarget(target) }
        remoteTargets = []
        nowPlayingBase = [:]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // Sleep timer: pause and push progress (publish saves resume + Trakt pause/progress).
    func pauseForSleep() {
        guard let layer, layer.state.isPlaying else { return }
        userPaused = true
        engine?.pause()
        if playing { playing = false }
        lastTick = nil
        publish()
    }

    func setSpeed(_ value: Float) {
        if speed != value { speed = value }
        if engine?.playing == true { engine?.setRate(value) }
        publish()
    }

    var supportsAudioDelay: Bool { layer?.player is KSMEPlayer }

    func setAudioDelay(_ value: Double) {
        let rounded = (min(max(value, -5), 5) * 10).rounded() / 10
        if audioDelay != rounded { audioDelay = rounded }
        applyAudioDelay()
    }

    // videoClockSync shows video videoDelay seconds later than audio; audio later == video earlier.
    private func applyAudioDelay() {
        layer?.options.videoDelay = -audioDelay
    }

    func toggleFill() { aspect = aspect == .fill ? .fit : .fill }

    // Fit / Fill use the engine's content mode; fixed ratios stretch the view into a centred box of that ratio.
    func applyAspect(_ mode: AspectMode) {
        guard aspectMode != mode else { return }
        aspectMode = mode
        applyContentMode()
    }

    fileprivate func applyContentMode() {
        guard let player = layer?.player, let view = player.view else { return }
        let mode: UIView.ContentMode
        if let ratio = aspectMode.ratio, let bounds = surface?.bounds, bounds.width > 0, bounds.height > 0 {
            mode = .scaleToFill
            var size = CGSize(width: bounds.width, height: bounds.width / ratio)
            if size.height > bounds.height { size = CGSize(width: bounds.height * ratio, height: bounds.height) }
            view.autoresizingMask = []
            view.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                width: size.width, height: size.height)
        } else {
            mode = aspectMode == .fill ? .scaleAspectFill : .scaleAspectFit
            if let bounds = surface?.bounds, view.superview === surface { view.frame = bounds }
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        if player.contentMode != mode { player.contentMode = mode }
        view.clipsToBounds = true
        Task { @MainActor [weak self] in self?.measurePicture() }
    }

    func togglePip() {
        guard let layer, canPip else { return }
        layer.isPipActive.toggle()
    }

    private func publish(stopping: Bool = false) {
        guard running || stopping else { return }
        lastPublish = Date()
        let time = currentSeconds
        let total = totalSeconds
        if !completed, let key = resumeKey, time > 0 {
            resumeStore.set(time, forKey: key)
        }
        let phase: PlaybackSnapshot.Phase = stopping ? .stopped : currentPhase()
        let event = PlaybackSnapshot(videoID: videoID, mediaTitle: mediaTitle, position: time,
            duration: total > 0 ? total : nil, rate: phase == .playing ? speed : 0, phase: phase)
        NotificationCenter.default.post(name: .oledPlayback, object: event)
        if !stopping { updateNowPlaying(time: time, total: total) }
        report(phase, time: time, total: total)
    }

    // traktPlaying on play/resume, traktPaused on pause/stop; progress saved on transitions and every 30s.
    private func report(_ phase: PlaybackSnapshot.Phase, time: Double, total: Double) {
        guard let sync, phase != .buffering else { return }
        if phase != reported {
            let wasPlaying = reported == .playing
            reported = phase
            switch phase {
            case .playing: sync.event("traktPlaying", time: time, duration: total)
            case .paused, .stopped:
                if wasPlaying { sync.event("traktPaused", time: time, duration: total) }
                saveProgress(time: time, total: total)
            case .buffering: break
            }
        } else if phase == .playing, Date().timeIntervalSince(lastSave) >= 30 {
            saveProgress(time: time, total: total)
        }
    }

    private func saveProgress(time: Double, total: Double) {
        guard let sync, time > 0 || completed else { return }
        sync.saveProgress(time: time, duration: total, watchedDelta: watchedSinceSave, finished: completed)
        watchedSinceSave = 0
        lastSave = Date()
    }

    func stop(finished: Bool = false) {
        guard running else { return }
        cancelProbe()
        firstDisplay = nil
        videoRectObservation = nil
        metrics.memory()
        metrics.record(.stop)
        completed = finished
        if finished, let key = resumeKey { resumeStore.removeObject(forKey: key) }
        if !finished { engine?.pause() }
        publish(stopping: true)
        running = false
        trackTask?.cancel()
        trackTask = nil
        avLegible = nil
        legibleItem = nil
        segmentTask?.cancel()
        segmentTask = nil
        engine?.stop()
        engine = nil
        decoderID = nil
        userPaused = false
        subtitleSource = [:]
        avSubtitleSource = []
        audioSource = []
        teardownNowPlaying()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Video surface

enum AspectMode: String, CaseIterable, Hashable {
    case fit, fill, wide, standard, scope
    var label: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill"
        case .wide: return "16:9"
        case .standard: return "4:3"
        case .scope: return "2.35:1"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .fit, .fill: return nil
        case .wide: return 16.0 / 9.0
        case .standard: return 4.0 / 3.0
        case .scope: return 2.35
        }
    }
}

// Re-lays out fixed-ratio framing on rotation / size changes.
private final class VideoSurfaceView: UIView {
    var onLayout: (@MainActor () -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

private struct VideoSurface: UIViewRepresentable {
    let session: PlaybackSession
    let aspect: AspectMode
    func makeUIView(context: Context) -> VideoSurfaceView {
        let view = VideoSurfaceView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        view.onLayout = { [weak session] in session?.applyContentMode() }
        session.attach(view)
        return view
    }
    func updateUIView(_ view: VideoSurfaceView, context: Context) {
        session.attach(view)
        session.applyAspect(aspect)
    }
}

// Embedded subtitle cues decoded by KSMEPlayer (SRT/ASS/WebVTT text and PGS/VobSub bitmaps).
private struct EmbeddedCaptions: View {
    @ObservedObject var session: PlaybackSession
    let lifted: Bool
    @AppStorage("sub.delay") private var delay = 0.0
    let titleDelay: Double
    var body: some View {
        ZStack {
            if session.showsEmbeddedCues {
                TimelineView(.periodic(from: .now, by: 0.12)) { _ in
                    // Positive delay shows subtitles later.
                    let parts = session.embeddedCues(at: session.currentSeconds - delay - titleDelay)
                    let text = parts.compactMap { $0.text?.string }.filter { !$0.isEmpty }.joined(separator: "\n")
                    let images = parts.compactMap { $0.image }
                    ZStack {
                        if !images.isEmpty {
                            VStack(spacing: 4) {
                                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 160)
                                }
                            }
                            .padding(.horizontal, 24).padding(.bottom, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                        if !text.isEmpty { SubtitleText(text, lifted: lifted) }
                    }
                    .animation(.easeInOut(duration: 0.2), value: lifted)
                }
            }
        }
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum Orientation {
    static func request(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

private func clockText(_ seconds: Double) -> String {
    guard seconds >= 0, let total = Int(exactly: seconds.rounded(.towardZero)) else { return "--:--" }
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

// MARK: - Player screen

struct Cinema: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var profile: Profile
    @StateObject private var session: PlaybackSession
    private let mediaType: String
    private let showName: String?
    private let episodeTitle: String?
    private let onEnd: () -> Void
    private let nextTitle: String?
    private let nextThumbnail: URL?
    @State private var captionRate = CaptionRate.original
    @AppStorage private var titleDelay: Double
    @AppStorage("player.autoNext") private var autoNext = true
    @State private var controls = true
    @State private var scrubbing = false
    @State private var addonSubtitles = false
    @State private var hideToken = 0
    // Open Menus. While > 0 the auto-hide timer must not remove the overlay (that dismisses the menu
    // mid-tap and the selection is lost).
    @State private var openMenus = 0
    @State private var endedWithoutAdvance = false
    @State private var didFinish = false
    @AppStorage("player.gestures") private var gesturesOn = true
    @StateObject private var sleep = SleepTimer()
    @State private var locked = false
    @State private var showStats = false
    @State private var showSubtitleStyle = false
    @State private var upNextDismissed = false
    @AppStorage("keys.play") private var playKey = "Space"
    @AppStorage("keys.rewind") private var rewindKey = "Left"
    @AppStorage("keys.forward") private var forwardKey = "Right"
    @AppStorage("sub.placement") private var placement = "Inside"
    @AppStorage("sub.bottomOffset") private var inset = 0.0
    @AppStorage("sub.adjustment") private var adjustment = 0.0
    @AppStorage("sub.top") private var atTop = false
    @AppStorage("sub.size") private var captionScale = 1.0
    @AppStorage("sub.spacing") private var lineSpacing = 0.0
    @AppStorage("player.hdr") private var hdrEnabled = true
    @State private var layout = PlayerLayoutCoordinator()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalClass
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var toast: String?
    @State private var toastToken = 0
    private let poster: URL?
    private let parentID: String?

    fileprivate static let accent = NetflixTheme.accent
    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    init(source: Source, videoID: String?, parentID: String? = nil, mediaTitle: String = "Video", mediaType: String = "movie",
         showName: String? = nil, episodeTitle: String? = nil, poster: URL? = nil,
         nextTitle: String? = nil, nextThumbnail: URL? = nil, onEnd: @escaping () -> Void) {
        let meta = PresenceMeta(showName: showName ?? mediaTitle, episodeLine: episodeTitle, poster: poster)
        _session = StateObject(wrappedValue: PlaybackSession(source: source, videoID: videoID, mediaTitle: mediaTitle,
                                                             mediaType: mediaType, presence: meta))
        self.mediaType = mediaType
        self.parentID = parentID
        self.showName = showName
        self.episodeTitle = episodeTitle
        self.poster = poster
        self.onEnd = onEnd
        self.nextTitle = nextTitle
        self.nextThumbnail = nextThumbnail
        _titleDelay = AppStorage(wrappedValue: 0.0, "sub.titleDelay." + (videoID ?? ""))
    }

    private var titleParts: (String, String?) {
        if let showName { return (showName, episodeTitle) }
        let parts = session.mediaTitle.components(separatedBy: " · ")
        guard parts.count > 1 else { return (session.mediaTitle, episodeTitle) }
        return (parts[0], parts.dropFirst().joined(separator: " · "))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(session: session, aspect: session.aspect).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .onTapGesture(count: 2) { session.toggleFill() }
                .onTapGesture {
                    openMenus = 0 // a tap outside closes any open menu
                    controls.toggle()
                    scheduleHide()
                }
            // Swipe/pinch/double-tap gestures; when off, the tap layer above still toggles controls.
            PlayerGestureHost(clock: session.clock, enabled: gesturesOn && !locked,
                              onSeek: { session.seek(to: $0); scheduleHide() },
                              onSkip: { session.skip($0); scheduleHide() },
                              onToggleControls: { openMenus = 0; controls.toggle(); scheduleHide() },
                              onToggleFill: { session.toggleFill() },
                              onTogglePlay: { session.togglePlay(); scheduleHide() },
                              onHoldSpeed: { session.setTemporaryRate($0) })
                .ignoresSafeArea()
            if controls && !locked {
                LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.24), .black.opacity(0.24), .black.opacity(0.9)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea().allowsHitTesting(false)
            }
            if !locked && openMenus == 0 && !endedWithoutAdvance && !showSubtitleStyle {
                HStack {
                    Button("Play or pause") { session.togglePlay(); scheduleHide() }.externalKey(playKey)
                    Button("Back 10 seconds") { session.skip(-10); scheduleHide() }.externalKey(rewindKey)
                    Button("Forward 10 seconds") { session.skip(10); scheduleHide() }.externalKey(forwardKey)
                }.opacity(0).accessibilityHidden(true).allowsHitTesting(false)
            }
            captionPlane
            if session.buffering {
                ProgressView().tint(.white).scaleEffect(1.6).allowsHitTesting(false)
            }
            overlay
            if locked { LockedOverlay { withAnimation { locked = false }; controls = true; scheduleHide() } }
        }
        .coordinateSpace(name: "Cinema.safe")
        .onPreferenceChange(PlayerLayoutCoordinator.Frames.self) { layout.frames = $0 }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: toast)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: session.activeSegment)
        .sheet(isPresented: $showSubtitleStyle, onDismiss: { scheduleHide() }) {
            NavigationStack { SubtitleSettingsPanel(titleDelay: session.videoID == nil ? nil : $titleDelay) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: controls)
        .onChange(of: session.aspect) { mode in
            if PlayerPrefs.remember { ViewerPrefs.current.set(mode.rawValue, forKey: "player.aspect") }
        }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            if let id = session.videoID, let parentID, !parentID.isEmpty,
               let key = profile.viewerLibrary {
                session.sync = StremioSync(destination: key, videoID: id, parentID: parentID, mediaType: mediaType, mediaTitle: showName ?? session.mediaTitle)
            }
            Orientation.request(.landscape)
            sleep.onFire = { [weak session] in Task { @MainActor [weak session] in session?.pauseForSleep() } }
            session.originalLanguage = OriginalLanguage.get(parentID ?? session.videoID ?? "")
            session.start()
            scheduleHide()
        }
        .onDisappear {
            sleep.set(.off)
            sleep.onFire = nil
            session.stop()
            Orientation.request(.portrait)
        }
        .onChange(of: session.playing) { _ in scheduleHide() }
        .onChange(of: voiceOver) { active in
            if active { controls = true }
            scheduleHide()
        }
        .onChange(of: addonSubtitles) { if !$0 { scheduleHide() } }
        .onChange(of: openMenus) { count in if count == 0 { scheduleHide() } }
        .onChange(of: session.ended) { ended in
            guard ended else { return }
            if sleep.isEndOfEpisode {
                // Sleep "end of episode": stop here, never auto-advance.
                sleep.episodeEnded()
                session.stop(finished: true)
                endedWithoutAdvance = true
                controls = true
                return
            }
            if mediaType != "series" || nextTitle == nil || (autoNext && !upNextDismissed) {
                finish()
            } else {
                // Auto-next off: save as finished but stay on screen; the Next button still advances.
                session.stop(finished: true)
                endedWithoutAdvance = true
                controls = true
            }
        }
        .alert("Unable to play this stream", isPresented: $session.failed) {
            Button("Close") { dismiss() }
        } message: {
            Text("The stream URL couldn’t be opened. Try another source.")
        }
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        session.stop(finished: true)
        dismiss()
        onEnd()
    }

    private func scheduleHide() {
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            guard token == hideToken, !voiceOver, session.playing, !scrubbing, !addonSubtitles, !showSubtitleStyle,
                  openMenus == 0 else { return }
            controls = false
        }
    }

    private func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if token == toastToken { toast = nil }
        }
    }

    private var showUpNext: Bool {
        mediaType == "series" && nextTitle != nil && autoNext && session.nearEnd && !upNextDismissed && !endedWithoutAdvance
            && !sleep.isEndOfEpisode && !locked
    }

    // Bottom-right: skip-segment button, or the up-next card near the end.
    private var cornerCards: some View {
        VStack(alignment: .trailing, spacing: 12) {
            if showUpNext {
                UpNextCard(title: nextTitle ?? "Next episode", subtitle: showName ?? titleParts.0, thumbnail: nextThumbnail ?? poster, clock: session.clock,
                           onPlay: { finish() }, onCancel: { upNextDismissed = true })
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if let segment = session.activeSegment, !locked {
                SkipButton(segment: segment) { session.skipActiveSegment(); scheduleHide() }
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .playerRegion(.cards)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showUpNext)
    }

    private func menuOpened() { openMenus += 1 }
    private func menuClosed() { openMenus = max(0, openMenus - 1) }

    // MARK: Overlay

    private var captionPlane: some View {
        GeometryReader { proxy in
            let visible = controls && !locked
            let offset = placement == "Custom" ? adjustment : inset
            let rect = layout.captions(in: proxy.size, picture: session.pictureRect, controls: visible,
                                       top: atTop, placement: placement, offset: CGFloat(offset),
                                       lineBlock: CGFloat(50 * captionScale + lineSpacing + 24))
            let hdr = hdrEnabled && session.videoBadges.contains { $0 == "Dolby Vision" || $0 == "HDR10" || $0 == "HLG" }
            ZStack {
                EmbeddedCaptions(session: session, lifted: visible, titleDelay: titleDelay)
                if let id = session.videoID {
                    ExternalCaptions(time: { session.currentSeconds }, videoID: id, mediaType: mediaType,
                                     sourceDescription: session.sourceDescription, rate: $captionRate, titleDelay: $titleDelay,
                                     showing: $addonSubtitles, lifted: visible,
                                     enabled: session.captions.owner == .external,
                                     autoSelect: session.tracksReady && session.captions.owner == .off && !session.captions.manual,
                                     policy: session.subtitlePolicy, audio: session.audioLanguage,
                                     claim: { session.requestExternal($0) }, disable: { session.chooseSubtitle(-1) })
                }
            }
            .environment(\.useHDRCaptionWhite, hdr)
            .frame(width: rect.width, height: rect.height)
            .clipped()
            .position(x: rect.midX, y: rect.midY)
            .task(id: layout.frames) {
                guard session.captions.owner != .off else { return }
                let collision = rect.isEmpty || layout.frames.values.contains { $0.intersects(rect) }
                PlaybackMetrics.shared.record(.captionRegionCollision, collision ? 1 : 0)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: rect)
        }
        .allowsHitTesting(false)
    }

    private var overlay: some View {
        let visible = controls && !locked
        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                if visible { header }
                if !locked, let toast {
                    PlayerToast(text: toast).lineLimit(1)
                } else if showStats && !locked && (verticalClass != .compact || !visible) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        StatsOverlay(lines: session.statsLines())
                    }
                }
            }.playerRegion(.header)
            if verticalClass != .compact || session.captions.owner == .off {
                Spacer(minLength: 0)
            }
            if visible && !(showUpNext && verticalClass == .compact) {
                transport.playerRegion(.transport)
            }
            Spacer(minLength: 0)
            cornerCards
            if visible { footer.playerRegion(.footer) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .foregroundColor(.white)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 2) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward").font(.title2.weight(.semibold)).frame(width: 44, height: 44)
            }.accessibilityLabel("Close video")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: titleParts.0).font(.headline.weight(.bold)).lineLimit(1)
                if let episode = titleParts.1 {
                    Text(verbatim: episode).font(.subheadline).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                }
            }
            .minimumScaleFactor(0.75)
            Spacer()
            if verticalClass == .compact {
                CinemaSleepMenu(timer: sleep, opened: menuOpened, closed: menuClosed)
                    .frame(minWidth: 44, minHeight: 44).accessibilityLabel("Sleep timer")
            }
            Menu {
                ForEach(session.videoBadges, id: \.self) { badge in
                    Text("Source: \(badge)")
                }
                if verticalClass != .compact {
                    Menu("Sleep timer") {
                        ForEach(SleepTimer.Option.allCases) { option in
                            Button { sleep.set(option) } label: {
                                if option == sleep.option { Label(option.label, systemImage: "checkmark") }
                                else { Text(option.label) }
                            }
                        }
                    }
                }
                Toggle(isOn: $showStats) { Label("Playback information", systemImage: "chart.bar.doc.horizontal") }.tint(NetflixTheme.accent)
                    .onAppear(perform: menuOpened).onDisappear(perform: menuClosed)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
            }.accessibilityLabel("More")
            ControlsLockButton(locked: Binding(get: { locked }, set: { value in
                locked = value
                if value { openMenus = 0; controls = false }
            }))
            if session.canPip {
                Button { session.togglePip() } label: {
                    Image(systemName: "pip.enter").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel("Picture in Picture")
            }
            AirPlayButton().frame(width: 44, height: 44)
        }
    }

    private var transport: some View {
        HStack(spacing: 28) {
            Button { session.skip(-10); scheduleHide() } label: {
                Image(systemName: "gobackward.10").font(.system(size: 26, weight: .medium)).frame(width: 52, height: 52)
                    .background(.black.opacity(0.55), in: Circle())
            }.accessibilityLabel("Back 10 seconds")
            Button { session.togglePlay(); scheduleHide() } label: {
                Image(systemName: session.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 68, height: 68).background(.white, in: Circle())
            }.accessibilityLabel(session.playing ? "Pause" : "Play")
            .disabled(endedWithoutAdvance)
            Button { session.skip(10); scheduleHide() } label: {
                Image(systemName: "goforward.10").font(.system(size: 26, weight: .medium)).frame(width: 52, height: 52)
                    .background(.black.opacity(0.55), in: Circle())
            }.accessibilityLabel("Forward 10 seconds")
        }
        .opacity(session.buffering || endedWithoutAdvance ? 0 : 1)
        .allowsHitTesting(!session.buffering && !endedWithoutAdvance)
        .accessibilityHidden(session.buffering || endedWithoutAdvance)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            PlayerTimeline(clock: session.clock, scrubbing: $scrubbing,
                           seek: { session.seek(to: $0) }, done: { scheduleHide() })
            HStack(spacing: 0) {
                speedMenu
                Spacer(minLength: 0)
                aspectMenu
                if session.supportsAudioDelay { audioDelayMenu }
                if session.audioTracks.count > 1 { audioMenu }
                subtitlesMenu
                if mediaType == "series", nextTitle != nil {
                    Button { finish() } label: {
                        Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Next episode")
                }
            }
            .font(.title3)
        }
    }

    // Menus use an inline Picker bound to the session: SwiftUI applies the selection on tap and draws
    // the checkmark itself. Content only depends on Equatable values that change rarely.
    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { session.speed }, set: {
                if PlayerPrefs.remember { ViewerPrefs.current.set(Double($0), forKey: "player.defaultSpeed") }
                session.setSpeed($0); showToast("Speed " + speedLabel($0)); scheduleHide()
            })) {
                ForEach(Self.speeds, id: \.self) { value in
                    Text(speedLabel(value)).tag(value)
                }
            }
            .pickerStyle(.inline)
            .onAppear(perform: menuOpened).onDisappear(perform: menuClosed)
        } label: {
            Text(String(format: "%g×", session.speed))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .padding(.horizontal, 10).frame(minHeight: 30)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                .frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel("Playback speed").accessibilityValue(speedLabel(session.speed))
    }

    private var aspectMenu: some View {
        Menu {
            Picker("Aspect ratio", selection: Binding(get: { session.aspect }, set: {
                session.aspect = $0; showToast($0.label); scheduleHide()
            })) {
                ForEach(AspectMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .onAppear(perform: menuOpened).onDisappear(perform: menuClosed)
        } label: {
            Image(systemName: "aspectratio").frame(width: 44, height: 44)
        }.accessibilityLabel("Aspect ratio")
    }

    private var audioDelayMenu: some View {
        Menu {
            Group {
                Button { changeAudioDelay(0.1) } label: { Label("Audio later (+0.1s)", systemImage: "plus") }
                Button { changeAudioDelay(-0.1) } label: { Label("Audio earlier (−0.1s)", systemImage: "minus") }
                Button { changeAudioDelay(-session.audioDelay) } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
            }
            .onAppear(perform: menuOpened).onDisappear(perform: menuClosed)
        } label: {
            Image(systemName: "waveform.badge.plus").frame(width: 44, height: 44)
        }.accessibilityLabel("Audio delay")
    }

    private func changeAudioDelay(_ step: Double) {
        session.setAudioDelay(session.audioDelay + step)
        if PlayerPrefs.remember { ViewerPrefs.current.set(session.audioDelay, forKey: "player.audioDelay") }
        showToast(String(format: "Audio delay %+.1fs", session.audioDelay))
        scheduleHide()
    }

    private func speedLabel(_ value: Float) -> String {
        value == 1 ? "Normal" : String(format: "%gx", value)
    }

    private var audioMenu: some View {
        Menu {
            Picker("Audio", selection: Binding(get: { session.currentAudio },
                                               set: { value in
                session.chooseAudio(value)
                showToast("Audio: " + (session.audioTracks.first { $0.index == value }?.name ?? "Track"))
                scheduleHide()
            })) {
                ForEach(session.audioTracks, id: \.self) { track in
                    Text(verbatim: track.name).tag(track.index)
                }
            }
            .pickerStyle(.inline)
            .onAppear(perform: menuOpened).onDisappear(perform: menuClosed)
        } label: {
            Image(systemName: "waveform").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Audio track")
    }

    private var subtitlesMenu: some View {
        Menu {
            Group {
                if !session.subtitleTracks.isEmpty {
                    Picker("Embedded", selection: Binding(get: { session.captions.owner == .external ? Int32(-2) : session.currentSubtitle },
                                                          set: { value in
                        guard value != -2 else { return }
                        session.chooseSubtitle(value)
                        showToast("Subtitles: " + (session.subtitleTracks.first { $0.index == value }?.name ?? "Off"))
                        scheduleHide()
                    })) {
                        if session.captions.owner == .external { Text("Add-on").tag(Int32(-2)) }
                        Text("Off").tag(Int32(-1))
                        ForEach(session.subtitleTracks, id: \.self) { track in
                            Text(verbatim: track.name).tag(track.index)
                        }
                    }
                    .pickerStyle(.inline)
                }
                if session.subtitleTracks.isEmpty, session.videoID != nil {
                    Button { session.chooseSubtitle(-1); showToast("Subtitles off") } label: {
                        Label(PlayerPrefs.remember ? "Off" : "Off for this title", systemImage: "captions.bubble")
                    }
                }
                Section {
                    Button { showSubtitleStyle = true } label: {
                        Label("Style & delay…", systemImage: "textformat.size")
                    }
                }
                if session.videoID != nil {
                    Section("Add-ons") {
                        Button { addonSubtitles = true } label: {
                            Label("Add-on subtitles…", systemImage: "puzzlepiece.extension")
                        }
                    }
                }
            }
            .onAppear(perform: menuOpened).onDisappear(perform: menuClosed)
        } label: {
            Image(systemName: "captions.bubble").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Subtitles")
    }
}

// Feeds the clock into the gesture layer so only this subtree re-renders on ticks.
private struct PlayerGestureHost: View {
    @ObservedObject var clock: PlaybackClock
    let enabled: Bool
    let onSeek: (Double) -> Void
    let onSkip: (Double) -> Void
    let onToggleControls: () -> Void
    let onToggleFill: () -> Void
    let onTogglePlay: () -> Void
    let onHoldSpeed: (Float?) -> Void

    var body: some View {
        PlayerGestureLayer(enabled: enabled, position: clock.position, duration: clock.duration,
                           onSeek: onSeek, onSkip: onSkip, onToggleControls: onToggleControls, onToggleFill: onToggleFill,
                           onTogglePlay: onTogglePlay, onHoldSpeed: onHoldSpeed)
    }
}

// Sleep timer menu that reports open/close like the other menus, so auto-hide doesn't dismiss it.
private struct CinemaSleepMenu: View {
    @ObservedObject var timer: SleepTimer
    let opened: () -> Void
    let closed: () -> Void

    var body: some View {
        Menu {
            Group {
                ForEach(SleepTimer.Option.allCases) { opt in
                    Button { timer.set(opt) } label: {
                        if opt == timer.option { Label(opt.label, systemImage: "checkmark") } else { Text(opt.label) }
                    }
                }
            }
            .onAppear(perform: opened).onDisappear(perform: closed)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: timer.option == .off ? "moon" : "moon.fill")
                if let r = timer.remaining {
                    Text(String(format: "%d:%02d", Int(r) / 60, Int(r) % 60)).font(.caption.monospacedDigit())
                } else if timer.isEndOfEpisode {
                    Text("End").font(.caption)
                }
            }
            .foregroundColor(timer.option == .off ? .white : Cinema.accent)
        }
    }
}

// Only this view observes the 4 Hz clock.
private struct PlayerTimeline: View {
    @ObservedObject var clock: PlaybackClock
    @Binding var scrubbing: Bool
    let seek: (Double) -> Void
    let done: () -> Void
    @State private var scrubValue = 0.0
    @State private var remaining = true
    private var current: Double { scrubbing ? scrubValue : clock.position }
    private var endLabel: String {
        guard clock.duration > 0 else { return "--:--" }
        return remaining ? "−" + clockText(max(0, clock.duration - current)) : clockText(clock.duration)
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(clockText(current)).font(.caption.monospacedDigit().weight(.semibold))
            SwiftUI.Slider(value: Binding(get: { scrubbing ? scrubValue : clock.position },
                                          set: { scrubValue = $0 }),
                           in: 0...max(clock.duration, 1), onEditingChanged: { editing in
                if editing {
                    scrubValue = clock.position
                    scrubbing = true
                } else {
                    seek(scrubValue)
                    scrubbing = false
                    done()
                }
            })
            .frame(minHeight: 44)
            .tint(Cinema.accent)
            .disabled(clock.duration <= 0)
            .accessibilityLabel("Playback position")
            .accessibilityValue(clockText(current))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: seek(current + 10)
                case .decrement: seek(current - 10)
                @unknown default: return
                }
                done()
            }
            .overlay(alignment: .bottomLeading) {
                if clock.duration > 0, clock.bufferedUntil > current {
                    ProgressView(value: min(1, clock.bufferedUntil / clock.duration))
                        .tint(.white.opacity(0.65)).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            Button { remaining.toggle(); done() } label: {
                Text(endLabel).font(.caption.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(remaining ? "Remaining time" : "Duration")
            .accessibilityValue(endLabel)
            .accessibilityHint("Switch between remaining time and duration")
        }
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
