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
        print("Account add-on and routing checks passed")
    }
}
