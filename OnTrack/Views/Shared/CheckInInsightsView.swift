import SwiftUI
import Charts
import Supabase

struct CheckInInsightsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager

    @State private var selectedTab = 0
    @State private var checkIns: [CheckInRecord] = []
    @State private var isLoading = false
    @State private var showCheckIn = false
    @State private var checkInVM = DailyCheckInViewModel()

    struct CheckInRecord: Decodable, Identifiable {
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["Sleep", "Energy", "Wellbeing", "Mood", "Stress"].indices, id: \.self) { i in
                                let labels = ["Sleep", "Energy", "Wellbeing", "Mood", "Stress"]
                                Button {
                                    selectedTab = i
                                } label: {
                                    Text(labels[i])
                                        .font(.subheadline)
                                        .fontWeight(selectedTab == i ? .semibold : .regular)
                                        .foregroundColor(selectedTab == i ? Aurora.accentInk : .white.opacity(0.6))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            selectedTab == i
                                                ? Aurora.accent
                                                : Aurora.glassFill
                                        )
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, 4)

                    if isLoading {
                        ProgressView()
                            .tint(themeManager.currentTheme.primary)
                            .padding(.top, 60)
                    } else {
                        checkInCard
                        summaryCard
                        chartCard
                        bestDayCard
                        worstDayCard
                    }
                }
                .padding(.bottom, 24)
            }
            .background(AuroraBackground())
            .navigationTitle("Wellbeing Trends")
            .sheet(isPresented: $showCheckIn, onDismiss: {
                Task {
                    if let userId = appState.currentUser?.id {
                        await fetchCheckIns(userId: userId)
                    }
                }
            }) {
                DailyCheckInView(vm: checkInVM)
            }
            .task {
                if let userId = appState.currentUser?.id {
                    await fetchCheckIns(userId: userId)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .checkInDataDidChange)) { _ in
                Task {
                    if let userId = appState.currentUser?.id {
                        await fetchCheckIns(userId: userId)
                    }
                }
            }
        }
    }

    // MARK: - Check-in Card

    private var todaysCheckIn: CheckInRecord? {
        let f = DateFormatter.cached("yyyy-MM-dd")
        let today = f.string(from: Date())
        return checkIns.last(where: { $0.checkinDate == today && $0.wellbeing != nil })
    }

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
                Image(systemName: todaysCheckIn == nil ? "heart.text.square" : "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(todaysCheckIn == nil ? Color.white : Aurora.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(todaysCheckIn == nil ? "Log today's check-in" : "Update today's check-in")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                    Text(todaysCheckIn == nil ? "Wellbeing, mood and stress" : "Done today")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .background(Aurora.glassFill)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)
        }
        .buttonStyle(.pressable)
    }

    // MARK: - Summary Card

    private var summaryCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "star.fill")
                .font(.title2)
                .foregroundStyle(themeManager.currentTheme.gradient)
            VStack(alignment: .leading, spacing: 2) {
                Text(sevenDayAverage)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(themeManager.currentTheme.gradient)
                Text("7-day avg · \(metricLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Aurora.glassFill)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    // MARK: - Chart Card

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(metricLabel)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.top, 14)

            if points.isEmpty {
                Text(selectedTab < 2 ? "Nothing from Apple Health yet" : "No check-ins yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else {
                Chart {
                    ForEach(points, id: \.record.id) { point in
                        LineMark(
                            x: .value("Date", point.record.date, unit: .day),
                            y: .value(metricLabel, point.value)
                        )
                        .foregroundStyle(Aurora.accent)
                        .interpolationMethod(.catmullRom)

                        PointMark(
                            x: .value("Date", point.record.date, unit: .day),
                            y: .value(metricLabel, point.value)
                        )
                        .foregroundStyle(Aurora.accent)
                    }
                }
                .chartYScale(domain: 0...10)
                .chartYAxis {
                    AxisMarks(values: [0, 2, 4, 6, 8, 10]) {
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                }
                .frame(height: 220)
                .padding(.horizontal)
                .padding(.bottom, 14)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    // MARK: - Best / Worst Day Cards

    private var bestDayCard: some View {
        statCard(
            title: "Best Day",
            icon: "arrow.up.circle.fill",
            iconColor: Aurora.accent,
            valueColor: Aurora.accent,
            point: points.max(by: { $0.value < $1.value })
        )
    }

    private var worstDayCard: some View {
        statCard(
            title: "Worst Day",
            icon: "arrow.down.circle.fill",
            iconColor: Aurora.warn,
            valueColor: Aurora.warn,
            point: points.min(by: { $0.value < $1.value })
        )
    }

    private func statCard(title: String, icon: String, iconColor: Color, valueColor: Color, point: (record: CheckInRecord, value: Int)?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(point.map { formattedDate($0.record.checkinDate) } ?? "No data")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let point {
                Text("\(point.value)/10")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(valueColor)
            }
        }
        .padding()
        .glass(radius: Aurora.radiusTile)
        .padding(.horizontal)
    }

    // MARK: - Helpers

    private var metricLabel: String {
        switch selectedTab {
        case 0: return "Sleep"
        case 1: return "Energy"
        case 2: return "Wellbeing"
        case 3: return "Mood"
        case 4: return "Stress"
        default: return "Wellbeing"
        }
    }

    /// `nil` when that day has no value for the chosen measure. A gap is never drawn as 0.
    private func metricValue(for record: CheckInRecord) -> Int? {
        switch selectedTab {
        case 0: return record.sleep
        case 1: return record.energy
        case 2: return record.wellbeing
        case 3: return record.mood
        case 4: return record.stress
        default: return record.wellbeing
        }
    }

    /// The days that have a value for the chosen measure, oldest first.
    private var points: [(record: CheckInRecord, value: Int)] {
        checkIns.compactMap { record in
            metricValue(for: record).map { (record: record, value: $0) }
        }
    }

    private var sevenDayAverage: String {
        let last7 = points.suffix(7)
        guard !last7.isEmpty else { return "No data" }
        let sum = last7.map(\.value).reduce(0, +)
        let avg = Double(sum) / Double(last7.count)
        return String(format: "%.1f", avg)
    }

    private func formattedDate(_ dateString: String) -> String {
        let input = DateFormatter.cached("yyyy-MM-dd")
        let output = DateFormatter.cached("d MMM yyyy")
        guard let date = input.date(from: dateString) else { return dateString }
        return output.string(from: date)
    }

    // MARK: - Fetch

    private func fetchCheckIns(userId: UUID) async {
        isLoading = checkIns.isEmpty
        let formatter = DateFormatter.cached("yyyy-MM-dd")
        let cutoff = formatter.string(from: Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date())

        do {
            let records: [CheckInRecord] = try await supabase
                .from("daily_checkins")
                .select()
                .eq("user_id", value: userId.uuidString.lowercased())
                .gte("checkin_date", value: cutoff)
                .order("checkin_date", ascending: true)
                .execute()
                .value
            checkIns = records
        } catch {
            print("[CheckInInsights] Fetch failed: \(error)")
        }

        isLoading = false
    }
}
