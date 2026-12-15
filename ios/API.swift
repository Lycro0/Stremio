import Foundation
import SwiftUI

struct Title: Identifiable, Hashable {
    let id: String, type: String, name: String
    let poster: URL?
    init?(_ obj: [String:Any]) {
        guard let id = (obj["id"] ?? obj["_id"]) as? String,
              let type = obj["type"] as? String, ["movie","series"].contains(type),
              let name = obj["name"] as? String, obj["removed"] as? Bool != true else { return nil }
        self.id = id
        self.name = name
        self.type = type
        poster = URL(string: obj["poster"] as? String ?? "")
    }
}

/// A library item with watch progress, parsed from `datastoreGet` (collection `libraryItem`).
struct LibraryEntry: Identifiable, Hashable {
    let id: String, type: String, name: String
    let poster: URL?
    /// Milliseconds, as stored by Stremio.
    let timeOffset: Double, duration: Double
    let videoId: String?
    let lastWatched: Date?
    let removed: Bool
    /// 0...1 watch progress, or 0 when unknown.
    var progress: Double { duration > 0 ? min(max(timeOffset / duration, 0), 1) : 0 }
    var title: Title? {
        var obj: [String:Any] = ["id":id,"type":type,"name":name]
        if let poster { obj["poster"] = poster.absoluteString }
        return Title(obj)
    }
    init?(_ obj: [String:Any]) {
        guard let id = (obj["_id"] ?? obj["id"]) as? String, !id.isEmpty,
              let type = obj["type"] as? String,
              let name = obj["name"] as? String else { return nil }
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        let state = obj["state"] as? [String:Any] ?? [:]
        self.id = id
        self.type = type
        self.name = name
        poster = (obj["poster"] as? String).flatMap { URL(string: $0) }
        timeOffset = number(state["timeOffset"])
        duration = number(state["duration"])
        let video = state["video_id"] as? String
        videoId = (video?.isEmpty ?? true) ? nil : video
        lastWatched = (state["lastWatched"] as? String).flatMap(LibraryEntry.parseDate)
        removed = obj["removed"] as? Bool ?? false
    }
    static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

struct Episode: Identifiable {
    let id: String, name: String
    let season: Int, number: Int
}
struct Source: Identifiable {
    let id = UUID()
    let name: String, url: URL
}

enum API {
    typealias Object = [String:Any]
    static let session = URLSession(configuration: .ephemeral)
    static let cinema = URL(string: "https://v3-cinemeta.strem.io")!

    static func fetch(_ url: URL, body: Object? = nil) async throws -> Object {
        guard url.scheme == "https" else { throw URLError(.unsupportedURL) }
        var request = URLRequest(url: url, timeoutInterval: 18)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data,response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? Object,
              json["error"] == nil else { throw URLError(.badServerResponse) }
        return json
    }

    static func account(_ command: String, _ data: Object) async throws -> Any {
        let result = try await fetch(URL(string:"https://api.strem.io/api/" + command)!, body:data)
        guard let value = result["result"] else { throw URLError(.badServerResponse) }
        return value
    }

    static func catalog(_ type: String, _ query: String) async throws -> [Title] {
        var url = cinema.appendingPathComponent("catalog/\(type)/top")
        if !query.isEmpty { url.appendPathComponent("search=" + query) }
        let json = try await fetch(url.appendingPathExtension("json"))
        return (json["metas"] as? [Object] ?? []).compactMap(Title.init)
    }

    static func episodes(_ title: Title, addons: [Addon] = []) async throws -> [Episode] {
        if title.type == "movie" { return [Episode(id:title.id, name:title.name, season:0, number:0)] }
        let fallback = cinema.appendingPathComponent("manifest.json")
        var providers = addons.filter { $0.supports("meta", title.type, title.id) }.compactMap(\.manifest)
        if title.id.hasPrefix("tt") && !providers.contains(fallback) { providers.append(fallback) }
        var responded = false
        for manifest in providers {
            try Task.checkCancellation()
            guard let url = try? Addon.endpoint(manifest,"meta",title.type,title.id),
                  let json = try? await fetch(url) else { continue }
            responded = true
            let episodes = parseEpisodes(json)
            if !episodes.isEmpty { return episodes }
        }
        try Task.checkCancellation()
        if !responded && !providers.isEmpty { throw URLError(.badServerResponse) }
        return []
    }

