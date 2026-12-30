import Foundation

struct CinemaCredit: Identifiable {
    let name: String
    let role: String
    let photo: URL?
    var id: String { name.lowercased() }
    var initials: String {
        name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined().uppercased()
    }

    static func supports(_ kind: String, _ id: String) -> Bool {
        (kind == "series" || kind == "movie") && id.hasPrefix("tt")
            && (9...12).contains(id.utf8.count) && id.utf8.dropFirst(2).allSatisfy { (48...57).contains($0) }
    }

    static func read(_ meta: [String: Any], kind: String, id: String) -> [Self] {
        guard supports(kind, id), meta["id"] as? String == id, meta["type"] as? String == kind else { return [] }
        var seen = Set<String>()
        var result = [Self]()
        for director in [true, false] {
            for entry in meta[director ? "credits_crew" : "credits_cast"] as? [[String: Any]] ?? [] {
                if director && entry["job"] as? String != "Director" { continue }
                let name = String((entry["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
                let role = director ? "Director" : String((entry["character"] as? String ?? "").prefix(80))
                var photo: URL?
                if let path = entry["profile_path"] as? String, path.utf8.count < 128,
                   path.range(of: #"^/[a-zA-Z0-9_-]+\.jpg\z"#, options: .regularExpression) != nil {
                    photo = URL(string: "https://image.tmdb.org/t/p/w185" + path)
                }
                result.append(Self(name: name, role: role, photo: photo))
                if result.count == 12 || (director && result.count == 2) { break }
            }
        }
        return result
    }
}
