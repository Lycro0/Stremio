@main struct TrackKeyTests {
    static func main() {
        let a = TrackKey(name:"Main",language:"en")
        let b = TrackKey(name:"Commentary",language:"en")
        let c = TrackKey(name:"Main",language:"ko")
        precondition(a.match(in:[c,b,a]) == 2)
        precondition(a.match(in:[c]) == nil)
        precondition(a.match(in:[a,a]) == nil)
        precondition(TrackKey(name:"English",language:"en").match(in:[a,b]) == nil)
        precondition(TrackKey(name:"English",language:"en").match(in:[c,a]) == 1)
        print("Track restoration tests passed (5)")
    }
}
