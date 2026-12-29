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
        testTiming()
        print("Caption tests passed")
    }

    private static func testTiming() {
        let vtt = """
        WEBVTT

        00:20:50.000 --> 00:20:50.050 align:start
        <v First>Fixture

        00:20:49.500 --> 00:20:51.000
        42

        00:21:00.000 --> 00:20:59.000
        Invalid
        """
        let timeline = CaptionTimeline(sorted: SubtitleParse.parse(vtt))
        precondition(timeline.count == 2)
        precondition(timeline.caption(at: 1250) == "42\nFixture")
        precondition(timeline.caption(at: 1250.05) == "42")
        precondition(timeline.caption(at: 1251) == nil)
        precondition(timeline.caption(at: 1249.5) == "42")
        precondition(timeline.caption(at: .nan) == nil)
        precondition(timeline.caption(at: .infinity) == nil)
        precondition(CaptionTimeline().caption(at: 0) == nil)
        let ass = "[Events]\nFormat: Start, End, Text\nDialogue: 0:00:02.50,0:00:04.00,{\\b1}One, two\\NThree"
        precondition(SubtitleParse.parse(ass).first?.text == "One, two\nThree")
        let dvd = SubtitleParse.parse("{1}{1}25.000\n{125}{150}Line 1|Line 2")
        precondition(dvd.first?.start == 5 && dvd.first?.end == 6)
        let srt = "1\r\n00:00:00,000 --> 00:00:01,500\r\nOne\r\n2\r\n00:00:01,500 --> 00:00:03,000\r\nTwo"
        let simple = CaptionTimeline(sorted: SubtitleParse.parse(srt))
        precondition(simple.caption(at: 0) == "One")
        precondition(simple.caption(at: CaptionRate.original.cueTime(video: 0, delay: 0.05)) == nil)
        precondition(simple.caption(at: CaptionRate.original.cueTime(video: 1.45, delay: -0.05)) == "Two")
        precondition(abs(CaptionRate.filmToPAL.cueTime(video: 960.5, delay: 0.5) - 1001) < 0.0001)
        precondition(abs(CaptionRate.palToFilm.cueTime(video: 1001, delay: 0) - 960) < 0.0001)
        precondition(SubtitleParse.parse("Bad track").isEmpty)
        precondition(SubtitleParse.timing("00:00:01 --> 00:00:nan") == nil)
        var cues = [Cue(start: 0, end: 20000, text: "Sign")]
        for i in 1...10000 {
            cues.append(Cue(start: Double(i), end: Double(i) + 0.5, text: String(i)))
        }
        let crowded = CaptionTimeline(sorted: cues)
        for i in stride(from: 10000, through: 1, by: -37) {
            precondition(crowded.caption(at: Double(i)) == "Sign\n\(i)")
            precondition(crowded.caption(at: Double(i) + 0.6) == "Sign")
        }
    }
}
