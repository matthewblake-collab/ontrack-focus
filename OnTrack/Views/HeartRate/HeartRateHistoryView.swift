import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

/// Every recorded workout, newest first, grouped by month. Each card shows the four numbers
/// and every minute in its zone colour; tap one to review it, save it to Apple Health or
/// delete it. Opened from Wellbeing and from the live heart rate screen.
struct HeartRateHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = HeartRateWorkoutStore.shared
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if store.workouts.isEmpty {
                        emptyState
                    } else {
                        ForEach(months, id: \.title) { month in
                            HStack(alignment: .firstTextBaseline) {
                                AuroraSectionLabel(text: month.title)
                                Spacer()
                                Text(month.detail)
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Aurora.textTertiary)
                            }
                            .padding(.horizontal, 4)
                            .padding(.top, 8)
                            ForEach(month.workouts) { workout in
                                HeartRateWorkoutCard(workout: workout, summary: store.summary(for: workout)) {
                                    path.append(workout.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .auroraRefreshable { await store.importFromHealth(force: true) }
            .navigationTitle("Workouts")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Aurora.text)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let workout = store.workout(id: id) {
                    HeartRateSummaryView(summary: store.summary(for: workout), isReview: true)
                        .navigationBarTitleDisplayMode(.inline)
                        .auroraNavigationBackground()
                } else {
                    // Deleted while open.
                    Color.clear.onAppear { path.removeAll() }
                }
            }
            .auroraNavigationBackground()
        }
        .tint(Aurora.text)
        .task {
            store.loadIfNeeded()
            await store.importFromHealth()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "heart.text.square")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Aurora.text)
            Text("No workouts yet")
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(Aurora.text)
            Text("Put your heart rate strap on and a workout starts by itself. Each one lands here when it ends. Workouts in Apple Health with heart rate from the last 60 days show here too.")
                .scaledFont(size: 15)
                .foregroundStyle(Aurora.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glass(radius: Aurora.radiusHero)
        .padding(.top, 12)
    }

    private struct Month {
        let title: String
        let detail: String
        let workouts: [StoredHeartRateWorkout]
    }

    /// "December 2026 · 9 workouts · 6h 12m".
    private var months: [Month] {
        let calendar = Calendar.current
        var order: [DateComponents] = []
        var groups: [DateComponents: [StoredHeartRateWorkout]] = [:]
        for workout in store.workouts {
            let key = calendar.dateComponents([.year, .month], from: workout.start)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(workout)
        }
        return order.map { key in
            let items = groups[key] ?? []
            let date = calendar.date(from: key) ?? Date()
            let seconds = items.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
            let count = items.count == 1 ? "1 workout" : "\(items.count) workouts"
            return Month(title: date.formatted(.dateTime.month(.wide).year()),
                         detail: "\(count) · \(Self.hoursMinutes(seconds))",
                         workouts: items)
        }
    }

    static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// One workout in the list.
struct HeartRateWorkoutCard: View {
    let workout: StoredHeartRateWorkout
    let summary: HeartRateWorkoutSummary
    var onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workout.activityName ?? "Workout")
                                .scaledFont(size: 17, weight: .semibold)
                                .foregroundStyle(Aurora.text)
                            Text(workout.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                                .scaledFont(size: 13)
                                .foregroundStyle(Aurora.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Aurora.textTertiary)
                            .padding(.top, 4)
                    }

                    HStack(spacing: 0) {
                        stat("timer", HeartRateHistoryView.hoursMinutes(summary.duration), "Time")
                        stat("heart", summary.stats.average.map(String.init) ?? "--", "Average")
                        stat("arrow.up", summary.stats.peak > 0 ? "\(summary.stats.peak)" : "--", "Peak")
                        stat("flame", HeartRateBodyStore.shared.calories(summary.stats.samples).map(String.init) ?? "--", "Calories")
                    }

                    HeartRateMinuteBars(
                        bars: summary.stats.minuteBars(from: summary.start, to: summary.end, maxHeartRate: summary.maxHeartRate),
                        slots: 30
                    )
                    .frame(height: 64)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the workout")

            Divider().overlay(Aurora.glassStroke)

            HStack(spacing: 8) {
                if workout.savedToHealthAt != nil {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Aurora.accent)
                    Text("In Apple Health")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Aurora.textSecondary)
                } else {
                    Text("Not in Apple Health")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textTertiary)
                }
                Spacer(minLength: 0)
                ShareLink(item: HeartRateSharePicture(summary: summary),
                          subject: Text("Workout"),
                          message: Text(HeartRateShareCard.message(for: summary)),
                          preview: SharePreview("Workout", image: Image(systemName: "heart.text.square"))) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .frame(width: 44, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Share workout")
            }
        }
        .padding(16)
        .glass()
    }

    private func stat(_ icon: String, _ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(label)
                .scaledFont(size: 12)
                .foregroundStyle(Aurora.textTertiary)
            if label == "Calories" {
                Text("kcal").scaledFont(size: 8).foregroundStyle(Aurora.textTertiary.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The share picture, drawn only when someone actually shares, so a long list doesn't
/// render a picture per card.
struct HeartRateSharePicture: Transferable {
    let summary: HeartRateWorkoutSummary

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { picture in
            let data = await MainActor.run { HeartRateShareCard.render(picture.summary)?.pngData() }
            guard let data else { throw CocoaError(.fileWriteUnknown) }
            return data
        }
        .suggestedFileName("Workout.png")
    }
}
