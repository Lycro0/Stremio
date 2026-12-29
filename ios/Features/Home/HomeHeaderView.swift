import SwiftUI

struct HomeHeaderView: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @EnvironmentObject private var tracker: LibraryReleaseTracker
    @Binding var tab: Int
    @Binding var choosingProfile: Bool
    @Binding var notifications: Bool
    let gutter: CGFloat

    var body: some View {
        HStack(spacing: 3) {
            Text("STREMIO").font(.system(.title2, weight: .black).width(.condensed))
                .tracking(1).foregroundColor(NetflixTheme.accent)
                .lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
                .accessibilityLabel("Stremio Home")
            Spacer(minLength: 2)
            RouteButton().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                tab = 2
            } label: {
                Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
            }.accessibilityLabel("Search")
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                notifications = true
            } label: {
                Image(systemName: "bell").frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        if tracker.unreadCount > 0 {
                            Text(tracker.unreadCount > 99 ? "99+" : String(tracker.unreadCount))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .padding(.horizontal, 4).frame(minWidth: 17, minHeight: 17)
                                .background(NetflixTheme.accent, in: Capsule())
                        }
                    }
            }.accessibilityLabel("Notifications and calendar")
                .accessibilityValue("\(tracker.unreadCount) unread episodes")
            Button { choosingProfile = true } label: {
                ViewerAvatar(viewer: viewers.active, size: 34)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 0.75))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("Switch profile, " + viewers.active.name)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .font(.title3.weight(.medium)).foregroundColor(.white).buttonStyle(.plain)
        .padding(.horizontal, gutter).padding(.vertical, 3)
    }
}
