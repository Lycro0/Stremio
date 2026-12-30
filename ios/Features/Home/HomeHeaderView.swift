import SwiftUI

struct HomeHeaderView: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @EnvironmentObject private var tracker: LibraryReleaseTracker
    let filter: String?
    let reset: () -> Void
    @State private var downloads = false
    @Binding var choosingProfile: Bool
    @Binding var notifications: Bool
    let gutter: CGFloat

    var body: some View {
        HStack(spacing: 3) {
            if filter != nil {
                Button(action: reset) {
                    Image(systemName: "chevron.left").frame(width: 38, height: 38)
                        .background(.white.opacity(0.12), in: Circle())
                }.accessibilityLabel("All titles")
            } else {
                Button { choosingProfile = true } label: {
                    HStack(spacing: 6) {
                        StremioMark(initialOnly: true).frame(width: 16, height: 32).foregroundStyle(NetflixTheme.accent)
                        Text("Home").font(.title2.bold())
                    }.padding(.leading, 6)
                }.accessibilityLabel("Home, switch profile, " + viewers.active.name)
            }
            Spacer(minLength: 2)
            Button { downloads = true } label: {
                Image(systemName: "arrow.down.to.line").frame(width: 44, height: 44)
            }.accessibilityLabel("Downloads")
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
        }
        .overlay {
            if let filter {
                Text(filter).font(.headline).lineLimit(1).padding(.horizontal, 92)
                    .allowsHitTesting(false).accessibilityAddTraits(.isHeader)
            }
        }
        .sheet(isPresented: $downloads) { DownloadsSheet() }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .font(.title3.weight(.medium)).foregroundColor(.white).buttonStyle(.plain)
        .padding(.horizontal, gutter).padding(.vertical, 3)
    }
}
