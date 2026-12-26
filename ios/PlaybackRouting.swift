import Foundation

enum PlaybackRoute: Equatable {
    /// Original KSAVPlayer first, KS-managed KSMEPlayer fallback.
    case hybrid
    case ffmpeg
    case probe
    case nativeWithFallback

    static func plan(url: URL, enabled: Bool, forceFFmpeg: Bool, requiresFilter: Bool) -> Self {
        if forceFFmpeg { return .ffmpeg }
        guard enabled else { return .hybrid }
        if requiresFilter { return .ffmpeg }
        guard url.isFileURL || ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .hybrid }
        switch url.pathExtension.lowercased() {
        case "mkv", "avi", "webm", "flv": return .ffmpeg
        case "mp4", "m4v", "mov", "m3u8": return .probe
        default: return .hybrid
        }
    }

    static func resolve(playable: Bool?) -> Self {
        switch playable {
        case true?: return .nativeWithFallback
        case false?: return .ffmpeg
        case nil: return .hybrid
        }
    }
}
