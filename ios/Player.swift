import AVKit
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

private final class PlaybackSession: ObservableObject {
    let player: AVPlayer
    let videoID: String?
    let mediaTitle: String
    let mediaType: String
    private var resumeKey: String? { videoID.map { "resume." + $0 } }
    private var periodic: Any?
    private var ticker: Any?
    private var observations: [NSKeyValueObservation] = []
    private var jumps: NSObjectProtocol?
    private var completed = false
    fileprivate var sync: StremioSync?
    private var reported: PlaybackSnapshot.Phase?
    private var lastSave = Date()
    private var watchedSinceSave = 0.0
    private var lastTick: Double?
    var pip: AVPictureInPictureController?

    @Published var failed = false
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    @Published var buffering = true
    @Published var speed: Float = 1
    @Published var fill = false
    @Published var legible: AVMediaSelectionGroup?
    @Published var audible: AVMediaSelectionGroup?
    @Published var selectionRevision = 0

    init(source: Source, videoID: String?, mediaTitle: String, mediaType: String) {
        self.mediaTitle = mediaTitle
        self.mediaType = mediaType
        self.videoID = videoID
        player = AVPlayer(url: source.url)
    }

    func start() {
        guard periodic == nil, let item = player.currentItem else { return }
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback)
        try? audio.setActive(true)
        if let key = resumeKey {
            let seconds = UserDefaults.standard.double(forKey: key)
            if seconds > 0 {
                player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            }
        }
        periodic = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in self?.publish() }
        ticker = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in self?.tick() }
        observations = [
            player.observe(\.timeControlStatus) { [weak self] _,_ in
                DispatchQueue.main.async { self?.tick(); self?.publish() }
            },
            player.observe(\.rate) { [weak self] _,_ in
                DispatchQueue.main.async { self?.publish() }
            },
            item.observe(\.status, options: [.initial, .new]) { [weak self] item,_ in
                if item.status == .failed {
                    DispatchQueue.main.async { self?.failed = true }
                } else if item.status == .readyToPlay {
                    DispatchQueue.main.async { self?.loadTracks() }
                }
            }
        ]
        jumps = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemTimeJumped, object: item, queue: .main
        ) { [weak self] _ in self?.lastTick = nil; self?.publish() }
        player.play()
    }

    private func tick() {
        let time = player.currentTime().seconds
        let total = player.currentItem?.duration.seconds ?? .nan
        if time.isFinite { position = max(0, time) }
        duration = total.isFinite && total > 0 ? total : 0
        playing = player.timeControlStatus != .paused
        buffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if player.timeControlStatus == .playing, time.isFinite {
            if let last = lastTick, time > last, time - last < 2 { watchedSinceSave += time - last }
            lastTick = time
        } else {
            lastTick = nil
        }
    }

    private func loadTracks() {
        guard let asset = player.currentItem?.asset else { return }
        Task { @MainActor [weak self] in
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
            self?.legible = legible
            self?.audible = (audible?.options.count ?? 0) > 1 ? audible : nil
        }
    }

    func selected(in group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
    }

    func select(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        player.currentItem?.select(option, in: group)
        selectionRevision += 1
    }

    func togglePlay() {
        if player.timeControlStatus == .paused {
            if duration > 0, position >= duration - 0.5 { player.seek(to: .zero) }
            player.playImmediately(atRate: speed)
        } else {
            player.pause()
        }
        tick()
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(0, seconds), upper)
        position = target
        lastTick = nil
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ delta: Double) { seek(to: position + delta) }

    func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value
        if player.timeControlStatus != .paused { player.rate = value }
    }

    private func publish(stopping: Bool = false) {
        guard periodic != nil else { return }
        let time = player.currentTime().seconds
        let total = player.currentItem?.duration.seconds ?? .nan
        if !completed, let key = resumeKey, time.isFinite, time > 0 {
            UserDefaults.standard.set(time, forKey: key)
        }
        let phase: PlaybackSnapshot.Phase
        if stopping { phase = .stopped }
        else if player.timeControlStatus == .playing { phase = .playing }
        else if player.timeControlStatus == .paused { phase = .paused }
        else { phase = .buffering }
        let event = PlaybackSnapshot(videoID: videoID, mediaTitle: mediaTitle, position: time.isFinite ? time : 0,
            duration: total.isFinite && total > 0 ? total : nil, rate: player.rate, phase: phase)
        NotificationCenter.default.post(name: .oledPlayback, object: event)
        report(phase, time: time.isFinite ? time : 0, total: total)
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
        guard let observer = periodic else { return }
        completed = finished
        if finished, let key = resumeKey { UserDefaults.standard.removeObject(forKey: key) }
        observations.removeAll()
        if let jumps { NotificationCenter.default.removeObserver(jumps) }
        jumps = nil
        if let ticker { player.removeTimeObserver(ticker) }
        ticker = nil
        player.pause()
        publish(stopping: true)
        periodic = nil
        player.removeTimeObserver(observer)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Video surface

private final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct VideoSurface: UIViewRepresentable {
    let session: PlaybackSession
    let fill: Bool
    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = session.player
        view.playerLayer.videoGravity = .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported(),
           let pip = AVPictureInPictureController(playerLayer: view.playerLayer) {
            pip.canStartPictureInPictureAutomaticallyFromInline = true
            session.pip = pip
        }
        return view
    }
    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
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
            if let id = session.videoID {
                ExternalCaptions(player: session.player, videoID: id, mediaType: mediaType,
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
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime,
                                                        object: session.player.currentItem)) { _ in
            finish()
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime,
                                                        object: session.player.currentItem)) { _ in
            session.failed = true
        }
        .alert("Unable to play this stream", isPresented: $session.failed) {
            Button("Close") { dismiss() }
        } message: {
            Text("Try another source compatible with iPhone playback.")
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
            if session.pip != nil {
                Button { session.pip?.startPictureInPicture() } label: {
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
                Slider(value: Binding(get: { scrubbing ? scrubValue : session.position },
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
                if let audible = session.audible { audioMenu(audible) }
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

    private func audioMenu(_ group: AVMediaSelectionGroup) -> some View {
        let current = session.selected(in: group)
        return Menu {
            Section("Audio") {
                ForEach(Array(group.options.enumerated()), id: \.offset) { _, option in
                    Button { session.select(option, in: group) } label: {
                        if option == current { Label(option.displayName, systemImage: "checkmark") }
                        else { Text(option.displayName) }
                    }
                }
            }
        } label: {
            Image(systemName: "waveform").frame(width: 40, height: 40)
        }
        .id(session.selectionRevision)
        .accessibilityLabel("Audio track")
    }

    private var subtitlesMenu: some View {
        let group = session.legible
        let current = group.flatMap { session.selected(in: $0) }
        return Menu {
            if let group {
                Section("Embedded") {
                    if group.allowsEmptySelection {
                        Button { session.select(nil, in: group) } label: {
                            if current == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                        }
                    }
                    ForEach(Array(group.options.enumerated()), id: \.offset) { _, option in
                        Button { session.select(option, in: group) } label: {
                            if option == current { Label(option.displayName, systemImage: "checkmark") }
                            else { Text(option.displayName) }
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
        .id(session.selectionRevision)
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
