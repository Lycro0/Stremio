import SwiftUI

private let extrasAccent = Color(red: 0.98, green: 0.16, blue: 0.24)

// MARK: - Up Next

struct UpNextCard: View {
    let title: String
    let subtitle: String?
    let thumbnail: URL?
    let countdown: Int
    let onPlay: () -> Void
    let onCancel: () -> Void

    @State private var remaining: Int
    @State private var fired = false
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(title: String, subtitle: String?, thumbnail: URL?, countdown: Int,
         onPlay: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.thumbnail = thumbnail
        self.countdown = max(1, countdown)
        self.onPlay = onPlay
        self.onCancel = onCancel
        _remaining = State(initialValue: max(1, countdown))
    }

    private var progress: CGFloat { CGFloat(countdown - remaining) / CGFloat(countdown) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                AsyncImage(url: thumbnail) { img in
                    img.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.white.opacity(0.08)
                }
                .frame(width: 120, height: 68)
                .clipped()
                .cornerRadius(6)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("UP NEXT").font(.caption2.weight(.bold)).foregroundColor(extrasAccent)
                Text(title).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(2)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                }
                HStack(spacing: 10) {
                    Button(action: play) {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.5)
                                Circle().trim(from: 0, to: progress)
                                    .stroke(extrasAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .animation(.linear(duration: 1), value: remaining)
                                Text("\(remaining)").font(.caption2.monospacedDigit().weight(.bold))
                            }
                            .frame(width: 24, height: 24)
                            Text("Play")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(extrasAccent.opacity(0.25)))
                    }
                    Button("Cancel") { fired = true; onCancel() }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white.opacity(0.7))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12)))
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(20)
        .onReceive(ticker) { _ in
            guard !fired else { return }
            if remaining > 1 { remaining -= 1 } else { play() }
        }
    }

    private func play() {
        guard !fired else { return }
        fired = true
        remaining = 0
        onPlay()
    }
}

// MARK: - Sleep timer

@MainActor
final class SleepTimer: ObservableObject {
    enum Option: Hashable, CaseIterable, Identifiable {
        case off, minutes15, minutes30, minutes45, minutes60, endOfEpisode
        var id: Self { self }
        var label: String {
            switch self {
            case .off: return "Off"
            case .minutes15: return "15 minutes"
            case .minutes30: return "30 minutes"
            case .minutes45: return "45 minutes"
            case .minutes60: return "60 minutes"
            case .endOfEpisode: return "End of episode"
            }
        }
        var duration: TimeInterval? {
            switch self {
            case .minutes15: return 15 * 60
            case .minutes30: return 30 * 60
            case .minutes45: return 45 * 60
            case .minutes60: return 60 * 60
            default: return nil
            }
        }
    }

    @Published private(set) var option: Option = .off
    /// Seconds left for timed options; nil when off or end-of-episode.
    @Published var remaining: TimeInterval?
    var onFire: (() -> Void)?

    private var timer: Timer?
    private var deadline: Date?

    var isEndOfEpisode: Bool { option == .endOfEpisode }

    func set(_ option: Option) {
        timer?.invalidate(); timer = nil; deadline = nil; remaining = nil
        self.option = option
        guard let d = option.duration else { return }
        deadline = Date().addingTimeInterval(d)
        remaining = d
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    /// Call from the player when playback reaches the end of the current item.
    func episodeEnded() {
        guard option == .endOfEpisode else { return }
        fire()
    }

    private func tick() {
        guard let deadline else { return }
        let left = deadline.timeIntervalSinceNow
        if left <= 0 { fire() } else { remaining = left }
    }

    private func fire() {
        set(.off)
        onFire?()
    }
}

struct SleepTimerMenu: View {
    @ObservedObject var timer: SleepTimer
    init(timer: SleepTimer) { self.timer = timer }

    var body: some View {
        Menu {
            ForEach(SleepTimer.Option.allCases) { opt in
                Button { timer.set(opt) } label: {
                    if opt == timer.option { Label(opt.label, systemImage: "checkmark") } else { Text(opt.label) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: timer.option == .off ? "moon" : "moon.fill")
                if let r = timer.remaining {
                    Text(String(format: "%d:%02d", Int(r) / 60, Int(r) % 60)).font(.caption.monospacedDigit())
                } else if timer.isEndOfEpisode {
                    Text("End").font(.caption)
                }
            }
            .foregroundColor(timer.option == .off ? .white : extrasAccent)
        }
    }
}

// MARK: - Stats overlay

struct StatsOverlay: View {
    let lines: [String]
    init(lines: [String]) { self.lines = lines }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundColor(.white.opacity(0.9))
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.6)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .allowsHitTesting(false)
    }
}

// MARK: - Toast

struct PlayerToast: View {
    let text: String
    init(text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.75)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12)))
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .allowsHitTesting(false)
    }
}

// MARK: - Controls lock

struct ControlsLockButton: View {
    @Binding var locked: Bool
    init(locked: Binding<Bool>) { _locked = locked }

    var body: some View {
        Button { withAnimation { locked.toggle() } } label: {
            Image(systemName: locked ? "lock.fill" : "lock.open")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(locked ? extrasAccent : .white)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(locked ? "Unlock controls" : "Lock controls")
    }
}

struct LockedOverlay: View {
    let onUnlock: () -> Void
    @State private var showHint = false
    @State private var pressing = false

    init(onUnlock: @escaping () -> Void) { self.onUnlock = onUnlock }

    var body: some View {
        ZStack {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { flashHint() }
            if showHint {
                VStack(spacing: 8) {
                    ZStack {
                        Circle().fill(Color.black.opacity(0.7)).frame(width: 64, height: 64)
                        Circle().trim(from: 0, to: pressing ? 1 : 0)
                            .stroke(extrasAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 64, height: 64)
                            .animation(pressing ? .linear(duration: 1) : .easeOut(duration: 0.2), value: pressing)
                        Image(systemName: "lock.fill").font(.title2).foregroundColor(.white)
                    }
                    .onLongPressGesture(minimumDuration: 1, pressing: { p in
                        pressing = p
                        if p { showHint = true }
                    }, perform: {
                        pressing = false
                        showHint = false
                        onUnlock()
                    })
                    Text("Hold to unlock").font(.caption).foregroundColor(.white.opacity(0.8))
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
    }

    private func flashHint() {
        withAnimation { showHint = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if !pressing { withAnimation { showHint = false } }
        }
    }
}
