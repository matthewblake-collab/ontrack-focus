import Foundation
import HealthKit
import Observation
import UIKit
import UserNotifications

/// A finished workout, ready to show and, if the person chooses, save to Apple Health.
struct HeartRateWorkoutSummary: Identifiable {
    var id = UUID()
    let start: Date
    let end: Date
    let stats: HeartRateStats
    let maxHeartRate: Int
    let strapName: String?

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Records a workout from the strap's readings and keeps the person's max heart rate.
///
/// Nothing is written anywhere while recording. At the end the person sees a summary and
/// can save it to Apple Health as a workout with its heart rate. A saved workout then shows
/// up under My progress as a Health workout to log, like one from the Watch.
@Observable
final class HeartRateSession {
    static let shared = HeartRateSession()

    private(set) var isRecording = false
    private(set) var startedAt: Date?
    private(set) var stats = HeartRateStats()
    /// Set when a reading above the stored max raised it, so the screen can say so.
    private(set) var raisedMaxTo: Int?
    /// The workout just finished, kept until the person saves or closes it, so a summary
    /// that fails to open can be opened again and a workout is never lost.
    var lastSummary: HeartRateWorkoutSummary?
    /// The last few minutes of readings, recording or not, for the live chart.
    private(set) var recent: [HeartRateSample] = []
    static let recentWindow: TimeInterval = 180

    var maxHeartRate: Int {
        didSet { UserDefaults.standard.set(maxHeartRate, forKey: Self.maxKey) }
    }
    var age: Int? {
        didSet { UserDefaults.standard.set(age ?? 0, forKey: Self.ageKey) }
    }

    private static let maxKey = "hr_max_bpm"
    private static let ageKey = "hr_age"
    /// Readings in a row above the max before it is raised, so one bad reading can't move it.
    private static let raiseAfter = 5
    private var aboveMaxRun = 0
    private let monitor = HeartRateMonitor.shared

    var hasSetMax: Bool { UserDefaults.standard.integer(forKey: Self.maxKey) > 0 }

    // MARK: Automatic start and end

    /// On by default: a linked strap that is worn starts a workout by itself, so one is never
    /// forgotten. Off in heart rate settings.
    var autoStartEnabled: Bool {
        didSet { UserDefaults.standard.set(autoStartEnabled, forKey: Self.autoStartKey) }
    }
    /// The running workout was started by the strap, not the Start button.
    private(set) var startedAutomatically = false
    /// Set when the strap went quiet long enough to end a workout on its own. The screen
    /// shows it until the person opens the summary.
    var autoEndedSummary: HeartRateWorkoutSummary?

    private static let autoStartKey = "hr_auto_start"
    private var auto = HeartRateAutoWorkout()
    private var autoEndTimer: Timer?

    /// Seconds until the strap starts a workout, while it is counting down.
    func autoStartCountdown(now: Date = Date()) -> Int? {
        guard monitor.isConnected, monitor.hasLinkedStrap else { return nil }
        return auto.countdown(now: now, recording: isRecording, enabled: autoStartEnabled)
    }

    /// "Not now" on the countdown: no automatic workout until the strap has been off a while.
    func skipAutoStart() {
        auto.disarm()
    }

    private init() {
        let storedMax = UserDefaults.standard.integer(forKey: Self.maxKey)
        let storedAge = UserDefaults.standard.integer(forKey: Self.ageKey)
        age = storedAge > 0 ? storedAge : nil
        maxHeartRate = storedMax > 0 ? storedMax : HeartRateMax.fallback
        autoStartEnabled = UserDefaults.standard.object(forKey: Self.autoStartKey) as? Bool ?? true
        monitor.onReading = { [weak self] measurement, date in
            self?.record(measurement, at: date)
        }
    }

    var currentZone: HeartRateZone? {
        guard let bpm = monitor.liveBPM() else { return nil }
        return HeartRateZone.zone(bpm: bpm, maxHeartRate: maxHeartRate)
    }

    func setAge(_ newAge: Int) {
        age = newAge
        maxHeartRate = HeartRateMax.estimated(age: newAge)
        raisedMaxTo = nil
    }

