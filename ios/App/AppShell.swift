import SwiftUI
import UIKit

final class AppShellState: ObservableObject {
    #if targetEnvironment(simulator)
    static let previewSample = ProcessInfo.processInfo.arguments.contains("-StremioPreviewCheck")
        ? Title(["type": "series", "name": "Jujutsu Kaisen", "id": "tt12343534"]) : nil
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
    @AppStorage("keys.search") private var searchKey = "Ctrl+K"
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
                    if shell.tab != 1 && shell.detailDepth == 0 { capsule }
                }
            if shell.tab == 1 && shell.detailDepth == 0 { capsule }
        }
        .background {
            if shell.detailDepth == 0 {
                Button("Search") { shell.tab = 2; shell.focusSearch += 1 }
                    .externalKey(searchKey)
                    .opacity(0).accessibilityHidden(true)
            }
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
            .frame(maxWidth: 312)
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
                    ViewerAvatar(viewer: viewers.active, size: 22).clipShape(Circle())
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
                    Capsule().fill(.white.opacity(0.16))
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
    @State private var discover = false
    @State private var downloads = false
    @State private var calendar = false

    @EnvironmentObject private var profile: Profile
    @ObservedObject private var manager = DownloadManager.shared
    @State private var settings = false
    @State private var library = false
    @State private var liked = [Title]()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { profiles = true } label: {
                    HStack(spacing: 6) {
                        ViewerAvatar(viewer: viewers.active, size: 26).clipShape(Circle())
                        Text(viewers.active.name).font(.title2.bold()).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.frame(minHeight: 44)
                }.accessibilityHint("Switch profile")
                Spacer(minLength: 0)
                Button { downloads = true } label: {
                    Image(systemName: "arrow.down.to.line").frame(width: 44, height: 44)
                }.accessibilityLabel("Downloads")
                Button { calendar = true } label: {
                    Image(systemName: "bell").frame(width: 44, height: 44)
                }.accessibilityLabel("Notifications and calendar")
            }.padding(.horizontal, 12).font(.title3)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button { downloads = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "arrow.down.to.line").font(.title2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Downloads").font(.headline)
                                Text(manager.items.isEmpty ? "Series and films you download appear here." : "\(manager.items.count) saved or in progress")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.padding().background(NetflixTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                    }
                    if !liked.isEmpty {
                        Text("Series & Films You’ve Liked").font(CinemaType.shelf)
                        shelf(liked)
                    }
                    Button { library = true } label: {
                        HStack {
                            Text("My List").font(CinemaType.shelf)
                            Spacer()
                            Text("See All").font(.footnote)
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityHint("Open the full library, favourites and watch history")
                    if profile.library.isEmpty {
                        Button { discover = true } label: {
                            Label("Find series and films to add", systemImage: "plus").font(.subheadline)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(NetflixTheme.input, in: Capsule())
                        }
                    } else {
                        shelf(Array(profile.library.prefix(24)))
                    }
                    Divider()
                    Button { settings = true } label: {
                        Label("Settings and add-ons", systemImage: "gearshape").frame(minHeight: 44)
                    }
                    HStack {
                        Button { discover = true } label: { Label("Discover", systemImage: "safari") }
                        Spacer()
                        RouteButton().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
                    }
                }.padding(12)
            }.refreshable { await profile.refresh() }
        }.buttonStyle(.plain)
        .background(Color.black.ignoresSafeArea())
        .onAppear { liked = LikedTitles.read() }
        .onChange(of: shell.detailDepth) { if $0 == 0 { liked = LikedTitles.read() } }
        .sheet(isPresented: $settings) { SettingsView().presentationDragIndicator(.visible) }
        .sheet(isPresented: $library) { LibraryView().presentationDragIndicator(.visible) }
        .sheet(isPresented: $downloads) { DownloadsSheet() }
        .sheet(isPresented: $calendar) { NotificationsCalendarView() }
        .sheet(isPresented: $profiles) { ViewerPicker() }
        .sheet(isPresented: $discover) { DiscoverView().presentationDragIndicator(.visible) }
    }

    @EnvironmentObject private var shell: AppShellState

    private func shelf(_ titles: [Title]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(titles, id: \.catalogIdentity) { title in
                    TitleLink(title: title) { PosterTile(url: title.poster, name: title.name).frame(width: 106) }
                }
            }
        }
    }
}

// Retain a short profile-local index for the existing reactions. Never store
// add-on URLs here, since those may include account-specific credentials.
enum LikedTitles {
    private static let key = "library.likedTitles"
    static func read() -> [Title] {
        (ViewerPrefs.current.array(forKey: key) as? [[String: String]] ?? []).compactMap(Title.init)
    }
    static func update(_ title: Title, liked: Bool) {
        var entries = read().filter { $0.catalogIdentity != title.catalogIdentity }
        if liked { entries.insert(title, at: 0) }
        let values = entries.prefix(60).map { item -> [String: String] in
            var row = ["id": item.id, "type": item.type, "name": item.name]
            if CinemaCredit.supports(item.type, item.id) {
                row["poster"] = "https://images.metahub.space/poster/medium/" + item.id + "/img"
            }
            return row
        }
        ViewerPrefs.current.set(values, forKey: key)
    }
}
