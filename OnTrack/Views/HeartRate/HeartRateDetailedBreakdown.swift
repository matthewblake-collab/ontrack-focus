import SwiftUI
import Charts

/// The end-of-session "Detailed Breakdown" (Matt's pick from the ChatGPT mock ups, 2026-12-16):
/// the heart rate line drawn over the zone bands, the whole session as one split bar, and the
/// time in each zone with bars that fade from the zone's bright colour to a dark one.
struct HeartRateDetailedBreakdown: View {
    let summary: HeartRateWorkoutSummary

    /// Zones from Zone 1 (Max) down to Zone 5 (Warm up), then Resting.
    private static let order: [HeartRateZone] = HeartRateZone.allCases.reversed()

    var body: some View {
        VStack(spacing: 16) {
            if summary.stats.samples.count > 3 { lineOverBands }
            zoneTimes
        }
    }

    // MARK: - Line over zone bands

    private var points: [(date: Date, bpm: Double)] {
        let duration = summary.end.timeIntervalSince(summary.start)
        // About 240 points whatever the length, so long sessions stay smooth and quick.
        let step = max(5, duration / 240)
        return summary.stats.bucketed(every: step).map { ($0.start, $0.bpm) }
    }

    private var yDomain: ClosedRange<Int> {
        let max = summary.maxHeartRate
        let low = min(summary.stats.low ?? max / 2, HeartRateZone.warmUp.lowerBPM(maxHeartRate: max)) - 6
        let high = Swift.max(summary.stats.peak, max) + 4
        return Swift.max(30, low)...high
    }

    /// Each zone's bpm range, clipped to the chart.
    private var bands: [(zone: HeartRateZone, low: Int, high: Int)] {
        let max = summary.maxHeartRate
        let domain = yDomain
        return HeartRateZone.allCases.compactMap { zone in
            let low = zone == .rest ? domain.lowerBound : zone.lowerBPM(maxHeartRate: max)
            let next = HeartRateZone(rawValue: zone.rawValue + 1)
            let high = next.map { $0.lowerBPM(maxHeartRate: max) } ?? domain.upperBound
            let clippedLow = Swift.max(low, domain.lowerBound)
            let clippedHigh = Swift.min(high, domain.upperBound)
            return clippedHigh > clippedLow ? (zone, clippedLow, clippedHigh) : nil
        }
    }

    private var lineOverBands: some View {
        let points = self.points
        let peak = points.max { $0.bpm < $1.bpm }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Heart rate")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Aurora.textSecondary)
                Spacer()
                if summary.stats.peak > 0 {
                    Text("Peak \(summary.stats.peak) · Low \(summary.stats.low ?? 0)")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Aurora.textTertiary)
                        .monospacedDigit()
                }
            }

            Chart {
                bandMarks
                lineMarks(points)
                peakMark(peak)
            }
            .chartXScale(domain: summary.start...summary.end)
            .chartYScale(domain: yDomain)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Self.minutesLabel(date.timeIntervalSince(summary.start)))
                        }
                    }
                    .foregroundStyle(Aurora.textTertiary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: bands.filter { $0.zone != .rest }.map(\.low)) { _ in
                    AxisValueLabel().foregroundStyle(Aurora.textTertiary)
                }
            }
            .chartPlotStyle { $0.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            .frame(height: 220)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate over the workout, from \(summary.stats.low ?? 0) to \(summary.stats.peak) beats per minute")
        }
        .padding(16)
        .glass()
    }

    private typealias Point = (date: Date, bpm: Double)

    private var bandMarks: some ChartContent {
        ForEach(bands, id: \.zone) { band in
            RectangleMark(
                xStart: .value("Start", summary.start),
                xEnd: .value("End", summary.end),
                yStart: .value("Low", band.low),
                yEnd: .value("High", band.high)
            )
            .foregroundStyle(Self.bandFill(band.zone))
        }
    }

    private func lineMarks(_ points: [Point]) -> some ChartContent {
        ForEach(points, id: \.date) { point in
            LineMark(x: .value("Time", point.date), y: .value("bpm", point.bpm))
                .interpolationMethod(.monotone)
                .foregroundStyle(Color.white)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }

    @ChartContentBuilder
    private func peakMark(_ peak: Point?) -> some ChartContent {
        if let peak {
            PointMark(x: .value("Time", peak.date), y: .value("bpm", peak.bpm))
                .symbolSize(60)
                .foregroundStyle(Color.white)
        }
    }

    /// A band is its zone colour, lit at the top and darker at the bottom.
    static func bandFill(_ zone: HeartRateZone) -> LinearGradient {
        let strength = zone == .rest ? 0.10 : 0.34
        return LinearGradient(colors: [zone.color.opacity(strength), zone.color.opacity(strength * 0.45)],
                              startPoint: .top, endPoint: .bottom)
    }

    /// Bright at the start, falling to a dark shade of the same colour.
    static func fade(_ zone: HeartRateZone) -> LinearGradient {
        LinearGradient(colors: [zone.color, zone.darkColor],
                       startPoint: .leading, endPoint: .trailing)
    }

    static func minutesLabel(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes == 0 ? "0" : "\(minutes) min"
    }

    // MARK: - Time in each zone

    private var zoneTimes: some View {
        let seconds = summary.stats.secondsInZone
        let total = seconds.values.reduce(0, +)
        let shown = Self.order.filter { $0 != .rest || (seconds[.rest] ?? 0) > 0 }
        let longest = max(1, shown.map { seconds[$0] ?? 0 }.max() ?? 1)

        return VStack(alignment: .leading, spacing: 14) {
            Text("Time in each zone")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Aurora.textSecondary)

            // The whole session as one bar, split by zone.
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(shown) { zone in
                        let share = total > 0 ? (seconds[zone] ?? 0) / total : 0
                        if share > 0 {
                            Rectangle()
                                .fill(Self.fade(zone))
                                .frame(width: max(3, (geo.size.width - 2 * CGFloat(shown.count - 1)) * share))
                        }
                    }
                }
                .frame(width: geo.size.width, alignment: .leading)
                .clipShape(Capsule())
            }
            .frame(height: 14)
            .accessibilityHidden(true)

            VStack(spacing: 12) {
                ForEach(shown) { zone in
                    let time = seconds[zone] ?? 0
                    zoneRow(zone, time: time, percent: total > 0 ? Int((time / total * 100).rounded()) : 0,
                            fill: time / longest)
                }
            }
        }
        .padding(16)
        .glass()
    }

    private func zoneRow(_ zone: HeartRateZone, time: TimeInterval, percent: Int, fill: Double) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(zone.color).frame(width: 9, height: 9)
                Text(zone == .rest ? "Resting" : "\(zone.shortLabel) · \(zone.name)")
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Aurora.text)
                Spacer(minLength: 4)
                Text(LiveHeartRateView.clock(time))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text)
                Text("\(percent)%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.textTertiary)
                    .frame(width: 40, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(Self.fade(zone))
                        .frame(width: time > 0 ? max(8, geo.size.width * fill) : 0)
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(zone.shortLabel), \(zone.name): \(LiveHeartRateView.clock(time)), \(percent) percent")
    }
}

extension HeartRateZone {
    /// The zone colour at 45% brightness, where the bars fade to.
    var darkColor: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: r * 0.45, green: g * 0.45, blue: b * 0.45, opacity: a)
    }
}
