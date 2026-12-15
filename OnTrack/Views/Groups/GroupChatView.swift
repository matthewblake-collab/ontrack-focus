import SwiftUI
import Supabase

// MARK: - ViewModel

@Observable
final class GroupChatViewModel {

    struct ChatMessage: Identifiable {
        let id: UUID
        let userId: UUID
        let senderName: String
        let content: String
        let createdAt: Date
        var reads: [String] = []
        /// This user has a read row for it, so it isn't marked again.
        var readByMe = false
        /// Shown straight away while it saves.
        var isPending = false
    }

    var messages: [ChatMessage] = []
    var inputText = ""
    var isLoading = false
    var errorMessage: String? = nil
    var memberInitials: [UUID: String] = [:]

    private var realtimeTask: Task<Void, Never>? = nil
    private var channel: RealtimeChannelV2? = nil

    // MARK: - Decode struct (with joined profile)

    private struct GroupMessageRow: Decodable {
        let id: UUID
        let groupId: UUID
        let userId: UUID
        let content: String
        let createdAt: Date
        let profiles: ProfileName

        struct ProfileName: Decodable {
            let displayName: String
            enum CodingKeys: String, CodingKey {
                case displayName = "display_name"
            }
        }

        enum CodingKeys: String, CodingKey {
            case id
            case groupId = "group_id"
            case userId = "user_id"
            case content
            case createdAt = "created_at"
            case profiles
        }
    }

    // MARK: - Load

    /// Subscribes first so nothing sent while the history loads is missed, then loads the
    /// latest messages and their read ticks in one pass.
    func load(groupId: UUID) async {
        isLoading = messages.isEmpty
        subscribeToRealtime(groupId: groupId)
        await fetchMessagesWithReads(groupId: groupId)
        isLoading = false
    }

    /// How many recent messages a chat opens with.
    static let pageSize = 100

    // MARK: - Send

    /// Shows the message straight away, then saves it. The row is saved with the same id, so
    /// the realtime echo of our own insert is recognised and not added twice.
    func sendMessage(groupId: UUID, userId: UUID, senderName: String) async {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        inputText = ""
        errorMessage = nil
        let id = UUID()
        messages.append(ChatMessage(id: id, userId: userId, senderName: senderName,
                                    content: text, createdAt: Date(), isPending: true))
        do {
            try await supabase
                .from("group_messages")
                .insert([
                    "id": id.uuidString.lowercased(),
                    "group_id": groupId.uuidString.lowercased(),
                    "user_id": userId.uuidString.lowercased(),
                    "content": text
                ])
                .execute()
            if let i = messages.firstIndex(where: { $0.id == id }) { messages[i].isPending = false }
        } catch {
            messages.removeAll { $0.id == id }
            if inputText.isEmpty { inputText = text }
            errorMessage = "Couldn't send. Check your connection and try again."
        }
    }

    // MARK: - Read Receipts

    /// Marks only messages from other people that this user hasn't read yet. Inserts, never
    /// updates: `message_reads` has no update policy, so an upsert of an existing read fails.
    func markMessagesAsRead(groupId: UUID, userId: UUID, myInitial: String) async {
        let unread = messages.filter { $0.userId != userId && !$0.readByMe && !$0.isPending }
        guard !unread.isEmpty else { return }
        let rows = unread.map { ["message_id": $0.id.uuidString.lowercased(), "user_id": userId.uuidString.lowercased()] }
        do {
            try await supabase
                .from("message_reads")
                .upsert(rows, onConflict: "message_id,user_id", ignoreDuplicates: true)
                .execute()
            let ids = Set(unread.map(\.id))
            for i in messages.indices where ids.contains(messages[i].id) {
                messages[i].readByMe = true
                if !messages[i].reads.contains(myInitial) { messages[i].reads.append(myInitial) }
            }
        } catch {
            print("[Chat] Couldn't mark messages read: \(error)")
        }
    }

    private struct ReadRow: Decodable {
        let messageId: UUID
        let userId: UUID
        let profiles: ProfileInitial
        struct ProfileInitial: Decodable {
            let displayName: String
            enum CodingKeys: String, CodingKey { case displayName = "display_name" }
        }
        enum CodingKeys: String, CodingKey {
            case messageId = "message_id"
            case userId = "user_id"
            case profiles
        }
    }

