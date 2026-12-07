import SwiftUI

/// The Social tab: one title, one switch, then Groups or Friends.
/// One NavigationStack for both pages, so a pushed group or friend covers the header instead of
/// sliding in underneath it.
struct SocialView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedSegment = 0
    @State private var showProfile = false
    @State private var showNotifications = false
    @State private var pendingCount = 0
    @State private var showCreateGroup = false
    @State private var showJoinGroup = false
    @State private var showFriendCode = false
    @State private var showQRScanner = false

    var body: some View {
        ZStack(alignment: .top) {
            AuroraBackground()

            NavigationStack {
                VStack(spacing: 0) {
                    header
                        .padding(.top, 8)

                    AuroraSegmented(options: [("Groups", 0), ("Friends", 1)], selection: $selectedSegment)
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .padding(.bottom, 4)

                    // Both pages stay built; the switch cross-fades. The old paging TabView fell out of
                    // step with the switch when a tap landed mid-swipe.
                    ZStack {
                        GroupListView(showCreateGroup: $showCreateGroup, showJoinGroup: $showJoinGroup)
                            .auroraPage(isActive: selectedSegment == 0)
                        FriendsTabView(showFriendCode: $showFriendCode, showQRScanner: $showQRScanner)
                            .auroraPage(isActive: selectedSegment == 1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: selectedSegment)
                }
                .navigationBarHidden(true)
                .auroraNavigationBackground()
                .onboardingTooltip(screen: "groups", title: "Your Groups", message: "Create or join groups with friends and teammates. Share sessions, track attendance and stay accountable together.", icon: "person.3.fill")
            }
        }
        .task { await refreshPendingCount() }
        .sheet(isPresented: $showProfile) {
            ProfileView()
        }
        .sheet(isPresented: $showNotifications) {
            NotificationsView()
        }
        .onChange(of: showNotifications) { _, isShowing in
            if !isShowing { Task { await refreshPendingCount() } }
        }
    }

    private var header: some View {
        AuroraTabHeader(title: "Social") {
            AuroraHeaderIcon(systemName: "bell", label: "Notifications", showsDot: pendingCount > 0) {
                showNotifications = true
            }
            AuroraHeaderIcon(systemName: "person", label: "Profile") {
                showProfile = true
            }
            Menu {
                Section("Groups") {
                    Button { showCreateGroup = true } label: { Label("Create a group", systemImage: "plus.circle") }
                    Button { showJoinGroup = true } label: { Label("Join with a code", systemImage: "arrow.right.circle") }
                }
                Section("Friends") {
                    Button { showFriendCode = true } label: { Label("Share my friend code", systemImage: "qrcode") }
                    Button { showQRScanner = true } label: { Label("Scan a friend code", systemImage: "qrcode.viewfinder") }
                }
            } label: {
                AuroraAddLabel()
            }
            .buttonStyle(.pressable)
            // The system tints menu icons with the app accent; keep them white.
            .tint(Aurora.text)
            .accessibilityLabel("Add a group or a friend")
        }
    }

    private func refreshPendingCount() async {
        guard let userId = appState.currentUser?.id else { return }
        pendingCount = await fetchPendingNotificationCount(userId: userId)
    }
}
