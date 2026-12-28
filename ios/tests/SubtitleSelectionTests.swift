import Foundation

@main struct SubtitleSelectionTests {
    static func main() {
        precondition(CaptionCoordinator.safeSelection(0, count: 0) == -1)
        precondition(CaptionCoordinator.safeSelection(1, count: 1) == -1)
        precondition(CaptionCoordinator.safeSelection(-1, count: 2) == -1)
        precondition(CaptionCoordinator.safeSelection(1, count: 2) == 1)
        precondition(SubLang.normalize(" English\n") == "en")
        precondition(SubLang.normalize("Japanese") == "ja")
        precondition(SubLang.normalize("KOR_kr") == "ko")
        precondition(SubLang.normalize("") == "")
        precondition(SubLang.matches("ja", code: "Japanese"))
        precondition(SubLang.matches("ja", code: "JPN_JP"))
        precondition(SubLang.matches("eng", code: "en-US"))
        precondition(!SubLang.matches("ko", code: "jpn"))
        precondition(!SubLang.matches("", code: ""))
        typealias C = SubtitleCandidate
        let full = C(index: 1, language: "eng", title: "English")
        let forced = C(index: 0, language: "en", title: "English", forced: true, isDefault: true)
        let sdh = C(index: 2, language: "en", title: "English SDH")
        let external = C(index: 3, language: "eng", title: "SRT", external: true)
        let us = C(index: 4, language: "en-US", title: "VTT", external: true)
        let gb = C(index: 5, language: "en-GB", title: "VTT", external: true)
        let signs = C(index: 6, language: "en", title: "Signs and Songs")
        func check(_ tracks: [C], _ audio: String, _ mode: SubtitlePreference, _ expected: Int32?, _ language: String = "en") {
            let actual = C.ranked(tracks, language: language, audio: audio, mode: mode).first
            precondition(actual == expected, "Unexpected track for \(mode), \(audio), \(language)")
        }
        check([forced,full], "kor", .full, 1)
        check([forced,sdh], "ko", .full, 2)
        check([forced,full], "eng", .forcedOnly, 0)
        check([forced,full], "en", .full, 1)
        check([forced], "ja", .full, nil)
        check([full,sdh], "ko", .preferSDH, 2)
        check([forced], "en", .off, nil)
        check([external], "ko", .full, 3)
        check([us,gb], "ja", .full, 5, "en_GB")
        var coordinator = CaptionCoordinator()
        precondition(coordinator.choose(.embedded(1), user: false))
        precondition(coordinator.choose(.external, user: true))
        precondition(!coordinator.choose(.embedded(1), user: false) && coordinator.owner == .external)
        check([signs,full], "ja", .full, 1)
        check([forced], "ko", .forcedOnly, nil)
        precondition(coordinator.choose(.off, user: true))
        precondition(!coordinator.choose(.external, user: false) && coordinator.owner == .off)
        print("Subtitle selection tests passed (12 truth-table cases + manual Off race)")
    }
}