    /// The latest `pageSize` messages with who has read each. Two requests, run together.
    func fetchMessagesWithReads(groupId: UUID) async {
        do {
            let recent: [GroupMessageRow] = try await supabase
                .from("group_messages")
                .select("*, profiles(display_name)")
                .eq("group_id", value: groupId.uuidString.lowercased())
                .order("created_at", ascending: false)
                .limit(Self.pageSize)
                .execute()
                .value
            let rows = Array(recent.reversed())

            let messageIds = rows.map { $0.id.uuidString.lowercased() }
            var readsByMessage: [UUID: [String]] = [:]
            var readByMe: Set<UUID> = []
            let me = supabase.auth.currentUser?.id

            if !messageIds.isEmpty {
                let reads: [ReadRow] = try await supabase
                    .from("message_reads")
                    .select("message_id, user_id, profiles(display_name)")
                    .in("message_id", values: messageIds)
                    .execute()
                    .value
                for read in reads {
                    let initial = String(read.profiles.displayName.prefix(1)).uppercased()
                    readsByMessage[read.messageId, default: []].append(initial)
                    if read.userId == me { readByMe.insert(read.messageId) }
                }
            }

            // Keep anything still sending, which the server doesn't have yet.
            let pending = messages.filter { $0.isPending && !rows.map(\.id).contains($0.id) }
            self.messages = rows.map {
                ChatMessage(
                    id: $0.id,
                    userId: $0.userId,
                    senderName: $0.profiles.displayName,
                    content: $0.content,
                    createdAt: $0.createdAt,
                    reads: readsByMessage[$0.id] ?? [],
                    readByMe: readByMe.contains($0.id)
                )
            } + pending
        } catch {
            if messages.isEmpty { errorMessage = error.localizedDescription }
        }
    }

    /// One new message from realtime: fetched by id with its sender's name and appended,
    /// instead of reloading the whole chat.
    private func appendMessage(id: UUID) async {
        guard !messages.contains(where: { $0.id == id }) else { return }
        do {
            let row: GroupMessageRow = try await supabase
                .from("group_messages")
                .select("*, profiles(display_name)")
                .eq("id", value: id.uuidString.lowercased())
                .single()
                .execute()
                .value
            guard !messages.contains(where: { $0.id == row.id }) else { return }
            messages.append(ChatMessage(id: row.id, userId: row.userId, senderName: row.profiles.displayName,
                                        content: row.content, createdAt: row.createdAt))
            messages.sort { $0.createdAt < $1.createdAt }
        } catch {
            print("[Chat] Couldn't load new message: \(error)")
        }
    }

    // MARK: - Delete

