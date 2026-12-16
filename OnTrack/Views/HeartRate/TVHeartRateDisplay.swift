import SwiftUI
import UIKit

// TV mode: the live heart rate full screen on a TV while you train, the phone keeping the
// controls. iOS hands the app a separate scene for an external display (AirPlay Screen
// Mirroring to an Apple TV, or a cable to a TV); OnTrack fills it with `TVHeartRateView`
// instead of a mirror of the phone. Nothing to switch on: mirror the phone and it appears.

/// Whether a TV is showing the heart rate screen right now, for the note on the phone.
@Observable
final class TVDisplay {
    static let shared = TVDisplay()
    private(set) var isConnected = false

    fileprivate func set(_ connected: Bool) { isConnected = connected }
}

/// Owns the window on the TV. Named in `AppDelegate` for the external display role.
final class TVSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let host = UIHostingController(rootView: TVHeartRateView())
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        TVDisplay.shared.set(true)
        // The TV is what you look at while training, so the phone stays awake too.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        TVDisplay.shared.set(false)
        UIApplication.shared.isIdleTimerDisabled = HeartRateSession.shared.isRecording
    }
}

/// The big screen: the number readable from across the gym, the zone washing the whole TV,
/// the workout's stats and every minute along the bottom. Display only, no buttons.
struct TVHeartRateView: View {
    @State private var monitor = HeartRateMonitor.shared
    @State private var session = HeartRateSession.shared

