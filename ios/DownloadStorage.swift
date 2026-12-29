import Foundation

// Infuse-style offline downloads: background URLSession, resumable, files in Application Support/Downloads
// (excluded from iCloud backup), metadata persisted as JSON next to them.

enum DownloadState: Equatable { case none, downloading(Double), done, failed }

struct DownloadRecord: Identifiable, Codable, Equatable {
    let id: String
    var downloadID: UUID? // nil only when decoding the legacy index
    var needsRepair: Bool?
    var title: String
    var poster: URL?
    var remote: URL
    var parentID: String?
    var mediaType: String?
    var showName: String?
    var fileName: String?
    var bytesWritten: Int64 = 0
    var bytesExpected: Int64 = 0
    var finished = false
    var failed = false
    var taskID: Int?
    var added = Date()
    // Pre-3.0 records were intentionally device-wide. Preserve their original
    // visibility without assigning somebody else's media to the active viewer.
    var viewerID: String?
    var paused: Bool?

    func visible(to viewer: String) -> Bool { viewerID == nil || viewerID == viewer }

    var progress: Double { bytesExpected > 0 ? min(Double(max(0, bytesWritten)) / Double(bytesExpected), 1) : 0 }
    var state: DownloadState {
        if finished { return .done }
        if failed { return .failed }
        return .downloading(progress)
    }
}

typealias DownloadItem = DownloadRecord

struct DownloadStorage {
    enum Failure: Error { case invalidMedia, invalidManifest, staleTask }
    let root: URL
    private let fm = FileManager.default
    private var manifest: URL { root.appendingPathComponent("Manifest/downloads.json") }

