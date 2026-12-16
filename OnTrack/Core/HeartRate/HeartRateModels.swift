import Foundation
import SwiftUI

// Pure heart rate maths: no Bluetooth, no Health. Kept apart so it can be unit tested.

/// One reading from a chest strap, decoded from the standard Bluetooth Heart Rate
/// Measurement characteristic (0x2A37). Myzone belts, Polar, Garmin and Wahoo straps
/// all send this same format.
nonisolated struct HeartRateMeasurement: Equatable {
    let bpm: Int
    /// nil when the strap does not report skin contact; false when it says it has none.
    let sensorContact: Bool?
    /// Beat-to-beat gaps in seconds, when the strap sends them.
    let rrIntervals: [Double]

    /// Decodes the raw bytes. Returns nil for anything too short to hold a heart rate.
    ///
    /// Byte 0 is a set of flags:
    /// - bit 0: heart rate is 16 bit (else 8 bit)
    /// - bit 1: skin contact detected, only meaningful when bit 2 is set
    /// - bit 2: skin contact is supported
    /// - bit 3: an energy expended field (16 bit) follows the heart rate
    /// - bit 4: one or more RR intervals (16 bit each, in 1/1024 s) follow
    static func parse(_ data: Data) -> HeartRateMeasurement? {
        let bytes = [UInt8](data)
        guard let flags = bytes.first else { return nil }
        var index = 1

        func uint16(at i: Int) -> Int? {
            guard i + 1 < bytes.count else { return nil }
            return Int(bytes[i]) | (Int(bytes[i + 1]) << 8)
        }

        let bpm: Int
        if flags & 0x01 != 0 {
            guard let value = uint16(at: index) else { return nil }
            bpm = value
            index += 2
        } else {
            guard index < bytes.count else { return nil }
            bpm = Int(bytes[index])
            index += 1
        }

        let contactSupported = flags & 0x04 != 0
        let contact: Bool? = contactSupported ? (flags & 0x02 != 0) : nil

        if flags & 0x08 != 0 { index += 2 }

        var rr: [Double] = []
        if flags & 0x10 != 0 {
            while let raw = uint16(at: index) {
                rr.append(Double(raw) / 1024)
                index += 2
            }
        }

        return HeartRateMeasurement(bpm: bpm, sensorContact: contact, rrIntervals: rr)
    }
}

/// The five training zones, as a share of your maximum heart rate.
nonisolated enum HeartRateZone: Int, CaseIterable, Identifiable, Codable {
    case rest = 0, warmUp, easy, steady, hard, max

    var id: Int { rawValue }

    /// The share of max heart rate where this zone starts.
    var lowerBound: Double {
        switch self {
        case .rest: return 0
        case .warmUp: return 0.50
        case .easy: return 0.60
        case .steady: return 0.70
        case .hard: return 0.80
        case .max: return 0.90
        }
    }

    var name: String {
        switch self {
        case .rest: return "Resting"
        case .warmUp: return "Warm up"
        case .easy: return "Easy"
        case .steady: return "Steady"
        case .hard: return "Hard"
        case .max: return "Max"
        }
    }

    /// Zone number as shown to the user: Max is Zone 1, Warm up is Zone 5 (Matt, 2026-12-14).
    /// Display only; `rawValue` keeps rest = 0 to max = 5 because it is saved in workouts
    /// and sent to the Live Activity.
    var number: Int? { self == .rest ? nil : HeartRateZone.max.rawValue + 1 - rawValue }

    /// "Zone 3" style label; resting has none.
    var shortLabel: String { number.map { "Zone \($0)" } ?? "Rest" }

    var percentRange: String {
        switch self {
        case .rest: return "under 50%"
        case .max: return "90% and up"
        default: return "\(Int(lowerBound * 100))–\(Int(lowerBound * 100) + 9)%"
        }
    }

    /// Data colours: they carry the zone's meaning, so they are not Aurora tokens.
    /// Used on the ring, the zone bars and small dots only, never as a page surface.
    var color: Color {
        switch self {
        case .rest: return Color.white.opacity(0.45)
        // Zone 5 to Zone 1: blue, green, yellow, orange, red (the Detailed Breakdown mock up, Matt 2026-12-16).
        case .warmUp: return Color(red: 0.16, green: 0.55, blue: 1.0)
        case .easy: return Color(red: 0.20, green: 0.80, blue: 0.36)
        case .steady: return Color(red: 1.0, green: 0.84, blue: 0.10)
        case .hard: return Color(red: 1.0, green: 0.55, blue: 0.12)
        case .max: return Color(red: 1.0, green: 0.23, blue: 0.23)
        }
    }

    static func zone(bpm: Int, maxHeartRate: Int) -> HeartRateZone {
        guard maxHeartRate > 0 else { return .rest }
        let share = Double(bpm) / Double(maxHeartRate)
        return allCases.last { share >= $0.lowerBound } ?? .rest
    }

    /// Lowest bpm in this zone for a given max.
    func lowerBPM(maxHeartRate: Int) -> Int {
        Int((lowerBound * Double(maxHeartRate)).rounded(.up))
    }
}

