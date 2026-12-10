import ActivityKit
import SwiftUI
import WidgetKit

/// Identical copy of the app's `HeartRateActivityAttributes`
/// (`OnTrack/Core/HeartRate/HeartRateLiveActivity.swift`). ActivityKit matches them by
/// name and shape: change one, change both.
struct HeartRateActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var bpm: Int?
        var zone: Int
    }

    var strapName: String
    var startedAt: Date
}

/// Zone names and colours, kept in step with `HeartRateZone` in the app.
private enum WidgetZone {
    static func name(_ zone: Int) -> String {
        ["Resting", "Warm up", "Easy", "Steady", "Hard", "Max"][max(0, min(5, zone))]
    }

    static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: return Color(red: 0.62, green: 0.66, blue: 0.74)
        case 2: return Color(red: 0.25, green: 0.56, blue: 1.0)
        case 3: return Color(red: 0.30, green: 0.84, blue: 0.47)
        case 4: return Color(red: 1.0, green: 0.76, blue: 0.22)
        case 5: return Color(red: 1.0, green: 0.36, blue: 0.40)
        default: return Color.white.opacity(0.45)
        }
    }
}

private struct BPMText: View {
    let bpm: Int?
    var size: CGFloat

    var body: some View {
        Text(bpm.map(String.init) ?? "--")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(.white)
    }
}

private struct ZoneBar: View {
    let zone: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { z in
                Capsule()
                    .fill(z <= zone ? WidgetZone.color(z) : Color.white.opacity(0.16))
                    .frame(height: 5)
            }
        }
    }
}

struct HeartRateLockScreenView: View {
    let context: ActivityViewContext<HeartRateActivityAttributes>

    var body: some View {
        let state = context.state
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(WidgetZone.color(state.zone == 0 ? 5 : state.zone))
                    Text(state.bpm == nil ? "No reading" : WidgetZone.name(state.zone))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.74))
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    BPMText(bpm: state.bpm, size: 40)
                    Text("bpm")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                Text(timerInterval: context.attributes.startedAt...Date.distantFuture, countsDown: false)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.white)
                    .frame(maxWidth: 110, alignment: .trailing)
                ZoneBar(zone: state.zone)
                    .frame(width: 110)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .activityBackgroundTint(Color(red: 0x07 / 255, green: 0x0C / 255, blue: 0x1A / 255).opacity(0.92))
        .activitySystemActionForegroundColor(.white)
    }
}

struct HeartRateLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HeartRateActivityAttributes.self) { context in
            HeartRateLockScreenView(context: context)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(WidgetZone.color(state.zone == 0 ? 5 : state.zone))
                        BPMText(bpm: state.bpm, size: 30)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: context.attributes.startedAt...Date.distantFuture, countsDown: false)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ZoneBar(zone: state.zone)
                        Text(state.bpm == nil ? "No reading from \(context.attributes.strapName)" : WidgetZone.name(state.zone))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.74))
                    }
                    .padding(.horizontal, 8)
                }
            } compactLeading: {
                Image(systemName: "heart.fill")
                    .foregroundStyle(WidgetZone.color(state.zone == 0 ? 5 : state.zone))
            } compactTrailing: {
                BPMText(bpm: state.bpm, size: 15)
            } minimal: {
                BPMText(bpm: state.bpm, size: 13)
            }
        }
    }
}
