import Foundation

enum HomeRotation {
    static let dwell: UInt64 = 5_000_000_000

    static func swipe(x: Double, y: Double) -> Int? {
        guard abs(x) > 48, abs(x) > 1.4 * abs(y) else { return nil }
        return x < 0 ? 1 : -1
    }

    /// Mix catalogues in rounds. Matches give a list up to three slots per
    /// round. New lists always get turns, even beside a large favourite.
    static func order(rows: [[String]], known: Set<String>, personalized: Bool,
                      rank: (String) -> Int) -> [String] {
        var picks = [String: (Int, Int)]()
        for row in rows {
            var hits = 0
            var available = [(String, Int)]()
            var seen = Set<String>()
            for id in row where seen.insert(id).inserted {
                if known.contains(id) { hits += 1 }
                else { available.append((id, rank(id))) }
            }
            let weight = personalized ? 1 + min(2, hits) : 1
            available.sort { $0.1 < $1.1 }
            for (index, item) in available.enumerated() {
                let key = (index / weight, item.1)
                if let best = picks[item.0], best <= key { continue }
                picks[item.0] = key
            }
        }
        return picks.sorted { $0.value < $1.value }.map(\.key)
    }

    static func window(index: Int, total: Int) -> [Int] {
        guard (0..<total).contains(index) else { return [] }
        return (0..<min(4, total)).map { (index + $0) % total }
    }
}

struct PreviewClock {
    private var elapsed = 0.0
    private var stalled = 0.0
    private var previous = 0.0

    /// Credit playback, not buffering, seeks or a jump over a loop boundary.
    /// A dead stream eventually falls back to normal artwork rotation.
    mutating func tick(position: Double?, seconds: Double) -> Bool {
        if let position {
            let delta = position.isFinite ? max(0, position - previous) : 0
            if position.isFinite { previous = position }
            stalled = delta > 0 ? 0 : stalled + seconds
            elapsed += min(delta, seconds)
        } else { elapsed += seconds }
        return elapsed >= 20 || (stalled >= 12 && stalled + elapsed >= 20)
    }
}

enum ClipSelection {
    static func successor(index: Int, count: Int, active: Bool, autoplay: Bool, reduceMotion: Bool) -> Int? {
        guard active, autoplay, !reduceMotion, index >= 0, index + 1 < count else { return nil }
        return index + 1
    }

    static func stalledAtStart(seconds: Double) -> Bool { !seconds.isFinite || seconds <= 0 }

    // If the selected clip fails, choose its nearest surviving successor.
    static func afterRemoval(ids: [String], index: Int, retained: [String]) -> Int {
        let remaining = Set(retained)
        let before = ids.prefix(max(0, index)).filter { remaining.contains($0) }.count
        return min(before, max(0, retained.count - 1))
    }
}
