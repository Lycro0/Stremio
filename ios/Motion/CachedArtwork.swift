import SwiftUI
import UIKit
import CoreImage
import ImageIO
import CryptoKit

private struct ArtworkKey: Hashable {
    let url: URL
    let width: Int
    let height: Int
    let fit: Bool

    init?(_ url: URL?, _ size: CGSize, _ scale: CGFloat, fit: Bool = false) {
        guard let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        self.url = url
        width = Int(min(4096, ceil(size.width * scale)))
        height = Int(min(4096, ceil(size.height * scale)))
        self.fit = fit
    }

    var cacheKey: NSString { "\(width)x\(height)-\(fit)-\(url.absoluteString)" as NSString }
}

// NSCache is thread safe. The view can paint a hot poster during its first layout pass.
private final class ArtworkMemory: @unchecked Sendable {
    static let shared = ArtworkMemory()
    let images = NSCache<NSString, UIImage>()
    private var observer: NSObjectProtocol?

    private init() {
        images.totalCostLimit = 72 * 1024 * 1024
        images.countLimit = 180
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.images.removeAllObjects() }
    }

    func image(_ key: ArtworkKey) -> UIImage? { images.object(forKey: key.cacheKey) }
}

// Keep original encoded bytes once, even when the billboard and shelf need different sizes.
// Index on first access and update modification dates on hits for LRU across launches.
private actor ArtworkDisk {
    static let shared = ArtworkDisk()
    private let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PosterCache-v1", isDirectory: true)
    private let limit = 180 * 1024 * 1024
    private var entries: [URL: (size: Int, last: Date)] = [:]
    private var total = 0
    private var indexed = false

    private func file(_ url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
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

    func read(_ url: URL) -> Data? {
        index()
        let path = file(url)
        guard let entry = entries[path], let data = try? Data(contentsOf: path) else { return nil }
        if entry.last.timeIntervalSinceNow < -60 {
            let now = Date()
            entries[path] = (entry.size, now)
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: path.path)
        }
        return data
    }

    func write(_ data: Data, for url: URL) {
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
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 5
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 24
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var pending: [URL: Task<Bytes?, Never>] = [:]
    private struct Bytes {
        let data: Data
        let cached: Bool
    }

    private func bytes(_ url: URL) async -> Bytes? {
        if let existing = pending[url] { return await existing.value }
        let task = Task<Bytes?, Never> { [session] in
            if let data = await ArtworkDisk.shared.read(url) { return Bytes(data: data, cached: true) }
            guard let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  data.count <= 16 * 1024 * 1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) > 0 else { return nil }
            let policy = http.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
            if !policy.contains("no-store") && !policy.contains("no-cache") {
                await ArtworkDisk.shared.write(data, for: url)
            }
            return Bytes(data: data, cached: false)
        }
        pending[url] = task
        defer { pending[url] = nil }
        return await task.value
    }

    // Actor isolation serialises expensive thumbnail decoding off the main thread.
    func image(_ key: ArtworkKey) async -> (UIImage, Bool)? {
        let memory = ArtworkMemory.shared
        if let hit = memory.image(key) { return (hit, true) }
        guard !Task.isCancelled, let bytes = await bytes(key.url), !Task.isCancelled else { return nil }
        if let hit = memory.image(key) { return (hit, true) }
        return autoreleasepool {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(bytes.data as CFData, sourceOptions),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  var w = info[kCGImagePropertyPixelWidth] as? Int,
                  var h = info[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
            if (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { swap(&w, &h) }
            let x = Double(key.width) / Double(w), y = Double(key.height) / Double(h)
            let factor = key.fit ? min(x, y) : max(x, y)
            let longest = min(4096, ceil(Double(max(w, h)) * min(1, factor)))
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(longest)
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = UIImage(cgImage: cg)
            memory.images.setObject(image, forKey: key.cacheKey, cost: cg.bytesPerRow * cg.height)
            return (image, bytes.cached)
        }
    }

    func ambient(_ url: URL?) async -> Color {
        guard let key = ArtworkKey(url, CGSize(width: 48, height: 48), 1, fit: true),
              let (image, _) = await image(key), let cg = image.cgImage else { return .black }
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
    var fit = false
    var onFailure: (() -> Void)? = nil
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: ArtworkKey?
    @State private var image: UIImage?
    @State private var failed: ArtworkKey?

    var body: some View {
        GeometryReader { geo in
            let key = ArtworkKey(url, geo.size, scale, fit: fit)
            ZStack {
                if let key, let cover = displayed == key ? image : ArtworkMemory.shared.image(key) {
                    Image(uiImage: cover)
                        .resizable()
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                } else if key == nil || key == failed {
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
            let seed = name.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }
            ZStack {
                if !fit {
                    LinearGradient(colors: [Color(hue: Double(seed) / 360, saturation: 0.54, brightness: 0.48),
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
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        var seen = Set<URL>()
        let keys = urls.filter { seen.insert($0).inserted }.compactMap { ArtworkKey($0, size, scale) }
        await withTaskGroup(of: Void.self) { group in
            for (index, key) in keys.enumerated() {
                if index >= 3 { await group.next() }
                guard !Task.isCancelled else { return }
                group.addTask(priority: .utility) { _ = await ArtworkLoader.shared.image(key) }
            }
        }
    }

    static func ambient(_ url: URL?) async -> Color {
        await ArtworkLoader.shared.ambient(url)
    }
}
