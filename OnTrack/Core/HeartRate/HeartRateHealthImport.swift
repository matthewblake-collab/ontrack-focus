import Foundation
import HealthKit

/// Brings workouts that are already in Apple Health into the workouts list: ones saved
/// before the list existed, and ones from the Watch or another app (Myzone, Polar) that
/// wrote heart rate. Read only: nothing is written to Health and nothing goes to the server.
/// Uses the workout and heart rate read access the app already asks for.
enum HeartRateHealthImport {
    /// How far back to look.
    static let lookBackDays = 60
    /// Shorter than this, or with fewer readings, is not worth a card.
    static let minimumDuration: TimeInterval = 5 * 60
    static let minimumReadings = 10

    private static let store = HKHealthStore()

    /// Workouts in Health from the last `lookBackDays`, with their heart rate, that the
    /// list does not have yet. `known` are workouts already in the list.
    static func newWorkouts(known: [StoredHeartRateWorkout], skipping skipped: Set<UUID>,
                            maxHeartRate: Int) async -> [StoredHeartRateWorkout] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        let since = Calendar.current.date(byAdding: .day, value: -lookBackDays, to: Date()) ?? Date()
        let workouts = await fetchWorkouts(since: since)

        var found: [StoredHeartRateWorkout] = []
        for workout in workouts {
            guard workout.duration >= minimumDuration,
                  !skipped.contains(workout.uuid),
                  !isAlreadyListed(start: workout.startDate, end: workout.endDate, id: workout.uuid, in: known + found)
            else { continue }
            let readings = await fetchHeartRate(from: workout.startDate, to: workout.endDate)
            guard readings.count >= minimumReadings else { continue }
            var stored = StoredHeartRateWorkout(id: workout.uuid, start: workout.startDate, end: workout.endDate,
                                                maxHeartRate: maxHeartRate,
                                                strapName: workout.sourceRevision.source.name,
                                                samples: filled(readings))
            stored.savedToHealthAt = workout.endDate
            stored.activityName = name(for: workout.workoutActivityType)
            found.append(stored)
        }
        return found
    }

    /// The same workout already in the list: same id, or one recorded here and then saved
    /// to Health (its Health copy has a new id but the same times, give or take a few minutes).
    nonisolated static func isAlreadyListed(start: Date, end: Date, id: UUID, in list: [StoredHeartRateWorkout]) -> Bool {
        list.contains { other in
            if other.id == id { return true }
            let overlap = min(end, other.end).timeIntervalSince(max(start, other.start))
            let shorter = min(end.timeIntervalSince(start), other.end.timeIntervalSince(other.start))
            return abs(other.start.timeIntervalSince(start)) < 3 * 60 || (shorter > 0 && overlap > shorter / 2)
        }
    }

    /// Health keeps a reading every few seconds (or less often). The zone timer only
    /// counts gaps of up to 5 s, so each reading is held in 5 s steps until the next one,
    /// across gaps of up to a minute. Longer gaps stay gaps (the strap was off).
    nonisolated static func filled(_ readings: [HeartRateSample]) -> [HeartRateSample] {
        let sorted = readings.sorted { $0.date < $1.date }
        var out: [HeartRateSample] = []
        for (index, reading) in sorted.enumerated() {
            out.append(reading)
            guard index + 1 < sorted.count else { break }
            let next = sorted[index + 1].date
            let gap = next.timeIntervalSince(reading.date)
            guard gap > 5, gap <= 60 else { continue }
            var t = reading.date.addingTimeInterval(5)
            while t < next {
                out.append(HeartRateSample(date: t, bpm: reading.bpm))
                t = t.addingTimeInterval(5)
            }
        }
        return out
    }

    static func name(for type: HKWorkoutActivityType) -> String {
        if let known = HeartRateHealthWriter.activityTypes.first(where: { $0.type == type }), type != .other {
            return known.name
        }
        switch type {
        case .walking: return "Walk"
        case .hiking: return "Hike"
        case .swimming: return "Swim"
        case .rowing: return "Rowing"
        case .boxing: return "Boxing"
        case .yoga: return "Yoga"
        case .pilates: return "Pilates"
        case .crossTraining: return "Cross training"
        case .elliptical: return "Elliptical"
        case .coreTraining: return "Core"
        case .soccer, .australianFootball, .rugby: return "Football"
        case .tennis: return "Tennis"
        case .golf: return "Golf"
        default: return "Workout"
        }
    }

    private static func fetchWorkouts(since: Date) async -> [HKWorkout] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: since, end: Date()))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 100
        )
        return (try? await descriptor.result(for: store)) ?? []
    }

    private static func fetchHeartRate(from start: Date, to end: Date) async -> [HeartRateSample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate),
                                         predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let unit = HKUnit.count().unitDivided(by: .minute())
        let samples = (try? await descriptor.result(for: store)) ?? []
        return samples.map {
            HeartRateSample(date: $0.startDate, bpm: Int($0.quantity.doubleValue(for: unit).rounded()))
        }
    }
}
