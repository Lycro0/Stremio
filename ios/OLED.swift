import SwiftUI
import UIKit

/// Holds the system's completion handler for background URLSession events.
/// DownloadManager calls `BackgroundSessionRelay.completion?()` when its session finishes events.
enum BackgroundSessionRelay {
    static var completion: (() -> Void)?
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == DownloadManager.sessionID else { return completionHandler() }
        BackgroundSessionRelay.completion = completionHandler
        Task { @MainActor in DownloadManager.shared.backgroundCompletion = completionHandler }
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Reattach to background download tasks right away.
        Task { @MainActor in _ = DownloadManager.shared }
        return true
    }
}

@main struct OLED: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject var discord = DiscordPresence()
    @StateObject var profile = Profile()
    @State private var openedFile: Source?

    init() {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = .black
        tab.shadowColor = UIColor(white: 1, alpha: 0.08)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = .black
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }

    var body: some Scene {
        WindowGroup {
            // Same tabs and order as the official app: Board, Discover, Library, Search, Settings.
            TabView {
                HomeView().tabItem { Label("Board", systemImage: "house.fill") }
                DiscoverView().tabItem { Label("Discover", systemImage: "safari.fill") }
                LibraryView().tabItem { Label("Library", systemImage: "books.vertical.fill") }
                SearchView().tabItem { Label("Search", systemImage: "magnifyingglass") }
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
            }
            .environmentObject(profile)
            .environmentObject(discord)
            .preferredColorScheme(.dark)
            .tint(Color(red: 0.98, green: 0.16, blue: 0.24))
            .background(Color.black.ignoresSafeArea())
            .onOpenURL { url in
                if url.isFileURL {
                    // "Open in" / AirDrop / Files share: copy into Imported and play.
                    if let local = try? ImportedFiles.importFile(url) {
                        openedFile = Source(name: local.lastPathComponent, url: local)
                    }
                } else {
                    discord.handle(url: url)
                }
            }
            .fullScreenCover(item: $openedFile) { src in
                Cinema(source: src, videoID: nil, mediaTitle: src.name) {}
                    .environmentObject(profile)
                    .environmentObject(discord)
            }
        }
    }
}
