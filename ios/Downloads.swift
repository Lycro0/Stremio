import SwiftUI
import Foundation

// Infuse-style offline downloads: background URLSession, resumable, files in Application Support/Downloads
// (excluded from iCloud backup), metadata persisted as JSON next to them.

enum DownloadState: Equatable { case none, downloading(Double), done, failed }

struct DownloadItem: Identifiable, Codable, Equatable {
    let id: String
    var title: String
    var poster: URL?
    var remote: URL
    var fileName: String?
    var bytesWritten: Int64 = 0
    var bytesExpected: Int64 = 0
    var finished = false
    var failed = false
    var taskID: Int?
    var added = Date()

    var progress: Double { bytesExpected > 0 ? min(Double(bytesWritten) / Double(bytesExpected), 1) : 0 }
    var state: DownloadState {
        if finished { return .done }
        if failed { return .failed }
        return .downloading(progress)
    }
}

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()
    static let sessionID = "net.lycro.stremiooled.downloads"

    @Published private(set) var items: [DownloadItem] = []

    /// Set by the app shell from application(_:handleEventsForBackgroundURLSession:completionHandler:).
    var backgroundCompletion: (() -> Void)?

    private let relay = Relay()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config, delegate: relay, delegateQueue: nil)
    }()
    private var resumeData: [String: Data] = [:]

    nonisolated static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()
    private static var index: URL { folder.appendingPathComponent("downloads.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.index),
           let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = saved
        }
        relay.owner = self
        reattach()
    }

    // MARK: Public API

    func download(url: URL, id: String, title: String, poster: URL?) {
        if let i = items.firstIndex(where: { $0.id == id }) {
            if items[i].finished { return }
            if case .downloading = items[i].state, items[i].taskID != nil { return }
            items[i].failed = false
            start(index: i)
            return
        }
        items.append(DownloadItem(id: id, title: title, poster: poster, remote: url))
        start(index: items.count - 1)
    }

    func cancel(id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), let tid = items[i].taskID else { return }
        items[i].taskID = nil
        items[i].failed = true // shows as paused/failed; download() again resumes from resumeData
        save()
        session.getAllTasks { tasks in
            guard let task = tasks.first(where: { $0.taskIdentifier == tid }) as? URLSessionDownloadTask else { return }
            task.cancel { data in
                Task { @MainActor in DownloadManager.shared.resumeData[id] = data }
            }
        }
    }

    func delete(id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let tid = items[i].taskID {
            session.getAllTasks { tasks in tasks.first { $0.taskIdentifier == tid }?.cancel() }
        }
        if let name = items[i].fileName { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name)) }
        resumeData[id] = nil
        items.remove(at: i)
        save()
    }

    func localURL(for id: String) -> URL? {
        guard let item = items.first(where: { $0.id == id }), item.finished, let name = item.fileName else { return nil }
        let url = Self.folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func state(for id: String) -> DownloadState { items.first { $0.id == id }?.state ?? .none }

    /// Bytes on disk used by finished downloads.
    var storageUsed: Int64 {
        items.reduce(0) { sum, item in
            guard let name = item.fileName,
                  let size = try? Self.folder.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize
            else { return sum }
            return sum + Int64(size)
        }
    }

    var freeSpace: Int64? {
        (try? Self.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    // MARK: Internals

    private func start(index i: Int) {
        let id = items[i].id
        let task: URLSessionDownloadTask
        if let data = resumeData.removeValue(forKey: id) {
            task = session.downloadTask(withResumeData: data)
        } else {
            task = session.downloadTask(with: items[i].remote)
        }
        task.taskDescription = id
        items[i].taskID = task.taskIdentifier
        save()
        task.resume()
    }

    /// Relink tasks still running in the background session after a relaunch.
    private func reattach() {
        session.getAllTasks { tasks in
            let live = tasks.compactMap { t -> (String, Int)? in t.taskDescription.map { ($0, t.taskIdentifier) } }
            Task { @MainActor in
                let mgr = DownloadManager.shared
                for i in mgr.items.indices where !mgr.items[i].finished {
                    if let match = live.first(where: { $0.0 == mgr.items[i].id }) {
                        mgr.items[i].taskID = match.1
                    } else if mgr.items[i].taskID != nil {
                        mgr.items[i].taskID = nil
                        mgr.items[i].failed = true // task lost (app killed by user); tap retry restarts
                    }
                }
                mgr.save()
            }
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: Self.index, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = Self.index
        try? url.setResourceValues(values)
    }

    fileprivate func progress(id: String, written: Int64, expected: Int64) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].bytesWritten = written
        items[i].bytesExpected = expected
    }

    fileprivate func finished(id: String, fileName: String?, size: Int64) {
        guard let i = items.firstIndex(where: { $0.id == id }) else {
            if let fileName { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(fileName)) }
            return
        }
        items[i].taskID = nil
        if let fileName {
            items[i].fileName = fileName
            items[i].finished = true
            items[i].failed = false
            items[i].bytesWritten = size
            items[i].bytesExpected = size
        } else {
            items[i].failed = true
        }
        save()
    }

    fileprivate func failed(id: String, resume: Data?) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].finished else { return }
        if let resume { resumeData[id] = resume }
        if items[i].taskID == nil && !items[i].failed { return }
        items[i].taskID = nil
        items[i].failed = true
        save()
    }

    fileprivate func sessionDone() {
        backgroundCompletion?()
        backgroundCompletion = nil
    }

    nonisolated fileprivate static func fileExtension(for response: URLResponse?, url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["mkv", "mp4", "m4v", "mov", "avi", "webm", "ts"].contains(ext) { return ext }
        if let name = response?.suggestedFilename, case let e = (name as NSString).pathExtension.lowercased(), !e.isEmpty, e != "bin" {
            return e
        }
        switch response?.mimeType?.lowercased() {
        case "video/mp4": return "mp4"
        case "video/x-m4v": return "m4v"
        case "video/quicktime": return "mov"
        case "video/webm": return "webm"
        case "video/mp2t": return "ts"
        case "video/x-msvideo": return "avi"
        default: return "mkv"
        }
    }
}

