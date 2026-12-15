import Foundation

struct Addon: Identifiable {
    let id = UUID()
    let name: String
    let manifest: URL?
    let resources: [String]
    let catalogs: [Catalog]
    /// Extra manifest metadata for the add-ons screen (additive).
    let addonID: String
    let version: String
    let summary: String
    let logo: URL?
    let transportUrl: String
    let configurable: Bool
    let isProtected: Bool
    let isOfficial: Bool
    /// Configure page (`…/configure`) for configurable add-ons with an https transport.
    var configureURL: URL? {
        guard configurable, let manifest else { return nil }
        return manifest.deletingLastPathComponent().appendingPathComponent("configure")
    }
    private struct Rule {
        let name: String
        let types: [String]
        let prefixes: [String]
    }
    private let rules: [Rule]

    func supports(_ resource: String, _ type: String, _ identifier: String) -> Bool {
        rules.contains { rule in
            rule.name == resource && rule.types.contains(type)
                && (rule.prefixes.isEmpty || rule.prefixes.contains { identifier.hasPrefix($0) })
        }
    }

    static func endpoint(_ manifest: URL, _ resource: String, _ type: String, _ identifier: String, search: String = "") throws -> URL {
        // Keep credentials in the configured URL, never in displayed names.
        guard var parts = URLComponents(url:manifest,resolvingAgainstBaseURL:false),
              parts.percentEncodedPath.hasSuffix("manifest.json") else { throw URLError(.badURL) }
        let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        func encode(_ text:String) -> String { text.addingPercentEncoding(withAllowedCharacters:allowed) ?? "" }
        var path = String(parts.percentEncodedPath.dropLast("manifest.json".count))
        path += "\(resource)/\(encode(type))/\(encode(identifier))"
        if !search.isEmpty { path += "/search=" + encode(search) }
        parts.percentEncodedPath = path + ".json"
        guard let url = parts.url else { throw URLError(.badURL) }
        return url
    }

    init(_ record: API.Object) {
        let data = record["manifest"] as? API.Object ?? [:]
        name = data["name"] as? String ?? "Unnamed add-on"
        if let raw = record["transportUrl"] as? String,
           let url = URL(string:raw), url.scheme == "https",
           url.host != nil, url.lastPathComponent == "manifest.json" {
            manifest = url
        } else { manifest = nil }
        addonID = data["id"] as? String ?? ""
        version = data["version"] as? String ?? ""
        summary = data["description"] as? String ?? ""
        if let raw = data["logo"] as? String, let url = URL(string:raw), url.scheme == "https" { logo = url } else { logo = nil }
        transportUrl = record["transportUrl"] as? String ?? ""
        let hints = data["behaviorHints"] as? API.Object ?? [:]
        configurable = hints["configurable"] as? Bool ?? false
        let flags = record["flags"] as? API.Object ?? [:]
        isProtected = flags["protected"] as? Bool ?? false
        isOfficial = flags["official"] as? Bool ?? false
        catalogs = (data["catalogs"] as? [API.Object] ?? []).compactMap(Catalog.init)
        rules = (data["resources"] as? [Any] ?? []).compactMap { item -> Rule? in
            let full = item as? API.Object
            guard let resource = item as? String ?? full?["name"] as? String else { return nil }
            let filters = full ?? data
            return Rule(name:resource, types:filters["types"] as? [String] ?? data["types"] as? [String] ?? [],
                        prefixes:filters["idPrefixes"] as? [String] ?? [])
        }
        var names = Set(rules.map(\.name))
        if !catalogs.isEmpty { names.insert("catalog") }
        resources = names.sorted()
    }

    struct Catalog: Identifiable {
        let id = UUID()
        let name: String, type: String, key: String
        let required: [String]
        init?(_ data: API.Object) {
            guard let kind = data["type"] as? String, let code = data["id"] as? String else { return nil }
            type = kind
            key = code
            name = data["name"] as? String ?? "Catalog"
            let extra = data["extra"] as? [API.Object] ?? []
            required = data["extraRequired"] as? [String] ?? extra.compactMap {
                $0["isRequired"] as? Bool == true ? $0["name"] as? String : nil
            }
        }

        func load(_ manifest: URL, search: String) async throws -> [Title] {
            let url = try Addon.endpoint(manifest,"catalog",type,key,search:search)
            let data = try await API.fetch(url)
            return (data["metas"] as? [API.Object] ?? []).compactMap(Title.init)
        }
    }
}
