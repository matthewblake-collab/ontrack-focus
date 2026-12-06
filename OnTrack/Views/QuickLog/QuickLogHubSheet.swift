import SwiftUI

/// The Quick-Log FAB hub — a compact half-sheet with two big tiles. Each tile opens
/// its own focused mini-sheet; when a log completes there, the sub-sheet calls
/// `onComplete` which dismisses this hub, so the whole flow collapses back to the app.
struct QuickLogHubSheet: View {
    @ObservedObject var supplementVM: SupplementViewModel
    @ObservedObject var habitVM: HabitViewModel
    let quickLogVM: QuickLogViewModel
    let userId: UUID?

    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var showSupplementSheet = false
    @State private var showSessionSheet = false

    private let cardColor = Aurora.glassFill

    var body: some View {
        VStack(spacing: 16) {
            Text("Quick log")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Aurora.text)
                .padding(.top, 20)

            HStack(spacing: 12) {
                tile(icon: "pills.fill", label: "Supplement", hint: "Tick one off") { showSupplementSheet = true }
                tile(icon: "figure.strengthtraining.traditional", label: "Session", hint: "Log a workout") { showSessionSheet = true }
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 0)
        }
        // Painted as the sheet's own background so it reaches every edge of the floating sheet.
        .presentationBackground { AuroraSheetBackground() }
        .presentationDetents([.height(250)])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showSupplementSheet) {
            QuickLogSupplementSheet(supplementVM: supplementVM, userId: userId, onComplete: { dismiss() })
                .environmentObject(themeManager)
        }
        .sheet(isPresented: $showSessionSheet) {
            QuickLogSessionSheet(habitVM: habitVM, quickLogVM: quickLogVM, userId: userId, onComplete: { dismiss() })
                .environmentObject(themeManager)
        }
    }

    private func tile(icon: String, label: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                AuroraIconTile(systemName: icon)
                VStack(spacing: 2) {
                    Text(label)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                    Text(hint)
                        .font(.system(size: 13))
                        .foregroundStyle(Aurora.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .glass()
        }
        .buttonStyle(.pressable)
    }
}