/// Where the max heart rate comes from and how it changes.
nonisolated enum HeartRateMax {
    /// Tanaka formula, closer for adults than 220 minus age.
    static func estimated(age: Int) -> Int {
        Int((208 - 0.7 * Double(age)).rounded())
    }

    static let fallback = 190
    static let plausibleRange = 120...230
}

/// One timed reading kept by a workout.
nonisolated struct HeartRateSample: Codable, Equatable {
    let date: Date
    let bpm: Int
}

/// Running totals for a workout. Each reading's time is credited to the zone of the
/// reading before it, and a gap longer than `maxGap` (strap dropped out) is not counted.
nonisolated struct HeartRateStats: Equatable {
    static let maxGap: TimeInterval = 5

    private(set) var samples: [HeartRateSample] = []
    private(set) var secondsInZone: [HeartRateZone: TimeInterval] = [:]
    private(set) var peak: Int = 0
    private var weightedSum: Double = 0
    private var weightedSeconds: Double = 0

    var average: Int? {
        if weightedSeconds > 0 { return Int((weightedSum / weightedSeconds).rounded()) }
        guard !samples.isEmpty else { return nil }
        return Int((Double(samples.map(\.bpm).reduce(0, +)) / Double(samples.count)).rounded())
    }

    var low: Int? { samples.map(\.bpm).min() }

    mutating func add(_ sample: HeartRateSample, maxHeartRate: Int) {
        if let last = samples.last {
            let gap = sample.date.timeIntervalSince(last.date)
            if gap > 0 && gap <= Self.maxGap {
                let zone = HeartRateZone.zone(bpm: last.bpm, maxHeartRate: maxHeartRate)
                secondsInZone[zone, default: 0] += gap
                weightedSum += Double(last.bpm) * gap
                weightedSeconds += gap
            }
        }
        samples.append(sample)
        peak = max(peak, sample.bpm)
    }

    /// Readings averaged into buckets, for saving to Health without thousands of samples.
    func bucketed(every seconds: TimeInterval) -> [(start: Date, end: Date, bpm: Double)] {
        guard let first = samples.first else { return [] }
        let groups = Dictionary(grouping: samples) {
            Int($0.date.timeIntervalSince(first.date) / seconds)
        }
        return groups.keys.sorted().compactMap { key in
            guard let group = groups[key], !group.isEmpty else { return nil }
            let start = group.map(\.date).min()!
            let end = max(group.map(\.date).max()!, start.addingTimeInterval(1))
            let bpm = Double(group.map(\.bpm).reduce(0, +)) / Double(group.count)
            return (start, end, bpm)
        }
    }
}

/// One minute of a workout, for the coloured minute-by-minute bars.
nonisolated struct HeartRateMinuteBar: Identifiable, Equatable {
    /// 0 for the first minute.
    let minute: Int
    /// The minute's average, nil when the strap sent nothing in it.
    let bpm: Int?
    let maxHeartRate: Int

    var id: Int { minute }
    var share: Double { bpm.map { Double($0) / Double(max(1, maxHeartRate)) } ?? 0 }
    var zone: HeartRateZone? { bpm.map { HeartRateZone.zone(bpm: $0, maxHeartRate: maxHeartRate) } }
}

