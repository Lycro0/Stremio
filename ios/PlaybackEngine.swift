import Foundation
import KSPlayer

/// The session owns profile, event sequencing, artwork, timing offsets, and
/// external caption cues. Decoder replacements must never create a new session.
struct PlaybackCheckpoint {
    struct Track {
        let name: String
        let language: String
    }
    let seconds: TimeInterval
    let rate: Float
    let paused: Bool
    let audio: Track?
    let manualSubtitle: Track?
    let aspect: AspectMode
    let audioDelay: TimeInterval
}

@MainActor protocol PlaybackEngine: AnyObject {
    var position: Double { get }
    var duration: Double { get }
    var playing: Bool { get }
    func play(at rate: Float)
    func setRate(_ value: Float)
    func pause()
    func seek(_ seconds: Double, resume: Bool, completion: @escaping (Bool) -> Void)
    func stop()
}

@MainActor final class HybridPlaybackEngine: PlaybackEngine {
    let layer: KSPlayerLayer
    init(_ layer: KSPlayerLayer) { self.layer = layer }
    var position: Double { layer.player.currentPlaybackTime }
    var duration: Double { layer.player.duration }
    var playing: Bool { layer.state.isPlaying }
    func play(at rate: Float) { layer.play(); setRate(rate) }
    func setRate(_ value: Float) { layer.player.playbackRate = value }
    func pause() { layer.pause() }
    func seek(_ seconds: Double, resume: Bool, completion: @escaping (Bool) -> Void) {
        layer.seek(time: seconds, autoPlay: resume) { ok in completion(ok) }
    }
    func stop() {
        if layer.isPipActive { layer.isPipActive = false }
        layer.delegate = nil
        layer.player.view?.removeFromSuperview()
        layer.stop()
    }
}
