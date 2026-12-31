import Foundation

@main enum TitleRatingsTests {
    static func main() {
        let id = "tt1234567"
        var result = TitleRatings.addon(["imdbRating": "8.2", "ratings": ["tmdb": 7.4, "trakt": "73%"]])
        precondition(result.scores == [.imdb: "8.2/10", .tmdb: "7.4/10", .trakt: "73%"])
        let omdb: TitleRatings.Object = ["imdbID": id, "Type": "movie", "Response": "True", "Ratings": [
            ["Source": "Internet Movie Database", "Value": "9/10"],
            ["Source": "Rotten Tomatoes", "Value": "95%"], ["Source": "Metacritic", "Value": "88/100"]]]
        precondition(TitleRatings.omdb(omdb, id: id, series: true).scores.isEmpty)
        result.merge(.omdb(omdb, id: id, series: false))
        precondition(result.scores[.imdb] == "8.2/10" && result.scores[.tomatoes] == "95%" && result.scores[.metacritic] == "88/100")
        let mdb: TitleRatings.Object = ["ids": ["imdb": id], "type": "movie", "ratings": [
            ["source": "tomatoes", "value": NSNull(), "score": 0],
            ["source": "letterboxd", "value": 8, "score": 80],
            ["source": "trakt", "value": 78, "score": 78],
            ["source": "rogerebert", "value": 3.5], ["source": "myanimelist", "value": 7, "score": 701]]]
        precondition(TitleRatings.mdbList(mdb, id: id, series: false).scores == [.letterboxd: "80%", .trakt: "78%", .ebert: "3.5/4"])
        precondition(TitleRatings.mdbList(mdb, id: "tt7654321", series: false).scores.isEmpty)
        let anime: TitleRatings.Object = ["data": ["id": "12", "type": "anime",
            "attributes": ["averageRating": "84.01", "episodeCount": 24, "episodeLength": 25]]]
        let kitsu = TitleRatings.kitsu(anime, id: "kitsu:12")
        precondition(kitsu.scores[.kitsu] == "84.0%" && kitsu.facts == ["24 episodes", "25 min"])
        precondition(TitleRatings.kitsu(anime, id: "kitsu:13") == TitleRatings())
        precondition(TitleRatings.animeID("kitsu:12/../../") == nil)
        precondition(TitleRatings.addon(["language": "Korean, English"]).language == "Korean")
        let maze: TitleRatings.Object = ["id": 42, "externals": ["imdb": id], "rating": ["average": 7.9], "network": ["name": "Channel"]]
        precondition(TitleRatings.tvmaze(maze, id: "wrong") == TitleRatings())
        result.merge(.tvmaze(maze, id: id))
        precondition(result.scores[.tvmaze] == "7.9/10" && result.network == "Channel" && result.attribution?.lastPathComponent == "42")
        for bad in [true, "N/A", "10/5", -1, Double.nan, Double.infinity, 11, "1/10/10"] as [Any] {
            precondition(TitleRatings.addon(["imdbRating": bad]).scores.isEmpty)
        }
        let day = TitleRatings.releaseDay(["released": "2024-02-29T00:00:00.000Z"])
        precondition(day != nil && day == TitleRatings.releaseDay(["Released": "29 Feb 2024"]))
        precondition(TitleRatings.releaseDay(["releaseInfo": "2024–2026"]) == nil)
        precondition(TitleRatings.releaseDay(["released": "2023-02-29"]) == nil)
        precondition(TitleRatings.Source.tomatoes.icon(for: "60%") == "critics-positive")
        precondition(TitleRatings.Source.audience.icon(for: "59%") == "audience-negative")
        print("Title ratings tests passed")
    }
}
