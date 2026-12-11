import SwiftUI

/// Floats above the tab bar on every tab while a linked strap is doing something worth
/// knowing about: counting down to an automatic start, recording a workout, or holding a
/// workout that ended on its own and is waiting to be saved. Tap to open it.
struct HeartRateWorkoutPill: View {
    var onOpenLive: () -> Void
    var onOpenSummary: (HeartRateWorkoutSummary) -> Void

    @State private var monitor = HeartRateMonitor.shared
    @State private var session = HeartRateSession.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: context.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if session.isRecording {
            recording(now: now)
        } else if let ended = session.autoEndedSummary {
            pill(icon: "flag.checkered", tint: nil,
                 title: "Workout ended",
                 detail: "\(LiveHeartRateView.clock(ended.duration)) · tap to review and save",
                 accessibility: "Workout ended. Review and save it.") { onOpenSummary(ended) }
        } else if let seconds = session.autoStartCountdown(now: now) {
            countdown(seconds: seconds, now: now)
        }
    }

    private func recording(now: Date) -> some View {
        let bpm = monitor.liveBPM(now: now)
        let zone = bpm.map { HeartRateZone.zone(bpm: $0, maxHeartRate: session.maxHeartRate) }
        let elapsed = session.startedAt.map { now.timeIntervalSince($0) } ?? 0
        let detail: String = {
            guard let bpm, let zone else { return monitor.isConnected ? "Waiting for a reading" : "Strap out of range" }
            return zone == .rest ? "\(bpm) bpm · resting" : "\(bpm) bpm · \(zone.shortLabel) \(zone.name)"
        }()
        return pill(icon: "heart.fill", tint: zone?.color, pulsing: bpm != nil,
                    title: "Workout · \(LiveHeartRateView.clock(elapsed))",
                    detail: detail,
                    accessibility: "Workout recording, \(LiveHeartRateView.clock(elapsed)). \(detail). Open live heart rate.",
                    action: onOpenLive)
    }

    private func countdown(seconds: Int, now: Date) -> some View {
        HStack(spacing: 0) {
            pillBody(icon: "heart.fill", tint: nil, pulsing: true,
                     title: "Strap on",
                     detail: "Workout starts in \(seconds)s",
                     trailing: false)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpenLive)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Heart rate strap on. Workout starts in \(seconds) seconds.")
                .accessibilityAddTraits(.isButton)
            Button { session.skipAutoStart() } label: {
                Text("Not now")
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Aurora.text)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }
            .buttonStyle(.pressable)
            .padding(.trailing, 6)
            .accessibilityLabel("Don't start a workout")
        }
        .pillChrome()
    }

    private func pill(icon: String, tint: Color?, pulsing: Bool = false, title: String, detail: String,
                      accessibility: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            pillBody(icon: icon, tint: tint, pulsing: pulsing, title: title, detail: detail, trailing: true)
                .pillChrome()
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
        .accessibilityAddTraits(.isButton)
    }

    private func pillBody(icon: String, tint: Color?, pulsing: Bool, title: String, detail: String,
                          trailing: Bool) -> some View {
        HStack(spacing: 10) {
            // The disc takes the zone colour while recording: the one bit of colour here is data.
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Aurora.text)
                .symbolEffect(.pulse, options: .repeating, isActive: pulsing)
                .frame(width: 32, height: 32)
                .background(Circle().fill(tint ?? Color.white.opacity(0.14)))
                .animation(.easeInOut(duration: 0.6), value: tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .scaledFont(size: 15, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text)
                Text(detail)
                    .scaledFont(size: 13)
                    .monospacedDigit()
                    .foregroundStyle(Aurora.textSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if trailing {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
                    .padding(.trailing, 6)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(minHeight: 46)
    }
}

private extension View {
    func pillChrome() -> some View {
        background(Capsule().fill(Aurora.base.opacity(0.97)))
            .glass(radius: 23)
            .shadow(color: Color.black.opacity(0.35), radius: 10, y: 4)
    }
}
