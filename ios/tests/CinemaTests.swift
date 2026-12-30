import Foundation

@main struct CinemaTests {
    static func main() {
        let meta: [String: Any] = [
            "id": "tt1234567", "type": "series",
            "credits_crew": [["job": "Director", "name": "Ann Lee", "profile_path": "/abc.jpg"],
                             ["job": "Writer", "name": "Tom"]],
            "credits_cast": [["name": "Ann Lee"], ["name": "Rob", "character": "John", "profile_path": "/../bad.jpg"]]
        ]
        let people = CinemaCredit.read(meta, kind: "series", id: "tt1234567")
        precondition(people.count == 2 && people[0].role == "Director" && people[0].initials == "AL")
        precondition(people[0].photo?.host == "image.tmdb.org" && people[1].photo == nil && people[1].role == "John")
        precondition(!CinemaCredit.supports("series", "tt1234567/"))
        precondition(CinemaCredit.read(meta, kind: "movie", id: "tt1234567").isEmpty)
        precondition(CinemaCredit.read(meta, kind: "series", id: "tt1234568").isEmpty)
        print("Cinema credits passed")
    }
}