    /// Starts recording. `from` backdates it, for an automatic start that keeps the readings
    /// of its countdown.
    func start(from: Date? = nil, automatically: Bool = false) {
        let begin = from ?? Date()
        stats = HeartRateStats()
        for sample in recent where sample.date >= begin {
            stats.add(sample, maxHeartRate: maxHeartRate)
        }
        startedAt = begin
        isRecording = true
        startedAutomatically = automatically
        auto.disarm()
        aboveMaxRun = 0
        startAutoEndTimer()
        HeartRateLiveActivity.shared.start(strapName: monitor.connectedName, startedAt: begin)
        if let bpm = monitor.liveBPM() {
            HeartRateLiveActivity.shared.update(bpm: bpm, zone: HeartRateZone.zone(bpm: bpm, maxHeartRate: maxHeartRate), force: true)
        }
    }

    /// Ends the recording and returns its summary, or nil if it never got a reading.
    /// `at` ends it earlier than now: an automatic end stops at the last reading.
    func finish(at end: Date? = nil) -> HeartRateWorkoutSummary? {
        guard isRecording, let startedAt else { return nil }
        stopRecording()
        let summary = HeartRateWorkoutSummary(start: startedAt, end: max(startedAt, end ?? Date()), stats: stats,
                                              maxHeartRate: maxHeartRate, strapName: monitor.connectedName ?? monitor.rememberedStrapName)
        self.startedAt = nil
        guard !summary.stats.samples.isEmpty else { return nil }
        lastSummary = summary
        // Kept in the workouts list straight away, so it is never lost.
        HeartRateWorkoutStore.shared.add(summary)
        return summary
    }

    func discard() {
        stopRecording()
        startedAt = nil
        stats = HeartRateStats()
    }

    private func stopRecording() {
        isRecording = false
        startedAutomatically = false
        auto.disarm()
        autoEndTimer?.invalidate()
        autoEndTimer = nil
        HeartRateLiveActivity.shared.end()
    }

    /// Ends a workout whose strap has been quiet for `autoEndAfter`, at its last reading.
    /// Runs on a timer while recording and whenever the app comes back to the front.
    func endIfStrapWentQuiet(now: Date = Date()) {
        guard let end = auto.quietEnd(now: now, recording: isRecording) else { return }
        if let summary = finish(at: end) {
            autoEndedSummary = summary
            HeartRateAutoStartNotice.workoutEnded()
        }
    }

    /// Back in the app during a workout: puts the lock screen card up if the workout started
    /// while the app was in the background (iOS only lets it start from the front).
    func appBecameActive() {
        endIfStrapWentQuiet()
        guard isRecording, let startedAt else { return }
        HeartRateLiveActivity.shared.startIfMissing(strapName: monitor.connectedName, startedAt: startedAt)
    }

    private func startAutoEndTimer() {
        autoEndTimer?.invalidate()
        autoEndTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.endIfStrapWentQuiet() }
        }
    }

    /// Counts steady contact; starts or ends a workout when `HeartRateAutoWorkout` says so.
    private func trackContact(at date: Date) {
        let decision = auto.contact(at: date, recording: isRecording,
                                    enabled: autoStartEnabled && monitor.hasLinkedStrap)
        if let end = decision.endAt {
            // The app slept through the quiet spell: end the old workout where it stopped.
            if let summary = finish(at: end) {
                autoEndedSummary = summary
                HeartRateAutoStartNotice.workoutEnded()
            }
            auto.arm()   // the strap was off long enough; finishing disarmed it
        }
        if let from = decision.startFrom {
            start(from: from, automatically: true)
            HeartRateAutoStartNotice.workoutStarted()
        }
    }

    private func record(_ measurement: HeartRateMeasurement, at date: Date) {
        guard measurement.sensorContact != false, measurement.bpm > 0 else {
            if isRecording { HeartRateLiveActivity.shared.update(bpm: nil, zone: nil) }
            return
        }
        raiseMaxIfNeeded(measurement.bpm)
        recent.append(HeartRateSample(date: date, bpm: measurement.bpm))
        if let first = recent.first, date.timeIntervalSince(first.date) > Self.recentWindow {
            recent.removeAll { date.timeIntervalSince($0.date) > Self.recentWindow }
        }
        let wasRecording = isRecording
        trackContact(at: date)
        // An automatic start already added this reading from `recent`.
        guard isRecording, wasRecording else { return }
        stats.add(HeartRateSample(date: date, bpm: measurement.bpm), maxHeartRate: maxHeartRate)
        HeartRateLiveActivity.shared.update(
            bpm: measurement.bpm,
            zone: HeartRateZone.zone(bpm: measurement.bpm, maxHeartRate: maxHeartRate)
        )
    }

    /// Like Myzone, the max moves up if you prove it is higher. Never down on its own.
    private func raiseMaxIfNeeded(_ bpm: Int) {
        guard bpm > maxHeartRate, HeartRateMax.plausibleRange.contains(bpm) else {
            aboveMaxRun = 0
            return
        }
        aboveMaxRun += 1
        if aboveMaxRun >= Self.raiseAfter {
            maxHeartRate = bpm
            raisedMaxTo = bpm
            aboveMaxRun = 0
        }
    }
}

