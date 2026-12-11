import Foundation
import ActivityKit

/// Shared with the widget extension, which keeps an identical copy in
/// `OnTrackWidget/HeartRateLiveActivityWidget.swift`. ActivityKit matches the two by
/// name and shape: change one, change both.
nonisolated struct HeartRateActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// nil while the strap has no reading (no skin contact or out of range).
        var bpm: Int?
        /// `HeartRateZone.rawValue`, 0 (resting) to 5 (max).
        var zone: Int
    }

    var strapName: String
    var startedAt: Date
}

/// Shows the live heart rate on the lock screen and in the Dynamic Island during a workout.
/// Updated from the app while it runs in the background (the Bluetooth background mode),
/// at most every few seconds so the system doesn't throttle it.
final class HeartRateLiveActivity {
    static let shared = HeartRateLiveActivity()

    private var activity: Activity<HeartRateActivityAttributes>?
    private var lastState: HeartRateActivityAttributes.ContentState?
    private var lastPush: Date = .distantPast
    private static let minimumGap: TimeInterval = 3

    private init() {}

    func start(strapName: String?, startedAt: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end()
        let attributes = HeartRateActivityAttributes(strapName: strapName ?? "Heart rate", startedAt: startedAt)
        let state = HeartRateActivityAttributes.ContentState(bpm: nil, zone: 0)
        do {
            activity = try Activity.request(attributes: attributes,
                                            content: ActivityContent(state: state, staleDate: nil))
            lastState = state
        } catch {
            print("[HeartRate] Live Activity could not start: \(error)")
        }
    }

    /// Starts the card if none is showing (a workout that began in the background).
    func startIfMissing(strapName: String?, startedAt: Date) {
        guard activity == nil else { return }
        start(strapName: strapName, startedAt: startedAt)
    }

    func update(bpm: Int?, zone: HeartRateZone?, force: Bool = false) {
        guard let activity else { return }
        let state = HeartRateActivityAttributes.ContentState(bpm: bpm, zone: zone?.rawValue ?? 0)
        let now = Date()
        guard state != lastState else { return }
        // A zone change goes out at once; a bpm tick waits its turn.
        let zoneChanged = state.zone != lastState?.zone || (state.bpm == nil) != (lastState?.bpm == nil)
        guard force || zoneChanged || now.timeIntervalSince(lastPush) >= Self.minimumGap else { return }
        lastState = state
        lastPush = now
        Task {
            await activity.update(ActivityContent(state: state, staleDate: now.addingTimeInterval(60)))
        }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        lastState = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
