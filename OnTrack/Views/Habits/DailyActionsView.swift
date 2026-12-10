import SwiftUI
import Supabase

struct DailyActionsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    @StateObject private var viewModel = HabitViewModel()
    @State private var sessionVM = SessionViewModel()
    @State private var challengeVM = ChallengeViewModel()
    @State private var friendsVM = FriendsViewModel()
    @StateObject private var supplementVM = SupplementViewModel()
    @State private var selectedDate = Date()
    @State private var showingAddHabit = false
    @State private var groupIds: [UUID] = []
    @State private var selectedSession: AppSession? = nil
    @State private var selectedSupplement: Supplement? = nil
    @State private var groupsById: [UUID: AppGroup] = [:]
    @State private var showCompleted = true
    /// False until the first load finishes, so Home never says "A clear day" while the list is still coming.
    @State private var hasLoadedOnce = false
    @State private var attendedSessionIds: Set<UUID> = []
    @State private var showProfile = false
    @State private var showNotifications = false
    @State private var showHeartRate = false
    private let heartRate = HeartRateMonitor.shared
    @State private var selectedHabitId: UUID? = nil
    @State private var scrollToItemId: String? = nil
    @State private var showCreateChallenge = false
    @State private var showChallengeInvite = false
    @State private var selectedChallenge: Challenge? = nil
    @State private var readinessVM = ReadinessViewModel()
    @State private var showReadiness = false
    @Environment(ProgressViewModel.self) private var progressVM

    private let calendar = Calendar.current

    // MARK: - Computed item lists

    private var todaysHabits: [Habit] {
        viewModel.habitsForDate(selectedDate, groupIds: groupIds)
    }

    private var completedHabitIdsForDate: Set<UUID> {
        guard let userId = appState.currentUser?.id else { return [] }
        let ds = dateString(selectedDate)
        return Set(
            todaysHabits.compactMap { habit -> UUID? in
                guard let log = viewModel.logs.first(where: {
                    $0.habitId == habit.id && $0.userId == userId && $0.loggedDate == ds
                }) else { return nil }
                return log.count >= (habit.targetCount ?? 1) ? habit.id : nil
            }
        )
    }

    private var completedSupplementIdsForDate: Set<UUID> {
        let ds = dateString(selectedDate)
        return Set(
            todaysSupplements.compactMap { supplement -> UUID? in
                let taken = supplementVM.supplementLogs.contains {
                    $0.supplementId == supplement.id && $0.takenAt == ds
                }
                return taken ? supplement.id : nil
            }
        )
    }

    private var allSortedItems: [DailyItem] {
        let habitItems = todaysHabits.map { DailyItem.habit($0) }
        let sessionItems = todaysSessions.map { DailyItem.session($0) }
        let supplementItems = todaysSupplements.map { DailyItem.supplement($0) }
        return (habitItems + sessionItems + supplementItems).sorted { a, b in
            let timeA = a.sortTime, timeB = b.sortTime
            if let ta = timeA, let tb = timeB { return ta < tb }
            if timeA != nil { return true }
            if timeB != nil { return false }
            return false
        }
    }

    private var isCheckinCompletedToday: Bool {
        guard let dateStr = UserDefaults.standard.string(forKey: "checkin_completed_date") else { return false }
        return dateStr == DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
    }

    private func isSessionAttended(_ session: AppSession) -> Bool {
        attendedSessionIds.contains(session.id) || session.status == "completed"
    }

    private var completedItemCount: Int {
        let attendedTodayCount = todaysSessions.filter { isSessionAttended($0) }.count
        return completedHabitIdsForDate.count + completedSupplementIdsForDate.count + attendedTodayCount
    }

    private func isDone(_ item: DailyItem) -> Bool {
        switch item {
        case .habit(let habit): return completedHabitIdsForDate.contains(habit.id)
        case .supplement(let supplement): return completedSupplementIdsForDate.contains(supplement.id)
        case .session(let session): return isSessionAttended(session)
        }
    }

    /// What is left sits on top; finished items drop into their own group underneath.
    private var openItems: [DailyItem] { allSortedItems.filter { !isDone($0) } }
    private var doneItems: [DailyItem] { allSortedItems.filter { isDone($0) } }

    /// The Home list in display order: open items, then the "Done" header and (when expanded) done items.
    private enum HomeEntry: Identifiable {
        case item(DailyItem, done: Bool)
        case doneHeader(count: Int)

        var id: String {
            switch self {
            case .item(let item, _): return "item-\(item.id)"
            case .doneHeader: return "done-header"
            }
        }
    }

    private var homeEntries: [HomeEntry] {
        var entries = openItems.map { HomeEntry.item($0, done: false) }
        let done = doneItems
        if !done.isEmpty {
            entries.append(.doneHeader(count: done.count))
            if showCompleted { entries += done.map { HomeEntry.item($0, done: true) } }
        }
        return entries
    }

    private var firstIncompleteItem: DailyItem? {
        allSortedItems.first { item in
            switch item {
            case .habit(let habit):
                return !completedHabitIdsForDate.contains(habit.id)
            case .supplement(let supplement):
                return !completedSupplementIdsForDate.contains(supplement.id)
            case .session(let session):
                return !isSessionAttended(session)
            }
        }
    }

    private var firstIncompleteItemName: String {
        guard let item = firstIncompleteItem else { return "" }
        switch item {
        case .habit(let habit): return habit.name
        case .session(let session): return session.title
        case .supplement(let supplement): return supplement.name
        }
    }

    // MARK: - Sessions / Supplements

    var todaysSessions: [AppSession] {
        sessionVM.sessions.filter { session in
            guard let scheduledAt = session.proposedAt else { return false }
            return calendar.isDate(scheduledAt, inSameDayAs: selectedDate)
        }
    }

    var todaysSupplements: [Supplement] {
        supplementVM.protocolSupplements.filter { $0.isScheduled(on: selectedDate, calendar: calendar) }
    }

    func isSupplementTakenToday(_ supplement: Supplement) -> Bool {
        let ds = dateString(selectedDate)
        return supplementVM.supplementLogs.contains {
            $0.supplementId == supplement.id && $0.takenAt == ds
        }
    }

    func dateString(_ date: Date) -> String {
        let f = DateFormatter.cached("yyyy-MM-dd")
        return f.string(from: date)
    }

    // MARK: - Attendance

    private func loadAttendance() async {
        guard let userId = appState.currentUser?.id else { return }
        let sessions = todaysSessions
        guard !sessions.isEmpty else {
            attendedSessionIds = []
            return
        }

        struct AttendanceRecord: Decodable {
            let sessionId: UUID
            let attended: Bool
            enum CodingKeys: String, CodingKey {
                case sessionId = "session_id"
                case attended
            }
        }

        do {
            let records: [AttendanceRecord] = try await supabase
                .from("attendance")
                .select("session_id, attended")
                .eq("user_id", value: userId.uuidString)
                .in("session_id", values: sessions.map { $0.id.uuidString })
                .execute()
                .value
            attendedSessionIds = Set(records.filter { $0.attended }.map { $0.sessionId })
        } catch {
            print("[DailyActions] loadAttendance error: \(error)")
        }
    }

    private func toggleAttendance(for session: AppSession) async {
        guard let userId = appState.currentUser?.id else { return }
        let currentlyAttended = isSessionAttended(session)

        if currentlyAttended {
            attendedSessionIds.remove(session.id)
        } else {
            attendedSessionIds.insert(session.id)
        }

        struct AttendanceUpsert: Encodable {
            let sessionId: UUID
            let userId: UUID
            let attended: Bool
            let markedBy: UUID
            enum CodingKeys: String, CodingKey {
                case sessionId = "session_id"
                case userId = "user_id"
                case attended
                case markedBy = "marked_by"
            }
        }

        do {
            try await supabase
                .from("attendance")
                .upsert(
                    AttendanceUpsert(
                        sessionId: session.id,
                        userId: userId,
                        attended: !currentlyAttended,
                        markedBy: userId
                    ),
                    onConflict: "session_id,user_id"
                )
                .execute()
        } catch {
            if currentlyAttended {
                attendedSessionIds.insert(session.id)
            } else {
                attendedSessionIds.remove(session.id)
            }
            print("[DailyActions] toggleAttendance error: \(error)")
        }
    }

    // MARK: - Priority Card

    var priorityCard: some View {
        Group {
            // Until today's logs are in, "done" is not known yet: a loading card, never "0 of 3 done".
            if !hasLoadedOnce {
                AuroraSkeletonCard(height: 116)
                    .padding(.horizontal, 20)
            } else if !allSortedItems.isEmpty {
                let total = allSortedItems.count
                let done = completedItemCount
                let allDone = firstIncompleteItem == nil
                Button {
                    if let incomplete = firstIncompleteItem { scrollToItemId = incomplete.id }
                } label: {
                    HStack(spacing: 18) {
                        ZStack {
                            AuroraRing(progress: Double(done) / Double(max(total, 1)))
                            if allDone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 26, weight: .heavy))
                                    .foregroundStyle(Aurora.accent)
                            }
                        }
                        .frame(width: 76, height: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(allDone ? "All done" : "\(done) of \(total) done")
                                .scaledFont(size: 28, weight: .bold)
                                .tracking(-0.4)
                                .foregroundStyle(Aurora.text)
                                .contentTransition(.numericText())
                            Text(allDone ? "Every action ticked off. Nice work." : "Next up: \(firstIncompleteItemName)")
                                .scaledFont(size: 15)
                                .foregroundStyle(Aurora.textSecondary)
                                .lineLimit(2)
                            if viewModel.consistencyStreak > 0 {
                                Text("\(viewModel.consistencyStreak) day streak")
                                    .scaledFont(size: 13, weight: .semibold)
                                    .foregroundStyle(Aurora.accent)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glass(radius: Aurora.radiusHero, lifted: true)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(allDone ? "All \(total) actions done" : "\(done) of \(total) done. Next up \(firstIncompleteItemName)")
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Challenge Sheet

    @ViewBuilder
    private var challengeSheet: some View {
        if let user = appState.currentUser {
            CreateChallengeView(
                viewModel: challengeVM,
                userId: user.id,
                friends: friendsVM.friends.compactMap { friendship in
                    let currentUserId = appState.currentUser?.id.uuidString ?? ""
                    if friendship.receiverId.lowercased() == currentUserId.lowercased() {
                        return friendship.requester
                    } else {
                        return friendship.receiver
                    }
                }.compactMap { $0 },
                groups: Array(groupsById.values),
                onDismiss: { showCreateChallenge = false }
            )
        }
    }

    // MARK: - Challenge Invite Overlay

    @ViewBuilder
    private var challengeInviteOverlay: some View {
        if showChallengeInvite,
           let challenge = challengeVM.incomingChallenge,
           let invite = challengeVM.incomingInvite {
            ZStack {
                Color.black.opacity(0.72)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.3)) { showChallengeInvite = false }
                    }

                VStack(spacing: 20) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.84, blue: 0.0).opacity(0.2))
                            .frame(width: 80, height: 80)
                        Image(systemName: "trophy.fill")
                            .font(.system(size: 36))
                            .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.0))
                    }

                    Text("You've Been Challenged!")
                        .font(.title2.bold())
                        .foregroundColor(.white)

                    Text(challenge.title)
                        .font(.headline)
                        .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.0))
                        .multilineTextAlignment(.center)

                    if let desc = challenge.description {
                        Text(desc)
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 4) {
                        Text("Goal: \(Int(challenge.goalTarget)) \(challenge.goalUnit ?? "") \(challenge.frequency ?? "")")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        if let end = challenge.endDate {
                            Text("Ends: \(end.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.6))
                        }
                        Text("Accept by: \(challenge.acceptBy.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.0))
                    }
                    .padding()
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Aurora.glassFill)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(red: 1.0, green: 0.84, blue: 0.0).opacity(0.3), lineWidth: 1))
                    )

                    HStack(spacing: 16) {
                        Button {
                            Task {
                                if let user = appState.currentUser {
                                    await challengeVM.respondToInvite(inviteId: invite.id, accept: false, userId: user.id)
                                }
                                withAnimation(.easeOut(duration: 0.3)) { showChallengeInvite = false }
                            }
                        } label: {
                            Text("Decline")
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1)))
                        }
                        .buttonStyle(.pressable)

                        Button {
                            Task {
                                if let user = appState.currentUser {
                                    await challengeVM.respondToInvite(inviteId: invite.id, accept: true, userId: user.id)
                                }
                                withAnimation(.easeOut(duration: 0.3)) { showChallengeInvite = false }
                            }
                        } label: {
                            Text("Accept")
                                .font(.headline.bold())
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 1.0, green: 0.84, blue: 0.0)))
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 24)
                        .fill(Aurora.glassFill)
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color(red: 1.0, green: 0.84, blue: 0.0).opacity(0.4), lineWidth: 1.5))
                )
                .padding(.horizontal, 24)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
        }
    }

    // MARK: - List Content

    @ViewBuilder
    private var listContent: some View {
        let userId = appState.currentUser?.id ?? UUID()
        LazyVStack(spacing: 10) {
            // Active challenges — shown above habits
            if !challengeVM.challenges.isEmpty {
                ForEach(challengeVM.challenges) { challenge in
                    Button { selectedChallenge = challenge } label: {
                        ChallengeRowView(challenge: challenge)
                    }
                    .buttonStyle(.pressable)
                }
            }
            if !hasLoadedOnce {
                ForEach(0..<3, id: \.self) { _ in AuroraSkeletonCard(height: 68) }
            } else if allSortedItems.isEmpty {
                VStack(spacing: 14) {
                    AuroraIconTile(systemName: "sparkles")
                    VStack(spacing: 4) {
                        Text("A clear day")
                            .scaledFont(size: 20, weight: .bold)
                            .foregroundStyle(Aurora.text)
                        Text("Nothing scheduled. Add a habit to build on.")
                            .scaledFont(size: 15)
                            .foregroundStyle(Aurora.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        showingAddHabit = true
                    } label: {
                        Text("Add a habit")
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Aurora.accentInk)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Capsule().fill(Aurora.accent))
                    }
                    .buttonStyle(.pressable)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .glass(radius: Aurora.radiusHero, lifted: true)
            } else {
                // One ForEach on purpose. With an open list and a done list side by side, a row that moved
                // between them kept its old look (empty tick, full brightness) inside the lazy stack.
                ForEach(homeEntries) { entry in
                    switch entry {
                    case .item(let item, let done):
                        row(for: item, userId: userId)
                            .opacity(done ? 0.6 : 1)
                    case .doneHeader(let count):
                        doneHeader(count: count)
                    }
                }
            }
            AppleHealthCard()
                .padding(.horizontal, -20)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 120)
    }

    /// Tap to fold the finished items away. Replaces the old "Hide Completed" button.
    private func doneHeader(count: Int) -> some View {
        Button {
            withAnimation(Aurora.ease) { showCompleted.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text("Done")
                    .scaledFont(size: 13, weight: .semibold)
                    .tracking(0.4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(showCompleted ? 0 : -90))
                Spacer()
                Text("\(count)")
                    .scaledFont(size: 13, weight: .semibold)
                    .monospacedDigit()
            }
            .foregroundStyle(Aurora.textSecondary)
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Done, \(count). \(showCompleted ? "Hide" : "Show")")
    }

    /// One Home row (habit, session or supplement), shared by the open list and the Done group.
    @ViewBuilder
    private func row(for item: DailyItem, userId: UUID) -> some View {
        switch item {
        case .habit(let habit):
            let isCompleted = completedHabitIdsForDate.contains(habit.id)
            let showFreezeToday = Calendar.current.isDateInToday(selectedDate) && !isCompleted
            VStack(spacing: 4) {
                HabitRowView(habit: habit, date: selectedDate, userId: userId, viewModel: viewModel, onNavigate: { selectedHabitId = habit.id })
                    .contextMenu {
                        if showFreezeToday && viewModel.isFreezeAvailable(for: habit) {
                            Button {
                                Task { await viewModel.applyFreeze(habitId: habit.id, userId: userId) }
                            } label: {
                                Label("Freeze Streak", systemImage: "snowflake")
                            }
                        }
                        Button(role: .destructive) {
                            Task { await viewModel.archiveHabit(habit) }
                        } label: {
                            Label("Archive", systemImage: "archivebox.fill")
                        }
                    }
                if showFreezeToday {
                    HStack {
                        Text(viewModel.isFreezeAvailable(for: habit) ? "❄️ Freeze available" : "❄️ Freeze used this week")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                }
            }
            .id(item.id)
        case .session(let session):
            DailySessionLifecycleRow(
                session: session,
                isAttended: isSessionAttended(session),
                onToggle: { Task { await toggleAttendance(for: session) } },
                onTap: { selectedSession = session },
                userId: appState.currentUser?.id ?? UUID()
            )
            .id(item.id)
        case .supplement(let supplement):
            DailySupplementRowView(
                supplement: supplement,
                isTaken: isSupplementTakenToday(supplement),
                onToggle: {
                    Task {
                        if let userId = appState.currentUser?.id {
                            if isSupplementTakenToday(supplement) {
                                await supplementVM.unlogSupplement(supplement, date: selectedDate, userId: userId)
                            } else {
                                await supplementVM.logSupplement(supplement, date: selectedDate, userId: userId)
                            }
                        }
                    }
                },
                onTap: { selectedSupplement = supplement }
            )
            .id(item.id)
        }
    }

    // MARK: - Body

    /// Everything Home shows. Runs on open, on pull to refresh and when the connection returns.
    private func loadHome() async {
        // Bug 4: parallelise the 10-call serial fetch chain.
        // Independent fetches kick off concurrently via async let; only
        // loadAttendance stays after the await-all since it reads from
        // sessionVM.sessions which must be populated first.
        guard let user = appState.currentUser else { return }
        let userId = user.id
        let userIdString = userId.uuidString

        async let habits: Void = viewModel.fetchHabits()
        async let logs: Void = viewModel.fetchLogs(for: userId)
        async let freezes: Void = viewModel.fetchFreezes(userId: userId)
        async let supplements: Void = supplementVM.fetchSupplements(userId: userId)
        async let suppLogs: Void = supplementVM.fetchSupplementLogs(userId: userId)
        async let friends: Void = friendsVM.fetchFriends(userId: userIdString)
        async let sessions: Void = sessionVM.fetchAllSessions()
        async let myChallenges: Void = challengeVM.fetchMyChallenges(userId: userId)
        async let acceptedChallenges: Void = challengeVM.fetchAcceptedChallenges(userId: userId)
        async let pendingInvite: Void = challengeVM.fetchLatestPendingInvite(userId: userId)
        async let groupsResult: [AppGroup] = (try? await supabase.from("groups").select().execute().value) ?? []

        // What is done today comes from these four. Once they are in, the list can show; the rest
        // (sessions, challenges, friends) fills in behind it.
        _ = await habits
        _ = await logs
        _ = await supplements
        _ = await suppLogs
        hasLoadedOnce = true
        _ = await freezes
        _ = await friends
        _ = await sessions
        _ = await myChallenges
        _ = await acceptedChallenges
        _ = await pendingInvite
        let groups = await groupsResult

        groupsById = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
        groupIds = groups.map { $0.id }
        hasLoadedOnce = true
        await loadAttendance()
        await readinessVM.refresh(userId: userId, nextIncompleteItemName: firstIncompleteItemName.isEmpty ? nil : firstIncompleteItemName)
        progressVM.updateDailySummary(completed: completedItemCount, total: allSortedItems.count)
        if challengeVM.incomingChallenge != nil {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                showChallengeInvite = true
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                AuroraBackground()

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 16) {
                            homeHeader
                            dateBrowser
                            priorityCard
                            ReadinessCardView(vm: readinessVM) { showReadiness = true }
                            if hasLoadedOnce && !openItems.isEmpty {
                                AuroraSectionLabel(text: "Still to do", trailing: "\(openItems.count) left")
                                    .padding(.horizontal, 24)
                                    .padding(.top, 4)
                            }
                            listContent
                        }
                    }
                    .scrollIndicators(.hidden)
                    .auroraRefreshable(spinnerTop: 70) { await loadHome() }
                    .onChange(of: scrollToItemId) { _, id in
                        if let id {
                            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.4)) { proxy.scrollTo(id, anchor: .center) }
                            scrollToItemId = nil
                        }
                    }
                }
            }
            .ignoresSafeArea()
            .overlay {
                challengeInviteOverlay
            }
            .onChange(of: completedItemCount) { _, newValue in
                progressVM.updateDailySummary(completed: newValue, total: allSortedItems.count)
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showingAddHabit) { AddHabitView(viewModel: viewModel) }
            .sheet(isPresented: $showNotifications) { NotificationsView() }
            .fullScreenCover(isPresented: $showHeartRate) { LiveHeartRateView() }
            .sheet(isPresented: $showProfile) { ProfileView() }
            .sheet(isPresented: $showCreateChallenge) { challengeSheet }
            .sheet(item: $selectedSupplement) { supplement in
                NavigationView {
                    SupplementDetailView(supplement: supplement, viewModel: supplementVM)
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { selectedHabitId != nil },
                set: { if !$0 { selectedHabitId = nil } }
            )) {
                if let habitId = selectedHabitId,
                   let habit = viewModel.habits.first(where: { $0.id == habitId }) {
                    HabitDetailView(habit: habit, viewModel: viewModel)
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { selectedSession != nil },
                set: { if !$0 { selectedSession = nil } }
            )) {
                if let session = selectedSession {
                    if let gid = session.groupId, let group = groupsById[gid] {
                        SessionDetailView(session: session, group: group)
                    } else {
                        ProgressView("Loading session...")
                            .foregroundColor(.white)
                            .task {
                                let groups: [AppGroup] = (try? await supabase.from("groups").select().execute().value) ?? []
                                groupsById = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
                            }
                    }
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { selectedChallenge != nil },
                set: { if !$0 { selectedChallenge = nil } }
            )) {
                if let challenge = selectedChallenge, let user = appState.currentUser {
                    ChallengeDetailView(challenge: challenge, currentUserId: user.id, viewModel: challengeVM)
                }
            }
            .navigationDestination(isPresented: $showReadiness) {
                ReadinessView(vm: readinessVM)
            }
            .onChange(of: selectedDate) {
                Task { await loadAttendance() }
            }
            .task { await loadHome() }
            .onReconnect { await loadHome() }
        }
        .onAppear {
            AnalyticsManager.shared.screen("DailyActions")
        }
        .onReceive(NotificationCenter.default.publisher(for: .readinessOpenRequested)) { _ in
            showReadiness = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .quickLogDidComplete)) { _ in
            Task {
                await sessionVM.fetchAllSessions()
                if let userId = appState.currentUser?.id {
                    await supplementVM.fetchSupplements(userId: userId)
                    await supplementVM.fetchSupplementLogs(userId: userId)
                }
            }
        }
    }

    // MARK: - Date Browser

    // MARK: - Header

    var homeHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fullDateLabel(selectedDate))
                    .scaledFont(size: 13, weight: .semibold)
                    .tracking(0.4)
                    .foregroundStyle(Aurora.textSecondary)
                Text(isToday(selectedDate) ? "Today" : isYesterday(selectedDate) ? "Yesterday" : dayLabel(selectedDate))
                    .scaledFont(size: 34, weight: .bold)
                    .tracking(-0.5)
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
            }
            Spacer()
            HStack(spacing: 10) {
                Button { showHeartRate = true } label: {
                    // Filled and pulsing while a strap is sending readings.
                    Image(systemName: heartRate.isConnected ? "heart.fill" : "heart")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .symbolEffect(.pulse, options: .repeating, isActive: heartRate.isConnected)
                        .glassCircle()
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Live heart rate")
                Button { showNotifications = true } label: {
                    Image(systemName: "bell")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .glassCircle()
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Notifications")
                Button { showProfile = true } label: {
                    Image(systemName: "person")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .glassCircle()
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Profile")
                Menu {
                    Button { showingAddHabit = true } label: { Label("Add Habit", systemImage: "plus.circle.fill") }
                    Button { showCreateChallenge = true } label: { Label("Challenge", systemImage: "trophy.fill") }
                } label: {
                    AuroraAddLabel()
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Add habit or challenge")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 62)
    }

    // MARK: - Date Browser (week strip)

    var dateBrowser: some View {
        HStack(spacing: 6) {
            ForEach(-3..<4, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: selectedDate) ?? Date()
                let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                let isTodayDate = calendar.isDateInToday(date)
                Button {
                    selectedDate = date
                } label: {
                    VStack(spacing: 4) {
                        Text(shortWeekday(date).prefix(1))
                            .scaledFont(size: 11, weight: .semibold)
                            .foregroundStyle(isSelected ? Aurora.textSecondary : Aurora.textTertiary)
                        Text(dayNumber(date))
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(Aurora.text)
                        Circle()
                            .fill(isTodayDate ? Aurora.accent : .clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            // Frosted, not mint: picking a day is not an action. The mint dot marks today.
                            .fill(isSelected ? Color.white.opacity(0.2) : .clear)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(fullDateLabel(date))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(6)
        .glass(radius: Aurora.radiusCard)
        .padding(.horizontal, 20)
        .sensoryFeedback(.selection, trigger: selectedDate)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: selectedDate)
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { v in
                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                let step = v.translation.width < 0 ? 7 : -7
                selectedDate = calendar.date(byAdding: .day, value: step, to: selectedDate) ?? selectedDate
            }
        )
    }

    func fullDateLabel(_ date: Date) -> String { return DateFormatter.cached("EEEE d MMMM").string(from: date) }
    func isToday(_ date: Date) -> Bool { calendar.isDateInToday(date) }
    func isYesterday(_ date: Date) -> Bool { calendar.isDateInYesterday(date) }
    func dayLabel(_ date: Date) -> String { return DateFormatter.cached("EEEE").string(from: date) }
    func dateLabel(_ date: Date) -> String { return DateFormatter.cached("d MMM yyyy").string(from: date) }
    func shortWeekday(_ date: Date) -> String { return DateFormatter.cached("EEE").string(from: date) }
    func dayNumber(_ date: Date) -> String { return DateFormatter.cached("d").string(from: date) }
}

// MARK: - Challenge Row

struct ChallengeRowView: View {
    let challenge: Challenge
    private let gold = Color(red: 1.0, green: 0.82, blue: 0.35)

    var body: some View {
        HStack(spacing: 14) {
            AuroraIconTile(systemName: "trophy.fill", color: gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(challenge.title)
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                Text(goalLine)
                    .scaledFont(size: 13)
                    .foregroundStyle(Aurora.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Aurora.textTertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glass(tint: gold)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var goalLine: String {
        var s = "Challenge · \(Int(challenge.goalTarget)) \(challenge.goalUnit ?? "") \(challenge.frequency ?? "")"
            .trimmingCharacters(in: .whitespaces)
        if let end = challenge.endDate { s += " · ends \(end.formatted(.dateTime.day().month()))" }
        return s
    }
}

// MARK: - Daily Item Enum

enum DailyItem: Identifiable {
    case habit(Habit)
    case session(AppSession)
    case supplement(Supplement)

    var id: String {
        switch self {
        case .habit(let h): return "habit-\(h.id)"
        case .session(let s): return "session-\(s.id)"
        case .supplement(let sup): return "supplement-\(sup.id)"
        }
    }

    var sortTime: Date? {
        switch self {
        case .habit: return nil
        case .session(let s): return s.proposedAt
        case .supplement: return nil
        }
    }

    var habit: Habit? {
        if case .habit(let h) = self { return h }
        return nil
    }
}

// MARK: - Session Row

struct DailySessionLifecycleRow: View {
    let session: AppSession
    let isAttended: Bool
    let onToggle: () -> Void
    let onTap: () -> Void
    let userId: UUID
    @State private var rsvpVM = RSVPViewModel()
    @EnvironmentObject var themeManager: ThemeManager

    var body: some View {
        Button(action: onTap) {
            SessionLifecycleCard(
                session: session,
                rsvpStatus: rsvpVM.myRSVP?.status,
                attended: isAttended,
                onTap: {},
                showToggle: true,
                onToggle: {
                    UIImpactFeedbackGenerator(style: isAttended ? .light : .medium).impactOccurred()
                    onToggle()
                }
            )
        }
        .buttonStyle(.pressable)
        .task {
            await rsvpVM.fetchRSVPs(sessionId: session.id, userId: userId)
        }
    }
}

// MARK: - Supplement Row

struct DailySupplementRowView: View {
    let supplement: Supplement
    let isTaken: Bool
    let onToggle: () -> Void
    let onTap: () -> Void
    @EnvironmentObject var themeManager: ThemeManager

    private var subtitle: String {
        var parts = ["Supplement"]
        if let t = SupplementTiming(rawValue: supplement.timing)?.label, !t.isEmpty { parts.append(t.lowercased()) }
        if let dose = supplement.dose, !dose.isEmpty { parts.append(dose) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 14) {
            Button { onTap() } label: {
                HStack(spacing: 14) {
                    AuroraIconTile(systemName: "pills.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(supplement.name)
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Aurora.text)
                            .strikethrough(isTaken, color: Aurora.textTertiary)
                            .opacity(isTaken ? 0.7 : 1)
                            .lineLimit(1)
                        Text(subtitle)
                            .scaledFont(size: 13)
                            .foregroundStyle(Aurora.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)

            Button {
                onToggle()
            } label: {
                AuroraTick(isOn: isTaken)
            }
            .buttonStyle(PressableButtonStyle(scale: 0.88))
            .sensoryFeedback(trigger: isTaken) { _, new in new ? .success : .selection }
            .accessibilityLabel(isTaken ? "Mark \(supplement.name) not taken" : "Mark \(supplement.name) taken")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glass()
    }
}

// MARK: - Habit Row

struct HabitRowView: View {
    let habit: Habit
    let date: Date
    let userId: UUID
    @ObservedObject var viewModel: HabitViewModel
    @EnvironmentObject var themeManager: ThemeManager
    var onNavigate: (() -> Void)? = nil

    var body: some View {
        let isCompleted = viewModel.isCompleted(habit, on: date, userId: userId)
        let streak = viewModel.currentStreak(for: habit, userId: userId)

        HStack(spacing: 14) {
            Button { onNavigate?() } label: {
                HStack(spacing: 14) {
                    AuroraIconTile(systemName: habit.groupId != nil ? "person.2.fill" : "checkmark.seal.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(habit.name)
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Aurora.text)
                            .strikethrough(isCompleted, color: Aurora.textTertiary)
                            .opacity(isCompleted ? 0.7 : 1)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(habit.groupId != nil ? "Group habit" : "Habit")
                            if streak > 0 {
                                Text("·")
                                Label("\(streak)", systemImage: "flame.fill")
                                    .labelStyle(.titleAndIcon)
                                    .foregroundStyle(Aurora.warn)
                            }
                        }
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)

            if let target = habit.targetCount, target > 1 {
                let progress = viewModel.progressFor(habit, on: date, userId: userId)
                HStack(spacing: 4) {
                    Button {
                        Task { await viewModel.decrementHabit(habit, on: date, userId: userId) }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Aurora.text)
                            .glassCircle(size: 36)
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.88))
                    .accessibilityLabel("Decrease \(habit.name)")
                    Text("\(progress)/\(target)")
                        .scaledFont(size: 14, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(progress >= target ? Aurora.accent : Aurora.text)
                        .frame(minWidth: 38)
                        .contentTransition(.numericText())
                    Button {
                        Task { await viewModel.incrementHabit(habit, on: date, userId: userId) }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Aurora.accentInk)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Aurora.accent))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.88))
                    .accessibilityLabel("Increase \(habit.name)")
                }
                .sensoryFeedback(.increase, trigger: progress)
            } else {
                Button {
                    Task { await viewModel.toggleHabit(habit, on: date, userId: userId) }
                } label: {
                    AuroraTick(isOn: isCompleted)
                }
                .buttonStyle(PressableButtonStyle(scale: 0.88))
                .sensoryFeedback(trigger: isCompleted) { _, new in new ? .success : .selection }
                .accessibilityLabel(isCompleted ? "Mark \(habit.name) not done" : "Mark \(habit.name) done")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glass()
    }
}
