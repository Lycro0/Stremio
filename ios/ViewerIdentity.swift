import Foundation

struct Viewer: Codable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var icon = 0
    var picture: Data?
    var deviceOnly: Bool? = nil
    var pinReference: UUID? = nil
    static let primary = "primary"
    static let symbols = ["", "moon.stars.fill", "flame.fill", "bolt.fill", "gamecontroller.fill", "pawprint.fill"]
    static let iconLabels = ["Initial", "Moon", "Flame", "Lightning", "Controller", "Paw"]
}

// Keep all original settings and the original login in place for the first viewer.
enum ViewerPrefs {
    static let selection = "viewers.selected"
    static var selectedID: String { UserDefaults.standard.string(forKey: selection) ?? Viewer.primary }
    static func suite(_ id: String) -> String { "net.lycro.stremio.viewer." + id }
    static func defaults(_ id: String) -> UserDefaults {
        if id == Viewer.primary { return .standard }
        return UserDefaults(suiteName: suite(id))!
    }
    static var preferredAudioLanguage: String {
        current.string(forKey: "player.preferredAudioLang") ?? ""
    }
    static var current: UserDefaults { defaults(selectedID) }
}
