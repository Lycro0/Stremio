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
                    // Some providers have passed a CP-1252 line through UTF-8 twice.
                    for next in [String.Encoding.windowsCP1252, .isoLatin1] {
                        if let twice = String(data: Data(bad.utf8), encoding: next) {
                            pairs.append((twice, good))
                        }
                    }
                    pairs.append((bad, good))
                }
            }
        }
        return pairs
    }()

    static func repair(_ line: String) -> String {
        guard line.contains("â") || line.contains("Â") || line.contains("Ã") else { return line }
        var result = line
        if line.contains("Â") {
            // A UTF-8 nonbreaking space (C2 A0) can survive as two characters.
            // Undo a second encoding pass first, then restore a wrapping space.
            result = result.replacingOccurrences(of: "Ã‚Â\u{00A0}", with: " ")
                .replacingOccurrences(of: "Ã\u{0082}Â\u{00A0}", with: " ")
                .replacingOccurrences(of: "Â\u{00A0}", with: " ")
            // Some providers normalise NBSP before we see it. Only remove
            // the marker attached to a word, never a standalone letter Â.
            result = result.replacingOccurrences(
                of: #"(?<=[\p{Ll}\p{Nd}])Â(?= )"#, with: "", options: .regularExpression)
        }
        guard result.contains("â") || result.contains("Ã") else { return result }
        for (bad, good) in replacements {
            result = result.replacingOccurrences(of: bad, with: good, options: .literal)
        }
        return result
    }
}
