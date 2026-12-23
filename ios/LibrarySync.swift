import Foundation
import CryptoKit

struct LibraryMutation: Codable {
    enum Action: Codable {
        case progress(String, Int64, Int64, Int64, Bool)
        case membership(Bool)
        case watched(Bool)
        case dismissResume
    }
    var uuid = UUID()
    let id: String
    let name: String
    let type: String
    let action: Action
    var date = Date()
    var before: Data?
    var after: Data?

    init(id: String, name: String, type: String, action: Action) {
        self.id = id
        self.name = name
        self.type = type
        self.action = action
    }

    func applying(to original: API.Object?) throws -> API.Object {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = format.string(from: date)
        var item = original ?? ["_id":id,"name":name,"type":type,"poster":NSNull(),
            "posterShape":"poster","removed":true,"temp":true,"_ctime":stamp,"behaviorHints":API.Object()]
        if let original {
            guard (original["_id"] ?? original["id"]) as? String == id,
                  original["type"] as? String == type, original["name"] is String,
                  original["state"] is API.Object else { throw URLError(.cannotParseResponse) }
        }
        var state = item["state"] as? API.Object ?? ["lastWatched":NSNull(),"timeWatched":0,
            "overallTimeWatched":0,"timeOffset":0,"duration":0,"timesWatched":0,
            "flaggedWatched":0,"watched":NSNull(),"noNotif":false]
        let bits = WatchedBitfield(state)
        func number(_ key: String) -> Int64 { (state[key] as? NSNumber)?.int64Value ?? 0 }
        switch action {
        case .membership(let add):
            if !add && original == nil { throw URLError(.resourceUnavailable) }
            item["removed"] = !add
            item["temp"] = false
        case .dismissResume:
            guard original != nil else { throw URLError(.resourceUnavailable) }
            state["timeOffset"] = 0
            if type == "series" { state["video_id"] = NSNull() }
        case .watched(let value):
            guard original != nil else { throw URLError(.resourceUnavailable) }
            state["flaggedWatched"] = value ? 1 : 0
            state["timesWatched"] = value ? max(1,number("timesWatched")) : 0
            if value { state["timeOffset"] = 0 }
        case let .progress(video, position, duration, delta, flag):
            if let last = (state["lastWatched"] as? String).flatMap(LibraryEntry.parseDate), last > date { return item }
            if state["video_id"] as? String != video {
                state["timeWatched"] = 0
                state["flaggedWatched"] = 0
            }
            state["video_id"] = video
            state["lastWatched"] = stamp
            state["timeOffset"] = position
            state["duration"] = duration
            for field in ["timeWatched","overallTimeWatched"] {
                let sum = number(field).addingReportingOverflow(delta)
                guard !sum.overflow else { throw URLError(.cannotParseResponse) }
                state[field] = sum.partialValue
            }
            if flag {
                state["flaggedWatched"] = 1
                state["timesWatched"] = min(number("timesWatched"),Int64.max - 1) + 1
            }
        }
        guard bits.matches(state) else { throw URLError(.cannotParseResponse) }
        item["state"] = state
        item["_mtime"] = stamp
        return item
    }
}

// No decoding, resizing or re-anchoring without authoritative provider ordering.
struct WatchedBitfield {
    private let bytes: Data?
    init(_ state: API.Object) { bytes = (state["watched"] as? String).map { Data($0.utf8) } }
    func matches(_ state: API.Object) -> Bool { bytes == WatchedBitfield(state).bytes }
}

struct PendingMutationStore {
    let root: URL
    func url(_ key: String) -> URL { root.appendingPathComponent(key + ".json") }
    func read(_ key: String) throws -> [LibraryMutation] {
        guard FileManager.default.fileExists(atPath: url(key).path) else { return [] }
        return try JSONDecoder().decode([LibraryMutation].self, from: Data(contentsOf: url(key)))
    }
    func write(_ items: [LibraryMutation], _ key: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: url(key), options: .atomic)
    }
}

struct LibraryTransport {
    let scope: String
    let read: (String) async throws -> [API.Object]
    let write: (API.Object) async throws -> Void
}

