import Foundation
import Combine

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

    func link() {
        sent = nil
        OLEDLink()
        status = Int(OLEDStatus())
        publish()
    }

    func disconnect() {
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

    private func publish() {
        guard status == 2 || status == 4, let (snapshot, date) = latest else { return }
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