    var body: some View {
        GeometryReader { geo in
            // Everything is sized off the TV's height so it reads the same on any screen.
            let h = geo.size.height
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(now: context.date, h: h)
                    // Keep clear of the edges a TV may crop (overscan).
                    .padding(.horizontal, geo.size.width * 0.05)
                    .padding(.vertical, h * 0.05)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .background { backdrop }
        .environment(\.glassBacking, LiveHeartRateView.cardBacking)
        .preferredColorScheme(.dark)
    }

    private func zone(at now: Date) -> (bpm: Int, zone: HeartRateZone)? {
        guard monitor.isConnected, let bpm = monitor.liveBPM(now: now) else { return nil }
        return (bpm, HeartRateZone.zone(bpm: bpm, maxHeartRate: session.maxHeartRate))
    }

    private var backdrop: some View {
        let color = monitor.isConnected ? session.currentZone?.color : nil
        return ZStack {
            AuroraBackground()
            LinearGradient(colors: [(color ?? .clear).opacity(0.6), (color ?? .clear).opacity(0.2)],
                           startPoint: .top, endPoint: .bottom)
                .animation(.easeInOut(duration: 0.8), value: color)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func content(now: Date, h: CGFloat) -> some View {
        if !monitor.isConnected {
            waiting(h: h)
        } else {
            VStack(spacing: h * 0.035) {
                topBar(now: now, h: h)
                HStack(spacing: h * 0.06) {
                    bigNumber(now: now, h: h)
                    sideStats(now: now, h: h)
                }
                .frame(maxHeight: .infinity)
                if session.isRecording, let start = session.startedAt {
                    HeartRateMinuteBars(bars: session.stats.minuteBars(from: start, to: now,
                                                                       maxHeartRate: session.maxHeartRate),
                                        slots: 40, lastIsLive: true)
                        .frame(height: h * 0.16)
                } else {
                    zoneStrip(now: now, h: h)
                }
            }
        }
    }

    private func waiting(h: CGFloat) -> some View {
        VStack(spacing: h * 0.03) {
            Image(systemName: "heart.fill")
                .font(.system(size: h * 0.12, weight: .bold))
                .foregroundStyle(Aurora.textTertiary)
            Text("Waiting for your heart rate strap")
                .font(.system(size: h * 0.06, weight: .bold, design: .rounded))
                .foregroundStyle(Aurora.text)
            Text("Put the strap on and open Heart rate in OnTrack on your phone.")
                .font(.system(size: h * 0.032, weight: .medium))
                .foregroundStyle(Aurora.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func topBar(now: Date, h: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("OnTrack · Heart rate")
                .font(.system(size: h * 0.032, weight: .semibold))
                .foregroundStyle(Aurora.textSecondary)
            Spacer()
            if session.isRecording, let start = session.startedAt {
                Text(LiveHeartRateView.clock(now.timeIntervalSince(start)))
                    .font(.system(size: h * 0.07, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text)
            }
        }
    }

    private func bigNumber(now: Date, h: CGFloat) -> some View {
        let live = zone(at: now)
        let share = live.map { Double($0.bpm) / Double(session.maxHeartRate) } ?? 0
        return HStack(spacing: h * 0.05) {
            ZStack {
                AuroraRing(progress: share, lineWidth: h * 0.03, color: live?.zone.color ?? Color.white.opacity(0.3))
                Image(systemName: "heart.fill")
                    .font(.system(size: h * 0.1, weight: .bold))
                    .foregroundStyle(live == nil ? Aurora.textTertiary : Aurora.text)
                    .symbolEffect(.pulse, options: .repeating, isActive: live != nil)
            }
            .frame(width: h * 0.3, height: h * 0.3)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: h * 0.015) {
                    Text(live.map { String($0.bpm) } ?? "--")
                        .font(.system(size: h * 0.32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.25), value: live?.bpm)
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("bpm")
                        .font(.system(size: h * 0.045, weight: .semibold))
                        .foregroundStyle(Aurora.textSecondary)
                }
                if let live {
                    Text(live.zone == .rest ? "Resting" : "\(live.zone.shortLabel) · \(live.zone.name)")
                        .font(.system(size: h * 0.065, weight: .bold, design: .rounded))
                        .foregroundStyle(Aurora.text)
                    Text("\(Int((share * 100).rounded()))% of max")
                        .font(.system(size: h * 0.035, weight: .medium))
                        .foregroundStyle(Aurora.textSecondary)
                } else {
                    Text(monitor.hasSkinContact ? "Waiting for a reading…" : "No skin contact")
                        .font(.system(size: h * 0.045, weight: .semibold))
                        .foregroundStyle(Aurora.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sideStats(now: Date, h: CGFloat) -> some View {
        if session.isRecording {
            let stats: [(String, String)] = [
                (HeartRateBodyStore.shared.calories(session.stats.samples).map(String.init) ?? "--", "Calories"),
                (session.stats.effort(maxHeartRate: session.maxHeartRate).map { "\($0)%" } ?? "--", "Effort"),
                (session.stats.average.map(String.init) ?? "--", "Average"),
                (session.stats.peak > 0 ? "\(session.stats.peak)" : "--", "Peak")
            ]
            VStack(spacing: h * 0.018) {
                ForEach(stats, id: \.1) { value, label in
                    VStack(spacing: 0) {
                        Text(value)
                            .font(.system(size: h * 0.065, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Aurora.text)
                        Text(label)
                            .font(.system(size: h * 0.028, weight: .medium))
                            .foregroundStyle(Aurora.textSecondary)
                        if label == "Calories" {
                            Text("kcal")
                                .font(.system(size: h * 0.017, weight: .medium))
                                .foregroundStyle(Aurora.textTertiary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, h * 0.015)
                    .glass(radius: h * 0.03)
                }
            }
            .frame(width: h * 0.42)
        }
    }

    /// Before a workout starts: the five zones, the one you're in lit.
    private func zoneStrip(now: Date, h: CGFloat) -> some View {
        let current = zone(at: now)?.zone
        return HStack(spacing: h * 0.015) {
            ForEach(HeartRateZone.allCases.reversed().filter { $0 != .rest }) { zone in
                let on = zone == current
                VStack(spacing: h * 0.005) {
                    Text(zone.shortLabel)
                        .font(.system(size: h * 0.03, weight: .bold))
                    Text("\(zone.lowerBPM(maxHeartRate: session.maxHeartRate))+")
                        .font(.system(size: h * 0.025, weight: .medium, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(on ? Color.black.opacity(0.85) : Aurora.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, h * 0.02)
                .background(RoundedRectangle(cornerRadius: h * 0.025, style: .continuous)
                    .fill(on ? AnyShapeStyle(zone.color) : AnyShapeStyle(zone.color.opacity(0.22))))
                .animation(.easeInOut(duration: 0.4), value: on)
            }
        }
    }
}

#Preview("TV", traits: .fixedLayout(width: 1920, height: 1080)) {
    TVHeartRateView()
}
