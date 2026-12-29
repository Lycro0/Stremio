import SwiftUI
import UIKit
import MediaPlayer
import AVFoundation

// MARK: - Hidden system volume control

/// Holds a reference to the UISlider inside a hidden MPVolumeView so we can drive system volume.
final class SystemVolumeController: ObservableObject {
    weak var slider: UISlider?

    var value: Float {
        if let s = slider { return s.value }
        return AVAudioSessionVolume.current
    }

    func set(_ v: Float) {
        let clamped = min(max(v, 0), 1)
        guard let s = slider else { return }
        s.setValue(clamped, animated: false)
        s.sendActions(for: .valueChanged)
    }
}

private enum AVAudioSessionVolume {
    static var current: Float { AVAudioSession.sharedInstance().outputVolume }
}

private struct HiddenVolumeView: UIViewRepresentable {
    let controller: SystemVolumeController

    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        v.alpha = 0.0001
        v.isUserInteractionEnabled = false
        DispatchQueue.main.async {
            controller.slider = v.subviews.compactMap { $0 as? UISlider }.first
        }
        return v
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if controller.slider == nil {
            controller.slider = uiView.subviews.compactMap { $0 as? UISlider }.first
        }
    }
}

// MARK: - Gesture layer

/// Infuse-style transparent gesture layer. Place it above the video and below the controls overlay.
struct PlayerGestureLayer: View {
    let enabled: Bool
    let position: Double
    let duration: Double
    let onSeek: (Double) -> Void
    let onSkip: (Double) -> Void
    let onToggleControls: () -> Void
    let onToggleFill: () -> Void
    /// Centre double-tap play/pause. nil keeps the old behaviour (centre double-tap = fill/fit).
    let onTogglePlay: (() -> Void)?
    /// Press-and-hold speed: called with the hold rate on press, nil on release.
    let onHoldSpeed: (Float?) -> Void

    init(enabled: Bool,
         position: Double,
         duration: Double,
         onSeek: @escaping (Double) -> Void,
         onSkip: @escaping (Double) -> Void,
         onToggleControls: @escaping () -> Void,
         onToggleFill: @escaping () -> Void,
         onTogglePlay: (() -> Void)? = nil,
         onHoldSpeed: @escaping (Float?) -> Void = { _ in }) {
        self.enabled = enabled
        self.position = position
        self.duration = duration
        self.onSeek = onSeek
        self.onSkip = onSkip
        self.onToggleControls = onToggleControls
        self.onToggleFill = onToggleFill
        self.onTogglePlay = onTogglePlay
        self.onHoldSpeed = onHoldSpeed
    }

    @AppStorage("player.doubleTapCenter") private var doubleTapCenter = "playPause"
    @AppStorage("player.holdSpeed") private var holdSpeed = 2.0
    @GestureState private var holding = false
    @GestureState private var dragging = false
    @GestureState private var pinching = false
    @State private var rateApplied = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum PanMode { case undecided, ignored, scrub, brightness, volume }
    private enum Side { case left, right }

    @StateObject private var volume = SystemVolumeController()

    // Pan state
    @State private var panMode: PanMode = .undecided
    @State private var scrubStart: Double = 0
    @State private var scrubTarget: Double = 0
    @State private var levelStart: CGFloat = 0
    @State private var level: CGFloat = 0
    @State private var hudVisible = false
    @State private var hudHideWork: DispatchWorkItem?

    // Double-tap skip state
    @State private var skipSide: Side?
    @State private var skipTotal: Double = 0
    @State private var skipToken = 0
    @State private var rippleSide: Side?
    @State private var rippleLocation: CGPoint = .zero
    @State private var rippleScale: CGFloat = 0.2
    @State private var rippleOpacity: Double = 0

    // Pinch state
    @State private var pinchFired = false

    private let edgeInset: CGFloat = 20
    private let skipStep: Double = 10

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Color.clear
                    .contentShape(Rectangle())

