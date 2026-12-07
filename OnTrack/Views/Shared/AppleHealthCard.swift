import SwiftUI
import HealthKit

struct AppleHealthCard: View {
    @State private var hk = HealthKitManager.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appState: AppState
    @State private var showWorkouts = false

    /// Manual upload plus an honest status line. The old refresh button only
    /// re-read HealthKit locally, so tapping it never wrote anything to Supabase.
    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(Color.white.opacity(0.12))

            Button {
                guard let userId = appState.currentUser?.id else { return }
                Task { await hk.syncNow(userId: userId) }
            } label: {
                HStack(spacing: 8) {
                    if hk.syncStatus.isBusy {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(hk.syncStatus.isBusy ? "Syncing…" : "Sync Health Now")
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
                .foregroundStyle(Aurora.accentInk)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Capsule().fill(Aurora.accent.opacity(appState.currentUser == nil ? 0.4 : 1.0)))
            }
            .buttonStyle(.pressable)
            .disabled(hk.syncStatus.isBusy || appState.currentUser == nil)

            Text(appState.currentUser == nil ? "Sign in to sync" : statusLine)
                .font(.caption)
                .foregroundStyle(statusColor)
                .fixedSize(horizontal: false, vertical: true)

            if pendingRows > 0 {
                Label("\(pendingRows) row\(pendingRows == 1 ? "" : "s") queued for upload",
                      systemImage: "tray.full")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// The badge reports the last upload Supabase actually accepted. That
    /// timestamp is persisted, so it survives a relaunch rather than resetting
    /// to "Not synced yet" every cold start.
    private var statusLine: String {
        if case .idle = hk.syncStatus, let accepted = HealthSyncEngine.shared.lastAcceptedUploadAt {
            return "Synced \(Self.badgeFormatter.string(from: accepted))"
        }
        return hk.syncStatus.label
    }

    private var pendingRows: Int { HealthSyncEngine.shared.pendingRowCount }

    private static let badgeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = HealthDay.timeZone
        formatter.dateFormat = "d MMM, h:mm a"
        return formatter
    }()

    private var statusColor: Color {
        switch hk.syncStatus {
        case .failed: return .orange
        case .noData: return .yellow
        case .succeeded: return .green
        case .idle: return HealthSyncEngine.shared.lastAcceptedUploadAt == nil ? .secondary : .green
        default: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AuroraIconTile(systemName: "heart.fill", color: Color(red: 1.0, green: 0.36, blue: 0.45))
                Text("Apple Health")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Aurora.text)
                Spacer()
                if hk.isAuthorized {
                    Button(action: { Task { await hk.fetchAll() } }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !hk.isAuthorized {
                VStack(spacing: 10) {
                    Text("See sleep, steps and heart rate here, and fill in your sleep and energy trends automatically.")
                        .font(.system(size: 15))
                        .foregroundStyle(Aurora.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(action: { Task { await hk.requestAuthorization() } }) {
                        Text("Connect Apple Health")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Aurora.accentInk)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Capsule().fill(Aurora.accent))
                    }
                    .buttonStyle(.pressable)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    if let v = hk.sleepHours {
                        HealthStatTile(icon: "moon.fill", color: .indigo, label: "Sleep", value: String(format: "%.1fh", v))
                    }
                    if let v = hk.restingHeartRate {
                        HealthStatTile(icon: "heart.fill", color: .red, label: "Resting HR", value: String(format: "%.0f bpm", v))
                    }
                    if let v = hk.stepCount {
                        HealthStatTile(icon: "figure.walk", color: .green, label: "Steps", value: String(format: "%.0f", v))
                    }
                    if let v = hk.activeEnergy {
                        HealthStatTile(icon: "flame.fill", color: .orange, label: "Active Cal", value: String(format: "%.0f kcal", v))
                    }
                    if let v = hk.walkRunDistance {
                        HealthStatTile(icon: "figure.run", color: .teal, label: "Distance", value: String(format: "%.1f km", v))
                    }
                    if hk.cyclingDistanceKm > 0 {
                        HealthStatTile(icon: "figure.outdoor.cycle", color: .green, label: "Cycling", value: String(format: "%.1f km", hk.cyclingDistanceKm))
                    }
                    if let v = hk.exerciseMinutes {
                        HealthStatTile(icon: "stopwatch.fill", color: .yellow, label: "Exercise", value: String(format: "%.0f min", v))
                    }
                    Button { showWorkouts = true } label: {
                        HealthStatTile(
                            icon: "dumbbell.fill",
                            color: .purple,
                            label: "Workouts",
                            value: "\(hk.todayWorkoutCount) workout\(hk.todayWorkoutCount == 1 ? "" : "s")"
                        )
                    }
                    .buttonStyle(.pressable)
                    if let v = hk.vo2Max {
                        HealthStatTile(icon: "lungs.fill", color: .cyan, label: "VO2 Max", value: String(format: "%.1f", v))
                    }
                    if let v = hk.weight {
                        HealthStatTile(icon: "scalemass.fill", color: .brown, label: "Weight", value: String(format: "%.1f kg", v))
                    }
                    if let v = hk.bodyFat {
                        HealthStatTile(icon: "percent", color: .pink, label: "Body Fat", value: String(format: "%.1f%%", v * 100))
                    }
                    if let v = hk.height {
                        HealthStatTile(icon: "arrow.up.and.down", color: .purple, label: "Height", value: String(format: "%.0f cm", v))
                    }
                }

                if hk.sleepHours == nil && hk.stepCount == nil && hk.restingHeartRate == nil {
                    Text("No Health data for today yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                syncSection
            }
        }
        .padding(18)
        .glass()
        .padding(.horizontal, 20)
        .sheet(isPresented: $showWorkouts) {
            NavigationStack {
                ZStack {
                    AuroraBackground()
                    if hk.recentWorkouts.isEmpty {
                        Text("No recent workouts")
                            .foregroundStyle(Aurora.textTertiary)
                    } else {
                        List(hk.recentWorkouts, id: \.uuid) { workout in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(workout.workoutActivityType.name)
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.white)
                                HStack(spacing: 12) {
                                    Text("\(Int((workout.duration / 60).rounded())) min")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    if let kcal = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) {
                                        Text(String(format: "%.0f kcal", kcal))
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text(workout.startDate, format: .dateTime.day().month(.abbreviated))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .listRowBackground(Aurora.glassFill)
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
                .navigationTitle("Recent Workouts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showWorkouts = false }
                            .foregroundColor(Aurora.accent)
                    }
                }
            }
        }
    }
}

extension HKWorkoutActivityType {
    var name: String {
        switch self {
        case .running: return "Running"
        case .cycling: return "Cycling"
        case .walking: return "Walking"
        case .swimming: return "Swimming"
        case .yoga: return "Yoga"
        case .functionalStrengthTraining: return "Strength Training"
        case .traditionalStrengthTraining: return "Strength Training"
        case .highIntensityIntervalTraining: return "HIIT"
        case .crossTraining: return "Cross Training"
        case .hiking: return "Hiking"
        default: return "Workout"
        }
    }
}

private struct HealthStatTile: View {
    let icon: String
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline)
                    .fontWeight(.semibold)
            }
            Spacer()
        }
        .padding(10)
        .background(
            ZStack {
                Aurora.glassFill
                RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.2), lineWidth: 0)
                RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.5), lineWidth: 1)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
