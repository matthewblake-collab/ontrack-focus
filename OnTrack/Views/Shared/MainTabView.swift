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

    var body: some View {
        ZStack {
            // Global background — sits behind every tab's content
            GeometryReader { geo in
                Image(themeManager.currentBackgroundImage)
                    .resizable()
                    .scaledToFill()
                    .grayscale(1.0)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .ignoresSafeArea()

                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.black.opacity(0.55),
                        Color.black.opacity(0.25),
                        Color.clear
                    ]),
                    startPoint: .top,
                    endPoint: .center
                )
                .ignoresSafeArea()
            }

            tabs
            .tint(themeManager.currentTheme.primary)
            .onChange(of: selectedTab) { _, newValue in
                if newValue == 2 {
                    selectedTab = previousTab
                    showQuickLog = true
                } else {
                    previousTab = newValue
                }
            }
            // FAB button overlay (iOS 26 and earlier; iOS 27 uses the native prominent tab)
            VStack {
                Spacer()
                if !Self.usesProminentTab {
                Button {
                    showQuickLog = true
                } label: {
                    ZStack {
                        Circle()
                            .fill(themeManager.currentTheme.gradient)
                            .frame(width: 56, height: 56)
                            .shadow(color: themeManager.currentTheme.primary.opacity(0.55), radius: 12, y: 4)
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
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
            .fullScreenCover(isPresented: $showFoundationCard) {
                FoundationMemberCardView {
                    UserDefaults.standard.set(true, forKey: "foundation_welcome_seen")
                    showFoundationCard = false
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showProfile = true
                    } label: {
                        Image(systemName: "person.circle.fill")
                            .font(.system(size: 26))
                    }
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
                showWhatsNew = true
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
                Tab("Home", systemImage: "house.fill", value: 0) { DailyActionsView() }
                Tab("Social", systemImage: "person.2.fill", value: 1) { SocialView() }
                Tab("Wellbeing", systemImage: "heart.fill", value: 3) { MentalHealthView() }
                Tab("Supps", systemImage: "pills.fill", value: 4) { SupplementsView() }
                // Tapping it opens Quick Log; the onChange in body snaps selection back.
                Tab("Quick Log", systemImage: "plus", value: 2, role: .prominent) { Color.clear }
            }
        } else {
            TabView(selection: $selectedTab) {
                DailyActionsView()
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }
                    .tag(0)

                SocialView()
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
                    .tabItem {
                        Label("Wellbeing", systemImage: "heart.fill")
                    }
                    .tag(3)

                SupplementsView()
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
