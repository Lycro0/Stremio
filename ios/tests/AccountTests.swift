import Foundation

@main struct AccountTests {
    static func main() throws {
        let records: [API.Object] = [
            ["manifest":["name":"Library","catalogs":[["type":"series","id":"top"]]],
             "transportUrl":"https://example.com/manifest.json"],
            ["manifest":["name":"Player","types":["movie","series"],
                         "resources":["stream",["name":"subtitles","types":["series"],"idPrefixes":["tt"]]]],
             "transportUrl":"https://example.com/config/manifest.json?option=A"],
            ["manifest":["name":"Old"],"transportUrl":"http://example.com/manifest.json"],
            ["manifest":["name":"Meta","resources":["meta"],"types":["series"]]]
        ]
        let all = records.map(Addon.init)
        precondition(all.map(\.name) == ["Library","Player","Old","Meta"])
        precondition(all[0].catalogs.first?.key == "top")
        precondition(all[1].supports("stream","movie","tt1"))
        precondition(all[1].supports("subtitles","series","tt1:2:3"))
        precondition(!all[1].supports("subtitles","movie","tt1"))
        precondition(!all[1].supports("subtitles","series","other"))
        precondition(all[2].manifest == nil && all[3].resources == ["meta"])
        let url = try Addon.endpoint(all[1].manifest!, "stream", "series", "tt1:2:3")
        precondition(url.absoluteString == "https://example.com/config/stream/series/tt1%3A2%3A3.json?option=A")
        let rich = Addon(["manifest":["id":"org.x","name":"X","version":"1.2.0","description":"Desc",
                                      "logo":"https://example.com/l.png","behaviorHints":["configurable":true]],
                          "transportUrl":"https://example.com/abc/manifest.json","flags":["protected":true]])
        precondition(rich.addonID == "org.x" && rich.version == "1.2.0" && rich.summary == "Desc")
        precondition(rich.logo?.absoluteString == "https://example.com/l.png" && rich.isProtected && !rich.isOfficial)
        precondition(rich.configureURL?.absoluteString == "https://example.com/abc/configure")
        precondition(all[0].configureURL == nil && all[0].version == "")

        let library = API.parseLibrary([
            ["_id":"tt1","type":"series","name":"Show","poster":"https://example.com/p.jpg","removed":false,
             "state":["timeOffset":600000,"duration":2400000,"video_id":"tt1:1:2","lastWatched":"2024-05-01T10:00:00.000Z"]],
            ["_id":"tt2","type":"movie","name":"Gone","removed":true,"state":["video_id":"","lastWatched":"2024-05-02T10:00:00Z"]],
            ["type":"movie","name":"No id"]
        ])
        precondition(library.count == 2)
        precondition(library[0].videoId == "tt1:1:2" && abs(library[0].progress - 0.25) < 0.0001)
        precondition(library[0].lastWatched == LibraryEntry.parseDate("2024-05-01T10:00:00Z"))
        precondition(library[0].title?.id == "tt1")
        precondition(library[1].removed && library[1].videoId == nil && library[1].progress == 0 && library[1].lastWatched != nil)
        precondition(API.normalizeManifestURL("stremio://example.com/a/manifest.json")?.absoluteString == "https://example.com/a/manifest.json")
        precondition(API.normalizeManifestURL(" https://example.com/a ")?.absoluteString == "https://example.com/a/manifest.json")
        precondition(API.normalizeManifestURL("http://example.com/manifest.json") == nil)
        precondition(API.parseRecordList([["transportUrl":"https://a/manifest.json","manifest":["name":"A"]],["name":"bad"]]).count == 1)
        try subtitleChecks()
        try sessionChecks()
        print("Account add-on and routing checks passed")
    }

