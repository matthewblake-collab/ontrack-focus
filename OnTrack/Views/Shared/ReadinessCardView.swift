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
        // One slim row: the score ring carries the colour, the words stay white. Home's main card is
        // the day's progress; readiness supports it rather than competing with it.
        Button(action: onTap) {
            HStack(spacing: 14) {
                ZStack {
                    AuroraRing(progress: vm.snapshot != nil ? Double(score) / 100 : 0, lineWidth: 5, color: tierColor)
                    Text(vm.snapshot != nil ? "\(score)" : "–")
                        .font(.system(size: 15, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Aurora.text)
                        .contentTransition(.numericText())
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Readiness")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                    Text(vm.snapshot?.sentence ?? (vm.needsData
                         ? "Connect Apple Health or do today's check-in to get a score."
                         : "Working out today's score."))
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .glass()
            .padding(.horizontal, 20)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Readiness \(vm.snapshot != nil ? "\(score)" : "not ready"). \(vm.snapshot?.sentence ?? "")")
    }
}
