import SwiftUI

struct GroupListView: View {
    @State private var viewModel = GroupViewModel()
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var showCreateGroup = false
    @State private var showJoinGroup = false
    @State private var showProfile = false
    @State private var showNotifications = false
    @State private var pendingCount: Int = 0

    // TODO: sort by check-in status once async state is available
    var sortedGroups: [AppGroup] {
        viewModel.groups.sorted { $0.name < $1.name }
    }

    private func rsvpBadge(_ status: String?) -> some View {
        let label: String
        let color: Color
        switch status {
        case "going":
            label = "Going"
            color = Aurora.accent
        case "maybe":
            label = "Maybe"
            color = Aurora.warn
        case "not_going":
            label = "Not going"
            color = Aurora.danger
        default:
            label = "RSVP needed"
            color = Aurora.warn
        }
        return Text(label)
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
    }

    private func nextSessionLabel(for date: Date) -> String {
        let calendar = Calendar.current
        let now = Date()
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "📅 Session today"
        case 1: return "📅 Session tomorrow"
        default: return "📅 Next session in \(days) days"
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                // Background comes from SocialView behind the pager, so the two never show a seam.
                Color.clear

                // CONTENT
                VStack(spacing: 0) {
                    // HEADER
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hi, \(appState.currentUser?.displayName.components(separatedBy: " ").first ?? "there")")
                                .font(Aurora.eyebrow())
                                .tracking(0.4)
                                .foregroundStyle(Aurora.textSecondary)
                                .lineLimit(1)
                            Text("Groups")
                                .font(Aurora.title())
                                .tracking(-0.5)
                                .foregroundStyle(Aurora.text)
                        }
                        Spacer()
                        HStack(spacing: 10) {
                            AuroraHeaderIcon(systemName: "bell", label: "Notifications", showsDot: pendingCount > 0) {
                                showNotifications = true
                            }
                            AuroraHeaderIcon(systemName: "person", label: "Profile") {
                                showProfile = true
                            }
                            Menu {
                                Button { showCreateGroup = true } label: { Label("Create Group", systemImage: "plus.circle") }
                                Button { showJoinGroup = true } label: { Label("Join Group", systemImage: "arrow.right.circle") }
                            } label: {
                                AuroraAddLabel()
                            }
                            .accessibilityLabel("Create or join a group")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 16)

                    // GROUPS
                    if viewModel.isLoading {
                        VStack(spacing: 10) {
                            ForEach(0..<3, id: \.self) { _ in AuroraSkeletonCard() }
                        }
                        .padding(.horizontal, 20)
                        Spacer()
                    } else if viewModel.groups.isEmpty {
                        Spacer()
                        VStack(spacing: 16) {
                            AuroraIconTile(systemName: "person.3.fill")
                            Text("No groups yet")
                                .font(.title2)
                                .fontWeight(.semibold)
                                .foregroundStyle(.white)
                            Text("Create a group or join one\nwith an invite code")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.7))
                                .multilineTextAlignment(.center)
                            HStack(spacing: 12) {
                                Button {
                                    showCreateGroup = true
                                } label: {
                                    Text("Create")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Aurora.accentInk)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .background(Capsule().fill(Aurora.accent))
                                }
                                .buttonStyle(.pressable)
                                Button {
                                    showJoinGroup = true
                                } label: {
                                    Text("Join with code")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Aurora.text)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .glass(radius: 24)
                                }
                                .buttonStyle(.pressable)
                            }
                            .padding(.horizontal)
                        }
                        .padding()
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(sortedGroups) { group in
                                    NavigationLink(destination: GroupDetailView(group: group)) {
                                        HStack(spacing: 12) {
                                            GroupAvatarStackView(members: viewModel.groupMembers[group.id] ?? [], size: 30)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(group.name)
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(Aurora.text)
                                                    .lineLimit(1)
                                                if let members = viewModel.groupMembers[group.id] {
                                                    Text("\(members.count) member\(members.count == 1 ? "" : "s")")
                                                        .font(.system(size: 13))
                                                        .foregroundStyle(Aurora.textSecondary)
                                                }
                                                if let next = viewModel.nextSessions[group.id], let proposed = next.proposedAt {
                                                    Text(proposed.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                                                        .font(.system(size: 13))
                                                        .foregroundStyle(Aurora.textTertiary)
                                                    rsvpBadge(viewModel.nextSessionMyRSVPs[group.id])
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(Aurora.textTertiary)
                                        }
                                        .padding(16)
                                        .glass()
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.pressable)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 120)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
            .navigationBarHidden(true)
                .auroraNavigationBackground()
            .task {
                await viewModel.fetchGroups()
                if let userId = appState.currentUser?.id {
                    await viewModel.fetchNextSessionRSVPs(userId: userId)
                    pendingCount = await fetchPendingNotificationCount(userId: userId)
                }
            }
            .sheet(isPresented: $showCreateGroup) {
                CreateGroupView(viewModel: viewModel)
            }
            .sheet(isPresented: $showJoinGroup) {
                JoinGroupView(viewModel: viewModel)
            }
            .sheet(isPresented: $showProfile) {
                ProfileView()
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsView()
            }
            .onChange(of: showNotifications) { _, isShowing in
                if !isShowing {
                    Task {
                        if let userId = appState.currentUser?.id {
                            pendingCount = await fetchPendingNotificationCount(userId: userId)
                        }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .groupMembershipChanged)) { _ in
                Task { await viewModel.fetchGroups() }
            }
            .onboardingTooltip(screen: "groups", title: "Your Groups", message: "Create or join groups with friends and teammates. Share sessions, track attendance and stay accountable together.", icon: "person.3.fill")
        }
        .onAppear {
            AnalyticsManager.shared.screen("GroupList")
        }
    }
}
