import SwiftUI

/// The picture that goes out when a workout is shared: the four numbers, every minute in
/// its zone colour and the time in each zone, on the Aurora navy. Drawn at 4:5 so it fits a
/// text, an Instagram post or a story without cropping. Holds nothing but the workout.
struct HeartRateShareCard: View {
    let summary: HeartRateWorkoutSummary

    static let size = CGSize(width: 360, height: 450)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                AuroraBrandMark(size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Workout")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Aurora.text)
                    Text(summary.start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Aurora.textSecondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                tile(LiveHeartRateView.clock(summary.duration), "Time")
                tile(HeartRateBodyStore.shared.calories(summary.stats.samples).map(String.init) ?? "--", "Calories")
                tile(summary.stats.average.map(String.init) ?? "--", "Avg bpm")
                tile(summary.stats.peak > 0 ? "\(summary.stats.peak)" : "--", "Peak")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Every minute")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Aurora.textSecondary)
                HeartRateMinuteBars(
                    bars: summary.stats.minuteBars(from: summary.start, to: summary.end, maxHeartRate: summary.maxHeartRate),
                    slots: 24
                )
                .frame(height: 84)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Aurora.glassFill))

            zones

            Spacer(minLength: 0)

            Text("Tracked with OnTrack Focus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Aurora.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(AuroraSheetBackground())
        .environment(\.colorScheme, .dark)
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Aurora.textSecondary)
            if label == "Calories" {
                Text("kcal").font(.system(size: 7)).foregroundStyle(Aurora.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Aurora.glassFill))
    }

    /// The zones with time in them, longest bar first.
    private var zones: some View {
        let total = max(1, summary.stats.secondsInZone.values.reduce(0, +))
        let used = HeartRateZone.allCases.reversed().filter { (summary.stats.secondsInZone[$0] ?? 0) > 0 }
        return VStack(spacing: 7) {
            ForEach(used) { zone in
                let seconds = summary.stats.secondsInZone[zone] ?? 0
                HStack(spacing: 8) {
                    Text(zone.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .frame(width: 62, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(zone.color).frame(width: max(5, geo.size.width * seconds / total))
                        }
                    }
                    .frame(height: 8)
                    Text(LiveHeartRateView.clock(seconds))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Aurora.textSecondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    /// The card as a picture, three times its point size (1080 by 1350).
    @MainActor
    static func render(_ summary: HeartRateWorkoutSummary) -> UIImage? {
        let renderer = ImageRenderer(content: HeartRateShareCard(summary: summary))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }

    /// The words that go with the picture.
    static func message(for summary: HeartRateWorkoutSummary) -> String {
        let minutes = max(1, Int((summary.duration / 60).rounded()))
        var parts = ["\(minutes) min workout"]
        if let kcal = HeartRateBodyStore.shared.calories(summary.stats.samples) { parts.append("\(kcal) calories") }
        if let average = summary.stats.average { parts.append("average \(average) bpm") }
        if summary.stats.peak > 0 { parts.append("peak \(summary.stats.peak)") }
        return parts.joined(separator: ", ") + ". Tracked with OnTrack Focus."
    }
}

#Preview {
    var stats = HeartRateStats()
    let start = Date().addingTimeInterval(-32 * 60)
    for second in stride(from: 0, to: 32 * 60, by: 2) {
        let bpm = Int(132 + 34 * sin(Double(second) / 240))
        stats.add(HeartRateSample(date: start.addingTimeInterval(Double(second)), bpm: bpm), maxHeartRate: 185)
    }
    return HeartRateShareCard(summary: HeartRateWorkoutSummary(start: start, end: Date(), stats: stats,
                                                               maxHeartRate: 185, strapName: "MZ-Switch"))
}
