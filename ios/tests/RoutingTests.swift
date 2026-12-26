import Foundation
@main struct RoutingTests {
    static func main() {
        func plan(_ path: String, enabled: Bool = true, forced: Bool = false, filter: Bool = false) -> PlaybackRoute {
            PlaybackRoute.plan(url: URL(string:"https://example.invalid/" + path)!, enabled:enabled,
                               forceFFmpeg:forced, requiresFilter:filter)
        }
        precondition(plan("film.mkv",enabled:false) == .hybrid)
        precondition(plan("film.mp4",forced:true) == .ffmpeg)
        precondition(plan("film.mp4",filter:true) == .ffmpeg)
        precondition(plan("film.MKV") == .ffmpeg)
        precondition(plan("live.m3u8?q=x") == .probe)
        precondition(plan("unknown") == .hybrid)
        precondition(PlaybackRoute.resolve(playable:true) == .nativeWithFallback)
        precondition(PlaybackRoute.resolve(playable:false) == .ffmpeg)
        precondition(PlaybackRoute.resolve(playable:nil) == .hybrid)
        print("Playback routing tests passed (9)")
    }
}
