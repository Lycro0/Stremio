import SwiftUI
#if os(iOS)
import UIKit
#endif
import CoreImage
import ImageIO
import CryptoKit

private typealias ArtworkKey = ArtworkURLResolver

// NSCache is thread safe. The view can paint a hot poster during its first layout pass.
private final class ArtworkMemory: @unchecked Sendable {
    static let shared = ArtworkMemory()
    let images = NSCache<NSString, CGImage>()
    private var observer: NSObjectProtocol?

    private init() {
        images.totalCostLimit = 72 * 1024 * 1024
        images.countLimit = 180
        #if os(iOS)
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.images.removeAllObjects() }
        #endif
    }

    func image(_ key: ArtworkKey) -> CGImage? { images.object(forKey: key.cacheKey) }
}

// Persist encoded data separately per slot, pixel dimensions and candidate.
// Index on first access and update modification dates on hits for LRU across launches.
private actor ArtworkDisk {
    static let shared = ArtworkDisk()
    private let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PosterCache-v2", isDirectory: true)
    private let limit = 180 * 1024 * 1024
    private var entries: [URL: (size: Int, last: Date)] = [:]
    private var total = 0
    private var indexed = false

    private func file(_ url: String) -> URL {
        let digest = SHA256.hash(data: Data(url.utf8))
        return directory.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
    }

    private func index() {
        guard !indexed else { return }
        indexed = true
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .creationDateKey]
        let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        for path in files ?? [] {
            guard let info = try? path.resourceValues(forKeys: keys), let size = info.fileSize else { continue }
            if let creation = info.creationDate, creation.timeIntervalSinceNow < -604800 {
                try? FileManager.default.removeItem(at: path)
                continue
            }
            entries[path] = (size, info.contentModificationDate ?? .distantPast)
            total += size
        }
        trim()
    }

    private func trim() {
        guard total > limit else { return }
        for (path, entry) in entries.sorted(by: { $0.value.last < $1.value.last }) {
            try? FileManager.default.removeItem(at: path)
            entries.removeValue(forKey: path)
            total -= entry.size
            if total <= limit * 9 / 10 { break }
        }
    }

    func read(_ url: String) -> Data? {
        index()
        let path = file(url)
        guard let entry = entries[path] else { return nil }
        guard entry.size > 0, entry.size <= ArtworkResponse.limit,
              let data = try? Data(contentsOf: path), data.count == entry.size else {
            discard(url)
            return nil
        }
        if entry.last.timeIntervalSinceNow < -60 {
            let now = Date()
            entries[path] = (entry.size, now)
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: path.path)
        }
        return data
    }

    func discard(_ url: String) {
        let path = file(url)
        if let old = entries.removeValue(forKey: path) { total -= old.size }
        try? FileManager.default.removeItem(at: path)
    }

    func write(_ data: Data, for url: String) {
        index()
        let path = file(url)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: path, options: .atomic)
            total += data.count - (entries[path]?.size ?? 0)
            entries[path] = (data.count, Date())
            trim()
        } catch { /* A missing or full caches directory must not block display. */ }
    }
}

