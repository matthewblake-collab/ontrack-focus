import Foundation
import HealthKit
import Observation

// Calories from heart rate. A strap only sends heart rate; Myzone, Polar and Garmin all work
// calories out in their own apps from heart rate, age, weight and sex. OnTrack does the same
// with the Keytel et al. (2005) equations, the standard published ones for this.

nonisolated enum BodySex: String, CaseIterable, Codable {
    case male, female, unspecified

    var label: String {
        switch self {
        case .male: return "Male"
        case .female: return "Female"
        case .unspecified: return "Not set"
        }
    }
}

/// What the calorie maths needs to know about the person.
nonisolated struct HeartRateBody: Equatable {
    var weightKg: Double
    var age: Int
    var sex: BodySex
}

nonisolated enum HeartRateCalories {
    /// Kilocalories burned per minute at this heart rate (Keytel 2005, kJ/min ÷ 4.184).
    /// With sex not set, the average of the two equations. Never below zero.
    static func perMinute(bpm: Double, body: HeartRateBody) -> Double {
        let w = body.weightKg, a = Double(body.age)
        let male = (-55.0969 + 0.6309 * bpm + 0.1988 * w + 0.2017 * a) / 4.184
        let female = (-20.4022 + 0.4472 * bpm - 0.1263 * w + 0.074 * a) / 4.184
        let value: Double
        switch body.sex {
        case .male: value = male
        case .female: value = female
        case .unspecified: value = (male + female) / 2
        }
        return max(0, value)
    }

    /// Total for a workout. Each reading's time goes at the rate of the reading before it,
    /// and a gap longer than `HeartRateStats.maxGap` (strap dropped out) counts for nothing,
    /// the same rule the zone times use.
    static func total(samples: [HeartRateSample], body: HeartRateBody) -> Double {
        var kcal = 0.0
        for (previous, sample) in zip(samples, samples.dropFirst()) {
            let gap = sample.date.timeIntervalSince(previous.date)
            guard gap > 0, gap <= HeartRateStats.maxGap else { continue }
            kcal += perMinute(bpm: Double(previous.bpm), body: body) * gap / 60
        }
        return kcal
    }

    /// Energy per bucket, for saving to Apple Health alongside the heart rate.
    static func buckets(samples: [HeartRateSample], body: HeartRateBody,
                        every seconds: TimeInterval) -> [(start: Date, end: Date, kcal: Double)] {
        guard let first = samples.first else { return [] }
        var result: [Int: (start: Date, end: Date, kcal: Double)] = [:]
        for (previous, sample) in zip(samples, samples.dropFirst()) {
            let gap = sample.date.timeIntervalSince(previous.date)
            guard gap > 0, gap <= HeartRateStats.maxGap else { continue }
            let key = Int(previous.date.timeIntervalSince(first.date) / seconds)
            let kcal = perMinute(bpm: Double(previous.bpm), body: body) * gap / 60
            if let existing = result[key] {
                result[key] = (existing.start, sample.date, existing.kcal + kcal)
            } else {
                result[key] = (previous.date, sample.date, kcal)
            }
        }
        return result.keys.sorted().compactMap { result[$0] }.filter { $0.kcal > 0 }
    }
}

/// The person's weight and sex for calories, kept on the phone. Filled from Apple Health
/// when it has them, unless the person set them by hand in heart rate settings.
@Observable
final class HeartRateBodyStore {
    static let shared = HeartRateBodyStore()

    var weightKg: Double? {
        didSet { UserDefaults.standard.set(weightKg ?? 0, forKey: Self.weightKey) }
    }
    var sex: BodySex {
        didSet { UserDefaults.standard.set(sex.rawValue, forKey: Self.sexKey) }
    }

    private static let weightKey = "hr_body_weight_kg"
    private static let sexKey = "hr_body_sex"
    private static let manualKey = "hr_body_set_by_hand"
    private let healthStore = HKHealthStore()

    private init() {
        let weight = UserDefaults.standard.double(forKey: Self.weightKey)
        weightKg = weight > 0 ? weight : nil
        sex = BodySex(rawValue: UserDefaults.standard.string(forKey: Self.sexKey) ?? "") ?? .unspecified
    }

    /// Everything calories need, or nil while the weight is unknown. Age comes from heart
    /// rate settings (it also sets the zones).
    var body: HeartRateBody? {
        guard let weightKg else { return nil }
        return HeartRateBody(weightKg: weightKg, age: HeartRateSession.shared.age ?? 40, sex: sex)
    }

    /// Kilocalories for a list of readings, or nil while the weight is unknown.
    func calories(_ samples: [HeartRateSample]) -> Int? {
        guard let body else { return nil }
        return Int(HeartRateCalories.total(samples: samples, body: body).rounded())
    }

    /// The person typed a value in settings: Health no longer overwrites it.
    func markSetByHand() { UserDefaults.standard.set(true, forKey: Self.manualKey) }

    /// Reads the latest weight, sex and birthday from Apple Health (asks once for access).
    func refreshFromHealth() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let massType = HKQuantityType(.bodyMass)
        let sexType = HKCharacteristicType(.biologicalSex)
        let birthType = HKCharacteristicType(.dateOfBirth)
        do {
            try await healthStore.requestAuthorization(toShare: [], read: [massType, sexType, birthType])
        } catch { return }

        let byHand = UserDefaults.standard.bool(forKey: Self.manualKey)

        if !byHand, let healthSex = try? healthStore.biologicalSex().biologicalSex {
            switch healthSex {
            case .male: sex = .male
            case .female: sex = .female
            default: break
            }
        }
        if HeartRateSession.shared.age == nil,
           let birth = try? healthStore.dateOfBirthComponents(),
           let date = Calendar.current.date(from: birth),
           let years = Calendar.current.dateComponents([.year], from: date, to: Date()).year,
           (12...90).contains(years) {
            // Age only: the max stays as set (it may have been entered by hand).
            HeartRateSession.shared.age = years
        }
        if !byHand || weightKg == nil, let kg = await latestWeight(massType) {
            weightKg = (kg * 10).rounded() / 10
        }
    }

    private func latestWeight(_ type: HKQuantityType) async -> Double? {
        await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                let kg = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: .gramUnit(with: .kilo))
                continuation.resume(returning: kg)
            }
            healthStore.execute(query)
        }
    }
}
