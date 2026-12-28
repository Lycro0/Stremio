import Foundation
import Combine
import Security
import UIKit

/// Posted by the Player (object: PresenceMeta) when playback of an item starts or the episode changes.
struct PresenceMeta {
    var showName: String
    var episodeLine: String?
    var poster: URL?
}

extension Notification.Name {
    static let oledPresenceMeta = Notification.Name("oledPresenceMeta")
}

/// Discord token persistence: Keychain first (survives app updates), UserDefaults as a fallback.
fileprivate enum PresenceTokenStore {
    struct Credentials: Codable {
        var access: String
        var refresh: String
        var kind: Int32
        var expiresAt: Int64
    }
    private static let service = "net.lycro.stremiooled.discord"
    private static let account = "oauth"
    private static let fallbackKey = "discord.credentials"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load() -> Credentials? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let value = try? JSONDecoder().decode(Credentials.self, from: data) {
            return value
        }
        if let data = UserDefaults.standard.data(forKey: fallbackKey),
           let value = try? JSONDecoder().decode(Credentials.self, from: data) {
            return value
        }
        return nil
    }

    static func save(_ value: Credentials) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var add = query
            add.merge(attributes) { _, new in new }
            _ = SecItemAdd(add as CFDictionary, nil)
        }
        // Fallback copy so a re-signed build that can't read the old Keychain item still relinks.
        UserDefaults.standard.set(data, forKey: fallbackKey)
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: fallbackKey)
    }
}

@MainActor final class DiscordPresence: ObservableObject {
    @Published private(set) var status = Int(OLEDStatus())
    private var pump: AnyCancellable?
    private var events: AnyCancellable?
    private var metaEvents: AnyCancellable?
    private var foreground: AnyCancellable?
    private var latest: (PlaybackSnapshot, Date)?
    private var meta: (PresenceMeta, Date)?
    private var sent: Activity?
    private var sentAt = Date.distantPast
    private var pendingFlush = false

