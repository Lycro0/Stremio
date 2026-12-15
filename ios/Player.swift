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

private final class PlaybackSession: ObservableObject {
    let player: AVPlayer
    let videoID: String?
    let mediaTitle: String
    private var resumeKey: String? { videoID.map { "resume." + $0 } }
    private var periodic: Any?
    private var observations: [NSKeyValueObservation] = []
    private var jumps: NSObjectProtocol?
    private var completed = false
    @Published var failed = false

    init(source: Source, videoID: String?, mediaTitle: String) {
        self.mediaTitle = mediaTitle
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
        observations = [
            player.observe(\.timeControlStatus) { [weak self] _,_ in
                DispatchQueue.main.async { self?.publish() }
            },
            player.observe(\.rate) { [weak self] _,_ in
                DispatchQueue.main.async { self?.publish() }
            },
            item.observe(\.status, options: [.initial, .new]) { [weak self] item,_ in
                if item.status == .failed {
                    DispatchQueue.main.async { self?.failed = true }
                }
            }
        ]
        jumps = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemTimeJumped, object: item, queue: .main
        ) { [weak self] _ in self?.publish() }
        player.play()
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
    }

    func stop(finished: Bool = false) {
        guard let observer = periodic else { return }
        completed = finished
        if finished, let key = resumeKey { UserDefaults.standard.removeObject(forKey: key) }
        observations.removeAll()
        if let jumps { NotificationCenter.default.removeObserver(jumps) }
        jumps = nil
        player.pause()
        publish(stopping: true)
        periodic = nil
        player.removeTimeObserver(observer)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct NativePlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let view = AVPlayerViewController()
        view.player = player
        view.allowsPictureInPicturePlayback = true
        view.canStartPictureInPictureAutomaticallyFromInline = true
        view.speeds = AVPlaybackSpeed.systemDefaultSpeeds
        return view
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}

struct Cinema: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: PlaybackSession
    private let mediaType: String
    private let onEnd: () -> Void

    init(source: Source, videoID: String?, mediaTitle: String = "Video", mediaType: String = "movie", onEnd: @escaping () -> Void) {
        _session = StateObject(wrappedValue: PlaybackSession(source: source, videoID: videoID, mediaTitle: mediaTitle))
        self.mediaType = mediaType
        self.onEnd = onEnd
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            NativePlayer(player: session.player)
            if let id = session.videoID {
                ExternalCaptions(player: session.player, videoID: id, mediaType: mediaType)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .black.opacity(0.65))
                    .padding()
            }.accessibilityLabel("Close video")
        }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime,
                                                        object: session.player.currentItem)) { _ in
            session.stop(finished: true)
            dismiss()
            onEnd()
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
}
