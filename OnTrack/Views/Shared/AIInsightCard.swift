import SwiftUI

struct AIInsightCard: View {
    @State private var viewModel = AIInsightViewModel()
    let userId: String

    private var nextRefreshText: String {
        var cal = Calendar.current
        cal.timeZone = TimeZone.current
        let now = Date()
        var components = cal.dateComponents([.year, .month, .day], from: now)
        components.hour = 18
        components.minute = 0
        components.second = 0
        let todaySixPM = cal.date(from: components)!
        if now < todaySixPM {
            let fmt = DateFormatter()
            fmt.dateFormat = "h:mm a"
            return "Refreshes at \(fmt.string(from: todaySixPM))"
        } else {
            var tomorrowComponents = cal.dateComponents([.year, .month, .day], from: now)
            tomorrowComponents.hour = 18
            tomorrowComponents.minute = 0
            tomorrowComponents.second = 0
            let tomorrowSixPM = cal.date(byAdding: .day, value: 1, to: cal.date(from: tomorrowComponents)!)!
            let fmt = DateFormatter.cached("h:mm a")
            return "Refreshes at \(fmt.string(from: tomorrowSixPM)) tomorrow"
        }
    }

    /// Two lines by default; the rest is one tap away, so the card is a glance, not a wall of text.
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AuroraIconTile(systemName: "sparkles")
                Text("Your week")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Aurora.text)
                Spacer()
            }

            if viewModel.isLoading {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<2, id: \.self) { i in
                        Capsule().fill(Color.white.opacity(0.10))
                            .frame(maxWidth: i == 1 ? 180 : .infinity, minHeight: 12, maxHeight: 12)
                    }
                }
                .accessibilityLabel("Writing your insight")
            } else if !viewModel.insight.isEmpty {
                Text(viewModel.insight)
                    .font(.system(size: 16))
                    .foregroundStyle(Aurora.text)
                    .lineSpacing(3)
                    .lineLimit(expanded ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button {
                        withAnimation(Aurora.ease) { expanded.toggle() }
                    } label: {
                        Text(expanded ? "Show less" : "Read more")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Aurora.text)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    Spacer()
                    if expanded {
                        Button { viewModel.load(userId: userId, forceRefresh: true) } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Aurora.textSecondary)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.pressable)
                    } else {
                        Text(nextRefreshText)
                            .font(.system(size: 12))
                            .foregroundStyle(Aurora.textTertiary)
                    }
                }
                .padding(.top, -6)
                .padding(.bottom, -8)
            } else if let error = viewModel.errorMessage {
                Text(error)
                    .font(.system(size: 15))
                    .foregroundStyle(Aurora.textSecondary)
                Button { viewModel.load(userId: userId) } label: {
                    Label("Try again", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.pressable)
            } else {
                Text("A short, personal read on your last 7 days.")
                    .font(.system(size: 15))
                    .foregroundStyle(Aurora.textSecondary)
                Button { viewModel.load(userId: userId) } label: {
                    Text("Get my insight")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .glass(radius: 24)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(18)
        .glass()
        .padding(.horizontal, 20)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.25), value: viewModel.isLoading)
        .onAppear { viewModel.load(userId: userId) }
    }
}
