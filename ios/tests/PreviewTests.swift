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
        print("Trailer identity, source and review checks passed")
    }
}
