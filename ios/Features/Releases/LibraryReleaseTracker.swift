import Foundation
import Combine
import CryptoKit
#if os(iOS)
import UserNotifications
#endif

struct LibraryRelease: Hashable, Identifiable {
    let show: Title
    let episodeID: String
    let name: String
    let season: Int
    let episode: Int
    let released: Date
    let thumbnail: URL?
    var id: String { "\(show.id)|\(season)|\(episode)" }
}

enum ReleaseSource {
    struct Video: Codable {
        let key: String
        let name: String
        let season: Int
        let episode: Int
        let released: Date
        let thumbnail: URL?

        func release(for show: Title) -> LibraryRelease {
            LibraryRelease(show: show, episodeID: key, name: name, season: season, episode: episode,
                           released: released, thumbnail: thumbnail)
        }
    }

    struct Record: Codable {
        let fetched: Date
        let videos: [Video]
    }

    static func series(_ rows: [API.Object]) -> [Title] {
        var seen = Set<String>()
        return rows.compactMap { row in
            guard row["temp"] as? Bool != true, row["removed"] as? Bool != true,
                  let show = Title(row), show.type == "series", !show.id.isEmpty,
                  seen.insert(show.id).inserted else { return nil }
            return show
        }
    }

    static func videos(_ meta: API.Object, show: Title, now: Date) -> [Video] {
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var seen = Set<String>()
        let earliest = now.addingTimeInterval(-91 * 86400)
        return (meta["videos"] as? [API.Object] ?? []).compactMap { item in
            guard let raw = item["released"] as? String,
                  let date = precise.date(from: raw) ?? plain.date(from: raw), date >= earliest,
                  let season = item["season"] as? Int, let number = item["episode"] as? Int,
                  season >= 0, number >= 0, seen.insert("\(season):\(number)").inserted else { return nil }
            let rawID = item["id"] as? String ?? ""
            let name = (item["title"] as? String ?? item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let image = (item["thumbnail"] as? String).flatMap { URL(string: $0) }
            let fallback = EpisodeIdentityResolver.canonicalID(parent: show.id, season: season, number: number)
            // Opaque providers may supply metadata-only releases. Use a local
            // identity for reminders, then match coordinates in Detail.
            let key = rawID.isEmpty ? (fallback ?? "release:\(show.id):\(season):\(number)") : rawID
            return Video(key: key,
                         name: name.isEmpty ? "Episode \(number)" : name, season: season,
                         episode: number, released: date, thumbnail: image?.scheme == "https" ? image : nil)
        }
    }

    static func fetch(_ show: Title, addons: [Addon], now: Date) async -> Record? {
        if DemoCatalog.enabled {
            return Record(fetched: now, videos: videos(fixture(show, now: now), show: show, now: now))
        }
        let fallback = API.cinema.appendingPathComponent("manifest.json")
        var providers = addons.filter { $0.supports("meta", "series", show.id) }.compactMap(\.manifest)
        if show.id.hasPrefix("tt"), !providers.contains(fallback) { providers.append(fallback) }
        var empty: Record?
        for manifest in providers {
            if Task.isCancelled { return nil }
            guard let meta = try? await StremioServices.client.metadata(show, manifest: manifest),
                  let items = meta.raw["videos"] as? [API.Object] else { continue }
            let dated = videos(meta.raw, show: show, now: now)
            if !dated.isEmpty { return Record(fetched: now, videos: dated) }
            if items.contains(where: { ($0["released"] as? String).flatMap(LibraryEntry.parseDate) != nil }) {
                empty = Record(fetched: now, videos: [])
            }
        }
        return empty
    }

    static func fixture(_ show: Title, now: Date) -> API.Object {
        var data = DemoCatalog.meta(show)
        let iso = ISO8601DateFormatter()
        let rows = data["videos"] as? [API.Object] ?? []
        data["videos"] = rows.enumerated().map { index, row -> API.Object in
            var copy = row
            copy["released"] = iso.string(from: now.addingTimeInterval(Double(index - 3) * 604800 + 3600))
            return copy
        }
        return data
    }

    static func split(_ all: [LibraryRelease], now: Date, days: Int, read: Set<String>,
                      watched: (LibraryRelease) -> Bool) -> (updates: [LibraryRelease], upcoming: [LibraryRelease], unread: Int) {
        let threshold = Calendar.current.date(byAdding: .day, value: -min(90, max(days, 1)), to: now) ?? now
        let airing = all.filter { $0.released >= threshold && $0.released <= now && !watched($0) }
            .sorted { $0.released == $1.released ? $0.id < $1.id : $0.released > $1.released }
        let future = all.filter { $0.released > now }
            .sorted { $0.released == $1.released ? $0.id < $1.id : $0.released < $1.released }
        return (airing, future, airing.filter { !read.contains($0.id) }.count)
    }
}

@MainActor final class LibraryReleaseTracker: ObservableObject {
    @Published private(set) var updates = [LibraryRelease]()
    @Published private(set) var upcoming = [LibraryRelease]()
    @Published private(set) var unreadCount = 0
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    @Published private(set) var remindersEnabled = false
    @Published private var muted = Set<String>()
    @Published var lookbackDays = 30 {
        didSet {
            guard !scope.isEmpty else { return }
            defaults.set(lookbackDays, forKey: scope + ".days")
            tick()
        }
    }

