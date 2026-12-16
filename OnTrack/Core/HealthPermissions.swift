import Foundation
import HealthKit

/// Every Apple Health permission OnTrack uses, asked for together, once.
///
/// Features used to ask for their own types as they ran (sleep at launch, weight and birthday
/// for calories, workouts when saving), so a new build brought the Health sheet back each time
/// (Matt, 2026-12-16: "it brings this up every day"). Now all of them go through here: the
/// full list is asked in one sheet, and only when Health says something in it has never been
/// asked. Answered types (allowed or not) never bring the sheet back.
/// A new feature that needs another type adds it to these lists, and nowhere else.
enum HealthPermissions {
    private static let store = HKHealthStore()

    static let readTypes: Set<HKObjectType> = {
        var types = Set<HKObjectType>()
        for observed in HealthObservedTypes.all {
            if let sampleType = HealthSyncEngine.sampleType(for: observed.identifier) { types.insert(sampleType) }
        }
        types.formUnion([
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.bodyMass),
            HKQuantityType(.height),
            HKCharacteristicType(.biologicalSex),
            HKCharacteristicType(.dateOfBirth)
        ])
        return types
    }()

    static let shareTypes: Set<HKSampleType> = [
        HKObjectType.workoutType(),
        HKQuantityType(.heartRate),
        HKQuantityType(.activeEnergyBurned)
    ]

    /// Shows the Health sheet only if part of the list has never been asked. Safe to call
    /// as often as wanted: it is a no-op once everything has an answer.
    @MainActor static func askIfNeeded() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let status = try? await store.statusForAuthorizationRequest(toShare: shareTypes, read: readTypes)
        guard status == .shouldRequest else { return }
        // Two callers at launch must not show two sheets.
        guard !asking else { return }
        asking = true
        defer { asking = false }
        try? await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    @MainActor private static var asking = false
}
