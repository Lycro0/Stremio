import Foundation

@main struct CaptionTests {
    static func main() {
        let lyric = "â™ª No matter how hard I try â™ª"
        precondition(CaptionText.repair(lyric) == "♪ No matter how hard I try ♪")
        precondition(CaptionText.repair("â\u{99}ª 안녕 â™«") == "♪ 안녕 ♫")
        precondition(CaptionText.repair("Iâ€™m here…") == "I’m here…")
        let valid = "♪ Château — 안녕하세요\n日本語 ♫"
        precondition(CaptionText.repair(valid) == valid)
        // The Glory S1E2, around 20:50, before and after whitespace normalisation.
        for gap in ["Â\u{00A0}", "Â ", "Ã‚Â\u{00A0}", "Ã\u{0082}Â\u{00A0}"] {
            let cue = "How did you find\(gap)out what school I go to?"
            precondition(CaptionText.repair(cue) == "How did you find out what school I go to?")
        }
        let mixed = "Ângela, Â and Âge\n안녕\u{00A0}there"
        precondition(CaptionText.repair(mixed) == mixed)
        precondition(CaptionText.repair("â™ª 2Â minutesÂ\u{00A0}left â™ª") == "♪ 2 minutes left ♪")
        let twice = String(data: Data(lyric.utf8), encoding: .windowsCP1252)!
        precondition(CaptionText.repair(twice) == "♪ No matter how hard I try ♪")
        precondition(CaptionText.repair("Ângela Ãlvaro ♪") == "Ângela Ãlvaro ♪")
        print("Caption tests passed")
    }
}
