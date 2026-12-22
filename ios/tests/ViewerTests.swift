import Foundation

@main struct ViewerTests {
    static func main() throws {
        let original = Viewer(id: Viewer.primary, name: "Original")
        let second = Viewer(name: "Second", icon: 2, picture: Data([10, 20]))
        let third = Viewer(name: "Third", icon: 4)
        let saved = try JSONEncoder().encode([original, second, third])
        let restored = try JSONDecoder().decode([Viewer].self, from: saved)
        precondition(restored.map(\.id) == [original.id, second.id, third.id])
        precondition(restored[1].picture == second.picture && restored[1].icon == 2)
        precondition(ViewerPrefs.defaults(original.id) === UserDefaults.standard)
        defer {
            for id in [second.id, third.id] {
                UserDefaults.standard.removePersistentDomain(forName: ViewerPrefs.suite(id))
            }
        }
        let key = "resume." + UUID().uuidString
        ViewerPrefs.defaults(second.id).set(55.0, forKey: key)
        precondition(ViewerPrefs.defaults(second.id).double(forKey: key) == 55)
        precondition(ViewerPrefs.defaults(third.id).object(forKey: key) == nil)
        precondition(UserDefaults.standard.object(forKey: key) == nil)
        print("Viewer identity and local preference isolation tests passed")
    }
}
