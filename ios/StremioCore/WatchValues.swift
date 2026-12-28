import Foundation

enum WatchValues {
    static func number(_ value: Any?) -> Double {
        let raw = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap { Double($0) }
        guard let raw, raw.isFinite, raw >= 0, raw < Double(Int64.max) else { return 0 }
        return raw
    }

    static func remaining(milliseconds: Double) -> String {
        guard milliseconds > 0, let minutes = Int(exactly: (milliseconds / 60000).rounded(.up)) else { return "" }
        if milliseconds < 60000 { return "Less than a minute left" }
        return "\(minutes) min left"
    }
}
