import SwiftUI

/// The end-of-session "Detailed Breakdown", built to Matt's pick from the ChatGPT mock ups
/// (2026-12-16): average and max side by side, effort and low, the heart rate line over
/// five zone bands that fade from bright to dark with their bpm on the left, time in each
/// zone as one row, and a context card at the bottom.
struct HeartRateDetailedBreakdown: View {
    let summary: HeartRateWorkoutSummary

    /// Zone 1 (Max, top) down to Zone 5 (Warm up, bottom).
    static let bandZones: [HeartRateZone] = [.max, .hard, .steady, .easy, .warmUp]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            headline
            secondRow
            HeartRateZoneBandChart(summary: summary)
                .frame(height: 190)
            zoneTimes
            contextCard
        }
    }

    // MARK: - Stats

    /// Minutes into the workout when the peak was reached.
    private var peakMinute: Int? {
        guard let peak = summary.stats.samples.max(by: { $0.bpm < $1.bpm }) else { return nil }
        return Int(peak.date.timeIntervalSince(summary.start) / 60)
    }

    private var headline: some View {
        HStack(spacing: 0) {
            bigStat(value: summary.stats.average.map(String.init) ?? "--", label: "Average", heart: true)
            Rectangle().fill(Aurora.glassStroke).frame(width: 1, height: 56)
            bigStat(value: summary.stats.peak > 0 ? "\(summary.stats.peak)" : "--",
                    label: peakMinute.map { "Max (at \($0) min)" } ?? "Max", heart: false)
        }
    }

    private func bigStat(value: String, label: String, heart: Bool) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if heart {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(HeartRateZone.max.color)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                }
                Text(value)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text)
                Text("bpm")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Aurora.textSecondary)
            }
            Text(label)
                .scaledFont(size: 13)
                .foregroundStyle(Aurora.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var secondRow: some View {
        HStack(spacing: 0) {
            smallStat(icon: "flame.fill", iconColor: HeartRateZone.hard.color,
                      value: HeartRateBodyStore.shared.calories(summary.stats.samples).map(String.init) ?? "--",
                      unit: "Calories", small: "kcal")
            Rectangle().fill(Aurora.glassStroke).frame(width: 1, height: 24)
            smallStat(icon: "gauge.with.needle", iconColor: HeartRateZone.warmUp.color,
                      value: summary.stats.effort(maxHeartRate: summary.maxHeartRate).map { "\($0)%" } ?? "--",
                      unit: "effort")
        }
    }

    private func smallStat(icon: String, iconColor: Color, value: String, unit: String, small: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(iconColor)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Aurora.text)
            VStack(alignment: .leading, spacing: 0) {
                Text(unit)
                    .scaledFont(size: 13)
                    .foregroundStyle(Aurora.textSecondary)
                if let small {
                    Text(small)
                        .scaledFont(size: 9)
                        .foregroundStyle(Aurora.textTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Time in zones

    private var zoneTimes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Time in zones")
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Aurora.text)
            HStack(spacing: 0) {
                ForEach(Self.bandZones) { zone in
                    let minutes = Int(((summary.stats.secondsInZone[zone] ?? 0) / 60).rounded())
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Circle().fill(zone.color).frame(width: 10, height: 10)
                        Text("\(minutes)")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Aurora.text)
                        Text("min")
                            .scaledFont(size: 12)
                            .foregroundStyle(Aurora.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(zone.shortLabel), \(zone.name): \(minutes) minutes")
                }
            }
        }
    }

    // MARK: - Context

    private var contextCard: some View {
        HStack(spacing: 0) {
            contextItem(icon: "stopwatch", title: "Session duration",
                        value: Self.durationText(summary.duration))
            Rectangle().fill(Aurora.glassStroke).frame(width: 1, height: 36)
            contextItem(icon: "heart.text.square", title: "Heart rate from",
                        value: summary.strapName ?? "Apple Health")
        }
        .padding(.vertical, 14)
        .glass(radius: Aurora.radiusTile)
    }

    private func contextItem(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Aurora.text)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .scaledFont(size: 11)
                    .foregroundStyle(Aurora.textSecondary)
                Text(value)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}

/// Five equal bands, Zone 1 at the top, each its zone colour fading bright (left) to dark
/// (right) with the band's starting bpm in a tab on the left, and the session's heart rate
/// drawn over them as a white line with a soft fill. Readings outside 50 to 100% of max sit
/// on the edge.
struct HeartRateZoneBandChart: View {
    let summary: HeartRateWorkoutSummary

    private var points: [(t: Double, bpm: Double)] {
        let duration = max(1, summary.end.timeIntervalSince(summary.start))
        let step = max(5, duration / 240)
        return summary.stats.bucketed(every: step).map {
            ($0.start.timeIntervalSince(summary.start) / duration, $0.bpm)
        }
    }

    var body: some View {
        let zones = HeartRateDetailedBreakdown.bandZones
        let low = Double(summary.maxHeartRate) * HeartRateZone.warmUp.lowerBound
        let high = Double(summary.maxHeartRate)
        GeometryReader { geo in
            let size = geo.size
            let bandHeight = size.height / CGFloat(zones.count)
            let tab: CGFloat = 46
            let plotX = tab + 4
            let plotWidth = size.width - plotX
            let line = path(in: CGRect(x: plotX, y: 0, width: plotWidth, height: size.height), low: low, high: high)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(zones) { zone in
                        Rectangle()
                            .fill(LinearGradient(colors: [zone.color.opacity(0.95), zone.darkColor.opacity(0.75)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(height: bandHeight)
                    }
                }

                if let line {
                    line.area
                        .fill(LinearGradient(colors: [Color.white.opacity(0.45), Color.white.opacity(0.18)],
                                             startPoint: .top, endPoint: .bottom))
                    line.stroke
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                VStack(spacing: 0) {
                    ForEach(zones) { zone in
                        Text("\(zone.lowerBPM(maxHeartRate: summary.maxHeartRate))")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(width: tab, height: bandHeight - 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(zone.color))
                            .padding(.vertical, 2)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.25)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate over the workout, from \(summary.stats.low ?? 0) to \(summary.stats.peak) beats per minute, drawn over the five zones")
    }

    private func path(in rect: CGRect, low: Double, high: Double) -> (stroke: Path, area: Path)? {
        let points = self.points
        guard points.count > 1, high > low else { return nil }
        func y(_ bpm: Double) -> CGFloat {
            let share = min(1, max(0, (bpm - low) / (high - low)))
            return rect.maxY - CGFloat(share) * rect.height
        }
        let mapped = points.map { CGPoint(x: rect.minX + CGFloat($0.t) * rect.width, y: y($0.bpm)) }
        var stroke = Path()
        stroke.move(to: mapped[0])
        for p in mapped.dropFirst() { stroke.addLine(to: p) }
        var area = stroke
        area.addLine(to: CGPoint(x: mapped.last!.x, y: rect.maxY))
        area.addLine(to: CGPoint(x: mapped[0].x, y: rect.maxY))
        area.closeSubpath()
        return (stroke, area)
    }
}

extension HeartRateZone {
    /// The zone colour at 40% brightness, where the bands fade to.
    var darkColor: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: r * 0.4, green: g * 0.4, blue: b * 0.4, opacity: a)
    }
}
