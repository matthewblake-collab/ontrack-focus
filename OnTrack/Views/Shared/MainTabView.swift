import SwiftUI
import Supabase

struct MainTabView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @State private var selectedTab = 0
    @State private var showNotificationDeniedAlert = false
    @State private var showProfile = false
    @State private var showWhatsNew = false
    @State private var showActivitySummary = false
    @State private var activityVM = ActivitySummaryViewModel()
    @State private var progressVM = ProgressViewModel()
    @State private var showQuickLog = false
    @State private var quickLogVM = QuickLogViewModel()
    @StateObject private var quickAddHabitVM = HabitViewModel()
    @State private var quickAddSupplementVM = SupplementViewModel()
    @State private var previousTab = 0
    @State private var showFoundationCard = false
    @State private var showHeartRate = false
    @State private var heartRateSummary: HeartRateWorkoutSummary?
    @State private var groupInvite: GroupInviteCode?

    var body: some View {
        ZStack {
            // Global background — sits behind every tab's content
            AuroraBackground()

            // The tab bar's selected item is white. Each page keeps the mint tint for its own controls.
            tabs
            .tint(Aurora.text)
            .onChange(of: selectedTab) { _, newValue in
                if newValue == 2 {
                    selectedTab = previousTab
                    showQuickLog = true
                } else {
                    previousTab = newValue
                }
            }
            // Above the tab bar: the heart rate workout pill (tappable) and, above it, the offline strip.
            // Their own layer, not an overlay on the + button, which is only 56pt wide.
            VStack(spacing: 10) {
                Spacer()
                if !NetworkMonitor.shared.isOnline {
                    AuroraOfflineBanner()
                        .padding(.horizontal, 20)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                HeartRateWorkoutPill(
                    onOpenLive: { showHeartRate = true },
                    onOpenSummary: { summary in
                        HeartRateSession.shared.autoEndedSummary = nil
                        heartRateSummary = summary
                    }
                )
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            .padding(.bottom, 96)
            .frame(maxWidth: .infinity)
            .animation(Aurora.ease, value: NetworkMonitor.shared.isOnline)

            // FAB button overlay (iOS 26 and earlier; iOS 27 uses the native prominent tab)
            VStack {
                Spacer()
                if !Self.usesProminentTab {
                Button {
                    showQuickLog = true
                } label: {
                    ZStack {
                        Circle()
                            .fill(Aurora.accent)
                            .frame(width: 56, height: 56)
                            .shadow(color: Color.black.opacity(0.35), radius: 12, y: 6)
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Aurora.accentInk)
                    }
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Quick log")
                .offset(y: -28)
                }
            }
            .ignoresSafeArea(.keyboard)
            .sheet(isPresented: $showQuickLog, onDismiss: {
                NotificationCenter.default.post(name: .quickLogDidComplete, object: nil)
            }) {
                QuickLogHubSheet(
                    supplementVM: quickAddSupplementVM,
                    habitVM: quickAddHabitVM,
                    quickLogVM: quickLogVM,
                    userId: appState.currentUser?.id
                )
                .environmentObject(appState)
                .environmentObject(themeManager)
            }
            .sheet(isPresented: $showProfile) {
                ProfileView()
            }
            .sheet(isPresented: $showWhatsNew) {
                WhatsNewView()
            }
            .sheet(isPresented: $showActivitySummary) {
                ActivitySummaryView(items: activityVM.items)
            }
            .fullScreenCover(isPresented: $showHeartRate) { LiveHeartRateView() }
            .sheet(item: $heartRateSummary) { summary in
                HeartRateSummaryView(summary: summary)
                    .presentationBackground { AuroraSheetBackground() }
                    .interactiveDismissDisabled()
            }
            .fullScreenCover(isPresented: $showFoundationCard) {
                FoundationMemberCardView {
                    UserDefaults.standard.set(true, forKey: "foundation_welcome_seen")
                    showFoundationCard = false
                }
            }
            // A group invite link or QR, held in AppState through any sign-in, lands here.
            .sheet(item: $groupInvite) { invite in
                GroupInviteSheet(code: invite.code) { selectedTab = 1 }
            }
            .onReceive(appState.$pendingGroupInviteCode) { code in
                guard let code else { return }
                appState.pendingGroupInviteCode = nil
                groupInvite = GroupInviteCode(code: code)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showProfile = true
                    } label: {
                        Image(systemName: "person.circle.fill")
                            .font(.system(size: 26))
                    }
                    .accessibilityLabel("Profile")
                }
            }
        }
        .environment(progressVM)
        .onAppear {
            NotificationManager.shared.requestPermission()
            if appState.currentUser?.isFoundationMember == true,
               !UserDefaults.standard.bool(forKey: "foundation_welcome_seen") {
                showFoundationCard = true
            }
        }
        // Try immediately if currentUser is already loaded
        .task {
            if HealthKitManager.shared.isAuthorized {
                await HealthKitManager.shared.fetchAll()
            }

            await checkNotificationStatus()

            if VersionChangeManager.shared.isFreshUpdate {
                // No notes for this version: don't open an empty sheet.
                if VersionChangeManager.shared.changelogForCurrentVersion.isEmpty {
                    VersionChangeManager.shared.markSeen()
                } else {
                    showWhatsNew = true
                }
            }

            guard appState.currentUser != nil else { return }
            await checkAndShowActivitySummary()
        }
        // Handle case where currentUser loads asynchronously after view appears
        .onChange(of: appState.currentUser?.id) { oldId, newId in
            guard oldId == nil, newId != nil else { return }
            // Foundation member card — also check here for async profile load
            if appState.currentUser?.isFoundationMember == true,
               !UserDefaults.standard.bool(forKey: "foundation_welcome_seen") {
                showFoundationCard = true
            }
        }
        .alert("Notifications Disabled", isPresented: $showNotificationDeniedAlert) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Enable notifications in Settings to receive session and habit reminders.")
        }
    }

    /// iOS 27 has a native prominent tab (its own glass button), which replaces the dummy
    /// middle tab and the floating + overlay. Earlier iOS keeps the original layout.
    private static var usesProminentTab: Bool {
        if #available(iOS 27.0, *) { return true } else { return false }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 27.0, *) {
            TabView(selection: $selectedTab) {
                Tab("Home", systemImage: "house.fill", value: 0) { DailyActionsView().tint(Aurora.accent) }
                Tab("Social", systemImage: "person.2.fill", value: 1) { SocialView().tint(Aurora.accent) }
                Tab("Wellbeing", systemImage: "heart.fill", value: 3) { MentalHealthView().tint(Aurora.accent) }
                Tab("Supps", systemImage: "pills.fill", value: 4) { SupplementsView().tint(Aurora.accent) }
                // Tapping it opens Quick Log; the onChange in body snaps selection back.
                Tab("Quick Log", systemImage: "plus", value: 2, role: .prominent) { Color.clear }
            }
        } else {
            TabView(selection: $selectedTab) {
                DailyActionsView()
                    .tint(Aurora.accent)
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }
                    .tag(0)

                SocialView()
                    .tint(Aurora.accent)
                    .tabItem {
                        Label("Social", systemImage: "person.2.fill")
                    }
                    .tag(1)

                // Dummy tab — intercepted by FAB
                Color.clear
                    .tabItem {
                        Label("", systemImage: "")
                    }
                    .tag(2)

                MentalHealthView()
                    .tint(Aurora.accent)
                    .tabItem {
                        Label("Wellbeing", systemImage: "heart.fill")
                    }
                    .tag(3)

                SupplementsView()
                    .tint(Aurora.accent)
                    .tabItem {
                        Label("Supps", systemImage: "pills.fill")
                    }
                    .tag(4)
            }
        }
    }

    private func checkNotificationStatus() async {
        let status = await NotificationManager.shared.authorizationStatus()
        guard status == .denied else { return }
        // Nudge at most once every 30 days, not on every launch.
        let key = "notifications_denied_prompt_date"
        if let last = UserDefaults.standard.object(forKey: key) as? Date,
           Date().timeIntervalSince(last) < 30 * 24 * 60 * 60 {
            return
        }
        UserDefaults.standard.set(Date(), forKey: key)
        showNotificationDeniedAlert = true
    }

    private func checkAndShowActivitySummary() async {
        guard let userId = appState.currentUser?.id else { return }
        let lastOpen = UserDefaults.standard.object(forKey: "last_app_open_date") as? Date
        UserDefaults.standard.set(Date(), forKey: "last_app_open_date")
        guard let lastOpen else { return }
        await activityVM.fetchSince(lastOpen: lastOpen, userId: userId)
        if !activityVM.items.isEmpty {
            showActivitySummary = true
        }
    }
}

extension Notification.Name {
    static let quickLogDidComplete = Notification.Name("quickLogDidComplete")
}

/// Wraps an invite code so `.sheet(item:)` can present it.
struct GroupInviteCode: Identifiable {
    let code: String
    var id: String { code }
}
