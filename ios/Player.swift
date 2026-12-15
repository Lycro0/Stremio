import AVKit
import KSPlayer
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
    let authKey: String
    let libItemID: String
    let libItemType: String
    let libItemName: String
    let videoID: String
    private var eventNumber = 0
    private var flagged = false

    private static let installationID: String = {
        let key = "stremio.installationId"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let fresh = UUID().uuidString.lowercased()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }()
    private static let visitID = UUID().uuidString.lowercased()

    init(authKey: String, videoID: String, mediaType: String, mediaTitle: String) {
        self.authKey = authKey
        self.videoID = videoID
        // Series video ids are "<metaId>:<season>:<episode>"; the library item is the meta.
        libItemID = mediaType == "series" ? (videoID.components(separatedBy: ":").first ?? videoID) : videoID
        libItemType = mediaType
        libItemName = mediaTitle.components(separatedBy: " · ").first ?? mediaTitle
    }

    private static func ms(_ seconds: Double) -> Int64 {
        seconds.isFinite && seconds > 0 ? Int64(seconds * 1000) : 0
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
        Task.detached { _ = try? await API.account("events", body) }
    }

    func saveProgress(time: Double, duration: Double, watchedDelta: Double, finished: Bool) {
        guard duration.isFinite, duration > 0 else { return }
        let shouldFlag = !flagged && (finished || time / duration > 0.9)
        if shouldFlag { flagged = true }
        let key = authKey, id = libItemID, type = libItemType, name = libItemName, video = videoID
        Task.detached {
            let now = Self.iso(Date())
            let found = try? await API.account("datastoreGet",
                ["authKey": key, "collection": "libraryItem", "ids": [id], "all": false]) as? [API.Object]
            var item: API.Object = found?.first ?? [
                "_id": id, "name": name, "type": type, "poster": NSNull(), "posterShape": "poster",
                "removed": true, "temp": true, "_ctime": now, "behaviorHints": API.Object()
            ]
            var state = item["state"] as? API.Object ?? [
                "lastWatched": now, "timeWatched": Int64(0), "timeOffset": Int64(0), "overallTimeWatched": Int64(0),
                "timesWatched": Int64(0), "flaggedWatched": Int64(0), "duration": Int64(0), "watched": NSNull(),
                "noNotif": false
            ]
            if (state["video_id"] as? String) != video {
                state["timeWatched"] = Int64(0)
                state["flaggedWatched"] = Int64(0)
            }
            let delta = Self.ms(watchedDelta)
            state["video_id"] = video
            state["lastWatched"] = now
            state["timeOffset"] = finished ? Int64(0) : Self.ms(time)
            state["duration"] = Self.ms(duration)
            state["timeWatched"] = Self.int64(state["timeWatched"]) + delta
            state["overallTimeWatched"] = Self.int64(state["overallTimeWatched"]) + delta
            if shouldFlag {
                state["flaggedWatched"] = Int64(1)
                state["timesWatched"] = Self.int64(state["timesWatched"]) + 1
            }
            item["state"] = state
            item["_mtime"] = now
            _ = try? await API.account("datastorePut",
                ["authKey": key, "collection": "libraryItem", "changes": [item]])
        }
    }
}

// MARK: - Playback session

struct TrackChoice: Hashable {
    let index: Int32
    let name: String
}

// KSPlayer engine: KSAVPlayer (AVPlayer) for compatible media, KSMEPlayer (FFmpeg) when AVPlayer fails
// (MKV, HEVC in odd containers, EAC3/DTS, ASS). KSPlayerLayer switches engines on the first error itself.
@MainActor
private final class PlaybackSession: ObservableObject, KSPlayerLayerDelegate {
    let videoID: String?
    let mediaTitle: String
    let mediaType: String
    private let url: URL
    private var layer: KSPlayerLayer?
    private weak var surface: UIView?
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
    private var fillMode = false

    @Published var failed = false
    @Published var ended = false
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    @Published var buffering = true
    @Published var speed: Float = 1
    @Published var fill = false
    @Published var audioTracks: [TrackChoice] = []
    @Published var subtitleTracks: [TrackChoice] = []
    @Published var currentAudio: Int32 = -1
    @Published var currentSubtitle: Int32 = -1