// MARK: - Telling the person when the strap starts or ends a workout

/// A heads up when the strap starts or ends a workout while OnTrack is in the background.
/// In the app the workout pill shows it instead. Uses the notification permission the app
/// already asks for; nothing is shown if it was refused.
enum HeartRateAutoStartNotice {
    static func workoutStarted() {
        post(id: "hr_auto_start", title: "Workout started",
             body: "Your heart rate strap is on, so OnTrack is recording. Open it to see your zones or end the workout.")
    }

    static func workoutEnded() {
        post(id: "hr_auto_end", title: "Workout ended",
             body: "Your strap has been off for 10 minutes, so the workout stopped at your last reading. Open OnTrack to save it.")
    }

    private static func post(id: String, title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

// MARK: - Saving to Apple Health

enum HeartRateHealthWriter {
    enum SaveError: LocalizedError {
        case notAllowed
        case unavailable

        var errorDescription: String? {
            switch self {
            case .notAllowed:
                return "OnTrack isn't allowed to save workouts. Turn it on in Settings > Health > Data Access & Devices > OnTrack."
            case .unavailable:
                return "Apple Health isn't available on this device."
            }
        }
    }

    /// The workout types offered on the summary.
    static let activityTypes: [(type: HKWorkoutActivityType, name: String)] = [
        (.highIntensityIntervalTraining, "HIIT"),
        (.traditionalStrengthTraining, "Strength"),
        (.functionalStrengthTraining, "Functional"),
        (.mixedCardio, "Cardio"),
        (.cycling, "Cycling"),
        (.running, "Running"),
        (.other, "Other")
    ]

    private static let store = HKHealthStore()

    static func save(_ summary: HeartRateWorkoutSummary, as activity: HKWorkoutActivityType) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw SaveError.unavailable }
        let heartRateType = HKQuantityType(.heartRate)
        let workoutType = HKObjectType.workoutType()
        let energyType = HKQuantityType(.activeEnergyBurned)
        try await store.requestAuthorization(toShare: [workoutType, heartRateType, energyType], read: [])
        guard store.authorizationStatus(for: workoutType) == .sharingAuthorized else { throw SaveError.notAllowed }

        let maker = summary.strapName.flatMap(HeartRateMonitor.brand(forName:))
        let device = HKDevice(name: summary.strapName, manufacturer: maker, model: nil,
                              hardwareVersion: nil, firmwareVersion: nil, softwareVersion: nil,
                              localIdentifier: nil, udiDeviceIdentifier: nil)

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity
        configuration.locationType = activity == .running || activity == .cycling ? .unknown : .indoor

        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: device)
        try await builder.beginCollection(at: summary.start)

        let unit = HKUnit.count().unitDivided(by: .minute())
        let samples: [HKSample] = summary.stats.bucketed(every: 5).map { bucket in
            HKQuantitySample(type: heartRateType,
                             quantity: HKQuantity(unit: unit, doubleValue: bucket.bpm),
                             start: bucket.start, end: bucket.end,
                             device: device, metadata: nil)
        }
        if !samples.isEmpty { try await builder.addSamples(samples) }

        // Calories, a minute at a time, so the workout counts toward the Move ring.
        if store.authorizationStatus(for: energyType) == .sharingAuthorized,
           let body = HeartRateBodyStore.shared.body {
            let energy: [HKSample] = HeartRateCalories.buckets(samples: summary.stats.samples, body: body, every: 60).map {
                HKQuantitySample(type: energyType,
                                 quantity: HKQuantity(unit: .kilocalorie(), doubleValue: $0.kcal),
                                 start: $0.start, end: max($0.end, $0.start.addingTimeInterval(1)),
                                 device: device, metadata: nil)
            }
            if !energy.isEmpty { try await builder.addSamples(energy) }
        }

        if configuration.locationType == .indoor {
            try await builder.addMetadata([HKMetadataKeyIndoorWorkout: true])
        }

        try await builder.endCollection(at: summary.end)
        _ = try await builder.finishWorkout()
    }
}
