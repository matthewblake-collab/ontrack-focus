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

/// The live heart rate card lit in the current zone's colour: a wash from the top, a
/// coloured edge and a soft glow. Plain glass when there is no reading. The zone colour is
/// data (it says how hard you are working), so it is allowed on this one card.
struct ZoneLitCard: ViewModifier {
    let color: Color?
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if let color {
                    shape.fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0.12)],
                                              startPoint: .top, endPoint: .bottom))
                }
            }
            .glass(radius: radius, lifted: true)
            .overlay {
                if let color { shape.strokeBorder(color.opacity(0.85), lineWidth: 2) }
            }
            .shadow(color: (color ?? .clear).opacity(0.45), radius: 22)
            .animation(.easeInOut(duration: 0.6), value: color)
    }
}

extension View {
    func zoneLit(_ color: Color?, radius: CGFloat = Aurora.radiusHero) -> some View {
        modifier(ZoneLitCard(color: color, radius: radius))
    }
}