    init() {
        events = NotificationCenter.default.publisher(for: .oledPlayback)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, let snapshot = note.object as? PlaybackSnapshot else { return }
                if snapshot.phase == .stopped {
                    self.latest = nil
                    // A stop racing the next item's meta must not wipe the new meta.
                    if let meta = self.meta, Date().timeIntervalSince(meta.1) > 2 { self.meta = nil }
                    if self.sent != nil { OLEDClear() }
                    self.sent = nil
                    self.pendingFlush = false
                    return
                }
                self.latest = (snapshot, Date())
                self.publish()
            }
        metaEvents = NotificationCenter.default.publisher(for: .oledPresenceMeta)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, let value = note.object as? PresenceMeta else { return }
                self.meta = (value, Date())
                self.publish()
            }
        foreground = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.resumeIfNeeded()
                self.sent = nil
                self.publish()
            }
        pump = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                OLEDRun()
                self.collectTokens()
                let current = Int(OLEDStatus())
                if current != self.status {
                    self.status = current
                    if current == 2 { self.sent = nil; self.publish() }
                    else if current != 4 { self.sent = nil }
                }
                if self.pendingFlush, Date().timeIntervalSince(self.sentAt) >= 1 { self.publish() }
            }
        resumeIfNeeded()
    }

    /// Relinks silently from the stored tokens (launch, foreground, after a dropped connection).
    private func resumeIfNeeded() {
        let current = Int(OLEDStatus())
        guard current == 0 || current == 3, state == nil, let saved = PresenceTokenStore.load() else { return }
        _ = OLEDResume(saved.access, saved.refresh, Int32(saved.kind), saved.expiresAt)
        status = Int(OLEDStatus())
    }

    private func collectTokens() {
        var access = [CChar](repeating: 0, count: 4096)
        var refresh = [CChar](repeating: 0, count: 4096)
        var kind: Int32 = 0
        var expiresAt: Int64 = 0
        guard OLEDTakeTokens(&access, &refresh, access.count, &kind, &expiresAt) == 1 else { return }
        PresenceTokenStore.save(.init(access: String(cString: access), refresh: String(cString: refresh),
                                      kind: kind, expiresAt: expiresAt))
    }

    /// Redirect registered under CFBundleURLTypes (Info.plist) and in the Discord app's OAuth2 redirects.
    static let redirect = "discord-1582453668991602903:/authorize/callback"
    private static let clientID = "1582453668991602903"
    private var state: String?

    /// Opens Discord authorization outside the app (Discord app if installed, otherwise Safari),
    /// so the user picks the account they are actually signed into there.
    func link() {
        sent = nil
        var challenge = [CChar](repeating: 0, count: 2048)
        var scopes = [CChar](repeating: 0, count: 2048)
        let ok = OLEDBeginLink(&challenge, &scopes, challenge.count)
        status = Int(OLEDStatus())
        guard ok == 1 else { return }
        let nonce = UUID().uuidString
        state = nonce
        var parts = URLComponents(string: "https://discord.com/oauth2/authorize")!
        parts.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "scope", value: String(cString: scopes)),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "code_challenge", value: String(cString: challenge)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: nonce),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        guard let url = parts.url else { fail(); return }
        UIApplication.shared.open(url) { [weak self] opened in
            if !opened { Task { @MainActor in self?.fail() } }
        }
    }

    /// Call from .onOpenURL. Returns true if the URL was the Discord OAuth2 callback.
    @discardableResult
    func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "discord-\(Self.clientID)",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return false }
        let value = { (name: String) -> String? in items.first(where: { $0.name == name })?.value }
        guard let expected = state, value("state") == expected else { return true }
        state = nil
        if let code = value("code"), !code.isEmpty {
            OLEDFinishLink(code, Self.redirect)
        } else {
            OLEDFailLink()
        }
        status = Int(OLEDStatus())
        return true
    }

    private func fail() {
        state = nil
        OLEDFailLink()
        status = Int(OLEDStatus())
    }

    func disconnect() {
        state = nil
        PresenceTokenStore.clear()
        if sent != nil { OLEDClear() }
        sent = nil
        OLEDDisconnect()
        status = Int(OLEDStatus())
    }

    private struct Activity {
        let id: String?
        let details: String
        let state: String
        let image: String
        let start: Int64
        let end: Int64
        let date: Date

        func matches(_ other: Activity) -> Bool {
            id == other.id && details == other.details && state == other.state && image == other.image
                && abs(start - other.start) < 1500 && abs(end - other.end) < 1500
                && date.timeIntervalSince(other.date) < 30
        }
    }

    /// Settings toggle; when off, playback isn't shared even while linked.
    static let sharingKey = "discordShareplayback"
    private var sharing: Bool { ViewerPrefs.current.object(forKey: Self.sharingKey) as? Bool ?? (ViewerPrefs.selectedID == Viewer.primary) }

    func sharingChanged() {
        if sharing { sent = nil; publish() }
        else { if sent != nil { OLEDClear() }; sent = nil; pendingFlush = false }
    }

    private static let largeText = "stremio"
    private static let fallbackImage = "stremio_logo"

    private static func clip(_ value: String, _ limit: Int = 128) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.utf8.count > limit { text.removeLast() }
        return text
    }

    /// Matches desktop format_discord_time: MM:SS, or HH:MM:SS past an hour.
    private static func clock(_ seconds: Double) -> String {
        let total = PlaybackTime.milliseconds(seconds) / 1000
        let h = total / 3600, m = (total / 60) % 60, s = total % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private static func speedLabel(_ rate: Double) -> String {
        String(format: "%g", rate)
    }

    /// "Chainsaw Man - The Movie: Reze Arc" with show "Chainsaw Man" -> "The Movie: Reze Arc".
    private static func dropPrefix(_ line: String, _ show: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        let showName = show.trimmingCharacters(in: .whitespaces)
        if !showName.isEmpty, text.lowercased().hasPrefix(showName.lowercased()) {
            let rest = String(text.dropFirst(showName.count))
            let trimmed = rest.trimmingCharacters(in: CharacterSet(charactersIn: " -–—:|·"))
            if !trimmed.isEmpty { text = trimmed }
        }
        return text
    }

    /// Mirrors desktop mpv_integration.rs: details = media title, state = discord_clock().
    private func publish() {
        guard sharing, status == 2 || status == 4, let (snapshot, _) = latest else { return }
        let now = Date()
        var details: String
        var episode: String?
        var image = Self.fallbackImage
        if let (info, _) = meta, !info.showName.trimmingCharacters(in: .whitespaces).isEmpty {
            // Show name on the top line, episode on the line below (Discord "state").
            details = info.showName
            if let line = info.episodeLine.map({ Self.dropPrefix($0, info.showName) }), !line.isEmpty {
                episode = line
            }
            if let poster = info.poster, poster.scheme?.lowercased() == "https",
               poster.absoluteString.utf8.count <= 256 {
                image = poster.absoluteString
            }
        } else {
            details = snapshot.mediaTitle
        }
        details = Self.clip(details)
        if details.count < 2 { details = details.isEmpty ? "Video" : "Watching " + details }

        let rate = snapshot.rate.isFinite && snapshot.rate > 0 ? Double(snapshot.rate) : 1
        let position = max(0, snapshot.position)
        // Extrapolate the snapshot to now so a late flush stays accurate.
        let age = latest.map { now.timeIntervalSince($0.1) } ?? 0
        let livePosition = snapshot.phase == .playing ? position + age * rate : position
        var start: Int64 = 0
        var end: Int64 = 0
        let state: String
        switch snapshot.phase {
        case .playing:
            let watching = rate == 1 ? "Watching" : "Watching at \(Self.speedLabel(rate))x"
            state = episode ?? watching
            let nowMS = PlaybackTime.milliseconds(now.timeIntervalSince1970)
            start = PlaybackTime.offset(-livePosition / rate, from: nowMS)
            if let duration = snapshot.duration, duration > 0 {
                end = PlaybackTime.offset(max(0, duration - livePosition) / rate, from: nowMS)
            }
        case .paused, .buffering:
            var text = "\(snapshot.phase == .paused ? "Paused" : "Buffering") at \(Self.clock(position))"
            if let duration = snapshot.duration, duration > 0 { text += " / \(Self.clock(duration))" }
            state = episode.map { "\($0) · \(snapshot.phase == .paused ? "Paused" : "Buffering")" } ?? text
        case .stopped:
            return
        }
        let activity = Activity(id: snapshot.videoID, details: details, state: Self.clip(state),
                                image: image, start: start, end: end, date: now)
        if let sent, activity.matches(sent) { pendingFlush = false; return }
        // Coalesce to at most one update per second; the pump flushes the newest state.
        guard now.timeIntervalSince(sentAt) >= 1 else { pendingFlush = true; return }
        pendingFlush = false
        sent = activity
        sentAt = now
        OLEDUpdateRich("stremio", activity.details, activity.state, activity.image, Self.largeText,
                       "", "", activity.start, activity.end)
    }
}
