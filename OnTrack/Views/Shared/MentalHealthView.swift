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

    @State private var days: Int = {
        let v = UserDefaults.standard.integer(forKey: "wellbeing_chart_days")
        return v == 0 ? 30 : v
    }()
    @State private var cardOrder: [String] = {
        (UserDefaults.standard.array(forKey: "wellbeing_chart_order") as? [String])
            ?? ["wellbeing", "sessions", "habits", "supplements"]
    }()
    @State private var progressVM = ProgressViewModel()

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

                        breathworkCard

                        VStack(spacing: 12) {
                            AuroraSectionLabel(text: "Your last \(days) days")
                                .padding(.horizontal, 4)
                            timeframeToggle
                        }
                        .padding(.horizontal, 20)
                        cardCarousel

                        VStack(spacing: 10) {
                            wellbeingRow(icon: "chart.xyaxis.line", title: "Trends and check-in",
                                         subtitle: "Mood, sleep and energy over time") { showTrends = true }
                            wellbeingRow(icon: "chart.line.uptrend.xyaxis", title: "My progress",
                                         subtitle: "Sessions, habits and supplements") { showProgress = true }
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
            .task(id: days) {
                guard let userId = appState.currentUser?.id else { return }
                async let s = progressVM.fetchSessionsCompleted(userId: userId, days: days)
                async let h = progressVM.fetchHabitAdherence(userId: userId, days: days)
                async let su = progressVM.fetchSupplementAdherence(userId: userId, days: days)
                sessionData = await s
                (habitPct, supplementPct) = await (h, su)
            }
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
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Wellbeing")
                    .font(Aurora.title())
                    .tracking(-0.5)
                    .foregroundStyle(Aurora.text)
                Text("Make space for yourself")
                    .font(.system(size: 17))
                    .foregroundStyle(Aurora.textSecondary)
            }
            Spacer()
            HStack(spacing: 10) {
                Button { showNotifications = true } label: {
                    Image(systemName: "bell").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.text).glassCircle()
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Notifications")
                Button { showProfile = true } label: {
                    Image(systemName: "person").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.text).glassCircle()
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Profile")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: - Rows

    private func wellbeingRow(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                AuroraIconTile(systemName: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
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

    // MARK: - Breathwork Card

    private var isBreathworkDoneToday: Bool {
        let formatter = DateFormatter.cached("yyyy-MM-dd")
        let today = formatter.string(from: Date())
        return UserDefaults.standard.string(forKey: "breathwork_completed_date") == today
    }

    private var breathworkCard: some View {
        Button {
            showBreathwork = true
        } label: {
            HStack(spacing: 16) {
                Image(systemName: "wind")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Aurora.accent)
                    .frame(width: 56, height: 56)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Aurora.accentTint))
                VStack(alignment: .leading, spacing: 3) {
                    Text(isBreathworkDoneToday ? "Calm, done today" : "Find your calm")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Aurora.text)
                    Text(isBreathworkDoneToday ? "Go again any time" : "Guided breathwork, a few minutes")
                        .font(.system(size: 14))
                        .foregroundStyle(Aurora.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: isBreathworkDoneToday ? "checkmark" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Aurora.accentInk)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Aurora.accent))
            }
            .padding(18)
            .glass(radius: Aurora.radiusHero, lifted: true)
            .padding(.horizontal, 20)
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(days == option ? Aurora.accentInk : Aurora.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Capsule().fill(days == option ? Aurora.accent : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(days == option ? .isSelected : [])
            }
        }
        .padding(4)
        .glass(radius: 24)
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
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["Sleep", "Energy", "Wellbeing", "Mood", "Stress"], id: \.self) { label in
                        Button {
                            selectedMetric = label
                        } label: {
                            Text(label)
                                .font(.subheadline)
                                .fontWeight(selectedMetric == label ? .semibold : .regular)
                                .foregroundStyle(selectedMetric == label ? Aurora.accentInk : Aurora.textSecondary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(Capsule().fill(selectedMetric == label ? Aurora.accent : Aurora.glassFill))
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)

            if isLoading {
                ProgressView()
                    .tint(Aurora.accent)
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
                        .foregroundStyle(Aurora.accent.opacity(0.15))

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
                        .foregroundStyle(Aurora.accent.opacity(0.15))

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
                    .tint(Aurora.accent)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    ZStack {
                        RadialGradient(colors: [Aurora.accent.opacity(0.15), .clear], center: .center, startRadius: 0, endRadius: 80)
                            .frame(width: 160, height: 160)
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
                        .font(.system(size: 13))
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
                    .tint(Aurora.accent)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    ZStack {
                        RadialGradient(colors: [Aurora.accent.opacity(0.15), .clear], center: .center, startRadius: 0, endRadius: 80)
                            .frame(width: 160, height: 160)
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
                        .font(.system(size: 13))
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
