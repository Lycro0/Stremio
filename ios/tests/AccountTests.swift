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
        print("Account add-on and routing checks passed")
    }
}
