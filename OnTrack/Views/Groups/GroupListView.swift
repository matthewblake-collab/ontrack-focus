import SwiftUI

struct GroupListView: View {
    @State private var viewModel = GroupViewModel()
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    /// Owned by SocialView, whose header "+" opens these too.
    @Binding var showCreateGroup: Bool
    @Binding var showJoinGroup: Bool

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

    /// Hands the group screen what this list already has, so it opens with real content.
    private func preview(for group: AppGroup) -> GroupPreview {
        GroupPreview(
            nextSession: viewModel.nextSessions[group.id],
            myRSVP: viewModel.nextSessionMyRSVPs[group.id],
            rsvpKnown: viewModel.rsvpsLoaded,
            memberCount: viewModel.groupMembers[group.id]?.count
        )
    }

    private func nextSessionLabel(for date: Date) -> String {
        let calendar = Calendar.current
        let now = Date()
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "Session today"
        case 1: return "Session tomorrow"
        default: return "Next session in \(days) days"
        }
    }

    private func reload() async {
        await viewModel.fetchGroups()
        if let userId = appState.currentUser?.id {
            await viewModel.fetchNextSessionRSVPs(userId: userId)
        }
    }

    var body: some View {
        // The title, buttons and Groups / Friends switch live in SocialView, which also owns the
        // NavigationStack. The backdrop comes from there too, so the two pages never show a seam.
        VStack(spacing: 0) {
                    // GROUPS
                    if viewModel.isLoading && viewModel.groups.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(0..<3, id: \.self) { _ in AuroraSkeletonCard() }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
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
                                        .scaledFont(size: 16, weight: .semibold)
                                        .foregroundStyle(Aurora.accentInk)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .background(Capsule().fill(Aurora.accent))
                                }
                                .buttonStyle(.pressable)
                                Button {
                                    showJoinGroup = true
                                } label: {
                                    Text("Join with code")
                                        .scaledFont(size: 16, weight: .semibold)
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
                                    NavigationLink(destination: GroupDetailView(group: group, preview: preview(for: group))) {
                                        HStack(spacing: 12) {
                                            GroupAvatarStackView(members: viewModel.groupMembers[group.id] ?? [], size: 30)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(group.name)
                                                    .scaledFont(size: 17, weight: .semibold)
                                                    .foregroundStyle(Aurora.text)
                                                    .lineLimit(1)
                                                if let members = viewModel.groupMembers[group.id] {
                                                    Text("\(members.count) member\(members.count == 1 ? "" : "s")")
                                                        .scaledFont(size: 13)
                                                        .foregroundStyle(Aurora.textSecondary)
                                                }
                                                if let next = viewModel.nextSessions[group.id], let proposed = next.proposedAt {
                                                    Text(proposed.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                                                        .scaledFont(size: 13)
                                                        .foregroundStyle(Aurora.textTertiary)
                                                    // Holds its place while RSVPs load, so the row never jumps and
                                                    // never claims "RSVP needed" before the answer is known.
                                                    rsvpBadge(viewModel.nextSessionMyRSVPs[group.id])
                                                        .opacity(viewModel.rsvpsLoaded ? 1 : 0)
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
                            .padding(.top, 12)
                            .padding(.bottom, 120)
                        }
                        .scrollIndicators(.hidden)
                        .auroraRefreshable { await reload() }
                    }
        }
        .task { await reload() }
        .onReconnect { await reload() }
        .sheet(isPresented: $showCreateGroup) {
            CreateGroupView(viewModel: viewModel)
        }
        .sheet(isPresented: $showJoinGroup) {
            JoinGroupView(viewModel: viewModel)
        }
        .onReceive(NotificationCenter.default.publisher(for: .groupMembershipChanged)) { _ in
            Task { await viewModel.fetchGroups() }
        }
        .onAppear {
            AnalyticsManager.shared.screen("GroupList")
        }
    }
}
