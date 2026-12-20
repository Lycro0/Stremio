import Foundation

@main struct CaptionTests {
    static func main() {
        let lyric = "â™ª No matter how hard I try â™ª"
        precondition(CaptionText.repair(lyric) == "♪ No matter how hard I try ♪")
        precondition(CaptionText.repair("â\u{99}ª 안녕 â™«") == "♪ 안녕 ♫")
        precondition(CaptionText.repair("Iâ€™m here…") == "I’m here…")
        let valid = "♪ Château — 안녕하세요\n日本語 ♫"
        precondition(CaptionText.repair(valid) == valid)
        print("Caption tests passed")
    }
}
