//
//  HealthSyncPolicy.swift
//  OnTrack
//
//  Pure rules for the Apple Health → Supabase sync. Deliberately free of
//  HealthKit, Supabase and UIKit so every rule below is unit-testable without
//  a device: day bucketing, the retry gate, backoff, error classification and
//  the status text the UI shows.
//
//  Two behaviours here are load-bearing and must not be softened:
//
//  1. The auto-sync gate keys on the last SUCCESSFUL upload, never on the last
//     attempt. Stamping the day before the upload ran meant a single failure
//     cost the whole day silently.
//  2. A missing measurement is dropped, never written as 0. A measured 0 is
//     real data and is kept. Conflating the two makes a gap indistinguishable
//     from a genuinely idle day downstream.
//

import Foundation

// MARK: - Australia/Brisbane day semantics

/// Every `recorded_at` bucket OnTrack writes is midnight in Australia/Brisbane
/// (UTC+10, no DST), stored as a `timestamptz`. Readers must convert with this
/// zone — UTC date truncation shifts every bucket back a day after 14:00Z.
nonisolated enum HealthDay {
    static let timeZoneIdentifier = "Australia/Brisbane"

    static var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? TimeZone(secondsFromGMT: 10 * 3600)!
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func startOfDay(for date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    static func date(byAddingDays days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// The day a sleep sample counts towards: the day you woke up. Anything ending after 6pm
    /// belongs to the next day, so the part of a night before midnight stays with that night
    /// instead of being split off into the day before. A daytime nap stays on its own day.
    static let sleepDayCutoverHour = 18

    static func sleepDay(forSampleEnding end: Date) -> Date {
        startOfDay(for: end.addingTimeInterval(TimeInterval((24 - sleepDayCutoverHour) * 3600)))
    }

    /// The nights a calendar window touches, and the sample range that holds all of them.
    /// A night keyed `D` runs from 6pm the day before to 6pm on `D`, so a window that starts
    /// at midnight must reach back 6 hours, or the first night is cut in half and the
    /// half overwrites the full figure already stored.
    static func sleepNights(coveringFrom from: Date, to: Date) -> (first: Date, last: Date, queryStart: Date, queryEnd: Date) {
        let first = sleepDay(forSampleEnding: from)
        let last = sleepDay(forSampleEnding: max(from, to.addingTimeInterval(-1)))
        let back = TimeInterval((24 - sleepDayCutoverHour) * 3600)
        let queryStart = first.addingTimeInterval(-back)
        let queryEnd = last.addingTimeInterval(TimeInterval(sleepDayCutoverHour * 3600))
        return (first, last, queryStart, queryEnd)
    }

    /// `yyyy-MM-dd` in Brisbane. Used for the sync gate and for day labels.
    static func dayString(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}

// MARK: - Errors

nonisolated enum HealthSyncError: Error, Equatable {
    /// HealthKit is not available on this hardware.
    case healthDataUnavailable
    /// No Supabase session, so there is no `user_id` to write under.
    case notSignedIn
    /// The PostgREST upsert itself failed. `description` is a sanitised summary —
    /// it never carries health values.
    case upload(description: String)

    var userFacingMessage: String {
        switch self {
        case .healthDataUnavailable: return "Health data isn't available on this device"
        case .notSignedIn: return "Not signed in"
        case .upload(let description): return description
        }
    }
}

// MARK: - Policy

nonisolated enum HealthSyncFailureKind: Equatable {
    case transient
    case permanent
}

nonisolated enum HealthSyncPolicy {
    static let maxAttempts = 3
    static let baseDelay: TimeInterval = 1.0
    static let maxDelay: TimeInterval = 8.0
    static let historicalLookbackDays = 365
    static let rollingLookbackDays = 30
    static let uploadBatchSize = 500

    /// The first successful sync from a build carrying the historical gate
    /// reaches one year into HealthKit. Later refreshes remain deliberately
    /// small so routine background delivery does not repeatedly scan history.
    static func lookbackDays(historicalBackfillCompleted: Bool) -> Int {
        historicalBackfillCompleted ? rollingLookbackDays : historicalLookbackDays
    }

    /// Bounded ranges keep the one-time historical upsert comfortably below
    /// normal request-size limits while preserving idempotent conflict keys.
    static func uploadRanges(rowCount: Int) -> [Range<Int>] {
        guard rowCount > 0 else { return [] }
        return stride(from: 0, to: rowCount, by: uploadBatchSize).map { start in
            start..<min(start + uploadBatchSize, rowCount)
        }
    }

    /// Every numeric daily rollup the existing unconstrained `metric_type`
    /// column can carry without a schema change. Full-fidelity samples, routes,
    /// ECG waveforms and sleep intervals deliberately remain out of this list.
    static var knownMetricTypes: [String] {
        HealthDailyMetrics.all.map(\.metricType) + [
            "sleep_deep_minutes",
            "sleep_rem_minutes",
            "sleep_total_minutes"
        ]
    }

    /// 1s, 2s, 4s, … capped at `maxDelay`.
    static func backoffDelay(forAttempt attempt: Int) -> TimeInterval {
        let clamped = max(1, attempt)
        let delay = baseDelay * pow(2, Double(clamped - 1))
        return min(delay, maxDelay)
    }

    /// A measured value is included; a missing one is dropped. Never zero-filled.
    static func shouldInclude(measured value: Double?) -> Bool {
        guard let value else { return false }
        return value.isFinite
    }

    static func classify(_ error: Error) -> HealthSyncFailureKind {
        if let syncError = error as? HealthSyncError {
            switch syncError {
            case .healthDataUnavailable, .notSignedIn:
                return .permanent
            case .upload:
                // An upload failure with no better signal is worth one more try.
                return .transient
            }
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut,
                 .networkConnectionLost,
                 .notConnectedToInternet,
                 .cannotConnectToHost,
                 .cannotFindHost,
                 .dnsLookupFailed,
                 .resourceUnavailable,
                 .internationalRoamingOff:
                return .transient
            case .userAuthenticationRequired,
                 .noPermissionsToReadFile,
                 .badURL,
                 .unsupportedURL:
                return .permanent
            default:
                return .transient
            }
        }

        return .transient
    }
}

// MARK: - Observed types and delivery frequency

/// How eagerly iOS is asked to wake the app for a given type.
///
/// This mirrors `HKUpdateFrequency` without importing HealthKit, so the plan
/// itself stays unit-testable.
nonisolated enum HealthDeliveryFrequency: String, Equatable, CaseIterable {
    case immediate
    case hourly
}

nonisolated enum HealthDailyAggregation: String, Equatable {
    case cumulativeSum
    case discreteAverage
}

/// HealthKit identifiers and stable Supabase vocabulary for the approved
/// no-SQL daily-summary expansion. HealthKit units stay in HealthKitManager so
/// this contract remains testable without importing the framework.
nonisolated struct HealthDailyMetric: Equatable {
    let identifier: String
    let metricType: String
    let aggregation: HealthDailyAggregation
}

nonisolated enum HealthDailyMetrics {
    static let all: [HealthDailyMetric] = [
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierHeartRate", metricType: "heart_rate", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierRestingHeartRate", metricType: "resting_hr", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierHeartRateVariabilitySDNN", metricType: "hrv", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierHeartRateRecoveryOneMinute", metricType: "heart_rate_recovery_one_minute", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierOxygenSaturation", metricType: "oxygen_saturation", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierAppleSleepingWristTemperature", metricType: "sleeping_wrist_temperature", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierRespiratoryRate", metricType: "respiratory_rate", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierVO2Max", metricType: "vo2_max", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierStepCount", metricType: "steps", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierActiveEnergyBurned", metricType: "active_calories", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierBasalEnergyBurned", metricType: "basal_calories", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierAppleExerciseTime", metricType: "exercise_minutes", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierAppleStandTime", metricType: "stand_minutes", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierDistanceWalkingRunning", metricType: "walk_run_distance_km", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierDistanceCycling", metricType: "cycling_distance_km", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierDistanceSwimming", metricType: "swimming_distance_m", aggregation: .cumulativeSum),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierBodyMass", metricType: "body_mass_kg", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierBodyFatPercentage", metricType: "body_fat_percentage", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierLeanBodyMass", metricType: "lean_body_mass_kg", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierHeight", metricType: "height_cm", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierWalkingSpeed", metricType: "walking_speed_m_s", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierWalkingAsymmetryPercentage", metricType: "walking_asymmetry_percentage", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierAppleWalkingSteadiness", metricType: "walking_steadiness_percentage", aggregation: .discreteAverage),
        HealthDailyMetric(identifier: "HKQuantityTypeIdentifierSixMinuteWalkTestDistance", metricType: "six_minute_walk_distance_m", aggregation: .discreteAverage)
    ]

    static func metricType(for identifier: String) -> String? {
        all.first { $0.identifier == identifier }?.metricType
    }

    static func definition(for identifier: String) -> HealthDailyMetric? {
        all.first { $0.identifier == identifier }
    }
}

/// One HealthKit type the sync observes, and what it feeds.
nonisolated struct HealthObservedType: Equatable {
    /// The `HKObjectType` identifier string, e.g. `HKQuantityTypeIdentifierStepCount`.
    let identifier: String
    /// `metric_type` values this observation can produce, or [] for workouts.
    let metricTypes: [String]
    let frequency: HealthDeliveryFrequency
}

nonisolated enum HealthObservedTypes {
    /// Workouts and sleep are asked for immediately — they are discrete, low
    /// volume, and the whole point of event-driven sync is that a finished
    /// workout lands without opening the app.
    ///
    /// Numeric quantity types are asked for hourly. iOS coalesces
    /// high-frequency quantity samples regardless of what is requested, so
    /// `.immediate` on steps would be a promise the OS does not keep.
    static let all: [HealthObservedType] = [
        HealthObservedType(identifier: "HKWorkoutTypeIdentifier",
                           metricTypes: [],
                           frequency: .immediate),
        HealthObservedType(identifier: "HKCategoryTypeIdentifierSleepAnalysis",
                           metricTypes: ["sleep_deep_minutes", "sleep_rem_minutes", "sleep_total_minutes"],
                           frequency: .immediate)
    ] + HealthDailyMetrics.all.map {
        HealthObservedType(identifier: $0.identifier,
                           metricTypes: [$0.metricType],
                           frequency: .hourly)
    }

    static var identifiers: [String] { all.map(\.identifier) }

    static func frequency(for identifier: String) -> HealthDeliveryFrequency? {
        all.first { $0.identifier == identifier }?.frequency
    }
}

// MARK: - Debounce

nonisolated enum HealthSyncDebounce {
    /// Several observers commonly fire together — finishing a workout writes
    /// the workout, active energy and heart-rate summaries at once. Collapsing
    /// that burst into one upload avoids three round trips and three partial
    /// batches.
    static let window: TimeInterval = 2.0

    /// Never hold a batch longer than this, however busy the burst is.
    static let maxHold: TimeInterval = 10.0

    /// Given when the current batch first became pending, how long may the
    /// next fire extend the wait?
    static func delay(firstPendingAt: Date?, now: Date, window: TimeInterval = window, maxHold: TimeInterval = maxHold) -> TimeInterval {
        guard let firstPendingAt else { return window }
        let heldFor = now.timeIntervalSince(firstPendingAt)
        let remaining = maxHold - heldFor
        if remaining <= 0 { return 0 }
        return min(window, remaining)
    }
}

// MARK: - Gate

nonisolated enum HealthSyncGate {
    /// Automatic sync runs once per Brisbane day, and only once it has actually
    /// succeeded. A failure or a no-data result leaves the gate open.
    static func shouldAutoSync(lastSuccessDay: String?, today: String) -> Bool {
        guard let lastSuccessDay else { return true }
        return lastSuccessDay != today
    }
}

// MARK: - Retry

nonisolated enum HealthSyncRetry {
    typealias Sleeper = @Sendable (TimeInterval) async throws -> Void

    static let liveSleeper: Sleeper = { seconds in
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Runs `operation`, retrying only transient failures with exponential
    /// backoff. Permanent failures are rethrown immediately.
    static func run<T>(
        maxAttempts: Int = HealthSyncPolicy.maxAttempts,
        sleep: @escaping Sleeper = liveSleeper,
        operation: (Int) async throws -> T
    ) async throws -> T {
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await operation(attempt)
            } catch {
                let isLastAttempt = attempt >= maxAttempts
                if HealthSyncPolicy.classify(error) == .permanent || isLastAttempt {
                    throw error
                }
                try await sleep(HealthSyncPolicy.backoffDelay(forAttempt: attempt))
            }
        }
    }
}

