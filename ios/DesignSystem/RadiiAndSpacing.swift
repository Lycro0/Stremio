import SwiftUI

enum CinemaLayout {
    static func gutter(_ width: CGFloat) -> CGFloat { width >= 414 ? 16 : 12 }
    static let shelfGap: CGFloat = 24
    static let posterGap: CGFloat = 8
    static let resumeGap: CGFloat = 10
    static let hero: CGFloat = 16
    static let poster: CGFloat = 8
    static let action: CGFloat = 6
    static let sheet: CGFloat = 16
    static let avatar: CGFloat = 8
    static let chipHeight: CGFloat = 34
}
