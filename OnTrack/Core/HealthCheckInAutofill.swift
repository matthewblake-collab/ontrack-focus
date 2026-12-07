import Foundation
import Supabase

// Sleep and energy are no longer self-reported. This file fills those two columns of
// `daily_checkins` from Apple Health, so every graph and page that reads the check-in table
// keeps working. Wellbeing, mood and stress stay self-reported (DailyCheckInView) and are
// never written from here.

// MARK: - Scores

/// Turns Apple Health numbers into the 1-10 scores the daily check-in used to ask for.
nonisolated enum HealthCheckInScores {
    /// Hours asleep that night, as a 1-10 score.
    static func sleepScore(hours: Double) -> Int {
        switch hours {
        case ..<4: return 1
        case 4..<5: return 2
        case 5..<5.5: return 3
        case 5.5..<6: return 4
        case 6..<6.5: return 5
        case 6.5..<7: return 6
        case 7..<7.5: return 7
        case 7.5..<8: return 8
        case 8..<9: return 9
        default: return 10
        }
    }

    /// How active the day was, as a 1-10 score. The first number Apple Health has for the day
    /// wins: active calories, then exercise minutes, then steps.
    static func energyScore(activeCalories: Double?, exerciseMinutes: Double?, steps: Double?) -> Int? {
        if let cals = activeCalories {
            switch cals {
            case ..<100: return 1
            case ..<200: return 2
            case ..<300: return 3
            case ..<400: return 4
            case ..<500: return 5
            case ..<650: return 6
            case ..<800: return 7
            case ..<1000: return 8
            case ..<1300: return 9
            default: return 10
            }
        }
        if let mins = exerciseMinutes {
            switch mins {
            case ..<10: return 2
            case ..<20: return 4
            case ..<30: return 5
            case ..<45: return 6
            case ..<60: return 7
            case ..<90: return 8
            default: return 9
            }
        }
        if let steps {
            switch steps {
            case ..<1_000: return 1
            case ..<2_500: return 2
            case ..<4_000: return 3
            case ..<5_500: return 4
            case ..<7_000: return 5
            case ..<8_500: return 6
            case ..<10_000: return 7
            case ..<12_000: return 8
            case ..<15_000: return 9
            default: return 10
            }
        }
        return nil
    }
}

// MARK: - Plan (pure, unit-tested)

/// The two Health-filled scores for one day. `nil` means "no value".
nonisolated struct HealthDerivedDay: Equatable {
    var sleep: Int?
    var energy: Int?
}

/// One row to write. A `nil` field is left out of the upload, so it is never touched.
nonisolated struct CheckInAutofillWrite: Equatable {
    let day: String
    let sleep: Int?
    let energy: Int?
}