    private let viewer = ViewerPrefs.selectedID
    private let defaults = ViewerPrefs.current
    private var scope = ""
    private var read = Set<String>()
    private var knownWatched = Set<String>()
    private var cache = [String: ReleaseSource.Record]()
    @Published private(set) var shows = [Title]()
    private var revision = 0
    private var scheduleTask: Task<Void, Never>?
    private static let prefix = "stremio.episode."
    private var notificationPrefix: String { Self.prefix + viewer + "." + scope + "." }

    private func switchScope(_ next: String) {
        guard scope != next else { return }
        scheduleTask?.cancel()
        if !scope.isEmpty { clearRequests(allProfiles: false) }
        shows = []
        knownWatched = []
        cache = [:]
        updates = []
        upcoming = []
        unreadCount = 0
        scope = next
        read = Set(defaults.stringArray(forKey: next + ".read") ?? [])
        muted = Set(defaults.stringArray(forKey: next + ".muted") ?? [])
        remindersEnabled = !next.isEmpty && defaults.bool(forKey: next + ".enabled")
        lookbackDays = defaults.object(forKey: next + ".days") as? Int ?? 30
        if !next.isEmpty, let bytes = defaults.data(forKey: next + ".records"),
           let records = try? JSONDecoder().decode([String: ReleaseSource.Record].self, from: bytes) {
            cache = records
        }
    }