// URLSession delegate runs off the main actor; the downloaded temp file must be moved synchronously.
private final class Relay: NSObject, URLSessionDownloadDelegate {
    weak var owner: DownloadManager?
    private var lastTick: [Int: Date] = [:]
    private let lock = NSLock()

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        lock.lock()
        let now = Date()
        let throttle = lastTick[downloadTask.taskIdentifier].map { now.timeIntervalSince($0) < 0.5 } ?? false
        if !throttle { lastTick[downloadTask.taskIdentifier] = now }
        lock.unlock()
        if throttle { return }
        Task { @MainActor in
            DownloadManager.shared.progress(id: id, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            Task { @MainActor in DownloadManager.shared.finished(id: id, fileName: nil, size: 0) }
            return
        }
        let source = downloadTask.originalRequest?.url ?? location
        let ext = DownloadManager.fileExtension(for: downloadTask.response, url: source)
        let safe = id.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        let name = "\(safe).\(ext)"
        var dest = DownloadManager.folder.appendingPathComponent(name)
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        do {
            try fm.moveItem(at: location, to: dest)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dest.setResourceValues(values)
            let size = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
            Task { @MainActor in DownloadManager.shared.finished(id: id, fileName: name, size: size) }
        } catch {
            Task { @MainActor in DownloadManager.shared.finished(id: id, fileName: nil, size: 0) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); lastTick[task.taskIdentifier] = nil; lock.unlock()
        guard let error, let id = task.taskDescription else { return }
        let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in DownloadManager.shared.failed(id: id, resume: resume) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in DownloadManager.shared.sessionDone() }
    }
}

// MARK: - UI

private let accent = Color(red: 0.98, green: 0.16, blue: 0.24)

private struct Playing: Identifiable {
    let id: String
    let source: Source
    let title: String
}

struct DownloadsView: View {
    @ObservedObject private var manager = DownloadManager.shared
    @State private var playing: Playing?

    private static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        List {
            Section {
                ForEach(manager.items.sorted { $0.added > $1.added }) { item in
                    row(item)
                        .listRowBackground(Color.black)
                        .contentShape(Rectangle())
                        .onTapGesture { tap(item) }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { manager.delete(id: item.id) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
            } footer: {
                Text(footer).font(.footnote).foregroundColor(.gray)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .overlay {
            if manager.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle").font(.system(size: 44)).foregroundColor(accent)
                    Text("No downloads").foregroundColor(.white)
                    Text("Downloaded streams play offline.").font(.footnote).foregroundColor(.gray)
                }
            }
        }
        .navigationTitle("Downloads")
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $playing) { p in
            Cinema(source: p.source, videoID: p.id, mediaTitle: p.title) {}
        }
    }

    private var footer: String {
        var text = "Using \(Self.bytes.string(fromByteCount: manager.storageUsed))"
        if let free = manager.freeSpace { text += " · \(Self.bytes.string(fromByteCount: free)) free" }
        return text
    }

    private func tap(_ item: DownloadItem) {
        switch item.state {
        case .done:
            if let url = manager.localURL(for: item.id) {
                playing = Playing(id: item.id, source: Source(name: item.title, url: url), title: item.title)
            }
        case .failed:
            manager.download(url: item.remote, id: item.id, title: item.title, poster: item.poster)
        case .downloading:
            manager.cancel(id: item.id)
        case .none:
            break
        }
    }

    @ViewBuilder private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.poster) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color(white: 0.1)
            }
            .frame(width: 50, height: 75)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).foregroundColor(.white).lineLimit(2)
                switch item.state {
                case .done:
                    Text(Self.bytes.string(fromByteCount: item.bytesWritten)).font(.caption).foregroundColor(.gray)
                case .downloading(let p):
                    ProgressView(value: p).tint(accent)
                    Text("\(Int(p * 100))% · \(Self.bytes.string(fromByteCount: item.bytesWritten)) of \(item.bytesExpected > 0 ? Self.bytes.string(fromByteCount: item.bytesExpected) : "?")")
                        .font(.caption).foregroundColor(.gray)
                case .failed:
                    Text("Paused or failed · tap to resume").font(.caption).foregroundColor(accent)
                case .none:
                    EmptyView()
                }
            }
            Spacer()
            Image(systemName: icon(item.state)).foregroundColor(accent)
        }
        .padding(.vertical, 4)
    }

    private func icon(_ s: DownloadState) -> String {
        switch s {
        case .done: return "play.fill"
        case .downloading: return "pause.circle"
        case .failed: return "arrow.clockwise"
        case .none: return "arrow.down.circle"
        }
    }
}
