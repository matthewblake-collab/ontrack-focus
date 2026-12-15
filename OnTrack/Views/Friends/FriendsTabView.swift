import SwiftUI

struct FriendsTabView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @State var selectedTab: Int = 0
    @State var feedVM = FeedViewModel()
    @State private var friendsVM = FriendsViewModel()
    @State private var searchText = ""
    @State private var searchResults: [Profile] = []
    @State private var isSearching = false
    /// Owned by SocialView, whose header "+" opens these too.
    @Binding var showFriendCode: Bool
    @Binding var showQRScanner: Bool
    @State private var friendsExpanded = false
    @State private var searchTask: Task<Void, Never>? = nil

    private var currentUserID: String {
        appState.currentUser?.id.uuidString ?? ""
    }

    private var currentUserDisplayName: String {
        appState.currentUser?.displayName ?? ""
    }

    private var derivedFriendIDs: [String] {
        friendsVM.friends.compactMap { f -> String? in
            f.requesterId.lowercased() == currentUserID.lowercased() ? f.receiverId : f.requesterId
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Background comes from SocialView behind the pager.
            Color.clear

            VStack(spacing: 0) {
                // Second level under the Groups / Friends switch: quiet text tabs, not another pill.
                AuroraTextTabs(
                    options: [("Feed", 0), ("People", 1), ("Requests", 2)],
                    selection: $selectedTab,
                    badges: [2: friendsVM.pendingReceived.count]
                )
                .padding(.horizontal, 22)
                .padding(.top, 6)

                // Content: pages stay built and cross-fade (no nested paging TabView).
                ZStack {
                    FeedView(
                        vm: feedVM,
                        friendIDs: derivedFriendIDs,
                        currentUserID: currentUserID,
                        currentUserDisplayName: currentUserDisplayName,
                        friendCode: friendsVM.friendCode
                    )
                    .auroraPage(isActive: selectedTab == 0)
                    friendsContent
                        .auroraPage(isActive: selectedTab == 1)
                    requestsContent
                        .auroraPage(isActive: selectedTab == 2)
                }
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: selectedTab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await reloadFriends() }
        .onReconnect { await reloadFriends() }
        .sheet(isPresented: $showFriendCode) {
            FriendCodeSheet(code: friendsVM.friendCode)
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet { code in
                // A group invite QR scanned here still works: hand it to the join sheet.
                if code.contains("/join/"), let invite = GroupInviteLink.code(fromText: code) {
                    appState.pendingGroupInviteCode = invite
                    return
                }
                let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                searchText = trimmed
                searchTask?.cancel()
                searchTask = Task { await performSearch(query: trimmed) }
            }
        }
        .onAppear {
            AnalyticsManager.shared.screen("Friends")
        }
    }

    private func reloadFriends() async {
        await friendsVM.fetchFriends(userId: currentUserID)
        await friendsVM.fetchOrCreateFriendCode(userId: currentUserID)
        let ids = derivedFriendIDs
        await friendsVM.fetchActiveTodayStatus(friendIds: ids)
        await friendsVM.fetchMutualGroupCounts(currentUserId: currentUserID, friendIds: ids)
    }

    // MARK: - Friends content

    var friendsContent: some View {
        VStack(spacing: 0) {
            // Search bar stays put above the scrolling list.
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Aurora.textTertiary)
                TextField("Search by username or friend code", text: $searchText)
                    .foregroundColor(.white)
                    .autocapitalization(.none)
                    .onChange(of: searchText) { _, newValue in
                        searchTask?.cancel()
                        searchTask = Task { await performSearch(query: newValue) }
                    }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Aurora.textTertiary)
                            .frame(width: 32, height: 44)
                    }
                    .accessibilityLabel("Clear search")
                }
                Button { showFriendCode = true } label: {
                    Image(systemName: "qrcode").foregroundStyle(Aurora.text)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("My friend code")
                Button { showQRScanner = true } label: {
                    Image(systemName: "qrcode.viewfinder").foregroundStyle(Aurora.text)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Scan a friend code")
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .glass(radius: 22)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            // Friend profiles push on SocialView's NavigationStack and cover the whole Social screen.
            Group {
                ScrollView {
                    VStack(spacing: 12) {
                        if !searchText.isEmpty {
                            if isSearching {
                                ProgressView().padding()
                            } else if searchResults.isEmpty {
                                Text("No users found")
                                    .foregroundColor(.white.opacity(0.5))
                                    .padding()
                            } else {
                                ForEach(searchResults) { profile in
                                    SearchResultRow(profile: profile, currentUserId: currentUserID,
                                                    viewModel: friendsVM,
                                                    existingStatus: friendshipStatus(for: profile.id.uuidString))
                                }
                            }
                        } else if friendsVM.friends.isEmpty {
                            emptyState(icon: "person.2.fill",
                                       message: "No friends yet\nSearch for people or share your friend code!")
                        } else {
                            friendsCollapsedCard
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)

                    FriendsPBView(friendsVM: friendsVM)
                        .padding(.vertical, 8)
                        .glass()
                        .padding(.horizontal, 20)
                        .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .auroraRefreshable { await reloadFriends() }
            }
        }
    }

    // MARK: - Friends Collapsed Card

    @ViewBuilder
    private var friendsCollapsedCard: some View {
        VStack(spacing: 0) {
            // Card header — always visible
            Button {
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.25)) {
                    friendsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    // Stacked initials (first 3)
                    let previewFriends = friendsVM.friends.prefix(3)
                    ZStack {
                        ForEach(Array(previewFriends.enumerated()), id: \.offset) { index, friendship in
                            let p = friendship.requesterId.lowercased() == currentUserID.lowercased() ? friendship.receiver : friendship.requester
                            if let p {
                                InitialsCircle(name: p.displayName ?? "?", size: 32)
                                    .offset(x: CGFloat(index) * 24)
                                    .zIndex(Double(3 - index))
                            }
                        }
                    }
                    .frame(width: CGFloat(max(min(previewFriends.count, 3) - 1, 0)) * 24 + 32, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(friendsVM.friends.count) Friends")
                            .font(.subheadline).bold()
                            .foregroundColor(.white)
                        if friendsVM.friends.count > 0 {
                            Text(friendsExpanded ? "Tap to collapse" : "Tap to expand")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.45))
                        }
                    }
                    Spacer()
                    Image(systemName: friendsExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.45))
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)

            // Expanded rows
            if friendsExpanded {
                VStack(spacing: 1) {
                    ForEach(friendsVM.friends) { friendship in
                        let profile = friendship.requesterId.lowercased() == currentUserID.lowercased()
                            ? friendship.receiver
                            : friendship.requester
                        if let profile {
                            NavigationLink(destination:
                                FriendProfileView(
                                    profile: profile,
                                    friendship: friendship,
                                    currentUserId: currentUserID,
                                    friendsVM: friendsVM
                                )
                            ) {
                                friendRowExpanded(profile: profile)
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1) }
                .transition(.opacity)
            }
        }
        .glass()
    }

    @ViewBuilder
    private func friendRowExpanded(profile: FriendProfile) -> some View {
        HStack(spacing: 12) {
            InitialsCircle(name: profile.displayName ?? "?", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName ?? "Unknown")
                    .font(.subheadline)
                    .foregroundColor(.white)
                if let count = friendsVM.mutualGroupCounts[profile.id.uuidString], count > 0 {
                    Text("\(count) mutual group\(count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.45))
                }
            }
            Spacer()
            if friendsVM.activeTodayIDs.contains(profile.id.uuidString) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Aurora.accent)
                        .frame(width: 7, height: 7)
                    Text("Active")
                        .font(.caption2)
                        .foregroundColor(Aurora.textSecondary)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.25))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: - Requests content

    var requestsContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                if friendsVM.pendingReceived.isEmpty && friendsVM.pendingSent.isEmpty {
                    emptyState(icon: "person.badge.clock.fill", message: "No pending requests")
                } else {
                    if !friendsVM.pendingReceived.isEmpty {
                        SectionHeader(title: "Received")
                        ForEach(friendsVM.pendingReceived) { friendship in
                            if let profile = friendship.requester {
                                FriendRequestRow(profile: profile, friendship: friendship,
                                                 viewModel: friendsVM, currentUserId: currentUserID)
                            }
                        }
                    }
                    if !friendsVM.pendingSent.isEmpty {
                        SectionHeader(title: "Sent")
                        ForEach(friendsVM.pendingSent) { friendship in
                            if let profile = friendship.receiver {
                                PendingSentRow(profile: profile, friendship: friendship, viewModel: friendsVM)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .auroraRefreshable { await reloadFriends() }
    }

    // MARK: - Helpers

    func emptyState(icon: String, message: String) -> some View {
        VStack(spacing: 12) {
            AuroraIconTile(systemName: icon)
            Text(message)
                .scaledFont(size: 15)
                .foregroundStyle(Aurora.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 40)
    }

    func friendshipStatus(for userId: String) -> String? {
        let all = friendsVM.friends + friendsVM.pendingReceived + friendsVM.pendingSent
        let lowerId = userId.lowercased()
        let cId = currentUserID.lowercased()
        if let match = all.first(where: {
            let rId = $0.requesterId.lowercased()
            let rcId = $0.receiverId.lowercased()
            return (rId == lowerId && rcId == cId) || (rcId == lowerId && rId == cId)
        }) {
            return match.status == "accepted" ? "friends" : (match.requesterId.lowercased() == cId ? "sent" : "received")
        }
        return nil
    }

    func performSearch(query: String) async {
        guard query.count >= 2 else { searchResults = []; return }
        isSearching = true
        defer { isSearching = false }
        if query.count == 6 {
            let profile = await friendsVM.findUserByFriendCode(query)
            guard !Task.isCancelled else { return }
            if let profile, profile.id.uuidString.lowercased() != currentUserID.lowercased() {
                searchResults = [profile]
            } else {
                searchResults = []
            }
            return
        }
        let results = await friendsVM.searchUsers(query: query, currentUserId: currentUserID)
        guard !Task.isCancelled else { return }
        searchResults = results.filter { $0.id.uuidString.lowercased() != currentUserID.lowercased() }
    }
}
