import Foundation

protocol ManifestFetching {
    func addon(at manifest: URL) async throws -> StremioAddon
}

protocol CatalogServing {
    func titles(_ request: CatalogRequest) async throws -> [Title]
    func metadata(_ title: Title, manifest: URL) async throws -> MetaItem
}

protocol AddonClient: ManifestFetching, CatalogServing {}

enum StremioServices {
    static let client: any AddonClient = {
        #if targetEnvironment(simulator) || !os(iOS)
        if DemoCatalog.enabled { return DemoCatalog() }
        #endif
        return NetworkAddonClient()
    }()
}

struct NetworkAddonClient: AddonClient {
    func addon(at manifest: URL) async throws -> StremioAddon {
        guard let url = API.normalizeManifestURL(manifest.absoluteString) else { throw URLError(.badURL) }
        let record = try await API.addonRecord(manifestURL: url)
        return StremioAddon(record)
    }

    func titles(_ request: CatalogRequest) async throws -> [Title] {
        try Task.checkCancellation()
        let payload = try await API.fetch(request.endpoint())
        try Task.checkCancellation()
        return try Self.parseTitles(payload)
    }

    /// Preserve provider order, even when a mixed catalog reuses IDs across types.
    static func parseTitles(_ payload: API.Object) throws -> [Title] {
        guard let results = payload["metas"] as? [API.Object] else {
            throw URLError(.cannotParseResponse)
        }
        var seen = Set<String>()
        return results.compactMap(Title.init).filter { seen.insert($0.type + "|" + $0.id).inserted }
    }

    func metadata(_ title: Title, manifest: URL) async throws -> MetaItem {
        try Task.checkCancellation()
        let endpoint = try StremioAddon.endpoint(manifest, "meta", title.type, title.id)
        let payload = try await API.fetch(endpoint)
        guard let raw = payload["meta"] as? API.Object else { throw URLError(.cannotParseResponse) }
        return MetaItem(title: title, raw: raw)
    }
}