    init(source: Source, videoID: String?, mediaTitle: String, mediaType: String) {
        self.mediaTitle = mediaTitle
        self.mediaType = mediaType
        self.videoID = videoID
        url = source.url
    }

    // Seconds from the engine's clock, for the caption overlays.
    var currentSeconds: Double {
        let time = layer?.player.currentPlaybackTime ?? 0
        return time.isFinite && time > 0 ? time : 0
    }

    private var totalSeconds: Double {
        let total = layer?.player.duration ?? 0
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
        applyContentMode()
    }

    func start() {
        guard !running else { return }
        running = true
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback)
        try? audio.setActive(true)
        if let key = resumeKey {
            let seconds = UserDefaults.standard.double(forKey: key)
            if seconds > 0 { pendingResume = seconds }
        }
        KSOptions.firstPlayerType = KSAVPlayer.self
        KSOptions.secondPlayerType = KSMEPlayer.self
        KSOptions.isAutoPlay = true
        let options = KSOptions()
        options.autoSelectEmbedSubtitle = false
        layer = KSPlayerLayer(url: url, isAutoPlay: true, options: options, delegate: self)
        installView()
    }

    // MARK: KSPlayerLayerDelegate

    func player(layer: KSPlayerLayer, state: KSPlayerState) {
        guard running else { return }
        installView()
        switch state {
        case .readyToPlay:
            layer.player.playbackRate = speed
            applyContentMode()
            loadTracks()
        case .error:
            if !failed { failed = true }
        case .playedToTheEnd:
            if !ended { ended = true }
        default: break
        }
        playing = state.isPlaying
        buffering = state == .initialized || state == .preparing || state == .readyToPlay || state == .buffering
        if !playing { lastTick = nil }
        publish()
    }

    func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) {
        guard running else { return }
        let time = currentTime.isFinite && currentTime > 0 ? currentTime : 0
        let total = totalTime.isFinite && totalTime > 0 ? totalTime : 0
        position = time
        duration = total
        let isPlaying = layer.state.isPlaying
        if isPlaying, let last = lastTick, time > last, time - last < 2 { watchedSinceSave += time - last }
        lastTick = isPlaying ? time : nil
        if let resume = pendingResume, total > 0, layer.player.isReadyToPlay {
            pendingResume = nil
            if resume < total - 5 { seek(to: resume) }
        }
        if audioTracks.isEmpty, time > 0, time < 10 { loadTracks() }
        if currentPhase() != reported || Date().timeIntervalSince(lastPublish) >= 5 { publish() }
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

    func loadTracks() {
        guard let player = layer?.player else { return }
        func label(_ track: MediaPlayerTrack, _ fallback: Int) -> String {
            var parts: [String] = []
            if let language = track.language, !language.isEmpty { parts.append(language) }
            if !track.name.isEmpty, track.name != track.languageCode, !parts.contains(track.name) { parts.append(track.name) }
            return parts.isEmpty ? "Track \(fallback)" : parts.joined(separator: " · ")
        }
        audioSource = player.tracks(mediaType: .audio)
        audioTracks = audioSource.enumerated().map { TrackChoice(index: Int32($0.offset), name: label($0.element, $0.offset + 1)) }
        currentAudio = Int32(audioSource.firstIndex(where: { $0.isEnabled }) ?? -1)

        var subtitles: [TrackChoice] = []
        subtitleSource = [:]
        avSubtitleSource = []
        if let infos = player.subtitleDataSouce?.infos {
            // KSMEPlayer: decoded text/bitmap cues are pulled with search(for:) and drawn by EmbeddedCaptions.
            for (offset, info) in infos.enumerated() {
                let index = Int32(offset)
                subtitleSource[index] = info
                let name = (info as? MediaPlayerTrack).map { label($0, offset + 1) } ?? info.name
                subtitles.append(TrackChoice(index: index, name: name.isEmpty ? "Track \(offset + 1)" : name))
            }
        } else {
            // KSAVPlayer: AVPlayer renders enabled legible tracks itself.
            avSubtitleSource = player.tracks(mediaType: .subtitle)
            for (offset, track) in avSubtitleSource.enumerated() {
                subtitles.append(TrackChoice(index: Int32(offset), name: label(track, offset + 1)))
            }
            if currentSubtitle >= 0, Int(currentSubtitle) >= avSubtitleSource.count { currentSubtitle = -1 }
        }
        subtitleTracks = subtitles
        if subtitleSource[currentSubtitle] == nil, avSubtitleSource.isEmpty { currentSubtitle = -1 }
    }

    func selectAudio(_ index: Int32) {
        guard let player = layer?.player, audioSource.indices.contains(Int(index)) else { return }
        // Open the existential so select(track:) gets a concrete type.
        func pick<T: MediaPlayerTrack>(_ track: T) { player.select(track: track) }
        _openExistential(audioSource[Int(index)], do: pick)
        currentAudio = index
    }

    func selectSubtitle(_ index: Int32) {
        if !avSubtitleSource.isEmpty {
            for (offset, track) in avSubtitleSource.enumerated() { track.isEnabled = Int32(offset) == index }
        } else {
            if let old = subtitleSource[currentSubtitle], currentSubtitle != index { old.isEnabled = false }
            subtitleSource[index]?.isEnabled = true
        }
        currentSubtitle = index
    }

    // Embedded (FFmpeg-decoded) cues for the current time.
    func embeddedCues(at time: Double) -> [SubtitlePart] {
        guard let info = subtitleSource[currentSubtitle] else { return [] }
        return info.search(for: time)
    }

    var showsEmbeddedCues: Bool { subtitleSource[currentSubtitle] != nil }

    // MARK: Transport

    func togglePlay() {
        guard let layer else { return }
        if layer.state.isPlaying {
            layer.pause()
        } else {
            if duration > 0, position >= duration - 0.5 { seek(to: 0) }
            layer.play()
            layer.player.playbackRate = speed
        }
        playing = layer.state.isPlaying
        publish()
    }

    func seek(to seconds: Double) {
        guard let layer else { return }
        let total = totalSeconds
        guard total > 0 else { return }
        let target = min(max(0, seconds), total)
        position = target
        lastTick = nil
        layer.seek(time: target, autoPlay: layer.state.isPlaying || layer.state == .readyToPlay) { _ in }
        publish()
    }

    func skip(_ delta: Double) { seek(to: position + delta) }

    func setSpeed(_ value: Float) {
        speed = value
        layer?.player.playbackRate = value
    }

    // Fill crops to the screen's ratio; fit restores the source framing.
    func applyFill(_ fill: Bool) {
        guard fillMode != fill else { return }
        fillMode = fill
        applyContentMode()
    }

    private func applyContentMode() {
        guard let player = layer?.player else { return }
        let mode: UIView.ContentMode = fillMode ? .scaleAspectFill : .scaleAspectFit
        if player.contentMode != mode { player.contentMode = mode }
        player.view?.clipsToBounds = true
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
            UserDefaults.standard.set(time, forKey: key)
        }
        let phase: PlaybackSnapshot.Phase = stopping ? .stopped : currentPhase()
        let event = PlaybackSnapshot(videoID: videoID, mediaTitle: mediaTitle, position: time,
            duration: total > 0 ? total : nil, rate: phase == .playing ? speed : 0, phase: phase)
        NotificationCenter.default.post(name: .oledPlayback, object: event)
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
        completed = finished
        if finished, let key = resumeKey { UserDefaults.standard.removeObject(forKey: key) }
        if !finished { layer?.pause() }
        publish(stopping: true)
        running = false
        if let layer {
            if layer.isPipActive { layer.isPipActive = false }
            layer.delegate = nil
            layer.player.view?.removeFromSuperview()
            layer.stop()
        }
        layer = nil
        subtitleSource = [:]
        avSubtitleSource = []
        audioSource = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Video surface

private struct VideoSurface: UIViewRepresentable {
    let session: PlaybackSession
    let fill: Bool
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        session.attach(view)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        session.attach(view)
        session.applyFill(fill)
    }
}

