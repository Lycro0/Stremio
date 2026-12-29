import SwiftUI
import UIKit

final class AppShellState: ObservableObject {
    #if targetEnvironment(simulator)
    static let previewTab = ["-StremioHome", "-StremioClips", "-StremioSearch", "-StremioLibrary"]
        .firstIndex { ProcessInfo.processInfo.arguments.contains($0) }
    @Published var tab = AppShellState.previewTab ?? 0
    #else
    @Published var tab = 0
    #endif
    @Published var focusSearch = 0
    @Published var homeReset = 0
    @Published var detailDepth = 0
}

struct AppShell: View {
    @EnvironmentObject private var profile: Profile
    @Environment(\.scenePhase) private var phase
    @StateObject private var tracker = LibraryReleaseTracker()
    @StateObject private var shell = AppShellState()
    @EnvironmentObject private var viewers: ViewerDirectory
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @Namespace private var navigation
    private let labels = ["Home", "Clips", "Search", "My Stremio"]
    private let symbols = ["house", "play.rectangle.on.rectangle", "magnifyingglass"]

    var body: some View {
        VStack(spacing: 0) {
            tabs
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if shell.tab != 1 { capsule }
                }
            if shell.tab == 1 { capsule }
        }
        .environmentObject(shell)
        .environmentObject(tracker)
        .onReceive(NotificationCenter.default.publisher(for:.playbackSessionExpired)) { _ in
            Task { await profile.revalidatePlayback() }
        }
        .task(id: ReleaseSyncKey(token: profile.authKey, library: profile.library, phase: phase, providers: profile.installed.map(\.transportUrl))) {
            guard phase == .active else { return }
            await tracker.refresh(profile: profile)
            var minutes = 0
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
                minutes += 1
                tracker.tick()
                if minutes == 60 {
                    minutes = 0
                    await tracker.refresh(profile: profile)
                }
            }
        }
        .onDisappear { tracker.deactivate() }
    }

    private struct ReleaseSyncKey: Equatable {
        let token: String?
        let library: [Title]
        let phase: ScenePhase
        let providers: [String]
    }

    private var tabs: some View {
        TabView(selection: $shell.tab) {
            HomeView().toolbar(.hidden, for: .tabBar).tag(0)
            ClipsFeed().toolbar(.hidden, for: .tabBar).tag(1)
            SearchView().toolbar(.hidden, for: .tabBar).tag(2)
            MyStremio().toolbar(.hidden, for: .tabBar).tag(3)
        }
    }

    private var capsule: some View {
            HStack(spacing: 0) {
                ForEach(labels.indices, id: \.self) { tab in item(tab) }
            }
            .padding(4)
            .frame(maxWidth: 420)
            .modifier(NavigationSurface(opaque: opaque))
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
            .padding(.horizontal, 16).padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: shell.tab)
    }

    private func item(_ index: Int) -> some View {
        let active = index == shell.tab
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if active && index == 0 { shell.homeReset += 1 }
            else if active && index == 2 { shell.focusSearch += 1 }
            else { shell.tab = index }
        } label: {
            VStack(spacing: 4) {
                if index == 3 {
                    ViewerAvatar(viewer: viewers.active, size: 22)
                        .overlay(Circle().strokeBorder(active ? .white : .clear))
                } else {
                    Image(systemName: symbols[index] + (active && index < 2 ? ".fill" : ""))
                        .font(.system(size: 20, weight: .medium)).frame(height: 22)
                }
                if !size.isAccessibilitySize {
                    Text(labels[index]).font(.caption2.weight(active ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(active ? Color.white : NetflixTheme.secondary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if active {
                    Capsule().fill(.white.opacity(0.1))
                        .overlay(alignment: .bottom) {
                            Capsule().fill(NetflixTheme.accent).frame(width: 20, height: 3)
                        }
                        .matchedGeometryEffect(id: "current", in: navigation)
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(labels[index]))
            .accessibilityIdentifier("tab-" + String(index))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct MyStremio: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @State private var profiles = false
    @State private var settings = false
    @State private var discover = false
    @State private var downloads = false
    @State private var calendar = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { discover = true } label: {
                    Image(systemName: "safari").frame(width: 44, height: 44)
                }.accessibilityLabel("Discover")
                Button { calendar = true } label: {
                    Image(systemName: "calendar").frame(width: 44, height: 44)
                }.accessibilityLabel("Release calendar")
                Spacer(minLength: 0)
                Button { profiles = true } label: {
                    HStack(spacing: 8) {
                        ViewerAvatar(viewer: viewers.active, size: 32)
                        Text(viewers.active.name).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.frame(minHeight: 44)
                }.accessibilityHint("Switch profile")
                Spacer(minLength: 0)
                Button { downloads = true } label: {
                    Image(systemName: "arrow.down.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("Downloads")
                Button { settings = true } label: {
                    Image(systemName: "gearshape").frame(width: 44, height: 44)
                }.accessibilityLabel("Settings and add-ons")
            }.padding(.horizontal, 12).font(.title3).buttonStyle(.plain)
            LibraryView()
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $downloads) {
            NavigationStack {
                DownloadsView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { downloads = false } }
                }
            }
        }
        .sheet(isPresented: $calendar) { NotificationsCalendarView(showCalendar: true) }
        .sheet(isPresented: $profiles) { ViewerPicker() }
        .sheet(isPresented: $settings) { SettingsView().presentationDragIndicator(.visible) }
        .sheet(isPresented: $discover) { DiscoverView().presentationDragIndicator(.visible) }
    }
}
