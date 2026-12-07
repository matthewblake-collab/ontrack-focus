import SwiftUI

struct LaunchScreenView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var themeManager: ThemeManager
    let onComplete: () -> Void

    @State private var minimumTimeElapsed = false

    private var dailyQuoteText: String {
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        switch dayOfYear % 25 {
        case 0:  return "Consistency beats motivation every day."
        case 1:  return "Small actions. Every day. That's the track."
        case 2:  return "Show up today. Your future self is watching."
        case 3:  return "The group that won't let you quit."
        case 4:  return "Discipline is just showing up before you feel like it."
        case 5:  return "You don't need more motivation. You need a better system."
        case 6:  return "One more rep. One more day. One more reason."
        case 7:  return "The best time to start was yesterday. The second best is now."
        case 8:  return "Nobody remembers the days you felt ready."
        case 9:  return "Results don't care how you felt this morning."
        case 10: return "Stop waiting for perfect conditions. Start in the mess."
        case 11: return "Your habits are building someone. Make sure it's who you want to be."
        case 12: return "Tired is temporary. Giving up lasts longer."
        case 13: return "The hardest part is the gap between knowing and doing. Close it."
        case 14: return "You've come too far to only come this far."
        case 15: return "Accountability isn't punishment. It's the people who believe you can."
        case 16: return "Get comfortable being uncomfortable."
        case 17: return "You are in danger of living a life so comfortable and soft that you will die without ever realising your true potential."
        case 18: return "The only way you gain mental toughness is to do things you're not happy doing."
        case 19: return "Everyone has a plan until they get punched in the mouth. Get up anyway."
        case 20: return "Discipline is doing what you hate to do but doing it like you love it."
        case 21: return "The moment you give up is the moment you let someone else win."
        case 22: return "Rest at the end, not in the middle."
        case 23: return "It's not about the scoreboard. It's about whether you did your job."
        case 24: return "The pain you feel today is the strength you feel tomorrow."
        default: return "Do your job. Every day. No excuses."
        }
    }

    private var dailyQuoteAuthor: String? {
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        switch dayOfYear % 25 {
        case 0...15: return nil
        case 16: return "David Goggins"
        case 17: return "David Goggins"
        case 18: return "David Goggins"
        case 19: return "Mike Tyson"
        case 20: return "Mike Tyson"
        case 21: return "Kobe Bryant"
        case 22: return "Kobe Bryant"
        case 23: return "Nick Saban"
        case 24: return "Greg Plitt"
        default: return "Bill Belichick"
        }
    }

    private var authResolved: Bool {
        appState.authCheckComplete
    }

    var body: some View {
        ZStack {
            AuroraBackground()

            VStack(spacing: 0) {
                // The brand ends on the middle line of the screen, so the mark sits just above
                // centre and stays in the same place however long today's line is.
                VStack(spacing: 18) {
                    Spacer(minLength: 0)
                    AuroraBrandMark(size: 104, animated: true)
                    Text("OnTrack Focus")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(Aurora.text)
                }
                .frame(maxHeight: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("OnTrack Focus")

                // Today's line, quieter than the brand.
                VStack(spacing: 10) {
                    Text(dailyQuoteText)
                        .font(.system(size: 20, weight: .semibold))
                        .lineSpacing(3)
                        .foregroundStyle(Aurora.text.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let author = dailyQuoteAuthor {
                        Text(author)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Aurora.textSecondary)
                    }
                    Spacer(minLength: 0)
                    // The ring drawing in is the loading sign. A spinner only shows if the
                    // sign-in check is still running after that.
                    if minimumTimeElapsed && !authResolved {
                        ProgressView()
                            .tint(Aurora.textSecondary)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: 320)
                .padding(.top, 40)
                .padding(.bottom, 28)
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 28)
        }
        .task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeOut(duration: 0.2)) { minimumTimeElapsed = true }
            checkAndComplete()
        }
        .onChange(of: appState.authCheckComplete) { _, _ in
            checkAndComplete()
        }
    }

    private func checkAndComplete() {
        if minimumTimeElapsed && authResolved {
            onComplete()
        }
    }
}
