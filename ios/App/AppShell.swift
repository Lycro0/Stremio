import SwiftUI
import UIKit

final class AppShellState: ObservableObject {
    @Published var tab = 0
    @Published var homeReset = 0
}

struct AppShell: View {
    @StateObject private var shell = AppShellState()
    @EnvironmentObject private var viewers: ViewerDirectory
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private let labels = ["Home", "Clips", "Search", "My stremio"]
    private let symbols = ["house", "play.rectangle.on.rectangle", "magnifyingglass"]

    var body: some View {
        TabView(selection: $shell.tab) {
            HomeView().toolbar(.hidden, for: .tabBar).tag(0)
            ClipsFeed().toolbar(.hidden, for: .tabBar).tag(1)
            SearchView().toolbar(.hidden, for: .tabBar).tag(2)
            MyStremio().toolbar(.hidden, for: .tabBar).tag(3)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(labels.indices, id: \.self) { tab in item(tab) }
            }
            .padding(4)
            .frame(maxWidth: 350)
            .background(.black.opacity(opaque ? 1 : 0.89), in: Capsule())
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
            .padding(.horizontal, 16).padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .environmentObject(shell)
    }

    private func item(_ index: Int) -> some View {
        let active = index == shell.tab
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if active && index == 0 { shell.homeReset += 1 }
            else { shell.tab = index }
        } label: {
            VStack(spacing: 4) {
                if index == 3 {
                    ViewerAvatar(viewer: viewers.active, size: 22)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? .white : .clear))
                } else {
                    Image(systemName: symbols[index] + (active && index < 2 ? ".fill" : ""))
                        .font(.system(size: 20, weight: .medium)).frame(height: 22)
                }
                Text(labels[index]).font(.system(size: 10, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.78)
            }
            .foregroundStyle(active ? Color.white : Color(white: 115.0 / 255))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(.white.opacity(active ? 0.10 : 0), in: Capsule())
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(labels[index]))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct MyStremio: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @State private var profiles = false
    @State private var settings = false
    @State private var discover = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { discover = true } label: {
                    Image(systemName: "safari").frame(width: 44, height: 44)
                }.accessibilityLabel("Discover")
                Spacer()
                Button { profiles = true } label: {
                    HStack(spacing: 8) {
                        ViewerAvatar(viewer: viewers.active, size: 32)
                        Text(viewers.active.name).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.frame(minHeight: 44)
                }.accessibilityHint("Switch profile")
                Spacer()
                Button { settings = true } label: {
                    Image(systemName: "line.3.horizontal").frame(width: 44, height: 44)
                }.accessibilityLabel("Settings and add-ons")
            }.padding(.horizontal, 12).font(.title3).buttonStyle(.plain)
            LibraryView()
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(isPresented: $profiles) { ViewerPicker() }
        .sheet(isPresented: $settings) { SettingsView().presentationDragIndicator(.visible) }
        .sheet(isPresented: $discover) { DiscoverView().presentationDragIndicator(.visible) }
    }
}
