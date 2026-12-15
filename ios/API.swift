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

@MainActor final class Profile: ObservableObject {
    @Published var library = [Title]()
    @Published private(set) var installed = [Addon]()
    var addons: [Addon] { installed.filter { $0.resources.contains("stream") && $0.manifest != nil } }
    @Published var signedIn = false
    @Published var error = ""
    @Published var busy = false
    private var key: String?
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
        error = ""
        if let old { Task { _ = try? await API.account("logout",["authKey":old,"type":"Logout"]) } }
    }
}
