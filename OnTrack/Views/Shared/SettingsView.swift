import SwiftUI
import Supabase

struct SettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appState: AppState
    @State private var showResetConfirm = false
    @State private var showDeleteConfirm = false
    @State private var showDeleteFinalConfirm = false
    @State private var shareAnalytics: Bool = !UserDefaults.standard.bool(forKey: "analytics_opt_out")
    @State private var requireBiometric: Bool = BiometricAuthManager.shared.isEnabled
    var body: some View {
        List {
            Section("Notifications") {
                HStack {
                    AuroraRowLabel(title: "Default Reminder", systemImage: "bell.fill")
                    Spacer()
                    Text("1 hour before")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
            }
            .listRowBackground(Aurora.glassFill)

            Section("Privacy") {
                if BiometricAuthManager.shared.isBiometricAvailable || requireBiometric {
                    Toggle("Require \(BiometricAuthManager.shared.biometricType) to open", isOn: $requireBiometric)
                        .onChange(of: requireBiometric) { _, newValue in
                            BiometricAuthManager.shared.isEnabled = newValue
                        }
                }
                Toggle("Share anonymous usage data", isOn: $shareAnalytics)
                    .onChange(of: shareAnalytics) { _, newValue in
                        AnalyticsManager.shared.setOptOut(!newValue)
                    }
                Text("Helps improve OnTrack. No personal data is collected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Aurora.glassFill)

            Section("Data") {
                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    AuroraRowLabel(title: "Reset My Stats", systemImage: "arrow.counterclockwise.circle.fill", destructive: true)
                }
                .confirmationDialog("Reset Stats", isPresented: $showResetConfirm, titleVisibility: .visible) {
                    Button("Reset All Stats", role: .destructive) {
                        resetAllStats()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This will permanently delete all your habit logs, check-ins, supplement logs and attendance records. This cannot be undone.")
                }

                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    AuroraRowLabel(title: "Delete Account", systemImage: "person.crop.circle.badge.minus", destructive: true)
                }
                .confirmationDialog("Delete Account?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                    Button("Continue to Delete", role: .destructive) {
                        showDeleteFinalConfirm = true
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This will permanently delete your account and all your data. This cannot be undone.")
                }
                .confirmationDialog("Are you absolutely sure?", isPresented: $showDeleteFinalConfirm, titleVisibility: .visible) {
                    Button("Delete My Account Forever", role: .destructive) {
                        Task {
                            let vm = AuthViewModel()
                            _ = await vm.deleteAccount(appState: appState)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your account, habits, supplements, check-ins and group data will be permanently deleted.")
                }
            }
            .listRowBackground(Aurora.glassFill)

            Section("About") {
                HStack {
                    AuroraRowLabel(title: "Version", systemImage: "info.circle")
                    Spacer()
                    Text(Self.appVersion)
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
                HStack {
                    AuroraRowLabel(title: "Build", systemImage: "hammer")
                    Spacer()
                    Text(Self.appBuild)
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
            }
            .listRowBackground(Aurora.glassFill)
        }
        .navigationTitle("Settings")
        .themedList(themeManager)
    }

    /// The real version and build, read from the app itself (these used to be typed in by hand).
    private static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    private static let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"

    private func resetAllStats() {
        guard let userId = appState.currentUser?.id else { return }
        Task {
            let uid = userId.uuidString
            async let a: Void = { _ = try? await supabase.from("habit_logs").delete().eq("user_id", value: uid).execute() }()
            async let b: Void = { _ = try? await supabase.from("daily_checkins").delete().eq("user_id", value: uid).execute() }()
            async let c: Void = { _ = try? await supabase.from("supplement_logs").delete().eq("user_id", value: uid).execute() }()
            async let d: Void = { _ = try? await supabase.from("attendance").delete().eq("user_id", value: uid).execute() }()
            _ = await (a, b, c, d)
            UserDefaults.standard.removeObject(forKey: "checkin_completed_date")
        }
    }
}