// MARK: - Report

/// Counts only — never values. Safe to log and safe to show on screen.
nonisolated struct HealthSyncReport: Equatable {
    let countsByMetricType: [String: Int]

    var rowCount: Int { countsByMetricType.values.reduce(0, +) }
    var metricTypeCount: Int { countsByMetricType.count }
    var isEmpty: Bool { rowCount == 0 }
}

nonisolated enum HealthSyncOutcome: Equatable {
    case uploaded(HealthSyncReport)
    /// HealthKit returned nothing for the whole window. Not a failure, but not a
    /// success either — the gate stays open so it retries.
    case noData
}

// MARK: - Status

nonisolated enum HealthSyncStatus: Equatable {
    case idle
    case syncing
    case succeeded(at: Date, report: HealthSyncReport)
    case noData(at: Date)
    case failed(message: String, willRetry: Bool, at: Date)

    var isBusy: Bool {
        if case .syncing = self { return true }
        return false
    }

    /// Honest one-liner for the card. Never contains a health value.
    var label: String {
        switch self {
        case .idle:
            return "Not synced yet"
        case .syncing:
            return "Syncing…"
        case .succeeded(let at, let report):
            let metricWord = report.metricTypeCount == 1 ? "metric" : "metrics"
            return "Synced \(report.rowCount) rows across \(report.metricTypeCount) \(metricWord) · \(Self.timeFormatter.string(from: at))"
        case .noData:
            return "No Health data found to sync — check Health permissions for OnTrack"
        case .failed(let message, let willRetry, _):
            return willRetry ? "Sync failed: \(message) — will retry" : "Sync failed: \(message)"
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = HealthDay.timeZone
        formatter.dateFormat = "d MMM, h:mm a"
        return formatter
    }()
}
