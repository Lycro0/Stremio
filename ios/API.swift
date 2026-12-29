import Foundation
import SwiftUI
#if canImport(Security)
import Security
#endif

extension Notification.Name {
    static let playbackSessionExpired = Notification.Name("stremio.playback.sessionExpired")
}

enum AccountFailure: Error {
    case sessionExpired, offline, timeout, malformedResponse, partialLibrary, unknown
    case rateLimited(Double), http(Int)
    static func classify(_ error: Error) -> Self {
        if let failure = error as? Self { return failure }
        if let limit = error as? RetryDelay { return .rateLimited(limit.seconds) }
        if (error as? API.ServerError)?.isInvalidSession == true { return .sessionExpired }
        switch (error as? URLError)?.code {
        case .timedOut: return .timeout
        case .notConnectedToInternet, .networkConnectionLost: return .offline
        case .cannotParseResponse, .badServerResponse: return .malformedResponse
        default: return .unknown
        }
    }
    var message: String {
        switch self {
        case .sessionExpired: return "Session expired. Sign in again."
        case .offline: return "Offline. Showing saved data."
        case .timeout: return "Request timed out. Retry."
        case .malformedResponse: return "Unreadable response. Saved data retained."
        case .partialLibrary: return "Incomplete response. Sync again."
        case .rateLimited(let seconds): return seconds > 0 ? "Rate limited. Retry in \(Int(min(seconds,86400))) s." : "Rate limited. Retry later."
        case .http(let status): return "Server returned HTTP \(status). Retry later."
        case .unknown: return "Request failed. Retry."
        }
    }
}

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
    var releaseDate: Date? = nil
    var thumbnail: URL? = nil
    var isAvailable: Bool { releaseDate.map { $0 <= Date() } ?? true }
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
        if let http = response as? HTTPURLResponse, [429,503].contains(http.statusCode) {
            throw RetryDelay(http.value(forHTTPHeaderField:"Retry-After"))
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let json = (try? JSONSerialization.jsonObject(with:data)) as? Object
        if let failure = json?["error"], !(failure is NSNull) { throw ServerError(failure) }
        guard (200...299).contains(http.statusCode) else { throw AccountFailure.http(http.statusCode) }
        guard let json else { throw URLError(.cannotParseResponse) }
        return json
    }

    /// Error body returned by the Stremio API (`{"error":{"code":1,"message":"Session does not exist"}}`).
    struct ServerError: Error {
        let code: Int
        let message: String
        init(code: Int, message: String) { self.code = code; self.message = message }
        init(_ raw: Any) {
            let obj = raw as? Object
            code = (obj?["code"] as? NSNumber)?.intValue ?? -1
            message = obj?["message"] as? String ?? (raw as? String ?? "")
        }
        /// True only when the server says the auth key is no longer valid.
        var isInvalidSession: Bool {
            let text = message.lowercased()
            return code == 1 || text.contains("session does not exist") || text.contains("invalid session")
        }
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
                  let e = item["episode"] as? Int, !id.isEmpty, s >= 0, e >= 0 else { return nil }
            let date = (item["released"] as? String).flatMap { raw in
                LibraryEntry.parseDate(raw.count == 10 ? raw + "T00:00:00Z" : raw)
            }
            let image = (item["thumbnail"] as? String).flatMap { URL(string: $0) }
            let thumbnail = image?.scheme == "https" && image?.host?.isEmpty == false ? image : nil
            return Episode(id: id, name: item["title"] as? String ?? "Episode \(e)", season: s,
                           number: e, releaseDate: date, thumbnail: thumbnail)
        }.sorted { ($0.season,$0.number) < ($1.season,$1.number) }
    }

    static func sources(_ addon: Addon, _ type: String, _ video: String) async -> ProviderOutcome {
        guard addon.supports("stream", type, video), let manifest = addon.manifest,
              let url = try? Addon.endpoint(manifest, "stream", type, video),
              url.scheme == "https" else { return .malformed }
        do {
            try Task.checkCancellation()
            let request = URLRequest(url: url, timeoutInterval: 18)
            let (bytes, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else { return .malformed }
            return ProviderOutcome.decode(bytes, status: http.statusCode, provider: addon.name)
        } catch { return .failure(error) }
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
        if Addon.isLegacyTransport(text) {
            while text.hasSuffix("/") { text.removeLast() }
            return URL(string: text)
        }
        return url.lastPathComponent == "manifest.json" ? url : url.appendingPathComponent("manifest.json")
    }

    /// Downloads a manifest and builds an installable collection record.
    static func addonRecord(manifestURL: URL) async throws -> Object {
        if Addon.isLegacyTransport(manifestURL.absoluteString) {
            let response = try await fetchWeb(try Addon.legacyRequestURL(manifestURL, method: "meta", params: []))
            guard let manifest = Addon.manifestFromLegacy(response) else { throw URLError(.cannotParseResponse) }
            return ["transportUrl":manifestURL.absoluteString,"transportName":"http","manifest":manifest,"flags":Object()]
        }
        let manifest = try await fetch(manifestURL)
        guard manifest["id"] is String, manifest["name"] is String else { throw URLError(.cannotParseResponse) }
        return ["transportUrl":manifestURL.absoluteString,"transportName":"http","manifest":manifest,"flags":Object()]
    }
}

