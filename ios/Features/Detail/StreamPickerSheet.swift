import SwiftUI

struct DetailStreamGroup: Identifiable {
    let order: Int
    let addon: String
    let sources: [Source]
    let cards: [SourceCard]
    var id: Int { order }

    init(order: Int, addon: String, sources: [Source]) {
        self.order = order
        self.addon = addon
        self.sources = sources
        cards = sources.map(SourceCard.init)
    }
}

/// Only the caller owns playback. Wait for this sheet to finish dismissing before presenting Cinema.
struct StreamPickerSheet: View {
    let videoID: String
    let parentID: String
    let mediaType: String
    let showName: String
    let title: String
    let poster: URL?
    let signedIn: Bool
    let downloadOnly: Bool
    let resolving: Bool
    let groups: [DetailStreamGroup]
    let providerNames: [String]
    let outcomes: [Int: ProviderOutcome]
    @State private var showProgress = false
    @State private var showCount = false
    let retry: () -> Void
    let choose: (Source) -> Void
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var addonFilter: Int?
    @State private var order = SourceCard.Order.recommended
    @State private var quality = SourceCard.Quality.all
    @State private var expanded: UUID?
    @AppStorage("player.autoBest") private var autoBest = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(downloadOnly ? "Download" : "Sources").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(title).font(.subheadline).foregroundStyle(NetflixTheme.secondary).lineLimit(2)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                        .background(NetflixTheme.input, in: Circle())
                }.accessibilityLabel("Close sources")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let url = downloads.localURL(for: videoID) {
                        Button { choose(Source(name: "Downloaded", url: url)) } label: {
                            Label("Play download", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundColor(.black).background(.white, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    if !signedIn {
                        Text("Sign in from My stremio to use your stream add-ons.").padding(.vertical)
                    } else {
                        if downloadOnly {
                            Text("Choose a file to save on this iPhone.").font(.subheadline)
                        } else {
                            Toggle("Play the top result automatically", isOn: $autoBest)
                                .font(.subheadline).tint(NetflixTheme.accent).padding(.vertical, 6)
                        }
                        providerStatus
                        if !groups.isEmpty { results }
                    }
                }
                .padding(.vertical)
            }
        }
        .buttonStyle(.plain).foregroundColor(.white)
        .padding(.horizontal, 16).padding(.top, 24)
        .background(NetflixTheme.sheet.ignoresSafeArea())
        .onChange(of: groups.map(\.order)) { orders in
            if let addonFilter, !orders.contains(addonFilter) { self.addonFilter = nil }
        }
        .task(id: resolving) {
            showProgress = false
            showCount = false
            guard resolving else { return }
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
                showProgress = true
                try await Task.sleep(nanoseconds: 1_850_000_000)
                showCount = true
            } catch { return }
        }
        .presentationDragIndicator(.visible)
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var results: some View {
        let visible = groups.filter { addonFilter == nil || $0.order == addonFilter }
        let noFiles = downloadOnly && !visible.contains { $0.cards.contains { $0.source.url.scheme == "https" } }
        HStack {
            Menu {
                Picker("Resolution", selection: $quality) {
                    ForEach(SourceCard.Quality.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Label(quality.rawValue, systemImage: "line.3.horizontal.decrease")
                    .frame(minHeight: 44)
            }
            Spacer()
            Menu {
                Picker("Sort within each provider", selection: $order) {
                    ForEach(SourceCard.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Label(order.rawValue, systemImage: "arrow.up.arrow.down").frame(minHeight: 44)
            }
        }
        .font(.subheadline.weight(.semibold))
        if groups.count > 1 { addonChips }
        if !resolving && !visible.contains(where: { group in
            group.cards.contains { quality.accepts($0.resolution) && (!downloadOnly || $0.source.url.scheme == "https") }
        }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(noFiles ? "No HTTPS downloads from these providers." : "No sources match this resolution.").foregroundStyle(NetflixTheme.secondary)
                if !noFiles { Button("Show all qualities") { quality = .all }.frame(minHeight: 44) }
            }
        }
        ForEach(visible) { group in
            let cards = SourceCard.select(group.cards, order: order, quality: quality).filter { !downloadOnly || $0.source.url.scheme == "https" }
            if !cards.isEmpty {
                HStack {
                    Text(group.addon).font(.headline).lineLimit(2)
                    Text("\(cards.count)").font(.footnote.monospacedDigit()).foregroundStyle(NetflixTheme.secondary)
                }
                .padding(.top, 6).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                ForEach(cards) { card in streamRow(card, addon: group.addon) }
            }
        }
    }

    @ViewBuilder private var providerStatus: some View {
        if providerNames.isEmpty {
            Text("No compatible stream add-ons for this title. Check My stremio → Add-ons.")
                .foregroundStyle(NetflixTheme.secondary)
        } else {
            if resolving && showProgress {
                ProgressView(showCount ? "Checked \(outcomes.count) of \(providerNames.count)" : "Finding streams…")
                    .tint(NetflixTheme.accent).frame(maxWidth: .infinity).padding()
            } else if !resolving && groups.isEmpty {
                Text(outcomes.values.contains(where: \.retryable)
                     ? "Some providers couldn’t finish. No playable links yet."
                     : "No compatible links for this \(mediaType == "series" ? "episode" : "movie").")
                    .foregroundStyle(NetflixTheme.secondary)
            }
            if !outcomes.isEmpty {
                DisclosureGroup("Providers checked · \(outcomes.count)/\(providerNames.count)") {
                    ForEach(providerNames.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(providerNames[index]).font(.subheadline.bold())
                            Text(outcomes[index]?.summary ?? "Checking…")
                                .font(.footnote).foregroundStyle(NetflixTheme.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }
                }.tint(.white)
            }
            if !resolving && outcomes.values.contains(where: \.retryable) {
                Button("Retry failed providers", action: retry).frame(minHeight: 44)
            }
        }
    }

    private var addonChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", active: addonFilter == nil) { addonFilter = nil }
                ForEach(groups) { group in
                    chip(group.addon, active: addonFilter == group.order) { addonFilter = group.order }
                }
            }
        }
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.footnote.weight(.semibold)).lineLimit(1)
                .foregroundColor(active ? .black : .white)
                .padding(.horizontal, 14).frame(minHeight: 34)
                .background(active ? Color.white : NetflixTheme.input, in: Capsule())
                .frame(minHeight: 44)
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    private func streamRow(_ card: SourceCard, addon: String) -> some View {
        let isOpen = expanded == card.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                if downloadOnly {
                    Text(card.heading).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Button { choose(card.source) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "play.fill").font(.subheadline)
                            Text(card.heading).font(.headline).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Play \(card.heading) from \(addon)")
                    .accessibilityValue(card.traits.joined(separator: ", "))
                }
                if card.source.url.scheme == "https" { downloadButton(card.source) }
                Button { expanded = isOpen ? nil : card.id } label: {
                    Image(systemName: isOpen ? "chevron.up" : "info.circle")
                        .font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel(isOpen ? "Hide release information" : "Show release information")
            }
            if !card.traits.isEmpty {
                Text(card.traits.joined(separator: "   ·   "))
                    .font(.footnote.weight(.medium)).foregroundStyle(NetflixTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            }
            if isOpen {
                Divider()
                Text(verbatim: card.source.name).font(.footnote.monospaced())
                    .foregroundStyle(NetflixTheme.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(NetflixTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func downloadButton(_ source: Source) -> some View {
        let state = downloads.state(for: videoID)
        return Button {
            downloads.download(url: source.url, id: videoID, title: title, poster: poster, parentID: parentID, mediaType: mediaType, showName: showName)
        } label: {
            Group {
                switch state {
                case .downloading(let progress):
                    ProgressView(value: progress).progressViewStyle(.circular).tint(NetflixTheme.accent)
                case .done: Image(systemName: "checkmark.circle.fill")
                case .failed: Image(systemName: "exclamationmark.arrow.circlepath").foregroundColor(.orange)
                case .none: Image(systemName: "arrow.down.circle")
                }
            }
            .font(.title3).frame(width: 44, height: 44)
            .background(NetflixTheme.input, in: RoundedRectangle(cornerRadius: 10))
        }
        .disabled(state != .none && state != .failed)
        .accessibilityLabel("Download " + source.name)
    }
}
