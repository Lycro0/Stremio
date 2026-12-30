import SwiftUI

enum CinemaLayout {
    static func gutter(_ width: CGFloat) -> CGFloat { width >= 414 ? 12 : 10 }
    static let shelfGap: CGFloat = 16
    static let posterGap: CGFloat = 8
    static let resumeGap: CGFloat = 12
    static let hero: CGFloat = 12
    static let poster: CGFloat = 5
    static let action: CGFloat = 8
    static let sheet: CGFloat = 16
    static let avatar: CGFloat = 8
    static let chipHeight: CGFloat = 38
}