                HiddenVolumeView(controller: volume)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)

                rippleView(size: size)
                skipBubble(size: size)
                scrubPill
                levelHUD
                holdPill
            }
            .frame(width: size.width, height: size.height)
            .onTapGesture(count: 2, coordinateSpace: .local) { loc in
                guard enabled else { return }
                handleDoubleTap(at: loc, size: size)
            }
            .onTapGesture(count: 1) {
                guard enabled else { return }
                onToggleControls()
            }
            .simultaneousGesture(dragGesture(size: size))
            .simultaneousGesture(pinchGesture)
            .simultaneousGesture(holdGesture)
        }
        .allowsHitTesting(enabled)
        .onChange(of: enabled) { if !$0 { cancelGestures() } }
        .onChange(of: phase) { if $0 != .active { cancelGestures() } }
        .onChange(of: holding) { active in
            if active, enabled, phase == .active {
                rateApplied = true
                onHoldSpeed(Float(holdSpeed))
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } else { endHold() }
        }
        .onChange(of: dragging) { active in
            if !active, panMode != .undecided { panMode = .undecided; scheduleHUDHide() }
        }
        .onChange(of: pinching) { if !$0 { pinchFired = false } }
        .onDisappear { cancelGestures() }
    }

    // MARK: Press and hold speed

    private var holdGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.5, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .updating($holding) { value, active, _ in
                guard enabled, holdSpeed.isFinite, (0.1...8).contains(holdSpeed),
                      panMode == .undecided, !pinching else { return }
                if case .second(true, _) = value { active = true }
            }
    }

    private func endHold() {
        guard rateApplied else { return }
        rateApplied = false
        onHoldSpeed(nil)
    }

    private func cancelGestures() {
        endHold()
        panMode = .undecided
        pinchFired = false
        hudHideWork?.cancel()
        hudVisible = false
    }

    @ViewBuilder
    private var holdPill: some View {
        if holding {
            Text(String(format: "%gx \u{25B6}\u{25B6}", holdSpeed))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.black.opacity(0.6)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 24)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    // MARK: Double tap

    private func handleDoubleTap(at loc: CGPoint, size: CGSize) {
        let third = size.width / 3
        let side: Side
        if loc.x < third { side = .left }
        else if loc.x > third * 2 { side = .right }
        else {
            // Centre double-tap: play/pause by default, or fill/fit per Settings.
            if doubleTapCenter == "fill" || onTogglePlay == nil { onToggleFill() } else { onTogglePlay?() }
            return
        }

        let delta = side == .left ? -skipStep : skipStep
        if skipSide == side { skipTotal += delta } else { skipSide = side; skipTotal = delta }
        onSkip(delta)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        rippleSide = reduceMotion ? nil : side
        rippleLocation = loc
        rippleScale = 0.2
        rippleOpacity = 0.35
        withAnimation(.easeOut(duration: 0.5)) {
            rippleScale = 1.0
            rippleOpacity = 0
        }

        skipToken += 1
        let token = skipToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if token == skipToken {
                withAnimation(.easeOut(duration: 0.2)) { skipSide = nil }
                skipTotal = 0
            }
        }
    }

    @ViewBuilder
    private func rippleView(size: CGSize) -> some View {
        if let side = rippleSide {
            let d = max(size.width, size.height) * 0.6
            let third = size.width / 3
            Circle()
                .fill(Color.white)
                .frame(width: d, height: d)
                .scaleEffect(rippleScale)
                .opacity(rippleOpacity)
                .position(rippleLocation)
                .frame(width: size.width, height: size.height)
                .mask(
                    Rectangle()
                        .frame(width: third, height: size.height)
                        .position(x: side == .left ? third / 2 : size.width - third / 2,
                                  y: size.height / 2)
                )
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func skipBubble(size: CGSize) -> some View {
        if let side = skipSide {
            HStack(spacing: 6) {
                Image(systemName: side == .left ? "gobackward" : "goforward")
                Text(signedSeconds(skipTotal))
                    .monospacedDigit()
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: side == .left ? .leading : .trailing)
            .padding(.horizontal, size.width / 12)
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }

    // MARK: Pan

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { v in
                guard enabled, !holding, !pinching else { return }
                if panMode == .undecided {
                    let s = v.startLocation
                    if s.x < edgeInset || s.x > size.width - edgeInset ||
                        s.y < edgeInset || s.y > size.height - edgeInset {
                        panMode = .ignored
                        return
                    }
                    let t = v.translation
                    if abs(t.width) > abs(t.height) {
                        guard duration > 0 else { panMode = .ignored; return }
                        panMode = .scrub
                        scrubStart = position
                        scrubTarget = position
                    } else if s.x < size.width / 2 {
                        panMode = .brightness
                        levelStart = UIScreen.main.brightness
                        level = levelStart
                    } else {
                        panMode = .volume
                        levelStart = CGFloat(volume.value)
                        level = levelStart
                    }
                    lastMode = panMode
                    showHUD()
                }
                switch panMode {
                case .scrub:
                    // Full width ≈ 3 minutes, scaled up for long content (max 1/4 duration).
                    let span = max(180, min(duration / 4, 600))
                    let delta = Double(v.translation.width / max(size.width, 1)) * span
                    scrubTarget = min(max(scrubStart + delta, 0), duration)
                case .brightness:
                    level = clamp01(levelStart - v.translation.height / max(size.height * 0.8, 1))
                    UIScreen.main.brightness = level
                case .volume:
                    level = clamp01(levelStart - v.translation.height / max(size.height * 0.8, 1))
                    volume.set(Float(level))
                default: break
                }
            }
            .onEnded { _ in
                if enabled, !pinching, panMode == .scrub { onSeek(scrubTarget) }
                if panMode != .undecided && panMode != .ignored { scheduleHUDHide() }
                panMode = .undecided
            }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .updating($pinching) { _, active, _ in active = true }
            .onChanged { scale in
                guard enabled, !pinchFired, !holding else { return }
                if panMode != .undecided { panMode = .ignored; hudVisible = false }
                if scale > 1.15 || scale < 0.87 {
                    pinchFired = true
                    onToggleFill()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            }
            .onEnded { _ in pinchFired = false }
    }

    private func showHUD() {
        hudHideWork?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { hudVisible = true }
    }

    private func scheduleHUDHide() {
        hudHideWork?.cancel()
        let work = DispatchWorkItem {
            withAnimation(.easeIn(duration: 0.25)) { hudVisible = false }
        }
        hudHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: HUDs

    @ViewBuilder
    private var scrubPill: some View {
        if hudVisible && (panMode == .scrub || lastModeWasScrub) {
            let diff = scrubTarget - scrubStart
            HStack(spacing: 8) {
                Text("\(formatTime(scrubTarget)) / \(formatTime(duration))")
                    .monospacedDigit()
                Text("(\(diff >= 0 ? "+" : "-")\(formatTime(abs(diff))))")
                    .monospacedDigit()
                    .foregroundColor(.white.opacity(0.7))
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.black.opacity(0.6)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var levelHUD: some View {
        if hudVisible && (panMode == .brightness || panMode == .volume || lastModeWasLevel) {
            let isBrightness = (panMode == .brightness) || (panMode != .volume && lastLevelWasBrightness)
            VStack(spacing: 8) {
                Image(systemName: isBrightness ? "sun.max.fill" : volumeIcon(level))
                    .font(.system(size: 16, weight: .semibold))
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.white.opacity(0.25))
                    Capsule().fill(Color.white)
                        .frame(height: max(4, 120 * level))
                }
                .frame(width: 6, height: 120)
                Text("\(Int((level * 100).rounded()))")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundColor(.white)
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.55)))
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: isBrightness ? .leading : .trailing)
            .padding(.horizontal, 32)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    // Remember last mode so HUD stays correct while fading after panMode resets.
    @State private var lastMode: PanMode = .undecided
    private var lastModeWasScrub: Bool { lastMode == .scrub }
    private var lastModeWasLevel: Bool { lastMode == .brightness || lastMode == .volume }
    private var lastLevelWasBrightness: Bool { lastMode == .brightness }

    // MARK: Helpers

    private func clamp01(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }

    private func volumeIcon(_ v: CGFloat) -> String {
        if v <= 0.001 { return "speaker.slash.fill" }
        if v < 0.34 { return "speaker.wave.1.fill" }
        if v < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func signedSeconds(_ s: Double) -> String {
        let n = Int(s.rounded())
        return n >= 0 ? "+\(n)s" : "\(n)s"
    }

    private func formatTime(_ t: Double) -> String {
        guard t.isFinite else { return "0:00" }
        let total = max(0, Int(t.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