// MARK: - Session persistence

/// Minimal byte store so the session logic can be tested with an in-memory implementation.
protocol SessionStorage: AnyObject {
    func data(_ key: String) -> Data?
    func set(_ data: Data?, _ key: String)
}

final class MemoryStorage: SessionStorage {
    var values = [String:Data]()
    init() {}
    func data(_ key: String) -> Data? { values[key] }
    func set(_ data: Data?, _ key: String) { values[key] = data }
}

final class DefaultsStorage: SessionStorage {
    let defaults: UserDefaults
    let prefix: String
    init(_ defaults: UserDefaults = .standard, prefix: String = "session.") { self.defaults = defaults; self.prefix = prefix }
    func data(_ key: String) -> Data? { defaults.data(forKey: prefix + key) }
    func set(_ data: Data?, _ key: String) {
        if let data { defaults.set(data, forKey: prefix + key) } else { defaults.removeObject(forKey: prefix + key) }
    }
}

#if canImport(Security)
/// Generic-password Keychain items. These survive app deletion/reinstall as long as the
/// bundle id and signing team stay the same.
final class KeychainStorage: SessionStorage {
    let service: String
    init(service: String = "net.lycro.stremiooled.session") { self.service = service }
    private func query(_ key: String) -> [String:Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
    func data(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    func set(_ data: Data?, _ key: String) {
        let q = query(key)
        guard let data else { _ = SecItemDelete(q as CFDictionary); return }
        let attrs: [String:Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(q as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            _ = SecItemAdd(q.merging(attrs) { $1 } as CFDictionary, nil)
        }
    }
}
#endif

struct StoredSession: Equatable {
    var authKey: String
    var user: Data?
}

/// Read legacy mirrors only for verified migration into secure storage.
final class SessionStore {
    let secure: SessionStorage
    let mirror: SessionStorage
    let legacy: UserDefaults?
    static let legacyKeys = ["authKey", "stremio.authKey"]

    init(secure: SessionStorage, mirror: SessionStorage, legacy: UserDefaults? = nil) {
        self.secure = secure; self.mirror = mirror; self.legacy = legacy
    }

    static func standard() -> SessionStore {
        #if canImport(Security)
        return SessionStore(secure: KeychainStorage(), mirror: DefaultsStorage(), legacy: .standard)
        #else
        return SessionStore(secure: MemoryStorage(), mirror: DefaultsStorage(), legacy: .standard)
        #endif
    }

    private func read(_ key: String) -> Data? { secure.data(key) ?? mirror.data(key) }

    /// Never erase the last copy when the Keychain is locked.
    func load() -> StoredSession? {
        var key = read("authKey").flatMap { String(data: $0, encoding: .utf8) }
        if key == nil, let legacy {
            for name in Self.legacyKeys { if let old = legacy.string(forKey: name), !old.isEmpty { key = old; break } }
        }
        guard let key, !key.isEmpty else { return nil }
        let session = StoredSession(authKey: key, user: read("user"))
        guard save(session) else { return nil }
        return session
    }

    @discardableResult func save(_ session: StoredSession) -> Bool {
        let key = Data(session.authKey.utf8)
        secure.set(key, "authKey")
        guard secure.data("authKey") == key else { return false }
        mirror.set(nil,"authKey")
        if let legacy { Self.legacyKeys.forEach { legacy.removeObject(forKey:$0) } }
        secure.set(session.user,"user")
        if secure.data("user") == session.user { mirror.set(nil,"user") }
        return true
    }

    func clear() {
        for store in [secure, mirror] { store.set(nil, "authKey"); store.set(nil, "user") }
        secure.set(nil,"cache.addons"); mirror.set(nil, "cache.library"); mirror.set(nil, "cache.addons")
        if let legacy { Self.legacyKeys.forEach { legacy.removeObject(forKey: $0) } }
    }

    func cache(_ name: String, _ json: Any) {
        guard JSONSerialization.isValidJSONObject(json), let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        if name == "addons" {
            secure.set(data,"cache.addons")
            if secure.data("cache.addons") == data { mirror.set(nil,"cache.addons") }
            return
        }
        mirror.set(data, "cache." + name)
    }

    func cached(_ name: String) -> [API.Object]? {
        let data = name == "addons" ? read("cache.addons") : mirror.data("cache." + name)
        let rows = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [API.Object] }
        if name == "addons", let rows, mirror.data("cache.addons") != nil { cache(name,rows) }
        return rows
    }
}

/// Capture the destination when playback begins. A pending save must never
/// follow a later profile switch, and local sessions do not emit cloud events.
enum ViewerLibrary {
    case account(String)
    case device(SessionStore)

    @MainActor func items(id: String? = nil) async throws -> [API.Object] {
        switch self {
        case .account(let token):
            let ids = id.map { [$0] } ?? []
            guard let rows = try await API.account("datastoreGet", ["authKey": token, "collection": "libraryItem",
                "ids": ids, "all": id == nil]) as? [API.Object], rows.allSatisfy({ row in
                    guard let value = (row["_id"] ?? row["id"]) as? String else { return false }
                    return !value.isEmpty && (id == nil || value == id)
                }) else { throw URLError(.cannotParseResponse) }
            return rows
        case .device(let store):
            if store.mirror.data("cache.deviceList") != nil && store.cached("deviceList") == nil { throw URLError(.cannotParseResponse) }
            let rows = store.cached("deviceList") ?? []
            guard let id else { return rows }
            return rows.filter { ($0["_id"] ?? $0["id"]) as? String == id }
        }
    }

    @MainActor func put(_ item: API.Object) async throws {
        switch self {
        case .account(let token):
            _ = try await API.account("datastorePut", ["authKey": token,
                "collection": "libraryItem", "changes": [item]])
        case .device(let store):
            guard let id = (item["_id"] ?? item["id"]) as? String, !id.isEmpty,
                  JSONSerialization.isValidJSONObject(item) else { throw URLError(.cannotParseResponse) }
            var rows = store.cached("deviceList") ?? []
            rows.removeAll { ($0["_id"] ?? $0["id"]) as? String == id }
            rows.append(item)
            store.cache("deviceList", rows)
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
    /// Raw collection records, parallel to `installed`.
    private var records = [API.Object]()
    var authKey: String? { key }
    private let store: SessionStore

    private let deviceOnly: Bool
    var viewerLibrary: ViewerLibrary? {
        if deviceOnly { return .device(store) }
        return key.map(ViewerLibrary.account)
    }

    private func readDeviceList() {
        library = (store.cached("deviceList") ?? []).filter { $0["temp"] as? Bool != true }
            .compactMap(Title.init).sorted { $0.name < $1.name }
    }

    init(store: SessionStore = .standard(), deviceOnly: Bool = false) {
        self.deviceOnly = deviceOnly
        self.store = store
        if deviceOnly { readDeviceList() }
        if deviceOnly {
            let io = ViewerLibrary.device(store).transport()
            Task { await LibrarySyncActor.shared.resume(io) }
        }
        guard let session = store.load() else { return }
        key = session.authKey
        signedIn = true
        if let records = store.cached("addons") { self.records = records; installed = records.map(Addon.init) }
        if !deviceOnly, let items = store.cached("library") { library = items.compactMap(Title.init).sorted { $0.name < $1.name } }
        let token = session.authKey
        Task { await self.validate(token) }
    }

    /// Re-checks a restored session. Signs out only when the server rejects the key;
    /// network or parse failures keep the cached session.
    private func validate(_ token: String) async {
        do {
            let user = try await API.account("getUser", ["type":"GetUser","authKey":token])
            guard token == key else { return }
            if JSONSerialization.isValidJSONObject(user), let data = try? JSONSerialization.data(withJSONObject: user) {
                store.save(StoredSession(authKey: token, user: data))
            }
            await refresh()
        } catch let failure as API.ServerError where failure.isInvalidSession {
            if token == key { expire() }
        } catch {
            if token == key {
                let reason = AccountFailure.classify(error).message
                await refresh()
                if token == key { self.error = "Account · " + reason + " " + self.error }
            }
        }
    }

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
        store.cache("addons", updated)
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
        store.cache("addons", updated)
    }
    func login(_ email:String, _ password:String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = ""
        do {
            let result = try await API.account("login", ["type":"Login","email":email,"password":password,"facebook":false]) as? API.Object
            guard let token = result?["authKey"] as? String else { throw URLError(.userAuthenticationRequired) }
            var user: Data?
            if let raw = result?["user"], JSONSerialization.isValidJSONObject(raw) { user = try? JSONSerialization.data(withJSONObject: raw) }
            guard store.save(StoredSession(authKey: token, user: user)) else {
                self.error = "Unlock your device and retry secure sign-in."
                return
            }
            key = token
            signedIn = true
            await refresh()
        } catch { self.error = "Couldn’t sign in. Check your email, password and connection." }
    }
    private var refreshID = UUID()
    @Published private(set) var lastSuccess = [String:Date]()
    func revalidatePlayback() async {
        if let token = authKey { await validate(token) }
    }
    private func expire() {
        logout()
        error = AccountFailure.sessionExpired.message
    }

    func refresh() async {
        if deviceOnly { readDeviceList() }
        guard let token = key else { return }
        let id = UUID()
        refreshID = id
        var messages = [String]()
        func report(_ service: String, _ failure: Error) -> Bool {
            let issue = AccountFailure.classify(failure)
            if case .sessionExpired = issue { expire(); return true }
            messages.append(service + " · " + issue.message)
            return false
        }
        do {
            let collection = try await API.account("addonCollectionGet",["type":"AddonCollectionGet","authKey":token,"update":true]) as? API.Object
            guard token == key, id == refreshID else { return }
            guard let records = collection?["addons"] as? [API.Object],
                  records.allSatisfy({ $0["transportUrl"] is String }) else { throw URLError(.cannotParseResponse) }
            self.records = records
            installed = records.map(Addon.init)
            store.cache("addons",records)
            lastSuccess["Add-ons"] = Date()
        } catch {
            guard token == key, id == refreshID else { return }
            if report("Add-ons",error) { return }
        }
        if !deviceOnly {
            do {
                let items = try await ViewerLibrary.account(token).items()
                guard token == key, id == refreshID else { return }
                let ids = items.compactMap { ($0["_id"] ?? $0["id"]) as? String }
                guard Set(ids).count == items.count, items.allSatisfy({ row in
                    row["removed"] as? Bool == true || (row["name"] is String && row["type"] is String)
                }) else { throw AccountFailure.partialLibrary }
                library = items.compactMap(Title.init).sorted { $0.name < $1.name }
                store.cache("library",items)
                lastSuccess["Library"] = Date()
                let io = ViewerLibrary.account(token).transport()
                Task { await LibrarySyncActor.shared.resume(io) }
            } catch {
                guard token == key, id == refreshID else { return }
                if report("Library",error) { return }
            }
        }
        self.error = messages.joined(separator:"\n")
    }
    func logout() {
        lastSuccess.removeAll()
        let old = key
        if let old, !deviceOnly {
            let scope = ViewerLibrary.account(old).transport().scope
            Task { await LibrarySyncActor.shared.suspend(scope) }
        }
        key = nil
        store.clear()
        signedIn = false
        library = []
        if deviceOnly { readDeviceList() }
        installed = []
        records = []
        error = ""
        if let old { Task { _ = try? await API.account("logout",["authKey":old,"type":"Logout"]) } }
    }
}

// MARK: - Subtitles

struct AddonSubtitle: Hashable {
    let url: URL
    let lang: String
    let label: String?
    var release: String? = nil
}

extension API {
    /// GET JSON object over http or https (subtitle add-ons such as legacy OpenSubtitles may use http).
    static func fetchWeb(_ url: URL) async throws -> Object {
        guard url.scheme == "https" || url.scheme == "http" else { throw URLError(.unsupportedURL) }
        let (data,response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 18))
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? Object else { throw URLError(.badServerResponse) }
        return json
    }

    /// Parses v3 `{subtitles:[…]}` or legacy JSON-RPC `{result:{all:[…]}}` responses.
    static func parseSubtitles(_ json: Object, label: String? = nil) -> [AddonSubtitle] {
        let list = json["subtitles"] as? [Object] ?? (json["result"] as? Object)?["all"] as? [Object] ?? []
        return list.compactMap { item in
            guard let raw = item["url"] as? String, let url = URL(string: raw),
                  url.scheme == "https" || url.scheme == "http", url.host != nil else { return nil }
            // Match only provider-supplied metadata. Never surface a signed download URL or query.
            let release = ["release", "filename", "title", "name"]
                .compactMap { item[$0] as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0.count <= 240 && !$0.contains("://") && !$0.contains("?") && !$0.contains("=") }
            return AddonSubtitle(url: url, lang: item["lang"] as? String ?? "und", label: label, release: release)
        }
    }

    /// Queries every subtitle-capable add-on (v3 and legacy) concurrently; results deduped by URL, add-on order kept.
    static func subtitles(addons: [Addon], type: String, id: String, videoHash: String? = nil,
                          videoSize: Int64? = nil, filename: String? = nil) async -> [AddonSubtitle] {
        var requests = [URL]()
        var labels = [String]()
        for addon in addons where addon.supports("subtitles", type, id) {
            let url: URL?
            if let legacy = addon.legacyTransport {
                url = try? Addon.legacySubtitlesURL(legacy, id: id, videoHash: videoHash, videoSize: videoSize, filename: filename)
            } else if let manifest = addon.subtitleManifest {
                url = try? Addon.subtitlesEndpoint(manifest, type: type, id: id, videoHash: videoHash, videoSize: videoSize, filename: filename)
            } else { url = nil }
            if let url { requests.append(url); labels.append(addon.name) }
        }
        let batches = await withTaskGroup(of: (Int, [AddonSubtitle]).self) { group -> [Int:[AddonSubtitle]] in
            for (index, url) in requests.enumerated() {
                let label = labels[index]
                group.addTask {
                    guard let json = try? await fetchWeb(url) else { return (index, []) }
                    return (index, parseSubtitles(json, label: label))
                }
            }
            var all = [Int:[AddonSubtitle]]()
            for await (index, list) in group { all[index] = list }
            return all
        }
        var seen = Set<URL>()
        var result = [AddonSubtitle]()
        for index in requests.indices {
            for sub in batches[index] ?? [] where seen.insert(sub.url).inserted { result.append(sub) }
        }
        return result
    }
}

/// User-facing diagnostics never expose provider response bodies, signed
/// links, configured manifest paths or NSError descriptions.
enum ProviderOutcome {
    case playable([Source])
    case empty, timeout, offline, authenticationRequired, rateLimited, malformed, cancelled, filtered, providerError
    case unsupported(Int)
    case httpError(Int)

    var retryable: Bool {
        switch self {
        case .playable, .empty, .unsupported, .filtered, .cancelled: return false
        default: return true
        }
    }

    var summary: String {
        switch self {
        case .playable(let sources): return "\(sources.count) playable"
        case .empty: return "No links returned"
        case .unsupported(let count): return "\(count) unsupported · direct HTTPS required"
        case .filtered: return "Blocked by source safety filter"
        case .timeout: return "Request timed out"
        case .offline: return "Network unavailable"
        case .authenticationRequired: return "Access denied · check add-on configuration"
        case .rateLimited: return "Request limit reached · retry later"
        case .httpError(let code): return "HTTP \(code)"
        case .malformed: return "Unreadable response"
        case .cancelled: return "Cancelled"
        case .providerError: return "Provider error"
        }
    }

    static func failure(_ error: Error) -> Self {
        if error is CancellationError { return .cancelled }
        switch (error as? URLError)?.code {
        case .timedOut: return .timeout
        case .cancelled: return .cancelled
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost: return .offline
        default: return .providerError
        }
    }

    static func decode(_ data: Data, status: Int, provider: String) -> Self {
        switch status {
        case 401, 403: return .authenticationRequired
        case 429: return .rateLimited
        case 200..<300: break
        default: return .httpError(status)
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? API.Object else { return .malformed }
        if obj["error"] != nil { return .providerError }
        guard let streams = obj["streams"] as? [API.Object] else { return .malformed }
        guard !streams.isEmpty else { return .empty }
        var unsupported = 0
        let valid = streams.compactMap { stream -> Source? in
            guard let raw = stream["url"] as? String, let url = URL(string: raw),
                  url.scheme?.lowercased() == "https", url.host != nil,
                  url.user == nil, url.password == nil,
                  (stream["behaviorHints"] as? API.Object)?["proxyHeaders"] == nil else {
                if ["url", "infoHash", "ytId", "externalUrl", "rarUrls", "zipUrls"].contains(where: { stream[$0] is String || stream[$0] is [String] }) {
                    unsupported += 1
                }
                return nil
            }
            let name = stream["name"] as? String ?? provider
            let detail = stream["title"] as? String ?? stream["description"] as? String ?? ""
            let description = name + (detail.isEmpty ? "" : " · " + detail)
            let safe = description.replacingOccurrences(of: #"(?i)(?:\w+://|(?:authKey|token|api_key|realdebrid)=)\S+"#,
                                                        with: "…", options: .regularExpression)
            return Source(name: safe, url: url)
        }
        if !valid.isEmpty { return .playable(valid) }
        return unsupported == streams.count ? .unsupported(unsupported) : .malformed
    }
}

enum ProviderBatch {
    /// Schedule replacement work only after one active request completes.
    /// Progressive delivery is backpressured by the main-actor consumer.
    @MainActor static func run(indices: [Int],
            fetch: @escaping @Sendable (Int) async -> ProviderOutcome,
            receive: @MainActor (Int, ProviderOutcome) -> Void) async {
        await withTaskGroup(of: (Int, ProviderOutcome).self) { group in
            var pending = indices.makeIterator()
            for _ in 0..<6 {
                guard !Task.isCancelled, let index = pending.next() else { break }
                group.addTask { (index, await fetch(index)) }
            }
            while let (index, result) = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); break }
                receive(index, result)
                if let next = pending.next() {
                    group.addTask { (next, await fetch(next)) }
                }
            }
        }
    }
}