    private func directory(_ relative: String) throws -> URL {
        var url = root.appendingPathComponent(relative, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
        return url
    }

    // Reuse old files with a hard link. A failed migration leaves the original
    // file and index available, even on volumes where links are unavailable.
    func restore() throws -> [DownloadRecord] {
        for folder in ["Manifest", "Staging", "Media", "Recovery"] { _ = try directory(folder) }
        let legacy = root.appendingPathComponent("downloads.json")
        let migrate = !fm.fileExists(atPath: manifest.path)
        let input = migrate ? legacy : manifest
        guard fm.fileExists(atPath: input.path) else { return [] }
        var rows = try JSONDecoder().decode([DownloadRecord].self, from: Data(contentsOf: input))
        // Multiple profiles may independently download the same episode.
        // A legacy shared record cannot coexist with another copy in one list.
        var owners = [String: Set<String>]()
        for row in rows {
            let viewer = row.viewerID ?? ""
            guard owners[row.id, default: []].insert(viewer).inserted,
                  let group = owners[row.id], group.count == 1 || !group.contains("") else {
                throw Failure.invalidManifest
            }
        }
        let counts = Dictionary(grouping: rows.compactMap { $0.fileName?.lowercased() }, by: { $0 })
        for i in rows.indices {
            if migrate {
                let uuid = UUID()
                rows[i].downloadID = uuid
                if let name = rows[i].fileName {
                    guard !name.isEmpty, name == (name as NSString).lastPathComponent,
                          name != ".", name != "..", name != "downloads.json",
                          counts[name.lowercased()]?.count == 1,
                          (try? root.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({ $0.isRegularFile == true && $0.isSymbolicLink != true }) == true
                    else {
                        rows[i].fileName = nil
                        rows[i].needsRepair = true
                        rows[i].failed = true
                        rows[i].finished = false
                        continue
                    }
                    let original = root.appendingPathComponent(name)
                    let ext = (name as NSString).pathExtension
                    let leaf = "video" + (ext.isEmpty ? "" : "." + ext)
                    let folder = "Media/" + uuid.uuidString
                    if let dir = try? directory(folder) {
                        var file = dir.appendingPathComponent(leaf)
                        if (try? fm.linkItem(at: original, to: file)) != nil {
                            var flags = URLResourceValues()
                            flags.isExcludedFromBackup = true
                            try file.setResourceValues(flags)
                            rows[i].fileName = folder + "/" + leaf
                        }
                    }
                }
            }
            guard rows[i].downloadID != nil else { throw Failure.invalidManifest }
            if rows[i].finished {
                if let file = local(rows[i]) {
                    if rows[i].bytesWritten <= 0,
                       let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        rows[i].bytesWritten = Int64(size)
                    }
                } else {
                    rows[i].finished = false
                    rows[i].failed = true
                    rows[i].needsRepair = true
                }
            }
        }
        guard Set(rows.compactMap(\.downloadID)).count == rows.count else { throw Failure.invalidManifest }
        if migrate { try save(rows) }
        return rows
    }

    // A completed transfer records its size at commit. Progress renders never
    // need to walk the filesystem, even with hundreds of offline episodes.
    static func completedBytes(_ rows: [DownloadRecord]) -> Int64 {
        rows.reduce(0) { count, row in
            guard row.finished, row.bytesWritten > 0 else { return count }
            let result = count.addingReportingOverflow(row.bytesWritten)
            return result.overflow ? Int64.max : result.partialValue
        }
    }

    func save(_ rows: [DownloadRecord]) throws {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(rows).write(to: manifest, options: options)
    }

    func local(_ row: DownloadRecord) -> URL? {
        guard row.finished, let id = row.downloadID, let name = row.fileName else { return nil }
        let leaf = (name as NSString).lastPathComponent
        guard name == leaf || name == "Media/" + id.uuidString + "/" + leaf else { return nil }
        let url = root.appendingPathComponent(name)
        guard !leaf.isEmpty, leaf != ".", leaf != "..",
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
        return url
    }

    struct Staged {
        let uuid: UUID
        let url: URL
        let size: Int64
    }

    static func mediaExtension(_ data: Data) throws -> String {
        let b = [UInt8](data.prefix(512))
        guard b.count >= 16 else { throw Failure.invalidMedia }
        if b.starts(with: [0x1a, 0x45, 0xdf, 0xa3]) {
            return data.range(of: Data("webm".utf8)) != nil ? "webm" : "mkv"
        }
        let atom = String(decoding: b[4..<8], as: UTF8.self)
        if ["ftyp", "moov", "mdat", "wide"].contains(atom) {
            let brand = String(decoding: b[8..<12], as: UTF8.self)
            if ["avif", "heic", "mif1", "heix"].contains(brand) { throw Failure.invalidMedia }
            return brand == "qt  " ? "mov" : "mp4"
        }
        if b.starts(with: "RIFF".utf8), b[8..<12].elementsEqual("AVI ".utf8) { return "avi" }
        if b.count > 376, b[0] == 0x47, b[188] == 0x47, b[376] == 0x47 { return "ts" }
        throw Failure.invalidMedia
    }

    // Called synchronously before the session discards the temporary file.
    func stage(_ source: URL, uuid: UUID, status: Int, mime: String?, expected: Int64) throws -> Staged {
        guard status == 200 || status == 206 else { throw Failure.invalidMedia }
        let type = mime?.lowercased() ?? ""
        guard !type.hasPrefix("text/"), !type.contains("json"), !type.contains("mpegurl"),
              !type.contains("html"), !type.contains("xml") else { throw Failure.invalidMedia }
        let attrs = try fm.attributesOfItem(atPath: source.path)
        guard let size = (attrs[.size] as? NSNumber)?.int64Value, size >= 512,
              expected <= 0 || expected == size else { throw Failure.invalidMedia }
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        let ext = try Self.mediaExtension(reader.read(upToCount: 512) ?? Data())
        let folder = try directory("Staging/" + uuid.uuidString)
        let target = folder.appendingPathComponent("video." + ext)
        try fm.moveItem(at: source, to: target)
        return Staged(uuid: uuid, url: target, size: size)
    }

    func commit(_ staged: Staged, taskID: Int, rows: [DownloadRecord]) throws -> [DownloadRecord] {
        guard let i = rows.firstIndex(where: {
            $0.downloadID == staged.uuid && $0.taskID == taskID && !$0.finished
        }) else { throw Failure.staleTask }
        var next = rows
        let relative = "Media/" + staged.uuid.uuidString
        let folder = try directory(relative)
        var file = folder.appendingPathComponent(staged.url.lastPathComponent)
        try fm.moveItem(at: staged.url, to: file)
        do {
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try file.setResourceValues(flags)
            next[i].fileName = relative + "/" + file.lastPathComponent
            next[i].finished = true
            next[i].failed = false
            next[i].paused = nil
            next[i].needsRepair = nil
            next[i].taskID = nil
            next[i].bytesWritten = staged.size
            next[i].bytesExpected = staged.size
            try save(next)
            return next
        } catch {
            try? fm.moveItem(at: file, to: root.appendingPathComponent("Recovery/" + staged.uuid.uuidString))
            throw error
        }
    }
}
