import Foundation

@main struct ViewerTests {
    static func main() throws {
        let original = Viewer(id: Viewer.primary, name: "Original")
        let second = Viewer(name: "Second", icon: 2, picture: Data([10, 20]))
        let legacy = try JSONDecoder().decode(Viewer.self, from: Data(#"{"id":"primary","name":"Me","icon":0}"#.utf8))
        precondition(legacy.pinReference == nil && legacy.id == Viewer.primary)
        let reference = UUID()
        let third = Viewer(name: "Third", icon: 4, pinReference: reference)
        let saved = try JSONEncoder().encode([original, second, third])
        let restored = try JSONDecoder().decode([Viewer].self, from: saved)
        precondition(restored.map(\.id) == [original.id, second.id, third.id])
        precondition(restored[2].pinReference == reference)
        precondition(restored[1].picture == second.picture && restored[1].icon == 2)
        precondition(ViewerPrefs.defaults(original.id) === UserDefaults.standard)
        defer {
            for id in [second.id, third.id] {
                UserDefaults.standard.removePersistentDomain(forName: ViewerPrefs.suite(id))
            }
        }
        let previousSelection = UserDefaults.standard.string(forKey: ViewerPrefs.selection)
        defer { UserDefaults.standard.set(previousSelection, forKey: ViewerPrefs.selection) }
        ViewerPrefs.defaults(second.id).set("ja", forKey: "player.preferredAudioLang")
        ViewerPrefs.defaults(third.id).set("ko", forKey: "player.preferredAudioLang")
        UserDefaults.standard.set(second.id, forKey: ViewerPrefs.selection)
        precondition(ViewerPrefs.preferredAudioLanguage == "ja")
        UserDefaults.standard.set(third.id, forKey: ViewerPrefs.selection)
        precondition(ViewerPrefs.preferredAudioLanguage == "ko")
        let key = "resume." + UUID().uuidString
        ViewerPrefs.defaults(second.id).set(55.0, forKey: key)
        precondition(ViewerPrefs.defaults(second.id).double(forKey: key) == 55)
        precondition(ViewerPrefs.defaults(third.id).object(forKey: key) == nil)
        precondition(UserDefaults.standard.object(forKey: key) == nil)
        print("Viewer identity and local preference isolation tests passed")
    }
}
