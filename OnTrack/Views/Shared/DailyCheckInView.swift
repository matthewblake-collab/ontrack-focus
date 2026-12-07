import SwiftUI
import Supabase
import UserNotifications

// MARK: - ViewModel

@Observable
final class DailyCheckInViewModel {
    // Sleep and energy come from Apple Health (HealthCheckInAutofill). Only how you feel is asked.
    var wellbeing = 0
    var mood: Int = 5
    var stress: Int = 5
    var isSubmitting = false
    var errorMessage: String? = nil

    var canSubmit: Bool {
        wellbeing > 0 && !isSubmitting
    }

    func reset() {
        wellbeing = 0
        mood = 5
        stress = 5
        errorMessage = nil
    }

    func submit(userId: UUID) async -> Bool {
        isSubmitting = true
        errorMessage = nil

        // Sleep and energy are deliberately absent: an upsert updates only the columns it is
        // sent, so the Apple Health values already on today's row are left alone.
        struct CheckInInsert: Encodable {
            let userId: UUID
            let checkinDate: String
            let wellbeing: Int
            let mood: Int
            let stress: Int
            enum CodingKeys: String, CodingKey {
                case userId = "user_id"
                case checkinDate = "checkin_date"
                case wellbeing
                case mood
                case stress
            }
        }

        let formatter = DateFormatter.cached("yyyy-MM-dd")
        let today = formatter.string(from: Date())

        do {
            try await supabase
                .from("daily_checkins")
                .upsert(CheckInInsert(
                    userId: userId,
                    checkinDate: today,
                    wellbeing: wellbeing,
                    mood: mood,
                    stress: stress
                ), onConflict: "user_id,checkin_date")
                .execute()
            UserDefaults.standard.set(today, forKey: "checkin_completed_date")
            AnalyticsManager.shared.track(.checkinSubmitted)
            NotificationCenter.default.post(name: .readinessShouldRefresh, object: nil, userInfo: ["userId": userId])
            NotificationCenter.default.post(name: .checkInDataDidChange, object: nil)
            isSubmitting = false
            return true
        } catch {
            print("❌ Check-in save error: \(error)")
            errorMessage = error.localizedDescription
            isSubmitting = false
            return false
        }
    }
}

// MARK: - View

struct DailyCheckInView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    @Bindable var vm: DailyCheckInViewModel

    private let gradientStart = Aurora.glowGreen
    private let gradientEnd   = Aurora.glowDeep

    var body: some View {
        ZStack {
            // Background
            AuroraBackground()

            ScrollView {
                VStack(spacing: 28) {
                    // Header
                    VStack(spacing: 6) {
                        Text("Daily Check-in")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                            .foregroundColor(.white)
                        Text(todayLabel())
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
                        Label("Sleep and energy come from Apple Health", systemImage: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(Aurora.textSecondary)
                            .padding(.top, 2)
                    }
                    .padding(.top, 48)

                    // Rating rows
                    VStack(spacing: 16) {
                        CheckInRatingRow(
                            label: "Wellbeing",
                            icon: "heart.fill",
                            rating: $vm.wellbeing,
                            gradientStart: gradientStart,
                            gradientEnd: gradientEnd
                        )
                        CheckInRatingRow(
                            label: "Mood",
                            icon: "face.smiling.fill",
                            rating: $vm.mood,
                            gradientStart: gradientStart,
                            gradientEnd: gradientEnd
                        )
                        CheckInRatingRow(
                            label: "Stress",
                            icon: "exclamationmark.triangle.fill",
                            rating: $vm.stress,
                            gradientStart: Color(red: 0.55, green: 0.15, blue: 0.10),
                            gradientEnd: Color(red: 0.75, green: 0.30, blue: 0.10),
                            subtitle: "Lower is better"
                        )
                    }
                    .padding(.horizontal)

                    // Error
                    if let error = vm.errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.red.opacity(0.9))
                            .padding(.horizontal)
                    }

                    // Submit
                    Button {
                        AnalyticsManager.shared.track(.buttonTapped, properties: ["button_name": "checkin_submit", "screen": "DailyCheckIn"])
                        guard let userId = appState.currentUser?.id else {
                            print("❌ Check-in submit failed: currentUser is nil")
                            return
                        }
                        print("✅ Check-in submitting for userId: \(userId)")
                        Task {
                            let success = await vm.submit(userId: userId)
                            if success {
                                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["daily-checkin-reminder"])
                                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["daily-checkin-reminder"])
                            }
                            if success { dismiss() }
                        }
                    } label: {
                        ZStack {
                            if vm.isSubmitting {
                                ProgressView().tint(.white)
                            } else {
                                Text("Submit")
                                    .font(.headline)
                                    .foregroundColor(.white)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background {
                            LinearGradient(
                                colors: [gradientStart, gradientEnd],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .opacity(vm.canSubmit ? 1 : 0.45)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.pressable)
                    .disabled(!vm.canSubmit)
                    .padding(.horizontal)
                    .padding(.bottom, 40)
                }
            }
        }
        .onAppear {
            AnalyticsManager.shared.screen("DailyCheckIn")
        }
    }

    private func todayLabel() -> String {
        let f = DateFormatter.cached("EEEE, d MMM yyyy")
        return f.string(from: Date())
    }
}

// MARK: - Rating Row

private struct CheckInRatingRow: View {
    let label: String
    let icon: String
    @Binding var rating: Int
    let gradientStart: Color
    let gradientEnd: Color
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.8))
                Text(label)
                    .font(.headline)
                    .foregroundColor(.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.5))
                }
            }

            HStack(spacing: 4) {
                ForEach(1...10, id: \.self) { star in
                    Button {
                        rating = star
                    } label: {
                        Image(systemName: star <= rating ? "star.fill" : "star")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 28, height: 28)
                            .foregroundStyle(
                                star <= rating
                                    ? AnyShapeStyle(LinearGradient(
                                        colors: [gradientStart, gradientEnd],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                      ))
                                    : AnyShapeStyle(Color.white.opacity(0.35))
                            )
                    }
                    .buttonStyle(.pressable)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .background(Aurora.glassFill)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
