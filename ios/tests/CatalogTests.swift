import Foundation

@main struct CatalogTests {
    static func main() throws {
        let url = URL(string: "https://example.org/opaque/manifest.json?v=2")!
        let list = Addon.Catalog(["type":"trakt", "id":"trakt_list:viewer:42", "name":"My list",
                                  "extra":[["name":"skip"]]])!
        precondition(list.canBrowse && list.browseType == "mixed" && list.supported.contains("skip"))
        let target = try list.url(url, skip: 100)
        precondition(target.absoluteString == "https://example.org/opaque/catalog/trakt/trakt_list%3Aviewer%3A42/skip=100.json?v=2")
        let search = Addon.Catalog(["type":"trakt", "id":"search", "extraRequired":[String](),
                                    "extra":[["name":"search","isRequired":true] as API.Object]])!
        precondition(!search.canBrowse && search.canSearch)
        let required = Addon.Catalog(["type":"movie", "id":"year", "extraRequired":["genre","skip"],
                                      "genres":["A & B"]])!
        let filtered = try required.url(url)
        precondition(required.canBrowse && filtered.absoluteString.contains("genre=A%20%26%20B&skip=0.json"))
        let provider = Addon(["transportUrl":url.absoluteString, "manifest":["id":"community.trakt-tv"]])
        precondition(provider.isTrakt && provider.catalogs.isEmpty)
        precondition(Addon.Catalog.interleave([[1,4,6], [2], [], [3,5]]) == [1,2,3,4,5,6])
        let custom = Addon.Catalog(["type": "series", "id": "anime", "extraRequired": ["search","genre"],
                                    "genres": ["", "アニメ", "アニメ", "드라마"]])!
        precondition(custom.canSearch && !custom.canBrowse && custom.genres == ["アニメ", "드라마"])
        let searchURL = try custom.url(url, search: "A/B & C")
        precondition(searchURL.absoluteString.contains("search=A%2FB%20%26%20C&genre="))
        let repeated = Addon(["transportUrl": url.absoluteString, "manifest": ["id": "community.trakt-tv"]])
        precondition(provider.catalogRevision == repeated.catalogRevision)
        print("Catalog tests passed")
    }
}