    static func parseEpisodes(_ json: Object) -> [Episode] {
        let meta = json["meta"] as? Object
        let videos = meta?["videos"] as? [Object] ?? []
        return videos.compactMap { item -> Episode? in
            guard let id = item["id"] as? String, let s = item["season"] as? Int,
                  let e = item["episode"] as? Int else { return nil }
            return Episode(id:id, name:item["title"] as? String ?? "Episode \(e)", season:s, number:e)
        }.sorted { ($0.season,$0.number) < ($1.season,$1.number) }
    }

    static func sources(_ addons: [Addon], _ type: String, _ video: String) async -> [Source] {
        await withTaskGroup(of: [Source].self) { group in
            for addon in addons {
                guard addon.supports("stream",type,video), let manifest = addon.manifest,
                      let endpoint = try? Addon.endpoint(manifest,"stream",type,video) else { continue }
                group.addTask {
                    guard let obj = try? await fetch(endpoint), let streams = obj["streams"] as? [Object] else { return [] }
                    return streams.compactMap { stream -> Source? in
                        guard let raw = stream["url"] as? String, let url = URL(string:raw),
                              url.scheme == "https", url.host != nil else { return nil }
                        let name = stream["name"] as? String ?? manifest.host ?? "Stream"
                        let detail = stream["title"] as? String ?? stream["description"] as? String ?? ""
                        return Source(name: name + (detail.isEmpty ? "" : " · " + detail), url:url)
                    }
                }
            }
            var result = [Source]()
            for await batch in group { result += batch }
            return result
        }
    }
}

extension API {
    static let communityCollection = URL(string: "https://api.strem.io/addonscollection.json")!

    /// Like `fetch`, but accepts any top-level JSON (e.g. arrays).
    static func fetchJSON(_ url: URL) async throws -> Any {
        guard url.scheme == "https" else { throw URLError(.unsupportedURL) }
        let (data,response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 18))
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// All library entries, removed ones included; see `libraryItems` for the filtered list.
    static func parseLibrary(_ items: [Object]) -> [LibraryEntry] { items.compactMap(LibraryEntry.init) }

    /// Non-removed library entries, most recently watched first.
    static func libraryItems(authKey: String) async throws -> [LibraryEntry] {
        let items = try await account("datastoreGet",["authKey":authKey,"collection":"libraryItem","ids":[],"all":true]) as? [Object] ?? []
        return parseLibrary(items).filter { !$0.removed }.sorted {
            ($0.lastWatched ?? .distantPast) > ($1.lastWatched ?? .distantPast)
        }
    }

    static func addonRecords(authKey: String) async throws -> [Object] {
        let collection = try await account("addonCollectionGet",["type":"AddonCollectionGet","authKey":authKey,"update":true]) as? Object
        guard let records = collection?["addons"] as? [Object] else { throw URLError(.cannotParseResponse) }
        return records
    }

    static func setAddonRecords(authKey: String, _ records: [Object]) async throws {
        _ = try await account("addonCollectionSet",["type":"AddonCollectionSet","authKey":authKey,"addons":records])
    }

    /// Community add-on records (`{transportUrl, manifest, flags}`), the same shape as the account collection.
    static func communityRecords() async throws -> [Object] {
        let json = try await fetchJSON(communityCollection)
        if let list = json as? [Object] { return parseRecordList(list) }
        if let obj = json as? Object, let list = obj["addons"] as? [Object] { return parseRecordList(list) }
        throw URLError(.cannotParseResponse)
    }

