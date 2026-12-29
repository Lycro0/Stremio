import Foundation

@main
struct DownloadSafetyTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStorage(root: root)
        _ = try store.restore()
        let url = URL(string: "https://example.invalid/movie")!
        func file(_ tag: UInt8) throws -> URL {
            var data = Data([0x1a, 0x45, 0xdf, 0xa3])
            data.append(Data(repeating: tag, count: 508))
            let path = root.appendingPathComponent(UUID().uuidString)
            try data.write(to: path)
            return path
        }
        var records = ["a:b", "a_b", "a/b"].enumerated().map { n, key in
            DownloadRecord(id: key, downloadID: UUID(), title: "Duplicated", poster: nil,
                           remote: url, taskID: n)
        }
        for i in records.indices {
            let staged = try store.stage(file(UInt8(i)), uuid: records[i].downloadID!,
                                         status: 200, mime: nil, expected: 512)
            records = try store.commit(staged, taskID: i, rows: records)
        }
        let urls = records.compactMap { store.local($0) }
        precondition(Set(urls).count == 3)
        for (i, path) in urls.enumerated() {
            let data = try Data(contentsOf: path)
            precondition(data.last == UInt8(i))
        }
        print("DL-01 PASS")

        let original = try Data(contentsOf: urls[0])
        let incoming = try store.stage(file(8), uuid: UUID(), status: 200, mime: nil, expected: 512)
        var candidate = records
        candidate[0].taskID = 10
        candidate[0].downloadID = incoming.uuid
        candidate[0].finished = false
        // Inject a filesystem failure while opening the new destination.
        try Data([0]).write(to: root.appendingPathComponent("Media/" + incoming.uuid.uuidString))
        let result = try? store.commit(incoming, taskID: 10, rows: candidate)
        let after = try Data(contentsOf: urls[0])
        precondition(result == nil && after == original)
        print("DL-02 PASS")

        let bad = root.appendingPathComponent("error")
        try Data(repeating: 0x3c, count: 1024).write(to: bad)
        let html = try? store.stage(bad, uuid: UUID(), status: 200, mime: "text/html", expected: 1024)
        let disguised = try? store.stage(bad, uuid: UUID(), status: 200, mime: "video/mp4", expected: 1024)
        let status = try? store.stage(file(5), uuid: UUID(), status: 403, mime: nil, expected: 512)
        precondition(html == nil && disguised == nil && status == nil)
        print("DL-03 PASS")

        let old = try store.stage(file(7), uuid: UUID(), status: 200, mime: nil, expected: 512)
        var cancelled = records
        cancelled[0].finished = false
        cancelled[0].downloadID = old.uuid
        cancelled[0].taskID = nil
        let stale = try? store.commit(old, taskID: 9, rows: cancelled)
        let restored = try store.restore()
        precondition(stale == nil && restored == records)
        print("DL-04 PASS")

        records.append(DownloadRecord(id: "live", downloadID: UUID(), title: "Pending", poster: nil,
                                      remote: url, taskID: 20))
        try store.save(records)
        let restarted = try DownloadStorage(root: root).restore()
        precondition(restarted == records && restarted.last?.taskID == 20)
        let legacy = DownloadStorage(root: root.appendingPathComponent("legacy"))
        _ = try legacy.restore()
        let name = "movie.mkv"
        let source = legacy.root.appendingPathComponent(name)
        try original.write(to: source)
        let row = DownloadRecord(id: "old", title: "Legacy", poster: nil, remote: url,
                                 fileName: name, finished: true)
        try JSONEncoder().encode([row]).write(to: legacy.root.appendingPathComponent("downloads.json"))
        let migrated = try legacy.restore()
        let legacyData = try Data(contentsOf: source)
        precondition(legacyData == original && legacy.local(migrated[0]) != nil)
        print("DL-05 PASS")

        let migratedAgain = try legacy.restore()
        precondition(migratedAgain == migrated && migrated[0].visible(to: "viewer2"))
        precondition(DownloadStorage.completedBytes(migrated) == 512)
        print("DL-06 PASS")

        var owners = ["viewer1", "viewer2"].map { viewer in
            DownloadRecord(id: "same-id", downloadID: UUID(), title: "Same movie",
                           poster: nil, remote: url, viewerID: viewer)
        }
        for i in owners.indices {
            owners[i].taskID = i + 1
            let transfer = try store.stage(file(UInt8(i)), uuid: owners[i].downloadID!,
                                           status: 200, mime: "video/x-matroska", expected: -1)
            owners = try store.commit(transfer, taskID: i + 1, rows: owners)
        }
        let personal = try store.restore()
        precondition(personal.count == 2)
        precondition(personal.filter { $0.visible(to: "viewer1") } == [personal[0]])
        precondition(personal.filter { $0.visible(to: "viewer2") } == [personal[1]])
        precondition(personal.allSatisfy { !$0.visible(to: "viewer3") })
        precondition(DownloadStorage.completedBytes(personal) == 1024)
        precondition(store.local(personal[0]) != store.local(personal[1]))
        try FileManager.default.removeItem(at: store.local(personal[0])!)
        let recovered = try store.restore()
        precondition(recovered[0].needsRepair == true && recovered[1].finished)
        precondition(DownloadStorage.completedBytes(recovered) == 512)
        print("DL-07 PASS")

        owners[0].viewerID = "viewer2"
        try store.save(owners)
        precondition((try? store.restore()) == nil)
        owners[0].viewerID = nil
        try store.save(owners)
        precondition((try? store.restore()) == nil)
        owners[0].bytesWritten = .max
        precondition(DownloadStorage.completedBytes(owners) == Int64.max)
        owners[0].bytesWritten = -10
        precondition(owners[0].progress == 0)
        print("DL-08 PASS")
    }
}
