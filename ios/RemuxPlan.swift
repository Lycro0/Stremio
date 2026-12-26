import Foundation

/// Planning only. No local server, network requests or conversion occur here.
enum RemuxPlan: Equatable {
    struct Streams {
        enum Video { case h264, hevc, dualLayerDV, other }
        enum Audio { case aac, eac3, trueHD, dts, other }
        let video: Video
        let audio: Audio
        let encrypted: Bool
        let needsSubtitleConversion: Bool
    }
    case disabled, ineligible, needsInspection, unsupported, candidate

    static func evaluate(enabled: Bool, url: URL, streams: Streams?) -> Self {
        guard enabled else { return .disabled }
        guard url.isFileURL, url.pathExtension.lowercased() == "mkv" else { return .ineligible }
        guard let streams else { return .needsInspection }
        guard !streams.encrypted, !streams.needsSubtitleConversion,
              streams.video == .h264 || streams.video == .hevc,
              streams.audio == .aac || streams.audio == .eac3 else { return .unsupported }
        // Eligibility cannot establish device support, Atmos, DV or HDR output.
        return .candidate
    }
}

/// A future adapter must produce a cancellable, session-owned temporary resource.
/// No adapter is linked in this build. The original engine owns playback.
protocol RemuxSession {
    func prepare(file: URL, streams: RemuxPlan.Streams) async throws -> URL
    func stopAndRemoveTemporaryFiles() async
}
