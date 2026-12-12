import SwiftUI
import Charts
import Supabase

struct MentalHealthView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appState: AppState
    @State private var showTrends = false
    @State private var showProfile = false
    @State private var showNotifications = false
    @State private var showProgress = false
    @State private var showBreathwork = false
    @State private var showCycleTracker = false
    @State private var showCheckIn = false
    @State private var showHeartRate = false
    @State private var showWorkouts = false
    @State private var workoutStore = HeartRateWorkoutStore.shared
    @State private var heartRate = HeartRateMonitor.shared
    @State private var checkInVM = DailyCheckInViewModel()
    /// Today's answers, once fetched. Lets "Update" open with what was already entered.
    @State private var todaysCheckIn: TodayCheckIn? = nil
    /// Starts from this phone's own record so the card never flashes "Start" after a check-in.
    @State private var checkedInToday = MentalHealthView.checkedInOnThisPhoneToday

    private struct TodayCheckIn: Decodable {
        let wellbeing: Int?
        let mood: Int?
        let stress: Int?
    }

    private static var todayKey: String { DateFormatter.cached("yyyy-MM-dd").string(from: Date()) }
    private static var checkedInOnThisPhoneToday: Bool {
        UserDefaults.standard.string(forKey: "checkin_completed_date") == todayKey
    }

    @State private var days: Int = {
        let v = UserDefaults.standard.integer(forKey: "wellbeing_chart_days")
        return v == 0 ? 30 : v
    }()
    @State private var cardOrder: [String] = {
        (UserDefaults.standard.array(forKey: "wellbeing_chart_order") as? [String])
            ?? ["wellbeing", "sessions", "habits", "supplements"]
    }()
    @State private var progressVM = ProgressViewModel()
    @State private var refreshTick = 0

    private var isCycleTrackerEnabled: Bool {
        UserDefaults.standard.bool(forKey: "cycle_tracker_enabled")
    }

    // For future AI prompt enhancement
    @State private var sessionData: [(date: Date, count: Int)] = []
    @State private var habitPct: Double = 0
    @State private var supplementPct: Double = 0

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                AuroraBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        header

                        // The one thing to do here comes first; everything below is for looking.
                        VStack(spacing: 10) {
                            workoutsCard
                            checkInCard
                            calmRow
                        }
                        .padding(.horizontal, 20)

                        HStack {
                            AuroraSectionLabel(text: "Your last \(days) days")
                            timeframeToggle
                        }
                        .padding(.leading, 24)
                        .padding(.trailing, 20)
                        .padding(.top, 4)
                        // A pull to refresh bumps the id, so each card runs its own load again.
                        cardCarousel
                            .id(refreshTick)
                            // Fixed-height chart cards: their labels grow only a little, or the axes collide.
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)

                        VStack(spacing: 10) {
                            wellbeingRow(icon: "chart.xyaxis.line", title: "Trends",
                                         subtitle: "Mood, sleep and energy over time") { showTrends = true }
                            wellbeingRow(icon: "chart.line.uptrend.xyaxis", title: "My progress",
                                         subtitle: "Sessions, habits and supplements") { showProgress = true }
                            wellbeingRow(icon: "waveform.path.ecg", title: "Live heart rate",
                                         subtitle: heartRateSubtitle) { showHeartRate = true }
                            if isCycleTrackerEnabled {
                                wellbeingRow(icon: "circle.dashed", title: "Cycle tracker",
                                             subtitle: "Log and see your cycle") { showCycleTracker = true }
                            }
                        }
                        .padding(.horizontal, 20)

                        if let userId = appState.currentUser?.id.uuidString {
                            AIInsightCard(userId: userId)
                        }
                    }
                    .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .auroraRefreshable { await reload() }
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $showTrends) {
                CheckInInsightsView()
            }
            .sheet(isPresented: $showProfile) {
                ProfileView()
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsView()
            }
            .sheet(isPresented: $showProgress) {
                if let userId = appState.currentUser?.id {
                    PersonalProgressSheet(progressVM: progressVM, userId: userId)
                }
            }
            .sheet(isPresented: $showCheckIn) {
                DailyCheckInView(vm: checkInVM)
            }
            .fullScreenCover(isPresented: $showHeartRate) {
                LiveHeartRateView()
            }
            .sheet(isPresented: $showWorkouts) {
                HeartRateHistoryView()
                    .presentationBackground { AuroraSheetBackground() }
            }
            .task {
                workoutStore.loadIfNeeded()
                async let imported: Void = workoutStore.importFromHealth()
                await fetchTodaysCheckIn()
                await imported
            }
            .onReceive(NotificationCenter.default.publisher(for: .checkInDataDidChange)) { _ in
                checkedInToday = MentalHealthView.checkedInOnThisPhoneToday || checkedInToday
                Task { await fetchTodaysCheckIn() }
            }
            .sheet(isPresented: $showBreathwork) {
                if let userId = appState.currentUser?.id.uuidString {
                    BreathworkCoachView(userId: userId)
                }
            }
            .sheet(isPresented: $showCycleTracker) {
                if let userId = appState.currentUser?.id.uuidString {
                    CycleTrackerView(userId: userId)
                }
            }
            .task(id: days) { await loadAdherence() }
            .onReconnect { await reload() }
            .onChange(of: days) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: "wellbeing_chart_days")
            }
            .onboardingTooltip(
                screen: "mentalhealth",
                title: "Mental Health",
                message: "Sleep and energy come in from Apple Health. Check in daily on how you feel, track trends over time and get AI-powered wellness insights.",
                icon: "brain.head.profile"
            )
        }
        .onAppear {
            AnalyticsManager.shared.screen("MentalHealth")
        }
    }

    // MARK: - Header

    private var header: some View {
        AuroraTabHeader(title: "Wellbeing") {
            AuroraHeaderIcon(systemName: "bell", label: "Notifications") { showNotifications = true }
            AuroraHeaderIcon(systemName: "person", label: "Profile") { showProfile = true }
        }
        .padding(.top, 8)
    }

    // MARK: - Daily check-in

    /// First card on the page and the only mint button on it.
    private var checkInCard: some View {
        Button {
            checkInVM.reset()
            if let record = todaysCheckIn {
                checkInVM.wellbeing = record.wellbeing ?? 0
                checkInVM.mood = record.mood ?? 5
                checkInVM.stress = record.stress ?? 5
            }
            showCheckIn = true
        } label: {
            HStack(spacing: 14) {
                AuroraIconTile(systemName: checkedInToday ? "checkmark" : "heart.text.square.fill",
                               color: checkedInToday ? Aurora.accent : Aurora.text)
                VStack(alignment: .leading, spacing: 2) {
                    Text(checkedInToday ? "Checked in today" : "Daily check-in")
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                    Text(checkInSubtitle)
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if checkedInToday {
                    Text("Update")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(Aurora.glassFill))
                        .overlay(Capsule().stroke(Aurora.glassStroke, lineWidth: 1))
                } else {
                    Text("Start")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Aurora.accentInk)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(Aurora.accent))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .glass(lifted: true)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(checkedInToday ? "Checked in today. Update your check-in" : "Start today's check-in")
    }

    private var checkInSubtitle: String {
        guard checkedInToday else { return "How are you today? 30 seconds" }
        if let r = todaysCheckIn, let w = r.wellbeing, let m = r.mood, let st = r.stress {
            return "Wellbeing \(w) · Mood \(m) · Stress \(st)"
        }
        return "Thanks. Change it any time today"
    }

    /// Today's row, only the three self-reported columns. A row that only holds Apple Health
    /// sleep or energy does not count as a check-in.
    private func loadAdherence() async {
        guard let userId = appState.currentUser?.id else { return }
        async let s = progressVM.fetchSessionsCompleted(userId: userId, days: days)
        async let h = progressVM.fetchHabitAdherence(userId: userId, days: days)
        async let su = progressVM.fetchSupplementAdherence(userId: userId, days: days)
        sessionData = await s
        (habitPct, supplementPct) = await (h, su)
    }

    /// Pull to refresh, and when the connection returns.
    private func reload() async {
        refreshTick += 1
        await fetchTodaysCheckIn()
        await loadAdherence()
        await workoutStore.importFromHealth(force: true)
    }

    private func fetchTodaysCheckIn() async {
        guard let userId = appState.currentUser?.id else { return }
        do {
            let rows: [TodayCheckIn] = try await supabase
                .from("daily_checkins")
                .select("wellbeing, mood, stress")
                .eq("user_id", value: userId.uuidString)
                .eq("checkin_date", value: MentalHealthView.todayKey)
                .limit(1)
                .execute()
                .value
            let record = rows.first(where: { $0.wellbeing != nil })
            todaysCheckIn = record
            checkedInToday = record != nil
        } catch {
            // Keep whatever this phone already knows; a failed read must not flip the card.
        }
    }

    // MARK: - Rows

    private func wellbeingRow(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                AuroraIconTile(systemName: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).scaledFont(size: 17, weight: .semibold).foregroundStyle(Aurora.text)
                    Text(subtitle).scaledFont(size: 13).foregroundStyle(Aurora.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .glass()
        }
        .buttonStyle(.pressable)
    }

    /// Says when a strap is live, so a workout left running is easy to get back to.
    // MARK: - Workouts card (first on the tab)

    /// The latest heart rate workout at a glance; tap for the whole list. With none yet,
    /// it opens live heart rate instead.
    private var workoutsCard: some View {
        let latest = workoutStore.workouts.first
        return Button {
            if latest == nil { showHeartRate = true } else { showWorkouts = true }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    AuroraIconTile(systemName: "list.bullet.rectangle.portrait")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workouts")
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Aurora.text)
                        Text(workoutsCardSubtitle(latest))
                            .scaledFont(size: 13)
                            .foregroundStyle(Aurora.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    if latest != nil {
                        Text("See all")
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(Aurora.text)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Aurora.textTertiary)
                    }
                }
                if let latest {
                    let summary = workoutStore.summary(for: latest)
                    HStack(spacing: 0) {
                        workoutStat(HeartRateHistoryView.hoursMinutes(summary.duration), "Time")
                        workoutStat(summary.stats.average.map(String.init) ?? "--", "Average")
                        workoutStat(summary.stats.peak > 0 ? "\(summary.stats.peak)" : "--", "Peak")
                        workoutStat(summary.stats.effort(maxHeartRate: summary.maxHeartRate).map { "\($0)%" } ?? "--", "Effort")
                    }
                    HeartRateMinuteBars(
                        bars: summary.stats.minuteBars(from: summary.start, to: summary.end, maxHeartRate: summary.maxHeartRate),
                        slots: 30
                    )
                    .frame(height: 48)
                    .accessibilityHidden(true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityHint(latest == nil ? "Opens live heart rate" : "Opens all your workouts")
    }

    /// "Last: HIIT · Thu 10 Dec, 3:17 pm", or what is happening now.
    private func workoutsCardSubtitle(_ latest: StoredHeartRateWorkout?) -> String {
        if HeartRateSession.shared.isRecording { return "Workout running now" }
        guard let latest else { return "Put your heart rate strap on and each workout lands here" }
        let when = latest.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        return "Last: \(latest.activityName ?? "Workout") · \(when)"
    }

    private func workoutStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .scaledFont(size: 12)
                .foregroundStyle(Aurora.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heartRateSubtitle: String {
        if HeartRateSession.shared.isRecording { return "Workout running" }
        if heartRate.isConnected, let bpm = heartRate.liveBPM() { return "Live now · \(bpm) bpm" }
        return "Myzone, Polar, Garmin or any Bluetooth strap"
    }

    // MARK: - Breathwork Card

    private var isBreathworkDoneToday: Bool {
        let formatter = DateFormatter.cached("yyyy-MM-dd")
        let today = formatter.string(from: Date())
        return UserDefaults.standard.string(forKey: "breathwork_completed_date") == today
    }

    /// A quiet row with a glass play button. The mint on this page belongs to the check-in.
    private var calmRow: some View {
        Button {
            showBreathwork = true
        } label: {
            HStack(spacing: 14) {
                AuroraIconTile(systemName: "wind")
                VStack(alignment: .leading, spacing: 2) {
                    Text(isBreathworkDoneToday ? "Calm, done today" : "Find your calm")
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                    Text(isBreathworkDoneToday ? "Go again any time" : "Guided breathwork, a few minutes")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: isBreathworkDoneToday ? "checkmark" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isBreathworkDoneToday ? Aurora.accent : Aurora.text)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Aurora.glassFill))
                    .overlay(Circle().stroke(Aurora.glassStroke, lineWidth: 1))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .glass()
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(isBreathworkDoneToday ? "Breathwork done today. Start again" : "Start breathwork")
    }

    // MARK: - Timeframe Toggle

    private var timeframeToggle: some View {
        HStack(spacing: 0) {
            ForEach([7, 30], id: \.self) { option in
                Button {
                    days = option
                } label: {
                    Text("\(option) days")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(days == option ? Aurora.text : Aurora.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .background(Capsule().fill(days == option ? Color.white.opacity(0.18) : .clear))
                        // Looks 30pt tall, taps 44pt tall.
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(days == option ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2)
        .background(Capsule().fill(Aurora.glassFill).padding(.vertical, 5))
        .sensoryFeedback(.selection, trigger: days)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: days)
    }

    // MARK: - Card Carousel

    private var cardCarousel: some View {
        let userId = appState.currentUser?.id
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(cardOrder, id: \.self) { cardId in
                    cardContent(cardId: cardId, userId: userId)
                        .frame(width: 320, height: 260)
                        .glass(radius: 18)
                        .draggable(cardId)
                        .dropDestination(for: String.self) { droppedItems, _ in
                            guard let source = droppedItems.first,
                                  source != cardId,
                                  let fromIndex = cardOrder.firstIndex(of: source),
                                  let toIndex = cardOrder.firstIndex(of: cardId) else { return false }
                            withAnimation(Aurora.ease) {
                                cardOrder.move(
                                    fromOffsets: IndexSet(integer: fromIndex),
                                    toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
                                )
                            }
                            UserDefaults.standard.set(cardOrder, forKey: "wellbeing_chart_order")
                            return true
                        }
                }
            }
            .padding(.horizontal, 20)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
    }

    @ViewBuilder
    private func cardContent(cardId: String, userId: UUID?) -> some View {
        switch cardId {
        case "wellbeing":
            WellbeingTrendCard(userId: userId, days: days)
        case "sessions":
            SessionsTrendCard(sessionData: sessionData)
        case "habits":
            HabitsTrendCard(userId: userId, days: days, progressVM: progressVM)
        case "supplements":
            SupplementsTrendCard(userId: userId, days: days, progressVM: progressVM)
        default:
            EmptyView()
        }
    }
}

// MARK: - Wellbeing Trend Card

private struct WellbeingTrendCard: View {
    let userId: UUID?
    let days: Int

    private struct WellbeingRecord: Decodable, Identifiable {
        let id: UUID
        let checkinDate: String
        let sleep: Int?
        let energy: Int?
        let wellbeing: Int?
        let mood: Int?
        let stress: Int?
        enum CodingKeys: String, CodingKey {
            case id
            case checkinDate = "checkin_date"
            case sleep, energy, wellbeing, mood, stress
        }
        var date: Date {
            let f = DateFormatter.cached("yyyy-MM-dd")
            return f.date(from: checkinDate) ?? Date.distantPast
        }
    }

    @State private var records: [WellbeingRecord] = []
    @State private var isLoading = false
    @State private var selectedMetric: String = "Sleep"

    /// `nil` when that day has no value for the chosen measure. A gap is never drawn as 0.
    private func metricValue(for record: WellbeingRecord) -> Int? {
        switch selectedMetric {
        case "Sleep": return record.sleep
        case "Energy": return record.energy
        case "Wellbeing": return record.wellbeing
        case "Mood": return record.mood
        case "Stress": return record.stress
        default: return record.wellbeing
        }
    }

    /// The days that have a value for the chosen measure, oldest first.
    private var points: [(record: WellbeingRecord, value: Int)] {
        records.compactMap { record in
            metricValue(for: record).map { (record: record, value: $0) }
        }
    }

    /// Sleep and energy are filled in from Apple Health; the rest is the daily check-in.
    private var emptyMessage: String {
        selectedMetric == "Sleep" || selectedMetric == "Energy" ? "Nothing from Apple Health yet" : "No check-ins yet"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("How you've felt")
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 3)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["Sleep", "Energy", "Wellbeing", "Mood", "Stress"], id: \.self) { label in
                        Button {
                            selectedMetric = label
                        } label: {
                            Text(label)
                                .font(.subheadline)
                                .fontWeight(selectedMetric == label ? .semibold : .regular)
                                .foregroundStyle(selectedMetric == label ? Aurora.text : Aurora.textSecondary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 34)
                                .background(Capsule().fill(selectedMetric == label ? Color.white.opacity(0.2) : Aurora.glassFill))
                                // Looks 34pt tall, taps 44pt tall.
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 3)

            if isLoading {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if points.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(Aurora.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    ForEach(points, id: \.record.id) { point in
                        LineMark(
                            x: .value("Date", point.record.date, unit: .day),
                            y: .value(selectedMetric, point.value)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Aurora.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2))

                        AreaMark(
                            x: .value("Date", point.record.date, unit: .day),
                            y: .value(selectedMetric, point.value)
                        )
                        .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))

                        PointMark(
                            x: .value("Date", point.record.date, unit: .day),
                            y: .value(selectedMetric, point.value)
                        )
                        .foregroundStyle(Aurora.accent)
                        .symbolSize(30)
                    }
                }
                .chartYScale(domain: 0...10)
                .chartYAxis {
                    AxisMarks(values: [0, 5, 10]) {
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel().foregroundStyle(.white)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: days > 14 ? 7 : 2)) {
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(.white)
                    }
                }
                .chartPlotStyle { plotArea in
                    plotArea.background(Color.clear)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
        .task(id: days) {
            guard let userId else { return }
            await fetchData(userId: userId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .checkInDataDidChange)) { _ in
            guard let userId else { return }
            Task { await fetchData(userId: userId) }
        }
    }

    private func fetchData(userId: UUID) async {
        isLoading = records.isEmpty
        let formatter = DateFormatter.cached("yyyy-MM-dd")
        let cutoff = formatter.string(
            from: Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        )
        do {
            let rows: [WellbeingRecord] = try await supabase
                .from("daily_checkins")
                .select()
                .eq("user_id", value: userId.uuidString)
                .gte("checkin_date", value: cutoff)
                .order("checkin_date", ascending: true)
                .execute()
                .value
            records = rows
        } catch {
            print("[WellbeingTrendCard] Fetch failed: \(error)")
        }
        isLoading = false
    }
}

// MARK: - Sessions Trend Card

private struct SessionsTrendCard: View {
    let sessionData: [(date: Date, count: Int)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sessions Completed")
                .font(.headline)
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)

            if sessionData.isEmpty {
                Text("No sessions yet")
                    .foregroundStyle(Aurora.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let maxCount = max(sessionData.map(\.count).max() ?? 0, 3)
                Chart {
                    ForEach(sessionData, id: \.date) { entry in
                        LineMark(
                            x: .value("Date", entry.date, unit: .day),
                            y: .value("Sessions", entry.count)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Aurora.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2))

                        AreaMark(
                            x: .value("Date", entry.date, unit: .day),
                            y: .value("Sessions", entry.count)
                        )
                        .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))

                        PointMark(
                            x: .value("Date", entry.date, unit: .day),
                            y: .value("Sessions", entry.count)
                        )
                        .foregroundStyle(Aurora.accent)
                        .symbolSize(30)
                    }
                }
                .chartYScale(domain: 0...maxCount)
                .chartYAxis {
                    AxisMarks {
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel().foregroundStyle(.white)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: sessionData.count > 14 ? 7 : 2)) {
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.15))
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(.white)
                    }
                }
                .chartPlotStyle { plotArea in
                    plotArea.background(Color.clear)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
    }
}