private actor ArtworkLoader {
    static let shared = ArtworkLoader()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private struct Pending {
        let task: Task<ArtworkResponse?, Never>
        var viewers = Set<UUID>()
    }
    // A single original URL can be used by a billboard, ambient colour and
    // two poster sizes. Share only the transport, never the decoded image.
    private var pending: [String: Pending] = [:]
    private struct Bytes {
        let data: Data
        let cached: Bool
        let canStore: Bool
    }

    private func release(_ source: String, _ viewer: UUID) {
        guard pending[source]?.viewers.remove(viewer) != nil else { return }
        if pending[source]?.viewers.isEmpty == true {
            pending.removeValue(forKey: source)?.task.cancel()
        }
    }

    private func bytes(_ url: URL, _ key: ArtworkKey) async -> Bytes? {
        let token = (key.cacheKey as String) + "|" + url.absoluteString
        if let data = await ArtworkDisk.shared.read(token) {
            return Bytes(data: data, cached: true, canStore: false)
        }
        guard !Task.isCancelled else { return nil }
        let source = url.absoluteString
        let viewer = UUID()
        let task = pending[source]?.task ?? Task { await ArtworkTransfer.shared.fetch(url) }
        pending[source, default: Pending(task: task)].viewers.insert(viewer)
        defer { release(source, viewer) }
        let response = await withTaskCancellationHandler(operation: {
            await task.value
        }, onCancel: {
            Task { await self.release(source, viewer) }
        })
        guard let response, !Task.isCancelled else { return nil }
        return Bytes(data: response.data, cached: false, canStore: response.canStore)
    }

    // Actor isolation serialises expensive thumbnail decoding off the main thread.
    func image(_ key: ArtworkKey) async -> (CGImage, Bool)? {
        let memory = ArtworkMemory.shared
        if let hit = memory.image(key) { return (hit, true) }
        return await key.firstAvailable { candidate in
            await self.decode(key, candidate)
        }
    }

    private func decode(_ key: ArtworkKey, _ url: URL) async -> (CGImage, Bool)? {
        let memory = ArtworkMemory.shared
        let token = (key.cacheKey as String) + "|" + url.absoluteString
        for attempt in 0...1 {
            guard !Task.isCancelled, let payload = await bytes(url, key), !Task.isCancelled else { return nil }
            if let hit = memory.image(key) { return (hit, true) }
            if let result = thumbnail(key, url, payload) {
                if payload.canStore { await ArtworkDisk.shared.write(payload.data, for: token) }
                return result
            }
            // A corrupt disk entry should not hide a good remote image for a week.
            guard payload.cached, attempt == 0 else { break }
            await ArtworkDisk.shared.discard(token)
        }
        return nil
    }

    private func thumbnail(_ key: ArtworkKey, _ url: URL, _ bytes: Bytes) -> (CGImage, Bool)? {
        let memory = ArtworkMemory.shared
        return autoreleasepool {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(bytes.data as CFData, sourceOptions),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  var w = info[kCGImagePropertyPixelWidth] as? Int,
                  var h = info[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
            if (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { swap(&w, &h) }
            let longest = key.thumbnailEdge(width: w, height: h)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: longest
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = cg
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "artwork.debug") {
                let known = ["image.tmdb.org","images.metahub.space","episodes.metahub.space","i.ytimg.com"]
                let origin = known.contains(url.host ?? "") ? "https://\(url.host ?? "")\(url.path)" : "private provider"
                print("Artwork \(origin) \(key.slot) \(w)x\(h)px -> \(CGFloat(key.width)/key.scale)x\(CGFloat(key.height)/key.scale)pt edge \(longest)")
            }
            #endif
            memory.images.setObject(image, forKey: key.cacheKey, cost: cg.bytesPerRow * cg.height)
            return (image, bytes.cached)
        }
    }

    func ambient(_ url: URL?) async -> Color {
        guard let key = ArtworkKey(url, CGSize(width: 48, height: 48), 1, fit: true, slot: .ambient),
              let (cg, _) = await image(key) else { return .black }
        let input = CIImage(cgImage: cg)
        let average = input.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: input.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(average, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let luminance = Double(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3
        func channel(_ i: Int) -> Double { (Double(pixel[i]) * 0.8 + luminance * 0.2) / 255 }
        return Color(red: channel(0), green: channel(1), blue: channel(2))
    }
}

struct CachedArtwork: View {
    let url: URL?
    let name: String
    var slot: ArtworkSlot = .poster
    var mediaID: String? = nil
    var fit = false
    var onLoaded: (() -> Void)? = nil
    var onFailure: (() -> Void)? = nil
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: ArtworkKey?
    @State private var image: CGImage?
    @State private var failed: ArtworkKey?

    var body: some View {
        GeometryReader { geo in
            let key = ArtworkKey(url, geo.size, scale, fit: fit, slot: slot, mediaID: mediaID)
            ZStack {
                if let key, let cover = displayed == key ? image : ArtworkMemory.shared.image(key) {
                    let portraitInWideSlot = geo.size.width > geo.size.height && cover.height > cover.width
                    let contain = fit || portraitInWideSlot
                    Image(decorative: cover, scale: scale)
                        .resizable().interpolation(.high)
                        .aspectRatio(contentMode: contain ? .fit : .fill)
                        .frame(maxWidth: CGFloat(cover.width) / scale * 1.3, maxHeight: CGFloat(cover.height) / scale * 1.3)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                        .onAppear { onLoaded?() }
                } else if slot == .logo && !name.isEmpty {
                    // The featured action can become usable before its logo arrives.
                    Text(name).font(CinemaType.wordmark).tracking(-0.5)
                        .lineLimit(2).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if key == nil || key == failed || (slot == .poster && !name.isEmpty) {
                    placeholder
                } else {
                    Color.black.opacity(fit ? 0 : 0.25)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: key) {
                failed = nil
                displayed = key
                image = key.flatMap { ArtworkMemory.shared.image($0) }
                guard let key else { onFailure?(); return }
                guard image == nil else { return }
                #if targetEnvironment(simulator)
                // Reproduce a pending image while keeping catalogue metadata live.
                if ProcessInfo.processInfo.arguments.contains("-StremioPendingArtwork") { return }
                #endif
                let result = await ArtworkLoader.shared.image(key)
                guard !Task.isCancelled else { return }
                if let (loaded, hit) = result {
                    withAnimation(hit || reduceMotion ? nil : .easeOut(duration: 0.18)) { image = loaded }
                } else {
                    failed = key
                    onFailure?()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
    }

    @ViewBuilder private var placeholder: some View {
        if name.isEmpty {
            Color.clear
        } else {
            ZStack {
                if !fit {
                    LinearGradient(colors: [Color(white: 0.16),
                                            Color(white: 0.04)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                Text(name.uppercased()).font(.system(.headline, weight: .heavy).width(.condensed))
                    .multilineTextAlignment(.center).foregroundColor(.white)
                    .lineLimit(4).minimumScaleFactor(0.65).padding(6)
            }
        }
    }

    static func prefetch(_ urls: [URL], size: CGSize, scale: CGFloat) async {
        let process = ProcessInfo.processInfo
        guard !process.isLowPowerModeEnabled, process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
        var seen = Set<URL>()
        let keys = urls.lazy.filter { seen.insert($0).inserted }.prefix(9).compactMap { ArtworkKey($0, size, scale) }
        await withTaskGroup(of: Void.self) { group in
            for (index, key) in keys.enumerated() {
                if index >= 3 { await group.next() }
                guard !Task.isCancelled else { return }
                group.addTask(priority: .utility) { _ = await ArtworkLoader.shared.image(key) }
            }
        }
    }

    #if os(iOS)
    static func nowPlaying(_ url: URL) async -> UIImage? {
        guard let key = ArtworkKey(url, CGSize(width: 500, height: 750), 1),
              let (cg, _) = await ArtworkLoader.shared.image(key) else { return nil }
        return UIImage(cgImage: cg)
    }
    #endif

    static func ambient(_ url: URL?) async -> Color {
        await ArtworkLoader.shared.ambient(url)
    }
}
