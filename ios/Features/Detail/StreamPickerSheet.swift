import SwiftUI

struct DetailStreamGroup: Identifiable {
    let order: Int
    let addon: String
    let sources: [Source]
    var id: Int { order }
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
    @AppStorage("player.autoBest") private var autoBest = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Sources").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                        .background(NetflixTheme.input, in: Circle())
                }.accessibilityLabel("Close sources")
            }
            Text(title).font(.subheadline).foregroundStyle(NetflixTheme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(2)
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
                        Toggle("Play the top result automatically", isOn: $autoBest)
                            .font(.subheadline).tint(NetflixTheme.accent).padding(.vertical, 6)
                        providerStatus
                        if groups.count > 1 { addonChips }
                        ForEach(groups.filter { addonFilter == nil || $0.order == addonFilter }) { group in
                            Text(group.addon).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
                            ForEach(group.sources) { source in streamRow(source, addon: group.addon) }
                        }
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

    private func streamRow(_ source: Source, addon: String) -> some View {
        let labels = Self.badges(source.name) + Self.stats(source.name)
        return HStack(spacing: 8) {
            Button { choose(source) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(source.name).font(.footnote.weight(.semibold)).lineLimit(4)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    if !labels.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 4)], alignment: .leading, spacing: 5) {
                            ForEach(labels, id: \.self) { badge in
                                Text(badge).font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                    .padding(.horizontal, 5).padding(.vertical, 4)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                    }
                }
                .padding(12).background(NetflixTheme.card, in: RoundedRectangle(cornerRadius: 10))
            }.accessibilityLabel("Play \(source.name) from \(addon)")
            if source.url.scheme == "https" { downloadButton(source) }
        }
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
    /// Size ("1.4 GB") and seeders ("👤 120" / "Seeders: 120") parsed from the stream description.
    private static func stats(_ text: String) -> [String] {
        var result = [String]()
        let ns = text as NSString
        if let regex = try? NSRegularExpression(pattern: #"(\d+(?:[.,]\d+)?)\s?(GB|MB|GiB|MiB)\b"#, options: .caseInsensitive),
           let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            result.append(ns.substring(with: match.range).uppercased())
        }
        if let regex = try? NSRegularExpression(pattern: #"(?:👤|seeders?:?|seeds?:?)\s?(\d+)"#, options: .caseInsensitive),
           let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            result.append("👤 " + ns.substring(with: match.range(at: 1)))
        }
        return result
    }

    private static func badges(_ text: String) -> [String] {
        let upper = text.uppercased()
        var result = [String]()
        if upper.contains("2160") || upper.contains("4K") || upper.contains("UHD") { result.append("4K") }
        else if upper.contains("1080") { result.append("1080p") }
        else if upper.contains("720") { result.append("720p") }
        else if upper.contains("480") { result.append("480p") }
        if upper.contains("DOLBY VISION") || upper.contains(" DV ") || upper.contains("DOVI") { result.append("DV") }
        if upper.contains("HDR10+") { result.append("HDR10+") }
        else if upper.contains("HDR") { result.append("HDR") }
        if (upper.contains("CACHED") && !upper.contains("UNCACHED") && !upper.contains("NOT CACHED")) || upper.contains("[RD+]") { result.append("Cached") }
        if upper.contains("HEVC") || upper.contains("X265") || upper.contains("H265") { result.append("HEVC") }
        if upper.contains("ATMOS") { result.append("ATMOS") }
        return result
    }

}
