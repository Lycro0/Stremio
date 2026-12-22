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
    @State private var pickViewer = true
    @State private var openedFile: Source?

    init() {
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
        if openedFile != nil { pickViewer = false }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.black.ignoresSafeArea()
                if !launching {
                    if pickViewer {
                        ViewerPicker(didSelect: {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { pickViewer = false }
                        })
                        .transition(.opacity)
                    } else {
                        AppShell()
                            .id(viewers.active.id)
                            .transition(.opacity)
                    }
                }
            }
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
            .onChange(of: viewers.active.id) { _ in discord.sharingChanged() }
            .environmentObject(viewers)
            .environmentObject(profile)
            .environmentObject(discord)
            .preferredColorScheme(.dark)
            .tint(NetflixTheme.accent)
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
                Text("STREMIO")
                    .font(.system(size: min(82, width * 0.129), weight: .black))
                    .tracking(revealed ? 3 : 0)
                    .foregroundColor(NetflixTheme.accent)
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