// MARK: - Habits Trend Card

private struct HabitsTrendCard: View {
    let userId: UUID?
    let days: Int
    let progressVM: ProgressViewModel

    @State private var pct: Double = 0
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Habit Adherence")
                .font(.headline)
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.top, 16)

            Spacer()

            if isLoading {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    ZStack {
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.1), lineWidth: 16)
                            Circle()
                                .trim(from: 0, to: pct)
                                .stroke(Aurora.accent, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(Aurora.ease, value: pct)
                            Text("\(Int(pct * 100))%")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                        }
                        .frame(width: 120, height: 120)
                    }
                    Text("of days completed")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textTertiary)
                }
                .frame(maxWidth: .infinity)
            }

            Spacer()
        }
        .task(id: days) {
            guard let userId else { return }
            isLoading = true
            pct = await progressVM.fetchHabitAdherence(userId: userId, days: days)
            isLoading = false
        }
    }
}

// MARK: - Supplements Trend Card

private struct SupplementsTrendCard: View {
    let userId: UUID?
    let days: Int
    let progressVM: ProgressViewModel

    @State private var pct: Double = 0
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Supplement Adherence")
                .font(.headline)
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.top, 16)

            Spacer()

            if isLoading {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    ZStack {
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.1), lineWidth: 16)
                            Circle()
                                .trim(from: 0, to: pct)
                                .stroke(Aurora.accent, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(Aurora.ease, value: pct)
                            Text("\(Int(pct * 100))%")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                        }
                        .frame(width: 120, height: 120)
                    }
                    Text("of days completed")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textTertiary)
                }
                .frame(maxWidth: .infinity)
            }

            Spacer()
        }
        .task(id: days) {
            guard let userId else { return }
            isLoading = true
            pct = await progressVM.fetchSupplementAdherence(userId: userId, days: days)
            isLoading = false
        }
    }
}
