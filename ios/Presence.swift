import Foundation
import Combine
import UIKit

@MainActor final class DiscordPresence: ObservableObject {
    @Published private(set) var status = Int(OLEDStatus())
    private var pump: AnyCancellable?
    private var events: AnyCancellable?
    private var latest: (PlaybackSnapshot, Date)?
    private var sent: Activity?

    init() {
        events = NotificationCenter.default.publisher(for: .oledPlayback)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, let snapshot = note.object as? PlaybackSnapshot else { return }
                if snapshot.phase == .stopped {
                    self.latest = nil
                    if self.sent != nil { OLEDClear() }
                    self.sent = nil
                    return
                }
                self.latest = (snapshot, Date())
                self.publish()
            }
        pump = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                OLEDRun()
                let current = Int(OLEDStatus())
                if current != self.status {
                    self.status = current
                    if current == 2 { self.publish() }
                    else if current != 4 { self.sent = nil }
                }
            }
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
        if sent != nil { OLEDClear() }
        sent = nil
        OLEDDisconnect()
        status = Int(OLEDStatus())
    }

    private struct Activity {
        let id: String?
        let title: String
        let state: String
        let start: Int64
        let end: Int64
        let date: Date

        func matches(_ other: Activity) -> Bool {
            id == other.id && title == other.title && state == other.state
                && abs(start - other.start) < 750 && abs(end - other.end) < 750
                && date.timeIntervalSince(other.date) < 30
        }
    }

    /// Settings toggle; when off, playback isn't shared even while linked.
    static let sharingKey = "discordShareplayback"
    private var sharing: Bool { UserDefaults.standard.object(forKey: Self.sharingKey) as? Bool ?? true }

    func sharingChanged() {
        if sharing { sent = nil; publish() }
        else { if sent != nil { OLEDClear() }; sent = nil }
    }

    private func publish() {
        guard sharing, status == 2 || status == 4, let (snapshot, date) = latest else { return }
        var title = snapshot.mediaTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        while title.utf8.count > 128 { title.removeLast() }
        if title.count < 2 { title = title.isEmpty ? "Video" : "Watching " + title }
        let rate = Double(snapshot.rate)
        let position = max(0, snapshot.position)
        let seconds = Int(position)
        let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
        var start: Int64 = 0
        var end: Int64 = 0
        let state: String
        switch snapshot.phase {
        case .playing where rate > 0:
            state = rate == 1 ? "Watching" : "Watching at \(snapshot.rate)×"
            start = Int64((date.timeIntervalSince1970 - position / rate) * 1000)
            if let duration = snapshot.duration, duration > position {
                end = start + Int64(duration / rate * 1000)
            }
        case .buffering:
            state = "Buffering at \(time)"
        case .paused, .playing:
            state = "Paused at \(time)"
        case .stopped:
            return
        }
        let activity = Activity(id: snapshot.videoID, title: title, state: state,
                                start: start, end: end, date: date)
        if let sent, activity.matches(sent) { return }
        sent = activity
        OLEDUpdate(title, state, start, end)
    }
}
