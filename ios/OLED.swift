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
    @StateObject var viewers = ViewerDirectory()
    private var profile: Profile { viewers.session }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var launching = true
    @State private var pickViewer = false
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

    private func finishOpening() {
        guard launching else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { launching = false }
        if viewers.people.count > 1 && openedFile == nil { pickViewer = true }
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                HomeView().tabItem { Label("Home", systemImage: "house.fill") }
                DiscoverView().tabItem { Label("Discover", systemImage: "safari.fill") }
                LibraryView().tabItem { Label("Library", systemImage: "books.vertical.fill") }
                SearchView().tabItem { Label("Search", systemImage: "magnifyingglass") }
                SettingsView().tabItem { Label("My stremio", systemImage: "person.crop.square.fill") }
            }
            .id(viewers.active.id)
            .defaultAppStorage(viewers.defaults)
            .accessibilityHidden(launching)
            .overlay {
                if launching {
                    OpeningCard()
                        .transition(.opacity)
                        .onTapGesture { finishOpening() }
                        .task {
                            do { try await Task.sleep(nanoseconds: reduceMotion ? 450_000_000 : 1_450_000_000) }
                            catch { return }
                            finishOpening()
                        }
                }
            }
            .fullScreenCover(isPresented: $pickViewer) { ViewerPicker() }
            .onChange(of: viewers.active.id) { _ in discord.sharingChanged() }
            .environmentObject(viewers)
            .environmentObject(profile)
            .environmentObject(discord)
            .preferredColorScheme(.dark)
            .tint(Color(red: 207.0/255, green: 16.0/255, blue: 43.0/255))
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
                    .defaultAppStorage(viewers.defaults)
            }
        }
    }
}

private struct OpeningCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            ZStack {
                Color.black
                Image("Cathedral.jpg")
                    .resizable().scaledToFill()
                    .frame(width: width, height: bounds.size.height)
                    .clipped()
                    .opacity(0.88)
                LinearGradient(colors: [.black.opacity(0.08), .clear, .black.opacity(0.7)],
                               startPoint: .top, endPoint: .bottom)
                Text("STREMIO")
                    .font(.system(size: min(82, width * 0.129), weight: .black, design: .serif))
                    .tracking(revealed ? 3 : 0)
                    .foregroundColor(Color(red: 0.91, green: 0.045, blue: 0.13))
                    .shadow(color: .black, radius: 8)
                    .scaleEffect(revealed ? 1 : 0.93)
                VStack {
                    Spacer()
                    Text("L Y C R O").font(.system(size: 12, weight: .semibold))
                        .tracking(4).foregroundColor(.white).padding(.bottom, 51)
                }
            }
            .frame(width: width, height: bounds.size.height)
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 1.05)) { revealed = true }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .combine)
    }
}
