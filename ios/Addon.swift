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
    /// Legacy (Stremio v1) transport base, e.g. `https://opensubtitles.strem.io/stremio/v1`.
    let legacyTransport: URL?
    /// http(s) v3 manifest URL used only for subtitles (http allowed, unlike `manifest`).
    let subtitleManifest: URL?
    var isLegacy: Bool { legacyTransport != nil }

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
        let transport = URL(string: transportUrl)
        let webScheme = transport?.scheme == "https" || transport?.scheme == "http"
        legacyTransport = webScheme && transport?.host != nil && Addon.isLegacyTransport(transportUrl) ? transport : nil
        subtitleManifest = webScheme && transport?.host != nil && transport?.lastPathComponent == "manifest.json" ? transport : nil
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

    /// True for legacy v1 transports (`…/stremio/v1`).
    static func isLegacyTransport(_ raw: String) -> Bool {
        var text = raw
        while text.hasSuffix("/") { text.removeLast() }
        return text.hasSuffix("/stremio/v1")
    }

    /// Legacy JSON-RPC request: `{base}/q.json?b=<base64 JSON>`.
    static func legacyRequestURL(_ transport: URL, method: String, params: [Any]) throws -> URL {
        let body: [String:Any] = ["params":params,"method":method,"id":1,"jsonrpc":"2.0"]
        let json = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        let b = json.base64EncodedString().addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        var base = transport.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/q.json?b=" + b) else { throw URLError(.badURL) }
        return url
    }

    /// Legacy `subtitles.find` request (itemHash uses spaces: "tt1 1 2").
    static func legacySubtitlesURL(_ transport: URL, id: String, videoHash: String? = nil,
                                   videoSize: Int64? = nil, filename: String? = nil) throws -> URL {
        var query: [String:Any] = ["itemHash": id.replacingOccurrences(of: ":", with: " ")]
        if let videoHash, !videoHash.isEmpty { query["videoHash"] = videoHash }
        if let videoSize { query["videoSize"] = NSNumber(value: videoSize) }
        if let filename, !filename.isEmpty { query["filename"] = filename }
        return try legacyRequestURL(transport, method: "subtitles.find", params: [NSNull(), ["query": query]])
    }

    /// v3 subtitles endpoint with optional extras (`…/subtitles/{type}/{id}/videoHash=…&videoSize=….json`).
    static func subtitlesEndpoint(_ manifest: URL, type: String, id: String, videoHash: String? = nil,
                                  videoSize: Int64? = nil, filename: String? = nil) throws -> URL {
        guard var parts = URLComponents(url:manifest,resolvingAgainstBaseURL:false),
              parts.percentEncodedPath.hasSuffix("manifest.json") else { throw URLError(.badURL) }
        let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        func encode(_ text:String) -> String { text.addingPercentEncoding(withAllowedCharacters:allowed) ?? "" }
        var extras = [String]()
        if let videoHash, !videoHash.isEmpty { extras.append("videoHash=" + encode(videoHash)) }
        if let videoSize { extras.append("videoSize=\(videoSize)") }
        if let filename, !filename.isEmpty { extras.append("filename=" + encode(filename)) }
        var path = String(parts.percentEncodedPath.dropLast("manifest.json".count))
        path += "subtitles/\(encode(type))/\(encode(id))"
        if !extras.isEmpty { path += "/" + extras.joined(separator: "&") }
        parts.percentEncodedPath = path + ".json"
        guard let url = parts.url else { throw URLError(.badURL) }
        return url
    }

    /// Maps a legacy `meta` JSON-RPC response (`{result:{manifest:{…}}}`) to a v3 manifest object.
    static func manifestFromLegacy(_ response: [String:Any]) -> [String:Any]? {
        let result = response["result"] as? [String:Any]
        guard let legacy = result?["manifest"] as? [String:Any],
              let id = legacy["id"] as? String, let name = legacy["name"] as? String else { return nil }
        let methods = legacy["methods"] as? [String] ?? result?["methods"] as? [String] ?? []
        let types = legacy["types"] as? [String] ?? []
        let mapping: [(String, String)] = [("meta.get","meta"),("stream.find","stream"),("subtitles.find","subtitles")]
        let resources: [String] = mapping.filter { methods.contains($0.0) }.map { $0.1 }
        var manifest: [String:Any] = ["id":id,"name":name,"version":legacy["version"] as? String ?? "0.0.0",
                                      "types":types,"catalogs":[[String:Any]](),"resources":resources]
        if let text = legacy["description"] as? String { manifest["description"] = text }
        if let text = legacy["logo"] as? String { manifest["logo"] = text }
        if let text = legacy["background"] as? String { manifest["background"] = text }
        var property: [String]? = legacy["idProperty"] as? [String]
        if let single = legacy["idProperty"] as? String { property = [single] }
        if let property {
            manifest["idPrefixes"] = property.map { $0 == "imdb_id" ? "tt" : $0 == "yt_id" ? "UC" : $0 + ":" }
        }
        return manifest
    }

    /// Account refreshes rebuild Addon instances. Use catalog content, not
    /// the per-instance UUID, to decide whether to restart active searches.
    var catalogRevision: [String] {
        [transportUrl, name] + catalogs.flatMap { entry in
            [entry.type, entry.key, entry.name, entry.required.joined(separator: ","),
             entry.supported.sorted().joined(separator: ","), entry.genres.joined(separator: ",")]
        }
    }

    // Trakt lists can change without reinstalling the add-on. Its account
    // snapshot may even predate the lists or have an empty catalogs array.
    var isTrakt: Bool {
        addonID.lowercased().contains("trakt") || name.lowercased().contains("trakt")
            || manifest?.host == "trakt.dexter21767.com"
    }

    func refreshedCatalogs() async -> [Catalog] {
        guard isTrakt, let manifest else { return catalogs }
        do {
            let json = try await API.fetch(manifest)
            guard let raw = json["catalogs"] as? [API.Object] else { return catalogs }
            return raw.compactMap(Catalog.init)
        } catch { return catalogs }
    }

    struct Catalog: Identifiable {
        let id = UUID()
        let name: String, type: String, key: String
        let required: [String]
        let supported: Set<String>
        let genres: [String]

        // The route uses the provider's original type (including "trakt").
        // The actual movie/series type comes from each returned meta.
        var isMixed: Bool {
            let kind = type.lowercased()
            return kind.contains("trakt") || kind == "mixed" || key.hasPrefix("trakt_list:")
        }
        var browseType: String {
            if type == "movie" || type == "series" { return type }
            return isMixed ? "mixed" : type
        }
        private var isVideo: Bool { ["movie", "series", "mixed"].contains(browseType) }
        var canBrowse: Bool {
            isVideo && required.allSatisfy { $0 == "skip" || ($0 == "genre" && !genres.isEmpty) }
        }
        var canSearch: Bool {
            isVideo && supported.contains("search") && required.allSatisfy {
                $0 == "search" || $0 == "skip" || ($0 == "genre" && defaultGenre != nil)
            }
        }
        var defaultGenre: String? { required.contains("genre") ? genres.first : nil }

        init?(_ data: API.Object) {
            guard let kind = data["type"] as? String, let code = data["id"] as? String else { return nil }
            type = kind
            key = code
            name = data["name"] as? String ?? "Catalog"
            let extra = data["extra"] as? [API.Object] ?? []
            let modern = extra.compactMap { $0["isRequired"] as? Bool == true ? $0["name"] as? String : nil }
            required = Array(Set((data["extraRequired"] as? [String] ?? []) + modern)).sorted()
            let names = extra.compactMap { $0["name"] as? String }
            supported = Set(names + (data["extraSupported"] as? [String] ?? []) + required)
            let genre = extra.first { $0["name"] as? String == "genre" }
            let choices = genre?["options"] as? [String] ?? data["genres"] as? [String] ?? []
            var seen = Set<String>()
            genres = choices.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
        }

        func url(_ manifest: URL, search: String = "", genre: String? = nil, skip: Int = 0) throws -> URL {
            let base = try Addon.endpoint(manifest, "catalog", type, key)
            guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
            let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
            func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
            var extras = [String]()
            if !search.isEmpty { extras.append("search=" + encode(search)) }
            if let value = genre ?? defaultGenre, !value.isEmpty { extras.append("genre=" + encode(value)) }
            if skip > 0 || required.contains("skip") { extras.append("skip=\(skip)") }
            if extras.isEmpty { return base }
            parts.percentEncodedPath = String(parts.percentEncodedPath.dropLast(5)) + "/" + extras.joined(separator:"&") + ".json"
            guard let result = parts.url else { throw URLError(.badURL) }
            return result
        }

        func load(_ manifest: URL, search: String, skip: Int = 0) async throws -> [Title] {
            let target = try url(manifest, search: search, skip: skip)
            let data = try await API.fetch(target)
            var seen = Set<String>()
            guard let metas = data["metas"] as? [API.Object] else { throw URLError(.cannotParseResponse) }
            return metas.compactMap(Title.init)
                .filter { seen.insert($0.type + "|" + $0.id).inserted }
        }

        /// Interleave provider results by rank, independent of network response order.
        static func interleave<T>(_ lanes: [[T]]) -> [T] {
            var result = [T]()
            for index in 0..<(lanes.map(\.count).max() ?? 0) {
                for lane in lanes where index < lane.count { result.append(lane[index]) }
            }
            return result
        }
    }
}