    static func parseRecordList(_ list: [Object]) -> [Object] {
        list.filter { $0["manifest"] is Object && $0["transportUrl"] is String }
    }

    /// Accepts `stremio://` or `https://` manifest links; returns the https manifest URL.
    static func normalizeManifestURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("stremio://") { text = "https://" + String(text.dropFirst("stremio://".count)) }
        guard let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url.lastPathComponent == "manifest.json" ? url : url.appendingPathComponent("manifest.json")
    }

    /// Downloads a manifest and builds an installable collection record.
    static func addonRecord(manifestURL: URL) async throws -> Object {
        let manifest = try await fetch(manifestURL)
        guard manifest["id"] is String, manifest["name"] is String else { throw URLError(.cannotParseResponse) }
        return ["transportUrl":manifestURL.absoluteString,"transportName":"http","manifest":manifest,"flags":Object()]
    }
}

@MainActor final class Profile: ObservableObject {
    @Published var library = [Title]()
    @Published private(set) var installed = [Addon]()
    var addons: [Addon] { installed.filter { $0.resources.contains("stream") && $0.manifest != nil } }
    @Published var signedIn = false
    @Published var error = ""
    @Published var busy = false
    private var key: String?
    /// Raw collection records, parallel to `installed`.
    private var records = [API.Object]()
    var authKey: String? { key }

    func isInstalled(transportUrl: String) -> Bool { installed.contains { $0.transportUrl == transportUrl } }

    /// Installs a record (from `API.addonRecord` or `API.communityRecords`) and syncs the account.
    func install(record: API.Object) async throws {
        guard let token = key, let url = record["transportUrl"] as? String else { throw URLError(.userAuthenticationRequired) }
        guard !isInstalled(transportUrl: url) else { return }
        let updated = records + [record]
        try await API.setAddonRecords(authKey: token, updated)
        guard token == key else { return }
        records = updated
        installed = updated.map(Addon.init)
    }

    func install(manifestURL: URL) async throws {
        try await install(record: try await API.addonRecord(manifestURL: manifestURL))
    }

    func uninstall(_ addon: Addon) async throws {
        guard let token = key else { throw URLError(.userAuthenticationRequired) }
        guard !addon.isProtected, let index = installed.firstIndex(where: { $0.id == addon.id }),
              index < records.count else { return }
        var updated = records
        updated.remove(at: index)
        try await API.setAddonRecords(authKey: token, updated)
        guard token == key else { return }
        records = updated
        installed = updated.map(Addon.init)
    }
    func login(_ email:String, _ password:String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = ""
        do {
            let result = try await API.account("login", ["type":"Login","email":email,"password":password,"facebook":false]) as? API.Object
            guard let token = result?["authKey"] as? String else { throw URLError(.userAuthenticationRequired) }
            key = token
            signedIn = true
            await refresh()
        } catch { self.error = "Couldn’t sign in. Check your email, password and connection." }
    }
    func refresh() async {
        guard let token = key else { return }
        do {
            let collection = try await API.account("addonCollectionGet",["type":"AddonCollectionGet","authKey":token,"update":true]) as? API.Object
            guard token == key else { return }
            guard let records = collection?["addons"] as? [API.Object] else { throw URLError(.cannotParseResponse) }
            self.records = records
            installed = records.map(Addon.init)
            let items = try await API.account("datastoreGet",["authKey":token,"collection":"libraryItem","ids":[],"all":true]) as? [API.Object] ?? []
            guard token == key else { return }
            library = items.compactMap(Title.init).sorted { $0.name < $1.name }
            error = ""
        } catch { if token == key { self.error = "Couldn’t refresh your account. Try again." } }
    }
    func logout() {
        let old = key
        key = nil
        signedIn = false
        library = []
        installed = []
        records = []
        error = ""
        if let old { Task { _ = try? await API.account("logout",["authKey":old,"type":"Logout"]) } }
    }
}
