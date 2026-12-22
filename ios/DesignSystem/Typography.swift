import SwiftUI

enum CinemaType {
    static let wordmark = Font.system(size: 36, weight: .black).width(.condensed)
    static let shelf = Font.system(size: 19, weight: .bold)
    static let metadata = Font.system(size: 12, weight: .semibold).monospacedDigit()
    static let synopsis = Font.subheadline
    static let chip = Font.system(.subheadline, weight: .semibold)
}

struct FormatBadge: View {
    let text: String
    var body: some View {
        Text(text).font(CinemaType.metadata).foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color(white: 0.5)))
    }
}
