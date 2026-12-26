import Foundation
import Darwin

/// In-memory, bounded and numeric by construction. Never accept arbitrary log strings.
@MainActor final class PlaybackMetrics {
    enum Metric: String {
        case start, residentMiB, avReadyForDisplayMs, ffmpegFirstDisplaySampleMs
        case seekCompletionMs, seekCancelled, droppedFrames, captionRegionCollision, stop
    }
    static let shared = PlaybackMetrics()
    private var rows = [String]()
    var export: String { (["metric,value"] + rows).joined(separator: "\n") }
    func record(_ metric: Metric, _ value: Int = 0) {
        if rows.count >= 256 { rows.removeFirst() }
        rows.append("\(metric.rawValue),\(value)")
    }
    func memory() {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS { record(.residentMiB, Int(info.resident_size / 1_048_576)) }
    }
    static func elapsed(_ start: TimeInterval) -> Int {
        Int(max(0, ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
}
