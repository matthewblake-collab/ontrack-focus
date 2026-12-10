import SwiftUI

/// Minute-by-minute bars, each coloured by that minute's zone and as tall as its share of
/// max heart rate. Bars fill from the left; once there are more minutes than `slots`
/// they narrow so the whole workout always fits.
struct HeartRateMinuteBars: View {
    let bars: [HeartRateMinuteBar]
    /// How many minutes fit before the bars start to narrow.
    var slots: Int = 24
    /// The last bar is the minute still running; it is drawn a little softer.
    var lastIsLive: Bool = false

    /// Shares below this sit at the minimum height; 100% of max fills the bar.
    private static let floorShare = 0.35
    private static let minHeight = 0.08

    var body: some View {
        GeometryReader { geo in
            let count = max(slots, bars.count)
            let slot = geo.size.width / CGFloat(count)
            let gap = min(8, slot * 0.3)
            let width = max(1.5, slot - gap)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(bars) { bar in
                    let isLive = lastIsLive && bar.minute == bars.last?.minute
                    Capsule(style: .continuous)
                        .fill(bar.zone?.color ?? Color.white.opacity(0.12))
                        .opacity(isLive ? 0.7 : 1)
                        .frame(width: width, height: height(for: bar, in: geo.size.height))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            .animation(.snappy(duration: 0.3), value: bars)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private func height(for bar: HeartRateMinuteBar, in total: CGFloat) -> CGFloat {
        guard bar.bpm != nil else { return total * 0.04 }
        let scaled = (bar.share - Self.floorShare) / (1 - Self.floorShare)
        return total * max(Self.minHeight, min(1, scaled))
    }

    private var accessibilitySummary: String {
        let zones = bars.compactMap(\.zone)
        guard !zones.isEmpty else { return "Minute by minute: no readings yet" }
        let counts = Dictionary(grouping: zones, by: { $0 }).mapValues(\.count)
        let top = counts.max { $0.value < $1.value }?.key
        return "Minute by minute: \(bars.count) minutes, mostly \(top?.name ?? "")"
    }
}
