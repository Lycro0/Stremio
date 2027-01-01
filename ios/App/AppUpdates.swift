import SwiftUI
import CryptoKit

@MainActor final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    @Published private(set) var available: ReleaseAsset?
    @Published private(set) var checking = false
    @Published private(set) var status = ""
    @Published var prompt: ReleaseAsset?

    func check(manual: Bool) async {
        let settings = UserDefaults.standard
        guard !checking, manual || (!settings.bool(forKey: "updates.disabled") &&
                Date().timeIntervalSince1970 - settings.double(forKey: "updates.last") > 21600) else { return }
        checking = true
        defer { checking = false }
        do {
            let url = URL(string: "https://api.github.com/repos/Lycro0/Stremio/releases/latest")!
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            else { throw URLError(.badServerResponse) }
            available = try ReleaseAsset.newer(data, installed: version)
            settings.set(Date().timeIntervalSince1970, forKey: "updates.last")
            status = available == nil ? "You’re up to date." : ""
            if !manual { prompt = available }
        } catch { status = "Couldn’t check for updates. Try again later." }
    }

    nonisolated static func download(_ asset: ReleaseAsset) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(from: asset.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.scheme == "https",
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.bytes else { throw URLError(.badServerResponse) }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = SHA256()
        while let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == asset.sha256 else {
            throw URLError(.cannotDecodeContentData)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(asset.url.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdates.shared
    @AppStorage("updates.disabled", store: .standard) private var disabled = false
    @State private var selected: ReleaseAsset?
    var body: some View {
        Toggle("Automatically check for updates", isOn: Binding(get: { !disabled }, set: { disabled = !$0 }))
        Button(updates.checking ? "Checking…" : "Check for updates") {
            Task { await updates.check(manual: true) }
        }.disabled(updates.checking)
        if let asset = updates.available {
            Button("Get Stremio " + asset.id) { selected = asset }
                .sheet(item: $selected) { UpdateDownload(asset: $0) }
        }
        if !updates.status.isEmpty { Text(updates.status).font(.footnote).foregroundStyle(.secondary) }
    }
}

struct UpdateDownload: View {
    let asset: ReleaseAsset
    @Environment(\.dismiss) private var dismiss
    @State private var local: URL?
    @State private var downloading = false
    @State private var failed = false
    var body: some View {
        VStack(spacing: 18) {
            Text("Stremio " + asset.id).font(.title.bold())
            Text("Save the IPA to Files or share it with your signing app. Use the same signing identity and bundle ID to keep your data.")
                .font(.subheadline).foregroundStyle(.secondary)
            if let local {
                Label("Download verified", systemImage: "checkmark.seal")
                ShareLink(item: local) { Label("Save or share IPA", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderedProminent)
            } else if downloading {
                ProgressView("Downloading and verifying…")
            } else {
                if failed { Text("Couldn’t download or verify the file. Please retry.").foregroundColor(.red) }
                Button("Download IPA · " + ByteCountFormatter.string(fromByteCount: Int64(asset.bytes), countStyle: .file)) {
                    downloading = true
                }.buttonStyle(.borderedProminent)
            }
            Button(downloading ? "Cancel" : "Close") { dismiss() }
        }
        .padding(26).multilineTextAlignment(.center).presentationDetents([.medium, .large])
        .task(id: downloading) {
            guard downloading else { return }
            do { local = try await AppUpdates.download(asset) }
            catch { failed = true }
            downloading = false
        }
    }
}
