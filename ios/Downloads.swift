import SwiftUI
import Foundation

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()
    static let sessionID = "net.lycro.stremiooled.downloads"

    @Published private var records: [DownloadItem] = []

    var items: [DownloadItem] {
        let viewer = ViewerPrefs.selectedID
        return records.filter { $0.visible(to: viewer) }
    }

    func hasPersonalDownloads(_ viewer: String) -> Bool {
        records.contains { $0.viewerID == viewer }
    }

    private func index(for id: String) -> Int? {
        let viewer = ViewerPrefs.selectedID
        return records.firstIndex { $0.id == id && $0.visible(to: viewer) }
    }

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
    private var resumeData: [UUID: Data] = [:]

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
            records = try Self.storage.restore()
            ready = true
        } catch {
            storageError = "Cannot read the download index. Files have been preserved."
            return
        }
        reattach()
    }

    // MARK: Public API

    func download(url: URL, id: String, title: String, poster: URL?, parentID: String? = nil,
                  mediaType: String? = nil, showName: String? = nil) {
        guard ready else { return }
        if let i = index(for: id) {
            if records[i].finished && Self.storage.local(records[i]) != nil { return }
            records[i].finished = false
            if case .downloading = records[i].state, records[i].taskID != nil { return }
            if records[i].remote != url, let previous = records[i].downloadID {
                resumeData[previous] = nil
            }
            records[i].remote = url
            records[i].parentID = parentID ?? records[i].parentID
            records[i].mediaType = mediaType ?? records[i].mediaType
            records[i].showName = showName ?? records[i].showName
            records[i].failed = false
            start(index: i)
            return
        }
        records.append(DownloadItem(id: id, title: title, poster: poster, remote: url, parentID: parentID, mediaType: mediaType, showName: showName, viewerID: ViewerPrefs.selectedID))
        start(index: records.count - 1)
    }

    func cancel(id: String) {
        guard let i = index(for: id), let tid = records[i].taskID else { return }
        let uuid = records[i].downloadID
        records[i].taskID = nil
        records[i].failed = true
        records[i].paused = true
        save()
        session.getAllTasks { tasks in
            guard let task = tasks.first(where: { $0.taskIdentifier == tid }) as? URLSessionDownloadTask else { return }
            task.cancel { data in
                Task { @MainActor in
                    let manager = DownloadManager.shared
                    if let uuid, manager.records.contains(where: { $0.downloadID == uuid && $0.failed }) {
                        manager.resumeData[uuid] = data
                    }
                }
            }
        }
    }

    func delete(id: String) {
        guard let i = index(for: id) else { return }
        let old = records[i]
        var next = records
        next.remove(at: i)
        guard persist(next) else { return }
        records = next
        // A failed metadata write must not cancel an otherwise live download.
        if let tid = old.taskID {
            session.getAllTasks { tasks in tasks.first { $0.taskIdentifier == tid }?.cancel() }
        }
        if let uuid = old.downloadID { resumeData[uuid] = nil }
        if let url = Self.storage.local(old), old.fileName?.hasPrefix("Media/") == true {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func localURL(for id: String) -> URL? {
        index(for: id).flatMap { Self.storage.local(records[$0]) }
    }

    func state(for id: String) -> DownloadState {
        guard let i = index(for: id) else { return .none }
        return records[i].state
    }

    /// Bytes on disk used by finished downloads.
    var storageUsed: Int64 { DownloadStorage.completedBytes(items) }

    var freeSpace: Int64? {
        (try? Self.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    // MARK: Internals

    private func start(index i: Int) {
        records[i].paused = nil
        let task: URLSessionDownloadTask
        if let previous = records[i].downloadID, let data = resumeData.removeValue(forKey: previous) {
            task = session.downloadTask(withResumeData: data)
        } else {
            records[i].bytesWritten = 0
            records[i].bytesExpected = 0
            task = session.downloadTask(with: records[i].remote)
        }
        let uuid = UUID()
        task.taskDescription = uuid.uuidString
        records[i].downloadID = uuid
        records[i].taskID = task.taskIdentifier
        guard persist(records) else {
            task.cancel()
            records[i].taskID = nil
            records[i].failed = true
            return
        }
        task.resume()
    }

    /// Relink tasks still running in the background session after a relaunch.
    private func reattach() {
        let initial = records
        session.getAllTasks { tasks in
            let live = Set(tasks.map { $0.taskIdentifier })
            DispatchQueue.main.async {
                let mgr = DownloadManager.shared
                for row in initial where !row.finished {
                    guard let tid = row.taskID, !live.contains(tid), let i = mgr.records.firstIndex(where: {
                        $0.downloadID == row.downloadID && $0.taskID == tid
                    }) else { continue }
                    mgr.records[i].taskID = nil
                    mgr.records[i].failed = true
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

    private func save() { _ = persist(records) }

    fileprivate func progress(task: Int, written: Int64, expected: Int64) {
        guard let i = records.firstIndex(where: { $0.taskID == task }) else { return }
        records[i].bytesWritten = max(0, written)
        records[i].bytesExpected = expected
    }

    fileprivate func finished(task: Int, token: String?, staged: DownloadStorage.Staged?) {
        guard let staged else { failed(task: task, resume: nil); return }
        guard let i = records.firstIndex(where: { $0.taskID == task && ($0.downloadID?.uuidString == token || $0.id == token) }) else {
            try? FileManager.default.removeItem(at: staged.url)
            return
        }
        // A background task created by an older build has the item ID as its task description.
        // Its unique incoming UUID wins only for the original task identifier.
        var next = records
        next[i].downloadID = staged.uuid
        do {
            records = try Self.storage.commit(staged, taskID: task, rows: next)
            storageError = nil
        } catch {
            failed(task: task, resume: nil)
            storageError = "Couldn’t finish saving this download. Check available storage and retry."
        }
    }

    fileprivate func failed(task: Int, resume: Data?) {
        guard let i = records.firstIndex(where: { $0.taskID == task && !$0.finished }) else { return }
        if let resume, let uuid = records[i].downloadID { resumeData[uuid] = resume }
        records[i].taskID = nil
        records[i].failed = true
        save()
    }

    fileprivate func sessionDone() {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}

// URLSession delegate runs off the main actor; the downloaded temp file must be moved synchronously.
private final class Relay: NSObject, URLSessionDownloadDelegate {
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

private let accent = NetflixTheme.accent

private struct Playing: Identifiable {
    let id: String
    let source: Source
    let title: String
    let parentID: String?
    let mediaType: String?
    let showName: String?
}

struct DownloadsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            DownloadsView().toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Close downloads")
                }
            }
        }.tint(.white)
    }
}

struct DownloadsView: View {
    @State private var browse = false
    @ObservedObject private var manager = DownloadManager.shared
    @State private var playing: Playing?
    @State private var query = ""
    @State private var offlineOnly = false
    @State private var deleting: DownloadItem?
    @State private var missing: DownloadItem?
    @State private var availableSpace: Int64?

    private var visible: [DownloadItem] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return manager.items.filter {
            (!offlineOnly || $0.finished) && (text.isEmpty || $0.title.localizedCaseInsensitiveContains(text)
                || $0.showName?.localizedCaseInsensitiveContains(text) == true)
        }.sorted { $0.added > $1.added }
    }

    private static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        let shown = visible
        return List {
            if let error = manager.storageError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
            }
            if !manager.items.isEmpty {
                Section {
                    Toggle("Ready to play only", isOn: $offlineOnly).tint(accent)
                } footer: {
                    Text(footer).font(.footnote).foregroundColor(NetflixTheme.secondary)
                }
            }
            if shown.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.down.to.line").font(.system(size: 76, weight: .medium))
                        .foregroundColor(.white.opacity(0.22)).frame(width: 148, height: 148)
                        .background(Color(white: 0.09), in: Circle()).padding(.bottom, 16)
                    Text(manager.items.isEmpty ? "Watch offline" : "No matching downloads").font(.headline)
                    if manager.items.isEmpty {
                        Text("Open a film or series and choose Download to save an available file on this iPhone.")
                            .font(.subheadline).foregroundColor(NetflixTheme.secondary)
                        Button("Find something to watch") { browse = true }
                            .font(.subheadline.bold()).padding(12).foregroundStyle(.black).background(.white)
                            .buttonStyle(.plain).padding(.top, 16)
                    } else {
                        Button("Clear filters") { query = ""; offlineOnly = false }
                    }
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 24)
                    .listRowBackground(Color.black)
            } else {
                ForEach(shown) { item in
                    Button { tap(item) } label: { row(item) }
                        .buttonStyle(.plain)
                        .accessibilityHint(item.finished ? "Play offline" : (item.failed ? "Retry download" : "Pause download"))
                        .listRowBackground(NetflixTheme.surface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { deleting = item } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Downloads").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $browse) { DiscoverView() }
        .searchable(text: $query, prompt: "Title or series")
        .task(id: manager.storageUsed) { availableSpace = manager.freeSpace }
        .confirmationDialog("Delete this download?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete", role: .destructive) { manager.delete(id: item.id) }
        } message: { item in
            Text(item.viewerID == nil ? "This download is shared across profiles." : item.title)
        }
        .alert("Downloaded file missing", isPresented: Binding(
            get: { missing != nil }, set: { if !$0 { missing = nil } }
        ), presenting: missing) { item in
            Button("Download again") { retry(item) }
            Button("Cancel", role: .cancel) {}
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $playing) { p in
            Cinema(source: p.source, videoID: p.id, parentID: p.parentID, mediaTitle: p.title, mediaType: p.mediaType ?? "movie", showName: p.showName) {}
        }
    }

    private var footer: String {
        var text = "Using \(Self.bytes.string(fromByteCount: manager.storageUsed))"
        if let free = availableSpace { text += " · \(Self.bytes.string(fromByteCount: free)) free" }
        return text
    }

    private func tap(_ item: DownloadItem) {
        switch item.state {
        case .done:
            if let url = manager.localURL(for: item.id) {
                playing = Playing(id: item.id, source: Source(name: item.title, url: url), title: item.title, parentID: item.parentID, mediaType: item.mediaType, showName: item.showName)
            } else {
                missing = item
            }
        case .failed:
            retry(item)
        case .downloading:
            manager.cancel(id: item.id)
        case .none:
            break
        }
    }

    private func retry(_ item: DownloadItem) {
        manager.download(url: item.remote, id: item.id, title: item.title, poster: item.poster)
    }

    @ViewBuilder private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            CachedArtwork(url: item.poster, name: item.title, slot: .poster)
            .frame(width: 50, height: 75)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 6) {
                if let series = item.showName, !series.isEmpty, !item.title.hasPrefix(series) {
                    Text(series).font(.caption).foregroundColor(NetflixTheme.secondary).lineLimit(1)
                }
                Text(item.title).font(.headline).foregroundColor(.white).lineLimit(2)
                switch item.state {
                case .done:
                    Text(Self.bytes.string(fromByteCount: item.bytesWritten)).font(.caption).foregroundColor(NetflixTheme.secondary)
                case .downloading(let p):
                    if item.bytesExpected > 0 {
                        ProgressView(value: p).tint(accent)
                        Text("\(Int(p * 100))% · \(Self.bytes.string(fromByteCount: item.bytesWritten)) of \(Self.bytes.string(fromByteCount: item.bytesExpected))")
                            .font(.caption).foregroundColor(NetflixTheme.secondary)
                    } else {
                        HStack {
                            ProgressView().tint(accent).controlSize(.small)
                            Text("\(Self.bytes.string(fromByteCount: item.bytesWritten)) downloaded")
                                .font(.caption).foregroundColor(NetflixTheme.secondary)
                        }
                    }
                case .failed:
                    Text(item.needsRepair == true ? "File unavailable · tap to download again" :
                         (item.paused == true ? "Paused · tap to resume" : "Failed · tap to retry"))
                        .font(.caption.weight(.semibold)).foregroundColor(NetflixTheme.synopsis)
                case .none:
                    EmptyView()
                }
            }
            Spacer()
            Image(systemName: icon(item.state)).foregroundColor(.white).frame(width: 44, height: 44).accessibilityHidden(true)
        }
        .padding(.vertical, 4).contentShape(Rectangle())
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
