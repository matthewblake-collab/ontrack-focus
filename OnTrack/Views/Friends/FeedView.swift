import SwiftUI

struct FeedView: View {
    @Bindable var vm: FeedViewModel
    let friendIDs: [String]
    let currentUserID: String
    let currentUserDisplayName: String
    let friendCode: String

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @State private var showFriendCode = false

    var body: some View {
        ZStack(alignment: .top) {

            // Loading cards only when there is nothing to show yet: a pull to refresh keeps the list up.
            if vm.isLoading && vm.feedItems.isEmpty {
                VStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in AuroraSkeletonCard() }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
            } else if vm.feedItems.isEmpty {
                VStack(spacing: 24) {
                    Spacer()
                    AuroraIconTile(systemName: "person.2.fill")
                    VStack(spacing: 8) {
                        Text("No activity yet")
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                        Text("Invite friends to see their sessions\nand streaks here.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    VStack(spacing: 12) {
                        Button {
                            showFriendCode = true
                        } label: {
                            Label("Share friend code", systemImage: "person.badge.plus")
                                .scaledFont(size: 16, weight: .semibold)
                                .foregroundStyle(Aurora.accentInk)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Capsule().fill(Aurora.accent))
                        }
                        .buttonStyle(.pressable)
                        Button {
                            let text = friendCode.isEmpty
                                ? "Join me on OnTrack Focus 💪\nhttps://apps.apple.com/app/id6760957657"
                                : "Join me on OnTrack Focus! Use my friend code \(friendCode) to add me when you sign up 💪\nhttps://apps.apple.com/app/id6760957657"
                            let av = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                               let window = scene.windows.first,
                               let root = window.rootViewController {
                                root.present(av, animated: true)
                            }
                        } label: {
                            Label("Invite via Messages", systemImage: "message.fill")
                                .scaledFont(size: 16, weight: .semibold)
                                .foregroundStyle(Aurora.text)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .glass(radius: 25)
                        }
                        .buttonStyle(.pressable)
                    }
                    .padding(.horizontal, 32)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(vm.feedItems) { item in
                            itemCard(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .auroraRefreshable { await vm.fetchFeed(friendIDs: friendIDs, currentUserID: currentUserID) }
            }
        }
        .task(id: friendIDs) {
            await vm.fetchFeed(friendIDs: friendIDs, currentUserID: currentUserID)
        }
        .onReconnect { await vm.fetchFeed(friendIDs: friendIDs, currentUserID: currentUserID) }
        .sheet(isPresented: $showFriendCode) {
            FriendCodeSheet(code: friendCode)
        }
    }

    // MARK: - Card

    @ViewBuilder
    private func itemCard(_ item: FeedItem) -> some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.ownerName)
                    .font(.subheadline)
                    .bold()
                    .foregroundColor(.white)
                switch item.type {
                case .session:
                    Text(formattedSessionLine(item))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                case .streak:
                    Label { Text("\(item.streakCount ?? 0) day streak") } icon: { Image(systemName: "flame.fill").foregroundStyle(Aurora.warn) }
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                case .habitLog:
                    Label { Text("Completed \(item.habitName ?? "a habit")") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Aurora.accent) }
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                case .personalBest:
                    Label { Text("New PB: \(item.pbEventName ?? "Personal Best") · \(formattedPBValue(item))") } icon: { Image(systemName: "trophy.fill").foregroundStyle(Aurora.warn) }
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                }
            }
            Spacer()
            HStack(spacing: 10) {
                if item.type == .session && item.isPublicSession {
                    Button {
                        Task {
                            await vm.joinSession(item: item, currentUserID: currentUserID,
                                                 currentUserDisplayName: currentUserDisplayName)
                        }
                    } label: {
                        Text("Join")
                            .font(.caption)
                            .foregroundColor(Aurora.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Aurora.glassStroke, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.pressable)
                }
                if item.type != .personalBest {
                    Button {
                        Task {
                            await vm.toggleLike(item: item, currentUserID: currentUserID,
                                                currentUserDisplayName: currentUserDisplayName)
                        }
                    } label: {
                        Image(systemName: vm.likedItemIDs.contains(item.id) ? "heart.fill" : "heart")
                            .foregroundColor(
                                vm.likedItemIDs.contains(item.id)
                                    ? Aurora.danger
                                    : .white.opacity(0.5)
                            )
                            .font(.system(size: 16))
                    }
                    .accessibilityLabel(vm.likedItemIDs.contains(item.id) ? "Unlike" : "Like")
                    .buttonStyle(.pressable)
                }
            }
        }
        .padding(12)
        .background(
            Aurora.glassFill
                .cornerRadius(12)
        )
    }

    // MARK: - Helpers

    private func formattedPBValue(_ item: FeedItem) -> String {
        guard let value = item.pbValue, let unit = item.pbValueUnit else { return "" }
        return "\(Int(value))\(unit)"
    }

    private func formattedSessionLine(_ item: FeedItem) -> String {
        let fmt = DateFormatter.cached("h:mm a")
        switch (item.sessionTitle, item.sessionTime) {
        case let (.some(title), .some(time)):
            return "\(title) · \(fmt.string(from: time))"
        case let (.some(title), .none):
            return title
        case let (.none, .some(time)):
            return fmt.string(from: time)
        default:
            return ""
        }
    }
}
