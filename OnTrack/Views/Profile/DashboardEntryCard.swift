import SwiftUI

/// Card in ProfileView that opens the web premium dashboard.
/// Premium → SFSafariViewController to the magic-link URL.
/// Non-premium → upgrade prompt sheet.
struct DashboardEntryCard: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appState: AppState
    let vm: DashboardEntryViewModel
    @Binding var showSafari: Bool
    @Binding var showUpgrade: Bool

    var isPremium: Bool { appState.currentUser?.isPremium == true }

    var body: some View {
        Button {
            if isPremium {
                Task { await openDashboard() }
            } else {
                showUpgrade = true
            }
        } label: {
            AuroraNavRow(icon: "rectangle.stack.fill",
                         title: isPremium ? "Health dashboard" : "Health dashboard",
                         subtitle: detailLine,
                         badge: isPremium ? vm.badgeCount : 0,
                         locked: !isPremium,
                         loading: vm.isFetchingURL)
        }
        .buttonStyle(.pressable)
        .alert("Couldn't open dashboard", isPresented: .constant(vm.errorMessage != nil)) {
            Button("OK", role: .cancel) { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }

    private var detailLine: String {
        if !isPremium { return "Bloodwork · Supplements · Workouts · Journal" }
        if vm.badgeCount > 0 {
            return "\(vm.badgeCount) update\(vm.badgeCount == 1 ? "" : "s") · open in browser"
        }
        return "Open in browser — pre-authenticated"
    }

    private func openDashboard() async {
        await vm.fetchMagicLink()
        if vm.dashboardURL != nil {
            showSafari = true
        }
    }
}
