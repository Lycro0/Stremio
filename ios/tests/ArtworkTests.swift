import Foundation
@main struct ArtworkTests {
    static func main() async {
        func key(_ path: String, _ slot: ArtworkSlot, _ width: CGFloat, _ scale: CGFloat = 3) -> ArtworkURLResolver {
            ArtworkURLResolver(URL(string:"https://" + path), CGSize(width:width,height:width * 0.5),scale,slot:slot)!
        }
        let t = "image.tmdb.org/t/p/w92/test.jpg"
        let a = key(t,.poster,110)
        precondition(a.width == 330 && a.candidates.first?.path == "/t/p/w500/test.jpg")
        precondition(key(t,.poster,270,2).candidates.first?.path == "/t/p/w780/test.jpg")
        precondition(key(t,.backdrop,408).candidates.first?.path == "/t/p/w1280/test.jpg")
        precondition(key(t,.backdrop,900,2).candidates.first?.path == "/t/p/original/test.jpg")
        precondition(key(t,.billboard,408).candidates.first?.path == "/t/p/original/test.jpg")
        precondition(key(t,.episode,250).candidates.first?.path == "/t/p/w780/test.jpg")
        precondition(key(t,.episode,300).candidates.first?.path == "/t/p/w1280/test.jpg")
        precondition(key("image.tmdb.org/t/p/w92/title.svg",.logo,170).candidates.first?.path == "/t/p/original/title.svg")
        precondition(key("image.tmdb.org/t/p/w92/title.png",.logo,170).candidates.first?.path == "/t/p/w500/title.png")
        let m = key("images.metahub.space/poster/small/tt1/img?lang=en",.poster,110)
        precondition(m.candidates.first?.absoluteString == "https://images.metahub.space/poster/medium/tt1/img?lang=en")
        precondition(key("images.metahub.space/background/medium/tt1/img",.backdrop,450).candidates.first?.path == "/background/large/tt1/img")
        precondition(key("episodes.metahub.space/tt1/1/2/w780.jpg",.episode,300).candidates.first?.lastPathComponent == "w1280.jpg")
        var statuses = [404,200]
        let recovered: URL? = await m.firstAvailable { statuses.removeFirst() == 200 ? $0 : nil }
        precondition(recovered == m.url && statuses.isEmpty)
        precondition(a.cacheKey != key(t,.backdrop,110).cacheKey)
        precondition(a.cacheKey != key(t,.poster,110,2).cacheKey)
        precondition(key("cdn.example/t/p/w92/a.jpg",.poster,300).candidates.count == 1)
        print("Artwork resolver tests passed (16)")
    }
}
