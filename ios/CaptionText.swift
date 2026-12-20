import Foundation

enum CaptionText {
    // Some tracks already contain UTF-8 bytes interpreted as Western text.
    // Repair only known sequences, preserving mixed languages and valid accents.
    private static let replacements: [(String, String)] = {
        var pairs: [(String, String)] = []
        for symbol in "♪♫♬♩‘’“”–—…" {
            let good = String(symbol)
            let bytes = Data(good.utf8)
            for encoding in [String.Encoding.windowsCP1252, .isoLatin1] {
                if let bad = String(data: bytes, encoding: encoding), bad != good {
                    pairs.append((bad, good))
                }
            }
        }
        return pairs
    }()

    static func repair(_ line: String) -> String {
        guard line.contains("â") else { return line }
        var result = line
        for (bad, good) in replacements {
            result = result.replacingOccurrences(of: bad, with: good, options: .literal)
        }
        return result
    }
}
