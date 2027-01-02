import Foundation

@main enum PreviewTests {
    static func main() {
        let html = """
        <script type="application/ld+json">{"@type":"TVSeries","url":"https://www.rottentomatoes.com/tv/the_glory","dateCreated":"2022-12-30","name":"The Glory","aggregateRating":{"ratingValue":"82","reviewCount":11},"video":{"sourceOrganization":"MPX","name":"The Glory: Season 1 Trailer","contentUrl":"https://www.rottentomatoes.com/tv/the_glory/videos/oZKiqPaFhIfw"}}</script>
        <script>{"audienceScore":{"scorePercent":"93%"}}</script>
        """
        func parse(_ input: String) -> ReviewPage? { ReviewPage.parse(input, name: "The Glory", series: true, year: "2022") }
        let page = parse(html)!
        precondition(page.trailer?.lastPathComponent == "oZKiqPaFhIfw" && page.critics == "82%" && page.audience == "93%")
        precondition(parse(html.replacingOccurrences(of: "2022", with: "2020")) == nil)
        precondition(parse(html.replacingOccurrences(of: "The Glory", with: "Glory")) == nil)
        precondition(parse(html.replacingOccurrences(of: "TVSeries", with: "Movie")) == nil)
        for bad in ["other/videos/oZKiqPaFhIfw", "the_glory/videos/abc?query", "the_glory/videos/../../hi"] {
            precondition(parse(html.replacingOccurrences(of: "the_glory/videos/oZKiqPaFhIfw", with: bad))?.trailer == nil)
        }
        precondition(parse(html.replacingOccurrences(of: "Trailer", with: "Clip"))?.trailer == nil)
        let legacy = html.replacingOccurrences(of: "MPX", with: "none") + """
        <carousel-slider data-qa="videos-carousel"><tile-video><rt-img alt="The Glory: Series Trailer"></rt-img><rt-button data-mpx-id="123" data-public-id="uY8KGi5l4Lgk"></rt-button></tile-video></carousel-slider>
        """
        precondition(parse(legacy)?.trailer?.lastPathComponent == "uY8KGi5l4Lgk")
        for bad in ["Dexter: Series Trailer", "The Glory: Red Band Trailer", "The Glory: Clip"] {
            precondition(parse(legacy.replacingOccurrences(of: "The Glory: Series Trailer", with: bad))?.trailer == nil)
        }
        precondition(parse(legacy.replacingOccurrences(of: "uY8KGi5l4Lgk", with: "../evil"))?.trailer == nil)
        precondition(ReviewPage.identity("呪術廻戦", series: true, year: "", id: "tt12343534") == ("Jujutsu Kaisen", "2020"))
        precondition(ReviewPage.identity("Jujutsu Kaisen 0", series: false, year: "2021", id: "tt14331144") == ("Jujutsu Kaisen 0: The Movie", "2022"))
        let parent = "https://www.rottentomatoes.com/tv/jujutsu_kaisen"
        let season = """
        <script type="application/ld+json">{"@type":"TVSeason","url":"\(parent)/s01","partOfSeries":{"@type":"TVSeries","name":"Jujutsu Kaisen","startDate":"2020-10-03","url":"\(parent)"},"video":{"sourceOrganization":"MPX","name":"Season 1 Trailer","contentUrl":"\(parent)/s01/videos/nCNfJTlYRMs_"}}</script>
        """
        func seasonURL(_ name: String, _ year: String) -> URL? {
            ReviewPage.parse(season, name: name, series: true, year: year, seasonOf: parent)?.trailer
        }
        precondition(seasonURL("Jujutsu Kaisen", "2020")?.lastPathComponent == "nCNfJTlYRMs_")
        precondition(seasonURL("Jujutsu Kaisen", "2021") == nil && seasonURL("Jujutsu Kaisen 0", "2020") == nil)
        let base = URL(string: "https://videos.akamaized.net/film/index.m3u8")!
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=960x540,CODECS="avc1.4D401F,mp4a.40.2"
        small.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1920x1080,CODECS=avc1
        hd.m3u8?ticket=abc
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS=avc1
        second.m3u8
        """
        precondition(TrailerRenditions.best(in: master, base: base)?.absoluteString == "https://videos.akamaized.net/film/hd.m3u8?ticket=abc")
        for bad in ["https://other.test/a.m3u8", "http://videos.akamaized.net/b.m3u8", "not-a-stream"] {
            let changed = master.replacingOccurrences(of: "hd.m3u8", with: bad)
            precondition(TrailerRenditions.best(in: changed, base: base)?.lastPathComponent == "second.m3u8")
        }
        precondition(TrailerRenditions.best(in: master.replacingOccurrences(of: "CODECS=", with: "AUDIO=external,CODECS="), base: base) == nil)
        precondition(TrailerRenditions.best(in: master, base: URL(string: "https://other.test/")!) == nil)
        print("Trailer identity, source and review checks passed")
    }
}
