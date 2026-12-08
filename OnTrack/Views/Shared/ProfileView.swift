import SwiftUI
import Supabase

struct ProfileView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(ProgressViewModel.self) private var progressVM
    @State private var isEditing = false
    @State private var newDisplayName = ""
    @State private var isLoading = false
    @State private var errorMessage: String? = nil
    @State private var showSignOutConfirm = false
    @State private var showImagePicker = false
    @State private var isUploadingAvatar = false
    @State private var insightsVM = InsightsViewModel()
    @State private var showProgress = false
    @State private var showTrophyRoom = false
    @State private var protocolVM = ProtocolViewModel()
    @State private var showProtocolSheet = false
    @State private var dashboardVM = DashboardEntryViewModel()
    @State private var showDashboardSafari = false
    @State private var showUpgradePrompt = false
    @State private var friendCode = ""
    @State private var copiedFriendCode = false

    private var protocolRow: AuroraNavRow {
        if let p = protocolVM.activeProtocol {
            let cfg = ProtocolConfig.config(for: p.protocolType)
            var parts = ["Week \(p.weekNumber)"]
            if let cfg { parts.append(cfg.displayName) }
            parts.append("Day \(p.daysSinceStart)")
            var detail: String? = nil
            if let next = ProtocolConfig.nextPhase(for: p.protocolType, weekNumber: p.weekNumber) {
                detail = "Next: \(next.name) in \(max(0, next.weekStart - p.weekNumber))w"
            }
            return AuroraNavRow(icon: "waveform.path.ecg", title: p.protocolName,
                                subtitle: parts.joined(separator: " · "), detail: detail)
        }
        return AuroraNavRow(icon: "waveform.path.ecg", title: "Set up your protocol",
                            subtitle: "TRT, fat loss, Hyrox, muscle gain and more")
    }

    var body: some View {
        NavigationStack {
            List {
                // AVATAR + NAME
                Section {
                    VStack(spacing: 12) {
                        Button {
                            showImagePicker = true
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                avatarView
                                Image(systemName: "camera.circle.fill")
                                    .font(.system(size: 26))
                                    .foregroundStyle(Aurora.text)
                                    .background(Aurora.base.clipShape(Circle()))
                                    .offset(x: 4, y: 4)
                            }
                        }
                        .accessibilityLabel("Change profile photo")
                        .buttonStyle(.pressable)
                        .overlay {
                            if isUploadingAvatar {
                                ProgressView()
                                    .tint(themeManager.currentTheme.primary)
                            }
                        }

                        Text(appState.currentUser?.displayName ?? "User")
                            .scaledFont(size: 26, weight: .bold)
                            .foregroundStyle(Aurora.text)
                        if !friendCode.isEmpty {
                            Button {
                                UIPasteboard.general.string = friendCode
                                copiedFriendCode = true
                            } label: {
                                HStack(spacing: 6) {
                                    Text("Friend code")
                                        .scaledFont(size: 13, weight: .medium)
                                        .foregroundStyle(Aurora.textSecondary)
                                    Text(friendCode)
                                        .scaledFont(size: 13, weight: .semibold)
                                        .monospaced()
                                        .foregroundStyle(Aurora.text)
                                    Image(systemName: copiedFriendCode ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(copiedFriendCode ? Aurora.accent : Aurora.textSecondary)
                                }
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.pressable)
                            .accessibilityLabel("Friend code \(friendCode)")
                            .accessibilityHint(copiedFriendCode ? "Copied" : "Copies your friend code")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                // MY PROGRESS + TROPHY ROOM
                Section {
                    Button { showProgress = true } label: {
                        AuroraNavRow(icon: "chart.bar.fill", iconColor: Aurora.warn,
                                     title: "My progress",
                                     subtitle: "Habits, sessions and supplements",
                                     detail: "\(progressVM.todayCompletionPct)% done today")
                    }
                    .buttonStyle(.pressable)
                    .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    Button { showTrophyRoom = true } label: {
                        AuroraNavRow(icon: "trophy.fill",
                                     title: "Trophy room",
                                     subtitle: "Running and personal bests",
                                     detail: progressVM.mostRecentPBSummary.isEmpty ? nil : progressVM.mostRecentPBSummary)
                    }
                    .buttonStyle(.pressable)
                    .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    // DASHBOARD ENTRY (premium only). Non-premium users used to see a locked
                    // row that led to an "Upgrade" button with no billing behind it. It stays
                    // hidden until in-app purchase is wired; DashboardUpgradePromptSheet is kept
                    // for that day.
                    if appState.currentUser?.isPremium == true {
                        DashboardEntryCard(
                            vm: dashboardVM,
                            showSafari: $showDashboardSafari,
                            showUpgrade: $showUpgradePrompt
                        )
                        .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    // MY PROTOCOL (premium only)
                    if appState.currentUser?.isPremium == true {
                        Button { showProtocolSheet = true } label: {
                            protocolRow
                        }
                        .buttonStyle(.pressable)
                        .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
                .onAppear {
                    Task { await progressVM.loadAll() }
                }

                // INSIGHTS
                Section {
                    InsightsGridView(vm: insightsVM)
                        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                        .listRowBackground(Color.clear)
                } header: {
                    AuroraSectionLabel(text: "My stats").textCase(nil)
                }

                // DISPLAY NAME
                Section {
                    if isEditing {
                        TextField("Display Name", text: $newDisplayName)
                        Button("Save") {
                            Task { await saveDisplayName() }
                        }
                        .disabled(newDisplayName.isEmpty || isLoading)
                        Button("Cancel", role: .cancel) {
                            isEditing = false
                        }
                    } else {
                        HStack {
                            Text(appState.currentUser?.displayName ?? "User")
                            Spacer()
                            Button("Edit") {
                                newDisplayName = appState.currentUser?.displayName ?? ""
                                isEditing = true
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Aurora.text)
                        }
                    }
                } header: {
                    AuroraSectionLabel(text: "Display name").textCase(nil)
                }
                .listRowBackground(Aurora.glassFill)

                if let error = errorMessage {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }

                Section {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        AuroraRowLabel(title: "Settings", systemImage: "gearshape.fill")
                    }
                }
                .listRowBackground(Aurora.glassFill)

                Section {
                    Button(role: .destructive) {
                        showSignOutConfirm = true
                    } label: {
                        AuroraRowLabel(title: "Sign out", systemImage: "rectangle.portrait.and.arrow.right", destructive: true)
                    }
                }
                .listRowBackground(Aurora.glassFill)
            }
            .scrollContentBackground(.hidden)
            .background(AuroraBackground())
            .navigationTitle("Profile")
            .sheet(isPresented: $showProgress) {
                UserProgressView(vm: progressVM)
            }
            .sheet(isPresented: $showTrophyRoom) {
                TrophyRoomView(vm: progressVM)
            }
            .sheet(isPresented: $showProtocolSheet) {
                ProtocolSetupView(vm: protocolVM)
                    .environmentObject(appState)
                    .environmentObject(themeManager)
            }
            .sheet(isPresented: $showDashboardSafari, onDismiss: { dashboardVM.clearMagicLink() }) {
                if let url = dashboardVM.dashboardURL {
                    DashboardSafariView(url: url)
                        .ignoresSafeArea()
                }
            }
            .sheet(isPresented: $showUpgradePrompt) {
                DashboardUpgradePromptSheet()
                    .environmentObject(themeManager)
            }
            .sheet(isPresented: $showImagePicker) {
                ImagePickerView { data in
                    Task { await uploadAvatar(data: data) }
                }
            }
            .confirmationDialog("Sign Out", isPresented: $showSignOutConfirm) {
                Button("Sign Out", role: .destructive) {
                    Task { await appState.signOut() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Are you sure you want to sign out?")
            }
            .task {
                if let userId = appState.currentUser?.id {
                    await insightsVM.fetchInsights(userId: userId)
                    await protocolVM.loadActive(userId: userId)
                    await dashboardVM.loadBadge(userId: userId)
                }
            }
            .task { await loadFriendCode() }
        }
    }

    /// Reads the code people type to add you. Read only: the Friends tab is what creates one.
    private func loadFriendCode() async {
        guard let userId = appState.currentUser?.id else { return }
        struct FriendCodeRow: Decodable { let code: String }
        let rows: [FriendCodeRow]? = try? await supabase
            .from("friend_codes")
            .select("code")
            .eq("user_id", value: userId.uuidString.lowercased())
            .limit(1)
            .execute()
            .value
        if let code = rows?.first?.code { friendCode = code }
    }

    @ViewBuilder
    var avatarView: some View {
        if let urlString = appState.currentUser?.avatarURL,
           let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: 90, height: 90)
                        .clipShape(Circle())
                default:
                    defaultAvatar
                }
            }
        } else {
            defaultAvatar
        }
    }

    var defaultAvatar: some View {
        Image(systemName: "person.circle.fill")
            .font(.system(size: 90))
            .foregroundStyle(themeManager.currentTheme.gradient)
    }

    func uploadAvatar(data: Data) async {
        guard let userId = appState.currentUser?.id else { return }
        isUploadingAvatar = true
        errorMessage = nil
        do {
            let path = "\(userId.uuidString)/avatar.jpg"
            try await supabase.storage
                .from("avatars")
                .upload(path, data: data, options: FileOptions(contentType: "image/jpeg", upsert: true))
            let publicURL = try supabase.storage
                .from("avatars")
                .getPublicURL(path: path)
            try await supabase
                .from("profiles")
                .update(["avatar_url": publicURL.absoluteString])
                .eq("id", value: userId.uuidString)
                .execute()
            await appState.fetchProfile(userId: userId)
        } catch {
            errorMessage = error.localizedDescription
        }
        isUploadingAvatar = false
    }

    func saveDisplayName() async {
        isLoading = true
        errorMessage = nil
        do {
            guard let userId = appState.currentUser?.id else { return }
            try await supabase
                .from("profiles")
                .update(["display_name": newDisplayName])
                .eq("id", value: userId.uuidString)
                .execute()
            await appState.fetchProfile(userId: userId)
            isEditing = false
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Insights Grid

struct InsightsGridView: View {
    let vm: InsightsViewModel
    @EnvironmentObject private var themeManager: ThemeManager

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        if vm.isLoading && !vm.hasLoaded {
            // Same size and inset as the real cards, so nothing jumps when they arrive.
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: Aurora.radiusTile, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 140)
                }
            }
            .padding(12)
            .accessibilityElement()
            .accessibilityLabel("Loading")
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                InsightCard(
                    value: "\(vm.sessionsAttended)",
                    label: "Sessions\nAttended",
                    icon: "figure.run",
                    gradient: themeManager.currentTheme.gradient
                )
                InsightCard(
                    value: "\(vm.supplementsTaken)",
                    label: "Supplements\nLogged",
                    icon: "pills.fill",
                    gradient: themeManager.currentTheme.gradient
                )
                InsightCard(
                    value: "\(vm.longestCurrentStreak)",
                    label: "Longest\nStreak",
                    icon: "flame.fill",
                    gradient: themeManager.currentTheme.gradient
                )
                InsightCard(
                    value: vm.mostConsistentHabit ?? "—",
                    label: "Most\nConsistent",
                    icon: "star.fill",
                    gradient: themeManager.currentTheme.gradient,
                    isText: true
                )
            }
            .padding(12)
        }
    }
}

struct InsightCard: View {
    let value: String
    let label: String
    let icon: String
    let gradient: LinearGradient
    var isText: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.textSecondary)

            if isText {
                Text(value)
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            } else {
                Text(value)
                    .scaledFont(size: 28, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }

            Text(label)
                .scaledFont(size: 12, weight: .medium)
                .foregroundStyle(Aurora.textSecondary)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .padding(14)
        .glass()
    }
}
