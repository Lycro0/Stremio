import Foundation

@main enum HomeRotationTests {
    static func main() {
        precondition(HomeRotation.dwell == 5_000_000_000)
        precondition(HomeRotation.swipe(x: -80, y: 5) == 1)
        precondition(HomeRotation.swipe(x: 100, y: -3) == -1)
        precondition(HomeRotation.swipe(x: 60, y: -80) == nil)
        precondition(HomeRotation.swipe(x: 42, y: 0) == nil)
        precondition(ClipSelection.stalledAtStart(seconds: .nan))
        precondition(!ClipSelection.stalledAtStart(seconds: 0.3))
        precondition(ClipSelection.successor(index: 0, count: 2, active: true, autoplay: true, reduceMotion: false) == 1)
        precondition(ClipSelection.successor(index: 1, count: 2, active: true, autoplay: true, reduceMotion: false) == nil)
        for flags in [(false, true, false), (true, false, false), (true, true, true)] {
            precondition(ClipSelection.successor(index: 0, count: 2, active: flags.0, autoplay: flags.1, reduceMotion: flags.2) == nil)
        }
        var random = SystemRandomNumberGenerator()
        for trial in 1...50 {
            let count = Int.random(in: 2...300, using: &random)
            let size = Int.random(in: 1...10, using: &random)
            let ids = (0..<count).map(String.init)
            var rows = [[String]](repeating: [], count: size)
            for id in ids + ids.shuffled().prefix(count / 2) {
                rows[Int.random(in: 0..<size)].append(id)
            }
            let seen = Set(ids.shuffled().prefix(Int.random(in: 0...count)))
            let result = HomeRotation.order(rows: rows, known: seen, personalized: trial % 2 == 0, rank: { $0.hashValue })
            precondition(Set(result) == Set(ids).subtracting(seen) && Set(result).count == result.count)
            let i = Int.random(in: 0..<count)
            let keep = ids.filter { !seen.contains($0) }
            let position = ClipSelection.afterRemoval(ids: ids, index: i, retained: keep)
            let target = ids.dropFirst(i).first { !seen.contains($0) } ?? keep.last
            if let target { precondition(keep[position] == target) }
            else { precondition(position == 0) }
            let next = HomeRotation.window(index: i, total: count)
            precondition(next.first == i && next[1] == (i + 1) % count && next.count <= 4)
            var clock = PreviewClock()
            let delay = Int.random(in: 0...18)
            for _ in 0..<delay { precondition(!clock.tick(position: 0, seconds: 0.25)) }
            for t in 1...80 {
                precondition(clock.tick(position: Double(t) / 4, seconds: 0.25) == (t == 80))
            }
            print("Home case \(trial) passed (\(count) titles, \(size) lists, \(seen.count) known, \(delay) buffering ticks)")
        }
        let rows = [["seen","saved","4","5","6"], ["1","2","3"]]
        let weighted = HomeRotation.order(rows: rows, known: ["seen","saved"], personalized: true, rank: { Int($0)! })
        precondition(weighted == ["1","4","5","6","2","3"])
        var clock = PreviewClock()
        for t in 1...80 { precondition(clock.tick(position: nil, seconds: 0.25) == (t == 80)) }
        var frozen = PreviewClock()
        for t in 1...80 { precondition(frozen.tick(position: .nan, seconds: 0.25) == (t == 80)) }
        precondition(HomeRotation.window(index: 0, total: 0).isEmpty)
        print("50 randomized Home cases and rotation regressions passed")
    }
}