    func refresh(profile: Profile, force: Bool = false) async {
        guard viewer == ViewerPrefs.selectedID else { return }
        revision += 1
        let ticket = revision
        loading = true
        message = nil
        defer { if ticket == revision { loading = false } }
        let rows: [API.Object]
        if DemoCatalog.enabled {
            switchScope("release.demo")
            rows = DemoCatalog.library
        } else if let library = profile.viewerLibrary {
            switch library {
            case .device: switchScope("release.local")
            case .account(let token):
                let digest = SHA256.hash(data: Data(token.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
                switchScope("release." + digest)
            }
            do { rows = try await library.items() }
            catch {
                guard ticket == revision, !Task.isCancelled else { return }
                message = "Couldn’t refresh your library. Pull down to retry."
                if shows.isEmpty { shows = profile.library.filter { $0.type == "series" } }
                tick()
                return
            }
        } else {
            switchScope("")
            clearRequests(allProfiles: true)
            message = "Sign in or use a device-only profile to follow series."
            return
        }
        guard ticket == revision, !Task.isCancelled, viewer == ViewerPrefs.selectedID else { return }
        shows = ReleaseSource.series(rows)
        let ids = Set(shows.map(\.id))
        cache = cache.filter { ids.contains($0.key) }
        knownWatched = Set(rows.compactMap { row -> String? in
            guard let state = row["state"] as? API.Object,
                  (state["flaggedWatched"] as? NSNumber)?.intValue ?? 0 > 0 else { return nil }
            return state["video_id"] as? String
        })
        tick()
        let now = Date()
        let pending = shows.filter { show in
            force || now.timeIntervalSince(cache[show.id]?.fetched ?? .distantPast) > 6 * 3600
        }
        let addons = profile.installed
        var failures = 0
        var completed = 0
        await withTaskGroup(of: (String, ReleaseSource.Record?).self) { group in
            var iterator = pending.makeIterator()
            for _ in 0..<4 {
                guard let show = iterator.next() else { break }
                group.addTask { (show.id, await ReleaseSource.fetch(show, addons: addons, now: now)) }
            }
            for await (key, result) in group {
                guard ticket == revision, !Task.isCancelled, viewer == ViewerPrefs.selectedID else {
                    group.cancelAll()
                    return
                }
                if let result { cache[key] = result }
                else { failures += 1 }
                completed += 1
                if completed == 1 || completed.isMultiple(of: 8) { tick() }
                if let show = iterator.next() {
                    group.addTask { (show.id, await ReleaseSource.fetch(show, addons: addons, now: now)) }
                }
            }
        }
        guard ticket == revision, !Task.isCancelled, viewer == ViewerPrefs.selectedID else { return }
        if failures > 0 { message = "Some series have no available air dates. Pull down to retry." }
        if let data = try? JSONEncoder().encode(cache), data.count < 700_000 {
            defaults.set(data, forKey: scope + ".records")
        } else { defaults.removeObject(forKey: scope + ".records") }
        tick()
        reconcile()
    }

    func tick() {
        let now = Date()
        let all = shows.flatMap { show in (cache[show.id]?.videos ?? []).map { $0.release(for: show) } }
        let result = ReleaseSource.split(all, now: now, days: lookbackDays, read: read) { release in
            if let local = defaults.object(forKey: "watched." + release.episodeID) as? Bool { return local }
            return knownWatched.contains(release.episodeID)
        }
        if updates != result.updates { updates = result.updates }
        if unreadCount != result.unread { unreadCount = result.unread }
        if upcoming != result.upcoming {
            upcoming = result.upcoming
            if !loading { reconcile() }
        }
    }

    func markRead() {
        guard unreadCount > 0, !scope.isEmpty else { return }
        read.formUnion(updates.map(\.id))
        defaults.set(Array(read), forKey: scope + ".read")
        unreadCount = 0
    }

    func markWatched(_ item: LibraryRelease) {
        guard updates.contains(item) else { return }
        defaults.set(true, forKey: "watched." + item.episodeID)
        defaults.removeObject(forKey: "resume." + item.episodeID)
        tick()
    }

    func isMuted(_ showID: String) -> Bool { muted.contains(showID) }

    func toggleMute(_ showID: String) {
        guard !scope.isEmpty else { return }
        if muted.contains(showID) { muted.remove(showID) } else { muted.insert(showID) }
        defaults.set(Array(muted), forKey: scope + ".muted")
        reconcile()
    }

    func setReminders(_ enabled: Bool) async {
        guard !scope.isEmpty else { return }
        #if os(iOS)
        if enabled {
            let original = scope
            let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            guard original == scope, viewer == ViewerPrefs.selectedID else { return }
            guard allowed == true else {
                message = "Allow notifications for stremio in iPhone Settings to receive reminders."
                remindersEnabled = false
                defaults.set(false, forKey: scope + ".enabled")
                reconcile()
                return
            }
        }
        remindersEnabled = enabled
        defaults.set(enabled, forKey: scope + ".enabled")
        reconcile()
        #endif
    }

    func deactivate() {
        // Presenting a full-screen player can hide the shell too.
        guard viewer != ViewerPrefs.selectedID else { return }
        revision += 1
        scheduleTask?.cancel()
        clearRequests(allProfiles: false)
    }

    private func clearRequests(allProfiles: Bool) {
        #if os(iOS)
        let target = allProfiles ? Self.prefix : notificationPrefix
        let center = UNUserNotificationCenter.current()
        Task {
            let requests = await center.pendingNotificationRequests()
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(target) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
        #endif
    }

    private func reconcile() {
        #if os(iOS)
        scheduleTask?.cancel()
        let center = UNUserNotificationCenter.current()
        let prefix = notificationPrefix
        let wanted = remindersEnabled ? Array(upcoming.lazy.filter { !self.isMuted($0.show.id) }.prefix(48)) : []
        scheduleTask = Task {
            let pending = await center.pendingNotificationRequests()
            guard !Task.isCancelled, viewer == ViewerPrefs.selectedID else { return }
            let ids = pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            for item in wanted {
                guard !Task.isCancelled, viewer == ViewerPrefs.selectedID else { return }
                let content = UNMutableNotificationContent()
                content.title = item.show.name
                content.body = "S\(item.season) E\(item.episode) · \(item.name)"
                content.sound = .default
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                let date = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .timeZone], from: item.released)
                let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
                let request = UNNotificationRequest(identifier: prefix + item.id, content: content, trigger: trigger)
                do { try await center.add(request) }
                catch { message = "Some reminders could not be scheduled."; return }
                if Task.isCancelled { center.removePendingNotificationRequests(withIdentifiers: [request.identifier]); return }
            }
        }
        #endif
    }
}