// Embedded subtitle cues decoded by KSMEPlayer (SRT/ASS/WebVTT text and PGS/VobSub bitmaps).
private struct EmbeddedCaptions: View {
    @ObservedObject var session: PlaybackSession
    let lifted: Bool
    var body: some View {
        ZStack {
            if session.showsEmbeddedCues {
                TimelineView(.periodic(from: .now, by: 0.12)) { _ in
                    let parts = session.embeddedCues(at: session.currentSeconds)
                    VStack(spacing: 4) {
                        ForEach(parts) { part in
                            if let image = part.image {
                                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 160)
                            } else if let text = part.text?.string, !text.isEmpty {
                                Text(verbatim: text).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                                    .foregroundColor(.white).shadow(color: .black, radius: 2)
                                    .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55))
                                    .cornerRadius(6)
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, lifted ? 120 : 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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

private func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let total = Int(seconds)
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

// MARK: - Player screen

struct Cinema: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var profile: Profile
    @StateObject private var session: PlaybackSession
    private let mediaType: String
    private let onEnd: () -> Void
    @State private var controls = true
    @State private var scrubbing = false
    @State private var scrubValue = 0.0
    @State private var addonSubtitles = false
    @State private var hideToken = 0

    private static let accent = Color(red: 0.98, green: 0.16, blue: 0.24)
    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    init(source: Source, videoID: String?, mediaTitle: String = "Video", mediaType: String = "movie", onEnd: @escaping () -> Void) {
        _session = StateObject(wrappedValue: PlaybackSession(source: source, videoID: videoID, mediaTitle: mediaTitle, mediaType: mediaType))
        self.mediaType = mediaType
        self.onEnd = onEnd
    }

    private var titleParts: (String, String?) {
        let parts = session.mediaTitle.components(separatedBy: " · ")
        guard parts.count > 1 else { return (session.mediaTitle, nil) }
        return (parts[0], parts.dropFirst().joined(separator: " · "))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(session: session, fill: session.fill).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .onTapGesture(count: 2) { session.fill.toggle() }
                .onTapGesture { controls.toggle(); scheduleHide() }
            EmbeddedCaptions(session: session, lifted: controls)
            if let id = session.videoID {
                ExternalCaptions(time: { session.currentSeconds }, videoID: id, mediaType: mediaType,
                                 showing: $addonSubtitles, lifted: controls)
            }
            if session.buffering {
                ProgressView().progressViewStyle(.circular).tint(.white).scaleEffect(1.6).allowsHitTesting(false)
            }
            if controls { overlay.transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.25), value: controls)
        .statusBarHidden(!controls)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            if let id = session.videoID, profile.signedIn,
               let key = profile.authKey {
                session.sync = StremioSync(authKey: key, videoID: id, mediaType: mediaType, mediaTitle: session.mediaTitle)
            }
            Orientation.request(.landscape)
            session.start()
            scheduleHide()
        }
        .onDisappear {
            session.stop()
            Orientation.request(.portrait)
        }
        .onChange(of: session.playing) { _ in scheduleHide() }
        .onChange(of: session.ended) { ended in
            if ended { finish() }
        }
        .alert("Unable to play this stream", isPresented: $session.failed) {
            Button("Close") { dismiss() }
        } message: {
            Text("The stream URL couldn’t be opened. Try another source.")
        }
    }

    private func finish() {
        session.stop(finished: true)
        dismiss()
        onEnd()
    }

    private func scheduleHide() {
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard token == hideToken, session.playing, !scrubbing, !addonSubtitles else { return }
            controls = false
        }
    }

    // MARK: Overlay

    private var overlay: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.75), .clear, .clear, .black.opacity(0.8)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                header
                Spacer(minLength: 0)
                transport
                Spacer(minLength: 0)
                footer
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .foregroundColor(.white)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward").font(.title2.weight(.semibold)).frame(width: 44, height: 44)
            }.accessibilityLabel("Close video")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: titleParts.0).font(.headline).lineLimit(1)
                if let episode = titleParts.1 {
                    Text(verbatim: episode).font(.subheadline).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer()
            if session.canPip {
                Button { session.togglePip() } label: {
                    Image(systemName: "pip.enter").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel("Picture in Picture")
            }
            AirPlayButton().frame(width: 44, height: 44)
        }
    }

    private var transport: some View {
        HStack(spacing: 56) {
            Button { session.skip(-10); scheduleHide() } label: {
                Image(systemName: "gobackward.10").font(.system(size: 34, weight: .medium))
            }.accessibilityLabel("Back 10 seconds")
            Button { session.togglePlay(); scheduleHide() } label: {
                Image(systemName: session.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 52, weight: .semibold)).frame(width: 72, height: 72)
            }.accessibilityLabel(session.playing ? "Pause" : "Play")
            Button { session.skip(10); scheduleHide() } label: {
                Image(systemName: "goforward.10").font(.system(size: 34, weight: .medium))
            }.accessibilityLabel("Forward 10 seconds")
        }
        .opacity(session.buffering ? 0 : 1)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Text(clock(scrubbing ? scrubValue : session.position)).font(.caption.monospacedDigit())
                SwiftUI.Slider(value: Binding(get: { scrubbing ? scrubValue : session.position },
                                      set: { scrubValue = $0 }),
                       in: 0...max(session.duration, 1), onEditingChanged: { editing in
                    if editing {
                        scrubValue = session.position
                        scrubbing = true
                    } else {
                        session.seek(to: scrubValue)
                        scrubbing = false
                        scheduleHide()
                    }
                })
                .tint(Self.accent)
                .disabled(session.duration <= 0)
                Text(session.duration > 0 ? clock(session.duration) : "--:--").font(.caption.monospacedDigit())
            }
            HStack(spacing: 22) {
                Spacer()
                speedMenu
                if session.audioTracks.count > 1 { audioMenu }
                subtitlesMenu
                if mediaType == "series" {
                    Button { finish() } label: {
                        Label("Next", systemImage: "forward.end.fill").font(.subheadline.weight(.semibold))
                    }.accessibilityLabel("Next episode")
                }
            }
            .font(.title3)
        }
    }

    private var speedMenu: some View {
        Menu {
            ForEach(Self.speeds, id: \.self) { value in
                Button { session.setSpeed(value) } label: {
                    if value == session.speed { Label(speedLabel(value), systemImage: "checkmark") }
                    else { Text(speedLabel(value)) }
                }
            }
        } label: {
            Image(systemName: "gauge.with.dots.needle.67percent").frame(width: 40, height: 40)
        }.accessibilityLabel("Playback speed")
    }

    private func speedLabel(_ value: Float) -> String {
        value == 1 ? "Normal" : String(format: "%gx", value)
    }

    private var audioMenu: some View {
        Menu {
            Section("Audio") {
                ForEach(session.audioTracks, id: \.self) { track in
                    Button { session.selectAudio(track.index) } label: {
                        if track.index == session.currentAudio { Label(track.name, systemImage: "checkmark") }
                        else { Text(verbatim: track.name) }
                    }
                }
            }
        } label: {
            Image(systemName: "waveform").frame(width: 40, height: 40)
        }
        .accessibilityLabel("Audio track")
    }

    private var subtitlesMenu: some View {
        Menu {
            if !session.subtitleTracks.isEmpty {
                Section("Embedded") {
                    Button { session.selectSubtitle(-1) } label: {
                        if session.currentSubtitle < 0 { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                    }
                    ForEach(session.subtitleTracks, id: \.self) { track in
                        Button { session.selectSubtitle(track.index) } label: {
                            if track.index == session.currentSubtitle { Label(track.name, systemImage: "checkmark") }
                            else { Text(verbatim: track.name) }
                        }
                    }
                }
            }
            if session.videoID != nil {
                Section("Add-ons") {
                    Button { addonSubtitles = true } label: {
                        Label("Add-on subtitles…", systemImage: "puzzlepiece.extension")
                    }
                }
            }
        } label: {
            Image(systemName: "captions.bubble").frame(width: 40, height: 40)
        }
        .onAppear { session.loadTracks() }
        .accessibilityLabel("Subtitles")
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