nonisolated enum HealthCheckInAutofillPolicy {
    /// How far back a run looks. Matches the 30-day graphs.
    static let lookbackDays = 30

    /// Scores per day (`yyyy-MM-dd`) from raw Health numbers.
    ///
    /// Sleep belongs to the day you woke up and is complete by morning, so today is included.
    /// Energy is a whole-day total, so today is left out until the day is over: a 9am figure
    /// would read as a low-energy day.
    static func derive(
        sleepHoursByDay: [String: Double],
        activeCaloriesByDay: [String: Double],
        exerciseMinutesByDay: [String: Double],
        stepsByDay: [String: Double],
        earliest: String,
        today: String
    ) -> [String: HealthDerivedDay] {
        let days = Set(sleepHoursByDay.keys)
            .union(activeCaloriesByDay.keys)
            .union(exerciseMinutesByDay.keys)
            .union(stepsByDay.keys)

        var out: [String: HealthDerivedDay] = [:]
        for day in days where day >= earliest && day <= today {
            var derived = HealthDerivedDay()
            if let hours = sleepHoursByDay[day], hours > 0 {
                derived.sleep = HealthCheckInScores.sleepScore(hours: hours)
            }
            if day < today {
                derived.energy = HealthCheckInScores.energyScore(
                    activeCalories: activeCaloriesByDay[day],
                    exerciseMinutes: exerciseMinutesByDay[day],
                    steps: stepsByDay[day]
                )
            }
            if derived.sleep != nil || derived.energy != nil { out[day] = derived }
        }
        return out
    }

    /// Decides what to write.
    ///
    /// - From `ownedFrom` onward (the day this feature first ran for the user) Health owns sleep
    ///   and energy: a changed value replaces the stored one, so a late Watch sync corrects it.
    /// - Before that, only empty values are filled. Scores people typed in themselves are kept.
    static func plan(
        derived: [String: HealthDerivedDay],
        existing: [String: HealthDerivedDay],
        ownedFrom: String
    ) -> [CheckInAutofillWrite] {
        var writes: [CheckInAutofillWrite] = []
        for day in derived.keys.sorted() {
            guard let new = derived[day] else { continue }
            let old = existing[day] ?? HealthDerivedDay()
            let owned = day >= ownedFrom

            func pick(_ newValue: Int?, _ oldValue: Int?) -> Int? {
                guard let newValue else { return nil }
                if owned { return newValue == oldValue ? nil : newValue }
                return oldValue == nil ? newValue : nil
            }

            let sleep = pick(new.sleep, old.sleep)
            let energy = pick(new.energy, old.energy)
            if sleep != nil || energy != nil {
                writes.append(CheckInAutofillWrite(day: day, sleep: sleep, energy: energy))
            }
        }
        return writes
    }
}

// MARK: - Runner

extension Notification.Name {
    /// Posted on the main thread when check-in rows changed, so open graphs reload.
    static let checkInDataDidChange = Notification.Name("checkInDataDidChange")
}

enum HealthCheckInAutofill {

    private actor Gate {
        private var running = false
        func begin() -> Bool {
            if running { return false }
            running = true
            return true
        }
        func end() { running = false }
    }

    private static let gate = Gate()

    /// Per user, so a second account on the same phone never has its typed-in history replaced.
    static func startDayKey(for userId: UUID) -> String {
        "health_checkin_autofill_start_date_\(userId.uuidString.lowercased())"
    }

    /// Reads the last 30 days from Apple Health and tops up sleep and energy in `daily_checkins`.
    /// Safe to call often: it writes only what changed, and nothing when Health has no data.
    static func run(userId: UUID, now: Date = Date()) async {
        guard await gate.begin() else { return }
        await perform(userId: userId, now: now)
        await gate.end()
    }

    private struct ExistingRow: Decodable {
        let checkin_date: String
        let sleep: Int?
        let energy: Int?
    }

    // Three shapes, because an upsert updates exactly the columns it is sent. Sending a null
    // would wipe a stored value, so a missing score is left out of the row altogether.
    private struct BothRow: Encodable {
        let user_id: String
        let checkin_date: String
        let sleep: Int
        let energy: Int
    }

    private struct SleepRow: Encodable {
        let user_id: String
        let checkin_date: String
        let sleep: Int
    }

    private struct EnergyRow: Encodable {
        let user_id: String
        let checkin_date: String
        let energy: Int
    }