    static func subtitleChecks() throws {
        // v3 endpoint with extras.
        let v3 = Addon(["manifest":["name":"OS3","types":["movie","series"],"resources":["subtitles"],"idPrefixes":["tt"]],
                        "transportUrl":"https://opensubtitles-v3.strem.io/manifest.json"])
        precondition(v3.supports("subtitles","series","tt1:2:3") && !v3.isLegacy)
        let plain = try Addon.subtitlesEndpoint(v3.subtitleManifest!, type:"series", id:"tt1:2:3")
        precondition(plain.absoluteString == "https://opensubtitles-v3.strem.io/subtitles/series/tt1%3A2%3A3.json")
        let extra = try Addon.subtitlesEndpoint(v3.subtitleManifest!, type:"movie", id:"tt9",
                                                videoHash:"abc", videoSize:42, filename:"a b.mkv")
        precondition(extra.absoluteString == "https://opensubtitles-v3.strem.io/subtitles/movie/tt9/videoHash=abc&videoSize=42&filename=a%20b.mkv.json")
        let http = Addon(["manifest":["name":"H","resources":["subtitles"],"types":["movie"]],"transportUrl":"http://x.com/manifest.json"])
        precondition(http.manifest == nil && http.subtitleManifest != nil)
        // v3 response parsing.
        let subs = API.parseSubtitles(["subtitles":[["id":"1","url":"https://s.com/1.srt","lang":"eng"],
                                                    ["id":"2","url":"http://s.com/2.srt","lang":"fre"],
                                                    ["id":"3","url":"ftp://bad","lang":"x"],["id":"4"]]], label:"OS3")
        precondition(subs.count == 2 && subs[0].lang == "eng" && subs[1].url.scheme == "http" && subs[0].label == "OS3")
        // Legacy response parsing.
        let legacySubs = API.parseSubtitles(["jsonrpc":"2.0","id":1,"result":["id":"tt1 1 1","all":[["id":"9","url":"https://s.com/9.srt","lang":"spa"]]]])
        precondition(legacySubs == [AddonSubtitle(url:URL(string:"https://s.com/9.srt")!, lang:"spa", label:nil)])
        // Legacy manifest mapping.
        let meta: API.Object = ["jsonrpc":"2.0","id":1,"result":["methods":["subtitles.get","subtitles.find","stats.get"],
            "manifest":["methods":["subtitles.get","subtitles.find","stats.get"],"name":"OpenSubtitles",
                        "id":"org.stremio.opensubtitles","description":"Subs","version":"0.24.0",
                        "types":["series","movie","other"],"logo":"http://www.strem.io/l.png"]]]
        let manifest = Addon.manifestFromLegacy(meta)!
        precondition(manifest["id"] as? String == "org.stremio.opensubtitles" && manifest["resources"] as? [String] == ["subtitles"])
        let legacy = Addon(["manifest":manifest,"transportUrl":"https://opensubtitles.strem.io/stremio/v1"])
        precondition(legacy.isLegacy && legacy.manifest == nil && legacy.supports("subtitles","series","tt1:1:1"))
        precondition(legacy.name == "OpenSubtitles" && legacy.version == "0.24.0")
        // Legacy request encoding.
        let metaURL = try Addon.legacyRequestURL(legacy.legacyTransport!, method:"meta", params:[])
        precondition(metaURL.absoluteString.hasPrefix("https://opensubtitles.strem.io/stremio/v1/q.json?b="))
        func decode(_ url: URL) -> API.Object {
            let b = URLComponents(url:url, resolvingAgainstBaseURL:false)!.queryItems!.first { $0.name == "b" }!.value!
            return try! JSONSerialization.jsonObject(with: Data(base64Encoded: b)!) as! API.Object
        }
        precondition(decode(metaURL)["method"] as? String == "meta" && (decode(metaURL)["params"] as? [Any])?.isEmpty == true)
        let subURL = try Addon.legacySubtitlesURL(legacy.legacyTransport!, id:"tt1:2:3", videoHash:"h", videoSize:7)
        let body = decode(subURL)
        let query = ((body["params"] as? [Any])?[1] as? API.Object)?["query"] as? API.Object
        precondition(body["method"] as? String == "subtitles.find" && body["jsonrpc"] as? String == "2.0")
        precondition(query?["itemHash"] as? String == "tt1 2 3" && query?["videoHash"] as? String == "h"
                     && (query?["videoSize"] as? NSNumber)?.int64Value == 7 && query?["filename"] == nil)
        precondition((body["params"] as? [Any])?.first is NSNull)
        // Install URL normalisation keeps legacy transports as-is.
        precondition(API.normalizeManifestURL("https://opensubtitles.strem.io/stremio/v1/")?.absoluteString == "https://opensubtitles.strem.io/stremio/v1")
        precondition(API.normalizeManifestURL("stremio://opensubtitles.strem.io/stremio/v1")?.absoluteString == "https://opensubtitles.strem.io/stremio/v1")
        print("Subtitle add-on checks passed")
    }

    static func sessionChecks() throws {
        let secure = MemoryStorage(), mirror = MemoryStorage()
        let store = SessionStore(secure: secure, mirror: mirror)
        precondition(store.load() == nil)
        let user = try JSONSerialization.data(withJSONObject: ["email":"a@b.c"])
        store.save(StoredSession(authKey: "k1", user: user))
        precondition(store.load() == StoredSession(authKey: "k1", user: user))
        precondition(mirror.data("authKey") == nil && mirror.data("user") == nil)
        secure.values = [:]
        precondition(store.load() == nil)
        mirror.set(Data("k1".utf8),"authKey")
        mirror.set(user,"user")
        precondition(store.load()?.authKey == "k1" && mirror.data("authKey") == nil)
        precondition(secure.data("authKey") == Data("k1".utf8))
        precondition(AccountFailure.classify(URLError(.timedOut)).message.contains("timed out"))
        precondition(!AccountFailure.classify(API.ServerError(code:101,message:"secret")).message.contains("secret"))
        // Offline caches.
        store.cache("library", [["_id":"tt1","type":"movie","name":"A"]])
        store.cache("addons", [["transportUrl":"https://a/manifest.json"]])
        precondition(store.cached("library")?.first?["_id"] as? String == "tt1")
        precondition(store.cached("addons")?.count == 1 && store.cached("missing") == nil)
        store.clear()
        precondition(store.load() == nil && store.cached("library") == nil && secure.values.isEmpty)
        // Legacy UserDefaults migration.
        let suite = "oled.tests.\(UUID().uuidString)"
        let legacy = UserDefaults(suiteName: suite)!
        legacy.set("old", forKey: "authKey")
        let migrated = SessionStore(secure: MemoryStorage(), mirror: MemoryStorage(), legacy: legacy)
        precondition(migrated.load()?.authKey == "old" && legacy.string(forKey: "authKey") == nil)
        precondition(migrated.load()?.authKey == "old")
        legacy.removePersistentDomain(forName: suite)
        // Only an explicit invalid-session error should sign out.
        precondition(API.ServerError(["code":1,"message":"Session does not exist"]).isInvalidSession)
        precondition(!API.ServerError(["code":2,"message":"Wrong passphrase"]).isInvalidSession)
        print("Session storage checks passed")
    }
}