extension HeartRateStats {
    /// Average share of max over the workout, as a whole percent ("Effort").
    func effort(maxHeartRate: Int) -> Int? {
        guard let average, maxHeartRate > 0 else { return nil }
        return Int((Double(average) / Double(maxHeartRate) * 100).rounded())
    }

    /// One bar per minute from `start` to `end`, the last one being the minute in progress.
    /// Each bar is the plain average of that minute's readings.
    func minuteBars(from start: Date, to end: Date, maxHeartRate: Int) -> [HeartRateMinuteBar] {
        let count = max(1, Int(end.timeIntervalSince(start) / 60) + 1)
        var sums = [Int](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)
        for sample in samples {
            let index = Int(sample.date.timeIntervalSince(start) / 60)
            guard index >= 0, index < count else { continue }
            sums[index] += sample.bpm
            counts[index] += 1
        }
        return (0..<count).map { i in
            let bpm = counts[i] > 0 ? Int((Double(sums[i]) / Double(counts[i])).rounded()) : nil
            return HeartRateMinuteBar(minute: i, bpm: bpm, maxHeartRate: maxHeartRate)
        }
    }
}

/// Decides when a worn strap starts a workout on its own and when a quiet one ends it.
/// Pure timing, no side effects, so it can be tested; `HeartRateSession` acts on what it says.
///
/// - 20 s of steady skin contact starts a workout, backdated to the first of those readings.
/// - 10 min with no contact reading ends a running workout at its last reading.
/// - After any workout ends (or "Not now"), the strap must be off 2 min before it can start
///   another by itself, so the cool down after pressing End doesn't start a new one.
nonisolated struct HeartRateAutoWorkout: Equatable {
    static let startAfter: TimeInterval = 20
    static let endAfter: TimeInterval = 10 * 60
    static let rearmAfter: TimeInterval = 2 * 60
    /// A pause in contact readings longer than this restarts the countdown.
    static let contactGap: TimeInterval = 10

    struct Decision: Equatable {
        /// End the running workout here (its last reading before a long quiet spell).
        var endAt: Date?
        /// Start a workout from here.
        var startFrom: Date?
    }

    private(set) var contactSince: Date?
    private(set) var lastContactAt: Date?
    private(set) var armed = true

    /// A reading with skin contact arrived.
    mutating func contact(at date: Date, recording: Bool, enabled: Bool) -> Decision {
        var decision = Decision()
        var recording = recording
        if let last = lastContactAt {
            let gap = date.timeIntervalSince(last)
            if recording && gap >= Self.endAfter {
                decision.endAt = last
                recording = false
            }
            if gap >= Self.rearmAfter { armed = true }
            if gap > Self.contactGap { contactSince = nil }
        }
        if contactSince == nil { contactSince = date }
        lastContactAt = date
        if enabled, armed, !recording, let since = contactSince, date.timeIntervalSince(since) >= Self.startAfter {
            decision.startFrom = since
        }
        return decision
    }

    /// Where a running workout should end if the strap has been quiet too long, else nil.
    func quietEnd(now: Date, recording: Bool) -> Date? {
        guard recording, let lastContactAt, now.timeIntervalSince(lastContactAt) >= Self.endAfter else { return nil }
        return lastContactAt
    }

    /// Whole seconds left before a workout starts, while counting down.
    func countdown(now: Date, recording: Bool, enabled: Bool) -> Int? {
        guard enabled, armed, !recording, let contactSince, let lastContactAt,
              now.timeIntervalSince(lastContactAt) <= Self.contactGap else { return nil }
        let left = Self.startAfter - now.timeIntervalSince(contactSince)
        return left > 0 ? Int(left.rounded(.up)) : nil
    }

    mutating func disarm() { armed = false }
    mutating func arm() { armed = true }
}