struct RetryDelay: Error {
    let seconds: Double
    init(_ header: String?) {
        let format = DateFormatter()
        format.locale = Locale(identifier:"en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let value = header ?? ""
        seconds = max(0, Double(value) ?? format.date(from:value)?.timeIntervalSinceNow ?? 0)
    }
}

actor LibrarySyncActor {
    static let shared = LibrarySyncActor(store: PendingMutationStore(root:
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("LibraryOutbox")))
    private let store: PendingMutationStore
    private var running = Set<String>()
    private var retrying = Set<String>()
    private var suspended = Set<String>()
    private var attempts = [String:Int]()
    init(store: PendingMutationStore) { self.store = store }

    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func fingerprint(_ item: API.Object?) throws -> Data {
        var fields = API.Object()
        for key in ["state","removed","temp"] { fields[key] = item?[key] }
        return Data(SHA256.hash(data: try JSONSerialization.data(withJSONObject: fields, options:.sortedKeys)))
    }

    func submit(_ mutation: LibraryMutation, via io: LibraryTransport) async throws {
        let key = io.scope + "-" + Self.digest(mutation.id)
        var pending = try store.read(key)
        pending.append(mutation)
        try store.write(pending,key)
        while running.contains(key) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await drain(key,io)
    }

    func resume(_ io: LibraryTransport) async {
        suspended.remove(io.scope)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []
        for name in names where name.hasPrefix(io.scope + "-") && name.hasSuffix(".json") {
            try? await drain(String(name.dropLast(5)),io)
        }
    }

    func suspend(_ scope: String) { suspended.insert(scope) }

    private func drain(_ key: String, _ io: LibraryTransport) async throws {
        guard !running.contains(key), !suspended.contains(io.scope) else { return }
        guard !retrying.contains(key) else { throw URLError(.resourceUnavailable) }
        running.insert(key)
        defer { running.remove(key) }
        do {
            while var head = try store.read(key).first {
                let rows = try await io.read(head.id)
                guard rows.count <= 1, !suspended.contains(io.scope) else { throw URLError(.badServerResponse) }
                let current = try Self.fingerprint(rows.first)
                if current != head.after {
                    // A different writer changed the same item after an uncertain PUT. Never replay blindly.
                    guard head.before == nil || current == head.before else { throw URLError(.cannotWriteToFile) }
                    let updated = try head.applying(to: rows.first)
                    head.before = current
                    head.after = try Self.fingerprint(updated)
                    var queue = try store.read(key)
                    guard queue.first?.uuid == head.uuid else { throw URLError(.cannotWriteToFile) }
                    queue[0] = head
                    try store.write(queue,key)
                    if head.after != current { try await io.write(updated) }
                }
                var queue = try store.read(key)
                guard queue.first?.uuid == head.uuid else { throw URLError(.cannotWriteToFile) }
                queue.removeFirst()
                try store.write(queue,key)
                attempts[key] = nil
            }
        } catch {
            let delays = [2.0,5,15,30,60]
            let index = attempts[key,default:0]
            if index < delays.count && !suspended.contains(io.scope) &&
                (error as? API.ServerError)?.isInvalidSession != true {
                attempts[key] = index + 1
                retrying.insert(key)
                let wait = max(delays[index],(error as? RetryDelay)?.seconds ?? 0)
                Task {
                    try? await Task.sleep(nanoseconds: UInt64(min(wait,86400)*1e9))
                    retrying.remove(key)
                    try? await drain(key,io)
                }
            }
            throw error
        }
    }
}

extension ViewerLibrary {
    @MainActor func transport() -> LibraryTransport {
        let scope: String
        switch self {
        case .account(let token): scope = LibrarySyncActor.digest(token)
        case .device(let store):
            let key = "deviceMutationScope"
            let value = store.mirror.data(key) ?? Data(UUID().uuidString.utf8)
            store.mirror.set(value,key)
            scope = LibrarySyncActor.digest(value.base64EncodedString())
        }
        return LibraryTransport(scope:scope,read:{ try await self.items(id:$0) },
                                write:{ try await self.put($0) })
    }
    func mutate(_ mutation: LibraryMutation) async throws {
        let io = await transport()
        try await LibrarySyncActor.shared.submit(mutation,via:io)
    }
}
