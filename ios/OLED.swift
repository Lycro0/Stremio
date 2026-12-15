import SwiftUI
import UIKit

@main struct OLED: App {
    @StateObject var discord = DiscordPresence()
    @StateObject var profile = Profile()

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
            .onOpenURL { url in discord.handle(url: url) }
        }
    }
}
