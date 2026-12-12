import Foundation
import Observation

/// One finished workout as kept on the phone: every reading, so the summary, the minute bars
/// and the zones can be drawn again exactly. Readings are stored as two plain number lists
/// (tenths of a second from the start, and bpm) to keep an hour near 30 KB.
nonisolated struct StoredHeartRateWorkout: Codable, Identifiable, Equatable {
    let id: UUID
    let start: Date
    let end: Date
    let maxHeartRate: Int
    let strapName: String?
    /// Set once it is saved to Apple Health, with the kind picked ("HIIT", "Strength").
    var savedToHealthAt: Date?
    var activityName: String?
    let offsets: [Int]
    let bpms: [Int]

    init(id: UUID, start: Date, end: Date, maxHeartRate: Int, strapName: String?, samples: [HeartRateSample]) {
        self.id = id
        self.start = start
        self.end = end
        self.maxHeartRate = maxHeartRate
        self.strapName = strapName
        self.offsets = samples.map { Int((($0.date.timeIntervalSince(start)) * 10).rounded()) }
        self.bpms = samples.map(\.bpm)
    }

    var samples: [HeartRateSample] {
        zip(offsets, bpms).map { HeartRateSample(date: start.addingTimeInterval(Double($0) / 10), bpm: $1) }
    }

    var stats: HeartRateStats {
        var stats = HeartRateStats()
        for sample in samples { stats.add(sample, maxHeartRate: maxHeartRate) }
        return stats
    }
}

/// Every finished workout, newest first: the workouts list on the Wellbeing tab.
///
/// Kept on this phone only, one small file per workout in Application Support, so a
/// workout is never lost whether or not it goes to Apple Health. Nothing goes to the server.
/// Files use the default protection (readable after first unlock), so a workout that ends
/// on its own with the phone locked can still be written.
@Observable
final class HeartRateWorkoutStore {
    static let shared = HeartRateWorkoutStore()

    private(set) var workouts: [StoredHeartRateWorkout] = []
    private(set) var hasLoaded = false
    /// Built once per workout: stats from a few thousand readings each.
    @ObservationIgnored private var summaries: [UUID: HeartRateWorkoutSummary] = [:]
    @ObservationIgnored private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HeartRateWorkouts", isDirectory: true)
    }

    func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        workouts = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(StoredHeartRateWorkout.self, from: Data(contentsOf: $0)) }
            .sorted { $0.start > $1.start }
    }

    /// Keeps a workout that just finished. Same id twice replaces it.
    func add(_ summary: HeartRateWorkoutSummary) {
        loadIfNeeded()
        let stored = StoredHeartRateWorkout(id: summary.id, start: summary.start, end: summary.end,
                                            maxHeartRate: summary.maxHeartRate, strapName: summary.strapName,
                                            samples: summary.stats.samples)
        workouts.removeAll { $0.id == stored.id }
        workouts.insert(stored, at: 0)
        workouts.sort { $0.start > $1.start }
        summaries[stored.id] = summary
        write(stored)
    }

    func markSavedToHealth(id: UUID, activityName: String) {
        guard let i = workouts.firstIndex(where: { $0.id == id }) else { return }
        workouts[i].savedToHealthAt = Date()
        workouts[i].activityName = activityName
        write(workouts[i])
    }

    func workout(id: UUID) -> StoredHeartRateWorkout? {
        workouts.first { $0.id == id }
    }

    /// Brings in workouts already in Apple Health that the list doesn't have. Runs at most
    /// once a minute unless `force` (pull to refresh).
    func importFromHealth(force: Bool = false) async {
        loadIfNeeded()
        if !force, let last = lastImport, Date().timeIntervalSince(last) < 60 { return }
        lastImport = Date()
        let found = await HeartRateHealthImport.newWorkouts(known: workouts, skipping: deletedIDs,
                                                             maxHeartRate: HeartRateSession.shared.maxHeartRate)
        guard !found.isEmpty else { return }
        for workout in found where !HeartRateHealthImport.isAlreadyListed(start: workout.start, end: workout.end,
                                                                           id: workout.id, in: workouts) {
            workouts.append(workout)
            write(workout)
        }
        workouts.sort { $0.start > $1.start }
    }

    @ObservationIgnored private var lastImport: Date?

    /// Workouts deleted here, so the Health import doesn't bring them back.
    private static let deletedKey = "hr_workouts_deleted_ids"
    private var deletedIDs: Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Takes it off this phone's list. A copy already saved to Apple Health stays there.
    func delete(id: UUID) {
        var deleted = UserDefaults.standard.stringArray(forKey: Self.deletedKey) ?? []
        deleted.append(id.uuidString.lowercased())
        UserDefaults.standard.set(Array(deleted.suffix(500)), forKey: Self.deletedKey)
        workouts.removeAll { $0.id == id }
        summaries[id] = nil
        try? FileManager.default.removeItem(at: file(for: id))
    }

    func summary(for workout: StoredHeartRateWorkout) -> HeartRateWorkoutSummary {
        if let cached = summaries[workout.id] { return cached }
        let summary = HeartRateWorkoutSummary(id: workout.id, start: workout.start, end: workout.end,
                                              stats: workout.stats, maxHeartRate: workout.maxHeartRate,
                                              strapName: workout.strapName)
        summaries[workout.id] = summary
        return summary
    }

    private func file(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString.lowercased()).json")
    }

    private func write(_ workout: StoredHeartRateWorkout) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(workout).write(to: file(for: workout.id), options: .atomic)
        } catch {
            print("[HeartRate] Couldn't keep the workout: \(error)")
        }
    }
}