    func deleteMessage(id: UUID) async {
        messages.removeAll { $0.id == id }
        do {
            try await supabase
                .from("group_messages")
                .delete()
                .eq("id", value: id.uuidString)
                .execute()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Realtime

    /// Called with the new message id after it is appended, so the view can mark it read.
    var onNewMessage: (() -> Void)?

    private func subscribeToRealtime(groupId: UUID) {
        guard channel == nil else { return }
        let ch = supabase.realtimeV2.channel("group-chat-\(groupId.uuidString.lowercased())")

        let insertions = ch.postgresChange(
            InsertAction.self,
            schema: "public",
            table: "group_messages",
            filter: .eq("group_id", value: groupId.uuidString.lowercased())
        )

        realtimeTask = Task { [weak self] in
            do {
                try await ch.subscribeWithError()
            } catch {
                print("[Chat] Realtime subscribe failed: \(error)")
            }
            for await insert in insertions {
                guard let self else { return }
                if let raw = insert.record["id"]?.stringValue, let id = UUID(uuidString: raw) {
                    await self.appendMessage(id: id)
                } else {
                    await self.fetchMessagesWithReads(groupId: groupId)
                }
                self.onNewMessage?()
            }
        }

        channel = ch
    }

    func unsubscribe() {
        realtimeTask?.cancel()
        realtimeTask = nil
        if let ch = channel {
            Task { await supabase.realtimeV2.removeChannel(ch) }
            channel = nil
        }
    }
}

// MARK: - View

struct GroupChatView: View {
    let group: AppGroup
    @EnvironmentObject private var appState: AppState
    @State private var vm = GroupChatViewModel()

    private let gradientStart = Aurora.glowBlue
    private let gradientEnd   = Aurora.glowNight

    var body: some View {
        VStack(spacing: 0) {
            // Messages
            ScrollViewReader { proxy in
                List {
                    if vm.isLoading && vm.messages.isEmpty {
                        AuroraSkeletonList(height: 60)
                            .padding(.top, 12)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    } else if vm.messages.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 40))
                                .foregroundStyle(.secondary)
                            Text("No messages yet")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } else {
                        ForEach(vm.messages) { message in
                            let isOwn = message.userId == appState.currentUser?.id
                            MessageBubble(
                                message: message,
                                isOwn: isOwn,
                                gradientStart: gradientStart,
                                gradientEnd: gradientEnd,
                                reads: message.reads
                            )
                            .opacity(message.isPending ? 0.6 : 1)
                            .id(message.id)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .if(isOwn) { view in
                                view.swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        Task { await vm.deleteMessage(id: message.id) }
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onChange(of: vm.messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(vm.messages.last?.id, anchor: .bottom)
                    }
                }
            }

            if let error = vm.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
                    .padding(.top, 4)
            }

            Divider()

            // Input bar
            HStack(spacing: 10) {
                TextField("Message...", text: $vm.inputText, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Aurora.glassFill)
                    .clipShape(RoundedRectangle(cornerRadius: 20))

                Button {
                    guard let me = appState.currentUser else { return }
                    Task { await vm.sendMessage(groupId: group.id, userId: me.id, senderName: me.displayName) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(
                            vm.inputText.trimmingCharacters(in: .whitespaces).isEmpty
                                ? AnyShapeStyle(Color.secondary)
                                : AnyShapeStyle(Aurora.accent)
                        )
                }
                .accessibilityLabel("Send message")
                .buttonStyle(.pressable)
                .disabled(vm.inputText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(Aurora.glassFill)
        }
        .navigationTitle("Chat")
        .auroraNavigationBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task {
            vm.onNewMessage = { Task { await markRead() } }
            await vm.load(groupId: group.id)
            await markRead()
        }
        // Back online or back from the background: catch up on anything missed.
        .onReconnect {
            await vm.fetchMessagesWithReads(groupId: group.id)
            await markRead()
        }
        .onDisappear {
            vm.unsubscribe()
        }
    }
}

extension GroupChatView {
    fileprivate func markRead() async {
        guard let me = appState.currentUser else { return }
        await vm.markMessagesAsRead(groupId: group.id, userId: me.id,
                                    myInitial: String(me.displayName.prefix(1)).uppercased())
    }
}

// MARK: - View extension for conditional modifier

private extension View {
    @ViewBuilder
    func `if`<Transform: View>(_ condition: Bool, transform: (Self) -> Transform) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

// MARK: - Message bubble

private struct MessageBubble: View {
    let message: GroupChatViewModel.ChatMessage
    let isOwn: Bool
    let gradientStart: Color
    let gradientEnd: Color
    let reads: [String]

    private var initial: String {
        String(message.senderName.prefix(1)).uppercased()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isOwn {
                Spacer(minLength: 64)
            } else {
                avatarCircle
            }

            VStack(alignment: isOwn ? .trailing : .leading, spacing: 3) {
                if !isOwn {
                    Text(message.senderName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }

                Text(message.content)
                    .font(.subheadline)
                    .foregroundStyle(isOwn ? .white : .primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background {
                        if isOwn {
                            RoundedRectangle(cornerRadius: 18)
                                .fill(LinearGradient(
                                    colors: [gradientStart, gradientEnd],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        } else {
                            RoundedRectangle(cornerRadius: 18)
                                .fill(Aurora.glassFill)
                        }
                    }

                Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                if !reads.isEmpty {
                    HStack(spacing: -6) {
                        ForEach(reads.prefix(5), id: \.self) { initial in
                            ZStack {
                                Circle()
                                    .fill(LinearGradient(colors: [gradientStart, gradientEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 18, height: 18)
                                Text(initial)
                                    .scaledFont(size: 9, weight: .semibold)
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }

            if isOwn {
                avatarCircle
            } else {
                Spacer(minLength: 64)
            }
        }
    }

    private var avatarCircle: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [gradientStart, gradientEnd],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .frame(width: 32, height: 32)
            Text(initial)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
        }
    }
}
