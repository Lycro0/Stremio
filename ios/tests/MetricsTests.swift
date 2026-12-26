import Foundation
@main struct MetricsTests {
    @MainActor static func main() {
        let log = PlaybackMetrics()
        log.memory()
        precondition(log.export.contains("residentMiB,"))
        for i in 0..<300 { log.record(.droppedFrames,i) }
        let lines = log.export.split(separator:"\n")
        precondition(lines.count == 257 && lines[1] == "droppedFrames,44")
        precondition(lines.last == "droppedFrames,299")
        print("Playback metrics tests passed (3)")
    }
}