    private static func perform(userId: UUID, now: Date) async {
        let hk = HealthKitManager.shared
        let uid = userId.uuidString.lowercased()

        // Same Brisbane-anchored days as the rest of the Health sync.
        let todayStart = HealthDay.startOfDay(for: now)
        let windowStart = HealthDay.date(byAddingDays: -HealthCheckInAutofillPolicy.lookbackDays, to: todayStart)
        let today = HealthDay.dayString(for: now)
        let earliest = HealthDay.dayString(for: windowStart)

        // Sleep starts a day early so the first night keeps the part before midnight.
        async let sleepTask = hk.sleepHoursByDay(from: HealthDay.date(byAddingDays: -1, to: windowStart), to: now)
        async let caloriesTask = hk.dailyEntries(forObservedTypeIdentifier: "HKQuantityTypeIdentifierActiveEnergyBurned", from: windowStart, to: todayStart)
        async let exerciseTask = hk.dailyEntries(forObservedTypeIdentifier: "HKQuantityTypeIdentifierAppleExerciseTime", from: windowStart, to: todayStart)
        async let stepsTask = hk.dailyEntries(forObservedTypeIdentifier: "HKQuantityTypeIdentifierStepCount", from: windowStart, to: todayStart)
        let (sleep, calories, exercise, steps) = await (sleepTask, caloriesTask, exerciseTask, stepsTask)

        func byDay(_ entries: [(date: Date, metricType: String, value: Double)]) -> [String: Double] {
            var out: [String: Double] = [:]
            for entry in entries { out[HealthDay.dayString(for: entry.date)] = entry.value }
            return out
        }
        var sleepByDay: [String: Double] = [:]
        for (day, hours) in sleep { sleepByDay[HealthDay.dayString(for: day)] = hours }

        let derived = HealthCheckInAutofillPolicy.derive(
            sleepHoursByDay: sleepByDay,
            activeCaloriesByDay: byDay(calories),
            exerciseMinutesByDay: byDay(exercise),
            stepsByDay: byDay(steps),
            earliest: earliest,
            today: today
        )
        // No Health data (not connected, or nothing recorded): nothing to do, no network call.
        guard !derived.isEmpty else { return }

        // Never write without knowing what is already stored: that is what protects history.
        let existingRows: [ExistingRow]
        do {
            existingRows = try await supabase
                .from("daily_checkins")
                .select("checkin_date, sleep, energy")
                .eq("user_id", value: uid)
                .gte("checkin_date", value: earliest)
                .execute()
                .value
        } catch {
            print("[CheckInAutofill] could not read existing rows, skipping this run")
            return
        }
        var existing: [String: HealthDerivedDay] = [:]
        for row in existingRows {
            existing[String(row.checkin_date.prefix(10))] = HealthDerivedDay(sleep: row.sleep, energy: row.energy)
        }

        let key = startDayKey(for: userId)
        let ownedFrom: String
        if let saved = UserDefaults.standard.string(forKey: key) {
            ownedFrom = saved
        } else {
            ownedFrom = today
            UserDefaults.standard.set(today, forKey: key)
        }

        let writes = HealthCheckInAutofillPolicy.plan(derived: derived, existing: existing, ownedFrom: ownedFrom)
        guard !writes.isEmpty else { return }

        var both: [BothRow] = []
        var sleepOnly: [SleepRow] = []
        var energyOnly: [EnergyRow] = []
        for write in writes {
            switch (write.sleep, write.energy) {
            case let (sleep?, energy?):
                both.append(BothRow(user_id: uid, checkin_date: write.day, sleep: sleep, energy: energy))
            case let (sleep?, nil):
                sleepOnly.append(SleepRow(user_id: uid, checkin_date: write.day, sleep: sleep))
            case let (nil, energy?):
                energyOnly.append(EnergyRow(user_id: uid, checkin_date: write.day, energy: energy))
            case (nil, nil):
                break
            }
        }

        do {
            if !both.isEmpty {
                try await supabase.from("daily_checkins").upsert(both, onConflict: "user_id,checkin_date").execute()
            }
            if !sleepOnly.isEmpty {
                try await supabase.from("daily_checkins").upsert(sleepOnly, onConflict: "user_id,checkin_date").execute()
            }
            if !energyOnly.isEmpty {
                try await supabase.from("daily_checkins").upsert(energyOnly, onConflict: "user_id,checkin_date").execute()
            }
        } catch {
            // Left for the next run: every run recomputes the whole window.
            print("[CheckInAutofill] upload failed, will retry on the next sync")
            return
        }

        print("[CheckInAutofill] filled \(writes.count) day(s) from Apple Health")
        let touchedToday = writes.contains { $0.day == today }
        await MainActor.run {
            NotificationCenter.default.post(name: .checkInDataDidChange, object: nil)
            if touchedToday {
                NotificationCenter.default.post(name: .readinessShouldRefresh, object: nil, userInfo: ["userId": userId])
            }
        }
    }
}
