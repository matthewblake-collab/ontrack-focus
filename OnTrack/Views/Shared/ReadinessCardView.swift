import SwiftUI

struct ReadinessCardView: View {
    let vm: ReadinessViewModel
    let onTap: () -> Void

    private var score: Int { vm.snapshot?.score ?? 0 }

    private var tierColor: Color {
        switch score {
        case 80...: return Aurora.accent
        case 60..<80: return Aurora.warn
        default: return Aurora.danger
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 16) {
                ZStack {
                    AuroraRing(progress: vm.snapshot != nil ? Double(score) / 100 : 0, lineWidth: 7, color: tierColor)
                    Text(vm.snapshot != nil ? "\(score)" : "–")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Aurora.text)
                        .contentTransition(.numericText())
                }
                .frame(width: 60, height: 60)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Readiness")
                        .font(Aurora.eyebrow())
                        .foregroundStyle(tierColor)
                    Text(vm.snapshot?.sentence ?? "Open the app to work out today's score.")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Aurora.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let computed = vm.snapshot?.computedAt {
                        Text("Updated \(Self.relativeTime(from: computed))")
                            .font(.system(size: 12))
                            .foregroundStyle(Aurora.textTertiary)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
            }
            .padding(16)
            .glass()
            .padding(.horizontal, 20)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Readiness \(vm.snapshot != nil ? "\(score)" : "not ready"). \(vm.snapshot?.sentence ?? "")")
    }

    private static func relativeTime(from date: Date) -> String {
        let now = Date()
        // Under a minute (or a clock a hair ahead) reads "Just now", not "in 0 secs".
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let fmt = RelativeDateTimeFormatter()
        fmt.unitsStyle = .short
        return fmt.localizedString(for: date, relativeTo: now)
    }
}
