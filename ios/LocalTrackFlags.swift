import Foundation
#if canImport(Libavformat)
import Libavformat
#endif

struct LocalTrackFlags: Sendable {
    let forced: Bool
    let isDefault: Bool
    let hearingImpaired: Bool

    /// KSPlayer 2.3.4 does not publish the AVStream pointer. Read local Matroska
    /// headers independently without reopening any remote stream or playlist.
    static func read(_ url: URL) -> [Int32: LocalTrackFlags] {
        #if canImport(Libavformat)
        guard url.isFileURL, ["mkv", "webm", "mks"].contains(url.pathExtension.lowercased()),
              let input = av_find_input_format("matroska") else { return [:] }
        var context: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&context, url.path, input, nil) >= 0 else { return [:] }
        defer { avformat_close_input(&context) }
        guard let format = context?.pointee, let streams = format.streams else { return [:] }
        var flags: [Int32: LocalTrackFlags] = [:]
        for i in 0..<Int(format.nb_streams) {
            guard let stream = streams[i]?.pointee else { continue }
            let bits = stream.disposition
            flags[stream.index] = LocalTrackFlags(forced: bits & Int32(AV_DISPOSITION_FORCED) != 0,
                                                 isDefault: bits & Int32(AV_DISPOSITION_DEFAULT) != 0,
                                                 hearingImpaired: bits & Int32(AV_DISPOSITION_HEARING_IMPAIRED) != 0)
        }
        return flags
        #else
        return [:]
        #endif
    }
}
