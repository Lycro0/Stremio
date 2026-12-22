import SwiftUI

/// Each visible occurrence owns a distinct transition source, even when a
/// title appears in multiple shelves. The system owns interactive dismissal.
struct TitleLink<Label: View>: View {
    let title: Title
    var openSources = false
    var episodeID: String? = nil
    var release: LibraryRelease? = nil
    var onPresentation: ((Bool) -> Void)? = nil
    @ViewBuilder var label: () -> Label
    @EnvironmentObject private var shell: AppShellState
    @State private var presented = false
    @Namespace private var scope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            shell.detailDepth += 1
            presented = true
        } label: {
            if #available(iOS 18.0, *), !reduceMotion {
                label().matchedTransitionSource(id: title.id, in: scope)
            } else {
                label()
            }
        }
        .buttonStyle(.plain)
        .onChange(of: presented) { onPresentation?($0) }
        .sheet(isPresented: $presented, onDismiss: {
            shell.detailDepth = max(0, shell.detailDepth - 1)
        }) {
            if #available(iOS 18.0, *), !reduceMotion {
                sheetContent.navigationTransition(.zoom(sourceID: title.id, in: scope))
            } else {
                sheetContent
            }
        }
    }

    private var sheetContent: some View {
        NavigationStack {
            Detail(title: title, openSources: openSources, episodeID: episodeID, release: release)
        }
        .presentationDragIndicator(.visible)
        .tint(.white)
        .modifier(TitleSheetStyle())
    }
}

private struct TitleSheetStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCornerRadius(CinemaLayout.sheet)
                .presentationBackground(NetflixTheme.surface)
                .presentationContentInteraction(.scrolls)
        } else { content }
    }
}
