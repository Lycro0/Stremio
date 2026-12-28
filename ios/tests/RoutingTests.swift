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
        for seconds in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            precondition(PlaybackTime.milliseconds(seconds) == 0)
            precondition(PlaybackTime.offset(seconds, from: 1) == 0)
        }
        precondition(PlaybackTime.milliseconds(1.25) == 1250)
        precondition(PlaybackTime.milliseconds(-1) == 0)
        precondition(PlaybackTime.offset(-1, from: 2000) == 1000)
        precondition(PlaybackTime.offset(1, from: Int64.max) == 0)
        print("Playback routing and timestamp checks passed")
    }
}
