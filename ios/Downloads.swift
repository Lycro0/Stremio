import SwiftUI
import Foundation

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
    nonisolated static let storage = DownloadStorage(root: folder)
    @Published private(set) var storageError: String?
    private var ready = false

    private init() {
        do {
            items = try Self.storage.restore()
            ready = true
        } catch {
            storageError = "Cannot read the download index. Files have been preserved."
            return
        }
        relay.owner = self
        reattach()
    }

    // MARK: Public API

    func download(url: URL, id: String, title: String, poster: URL?, parentID: String? = nil,
                  mediaType: String? = nil, showName: String? = nil) {
        guard ready else { return }
        if let i = items.firstIndex(where: { $0.id == id }) {
            if items[i].finished { return }
            if case .downloading = items[i].state, items[i].taskID != nil { return }
            if items[i].remote != url { resumeData[id] = nil }
            items[i].remote = url
            items[i].parentID = parentID ?? items[i].parentID
            items[i].mediaType = mediaType ?? items[i].mediaType
            items[i].showName = showName ?? items[i].showName
            items[i].failed = false
            start(index: i)
            return
        }
        items.append(DownloadItem(id: id, title: title, poster: poster, remote: url, parentID: parentID, mediaType: mediaType, showName: showName))
        start(index: items.count - 1)
    }

    func cancel(id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), let tid = items[i].taskID else { return }
        let uuid = items[i].downloadID
        items[i].taskID = nil
        items[i].failed = true // shows as paused/failed; download() again resumes from resumeData
        save()
        session.getAllTasks { tasks in
            guard let task = tasks.first(where: { $0.taskIdentifier == tid }) as? URLSessionDownloadTask else { return }
            task.cancel { data in
                Task { @MainActor in
                    let manager = DownloadManager.shared
                    if manager.items.contains(where: { $0.downloadID == uuid && $0.failed }) {
                        manager.resumeData[id] = data
                    }
                }
            }
        }
    }

    func delete(id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let old = items[i]
        var next = items
        next.remove(at: i)
        guard persist(next) else { return }
        items = next
        // A failed metadata write must not cancel an otherwise live download.
        if let tid = old.taskID {
            session.getAllTasks { tasks in tasks.first { $0.taskIdentifier == tid }?.cancel() }
        }
        resumeData[id] = nil
        if let url = Self.storage.local(old), old.fileName?.hasPrefix("Media/") == true {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func localURL(for id: String) -> URL? {
        items.first(where: { $0.id == id }).flatMap { Self.storage.local($0) }
    }

    func state(for id: String) -> DownloadState { items.first { $0.id == id }?.state ?? .none }

    /// Bytes on disk used by finished downloads.
    var storageUsed: Int64 {
        items.reduce(0) { sum, item in
            guard let url = Self.storage.local(item),
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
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
        let uuid = UUID()
        task.taskDescription = uuid.uuidString
        items[i].downloadID = uuid
        items[i].taskID = task.taskIdentifier
        guard persist(items) else {
            task.cancel()
            items[i].taskID = nil
            items[i].failed = true
            return
        }
        task.resume()
    }

    /// Relink tasks still running in the background session after a relaunch.
    private func reattach() {
        let initial = items
        session.getAllTasks { tasks in
            let live = Set(tasks.map { $0.taskIdentifier })
            DispatchQueue.main.async {
                let mgr = DownloadManager.shared
                for row in initial where !row.finished {
                    guard let tid = row.taskID, !live.contains(tid), let i = mgr.items.firstIndex(where: {
                        $0.downloadID == row.downloadID && $0.taskID == tid
                    }) else { continue }
                    mgr.items[i].taskID = nil
                    mgr.items[i].failed = true
                }
                mgr.save()
            }
        }
    }

    private func persist(_ records: [DownloadItem]) -> Bool {
        guard ready else { return false }
        do {
            try Self.storage.save(records)
            storageError = nil
            return true
        } catch {
            storageError = "Cannot save downloads. Check available storage."
            return false
        }
    }

    private func save() { _ = persist(items) }

    fileprivate func progress(task: Int, written: Int64, expected: Int64) {
        guard let i = items.firstIndex(where: { $0.taskID == task }) else { return }
        items[i].bytesWritten = written
        items[i].bytesExpected = expected
    }

    fileprivate func finished(task: Int, token: String?, staged: DownloadStorage.Staged?) {
        guard let staged else { failed(task: task, resume: nil); return }
        guard let i = items.firstIndex(where: { $0.taskID == task && ($0.downloadID?.uuidString == token || $0.id == token) }) else {
            try? FileManager.default.removeItem(at: staged.url)
            return
        }
        // A background task created by an older build has the item ID as its task description.
        // Its unique incoming UUID wins only for the original task identifier.
        var next = items
        next[i].downloadID = staged.uuid
        do {
            items = try Self.storage.commit(staged, taskID: task, rows: next)
        } catch {
            failed(task: task, resume: nil)
        }
    }

    fileprivate func failed(task: Int, resume: Data?) {
        guard let i = items.firstIndex(where: { $0.taskID == task && !$0.finished }) else { return }
        if let resume { resumeData[items[i].id] = resume }
        items[i].taskID = nil
        items[i].failed = true
        save()
    }

    fileprivate func sessionDone() {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}

// URLSession delegate runs off the main actor; the downloaded temp file must be moved synchronously.
private final class Relay: NSObject, URLSessionDownloadDelegate {
    weak var owner: DownloadManager?
    private var lastTick: [Int: Date] = [:]
    private let lock = NSLock()

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let task = downloadTask.taskIdentifier
        lock.lock()
        let now = Date()
        let throttle = lastTick[downloadTask.taskIdentifier].map { now.timeIntervalSince($0) < 0.5 } ?? false
        if !throttle { lastTick[downloadTask.taskIdentifier] = now }
        lock.unlock()
        if throttle { return }
        DispatchQueue.main.async {
            DownloadManager.shared.progress(task: task, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let task = downloadTask.taskIdentifier
        let token = downloadTask.taskDescription
        let uuid = UUID(uuidString: token ?? "") ?? UUID()
        let response = downloadTask.response as? HTTPURLResponse
        let staged = try? DownloadManager.storage.stage(location, uuid: uuid,
            status: response?.statusCode ?? 0, mime: response?.mimeType,
            expected: downloadTask.countOfBytesExpectedToReceive)
        DispatchQueue.main.async {
            DownloadManager.shared.finished(task: task, token: token, staged: staged)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); lastTick[task.taskIdentifier] = nil; lock.unlock()
        guard let error else { return }
        let tid = task.taskIdentifier
        let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        DispatchQueue.main.async { DownloadManager.shared.failed(task: tid, resume: resume) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { DownloadManager.shared.sessionDone() }
    }
}

// MARK: - UI

private let accent = Color(red: 0.98, green: 0.16, blue: 0.24)

private struct Playing: Identifiable {
    let id: String
    let source: Source
    let title: String
    let parentID: String?
    let mediaType: String?
    let showName: String?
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
                    Text(manager.storageError ?? "No downloads").foregroundColor(.white)
                    Text("Downloaded streams play offline.").font(.footnote).foregroundColor(.gray)
                }
            }
        }
        .navigationTitle("Downloads")
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $playing) { p in
            Cinema(source: p.source, videoID: p.id, parentID: p.parentID, mediaTitle: p.title, mediaType: p.mediaType ?? "movie", showName: p.showName) {}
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
                playing = Playing(id: item.id, source: Source(name: item.title, url: url), title: item.title, parentID: item.parentID, mediaType: item.mediaType, showName: item.showName)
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
            CachedArtwork(url: item.poster, name: item.title, slot: .poster)
            .frame(width: 50, height: 75)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).foregroundColor(.white).lineLimit(2)
                switch item.state {
                case .done:
                    Text(Self.bytes.string(fromByteCount: item.bytesWritten)).font(.caption).foregroundColor(.gray)
                case .downloading(let p):
                    if item.bytesExpected > 0 {
                        ProgressView(value: p).tint(accent)
                        Text("\(Int(p * 100))% · \(Self.bytes.string(fromByteCount: item.bytesWritten)) of \(Self.bytes.string(fromByteCount: item.bytesExpected))")
                            .font(.caption).foregroundColor(.gray)
                    } else {
                        HStack {
                            ProgressView().tint(accent).controlSize(.small)
                            Text("\(Self.bytes.string(fromByteCount: item.bytesWritten)) downloaded")
                                .font(.caption).foregroundColor(.gray)
                        }
                    }
                case .failed:
                    Text(item.needsRepair == true ? "Check file ownership · tap to download again" : "Paused or failed · tap to resume").font(.caption).foregroundColor(accent)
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
