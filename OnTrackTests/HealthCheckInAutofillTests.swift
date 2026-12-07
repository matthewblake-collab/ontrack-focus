//
//  HealthCheckInAutofillTests.swift
//  OnTrackTests
//
//  Sleep and energy on the daily check-in now come from Apple Health. These are the rules
//  that decide the scores and, more importantly, what is allowed to be written over what.
//
//  No HealthKit and no Supabase are touched here.
//

import XCTest
@testable import OnTrack

final class HealthCheckInAutofillTests: XCTestCase {

    private func date(_ iso: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)!
    }

    // MARK: - Scores

    func testSleepScore_followsTheHoursBands() {
        XCTAssertEqual(HealthCheckInScores.sleepScore(hours: 3.5), 1)
        XCTAssertEqual(HealthCheckInScores.sleepScore(hours: 6.0), 5)
        XCTAssertEqual(HealthCheckInScores.sleepScore(hours: 7.6), 8)
        XCTAssertEqual(HealthCheckInScores.sleepScore(hours: 8.5), 9)
        XCTAssertEqual(HealthCheckInScores.sleepScore(hours: 9.5), 10)
    }

    func testEnergyScore_prefersCaloriesThenExerciseThenSteps() {
        XCTAssertEqual(HealthCheckInScores.energyScore(activeCalories: 450, exerciseMinutes: 5, steps: 20_000), 5)
        XCTAssertEqual(HealthCheckInScores.energyScore(activeCalories: nil, exerciseMinutes: 50, steps: 20_000), 7)
        XCTAssertEqual(HealthCheckInScores.energyScore(activeCalories: nil, exerciseMinutes: nil, steps: 9_000), 7)
    }

    func testEnergyScore_isNilWithNoData_andStaysInRange() {
        XCTAssertNil(HealthCheckInScores.energyScore(activeCalories: nil, exerciseMinutes: nil, steps: nil))
        // The table only accepts 1 to 10, so a measured zero must still score 1.
        XCTAssertEqual(HealthCheckInScores.energyScore(activeCalories: 0, exerciseMinutes: nil, steps: nil), 1)
        XCTAssertEqual(HealthCheckInScores.energyScore(activeCalories: 5_000, exerciseMinutes: nil, steps: nil), 10)
    }

    // MARK: - Which day a sleep sample counts towards

    /// A night that starts at 10:30pm must not be cut at midnight. Brisbane is UTC+10.
    func testSleepDay_keepsTheHoursBeforeMidnightWithThatNight() {
        let wakeDay = HealthDay.startOfDay(for: date("2026-12-08T02:00:00Z")) // 8 Dec, Brisbane

        // Stage ending 11:10pm on 7 Dec (Brisbane) belongs to the night you wake from on 8 Dec.
        XCTAssertEqual(HealthDay.sleepDay(forSampleEnding: date("2026-12-07T13:10:00Z")), wakeDay)
        // Stage ending 6:30am on 8 Dec belongs to 8 Dec.
        XCTAssertEqual(HealthDay.sleepDay(forSampleEnding: date("2026-12-07T20:30:00Z")), wakeDay)
    }

    func testSleepDay_napStaysOnItsDay_andEveningRollsForward() {
        let today = HealthDay.startOfDay(for: date("2026-12-08T02:00:00Z"))
        let tomorrow = HealthDay.date(byAddingDays: 1, to: today)

        // Nap ending 3pm on 8 Dec.
        XCTAssertEqual(HealthDay.sleepDay(forSampleEnding: date("2026-12-08T05:00:00Z")), today)
        // 5:59pm is still today, 6:30pm counts towards tomorrow.
        XCTAssertEqual(HealthDay.sleepDay(forSampleEnding: date("2026-12-08T07:59:00Z")), today)
        XCTAssertEqual(HealthDay.sleepDay(forSampleEnding: date("2026-12-08T08:30:00Z")), tomorrow)
    }

    // MARK: - Deriving scores per day

    func testDerive_includesTodaysSleep_butNotTodaysEnergy() {
        let derived = HealthCheckInAutofillPolicy.derive(
            sleepHoursByDay: ["2026-12-08": 7.6, "2026-12-07": 6.2],
            activeCaloriesByDay: ["2026-12-08": 120, "2026-12-07": 700],
            exerciseMinutesByDay: [:],
            stepsByDay: [:],
            earliest: "2026-11-08",
            today: "2026-12-08"
        )
        XCTAssertEqual(derived["2026-12-08"], HealthDerivedDay(sleep: 8, energy: nil))
        XCTAssertEqual(derived["2026-12-07"], HealthDerivedDay(sleep: 5, energy: 7))
    }

    func testDerive_dropsDaysOutsideTheWindow_andDaysWithNothing() {
        let derived = HealthCheckInAutofillPolicy.derive(
            sleepHoursByDay: ["2026-11-07": 8, "2026-12-09": 8, "2026-12-05": 0],
            activeCaloriesByDay: [:],
            exerciseMinutesByDay: [:],
            stepsByDay: ["2026-12-08": 4_000],
            earliest: "2026-11-08",
            today: "2026-12-08"
        )
        // Before the window, after today, zero hours, and today's steps (energy waits a day).
        XCTAssertTrue(derived.isEmpty)
    }

    // MARK: - What gets written

    func testPlan_fillsAMissingDay() {
        let writes = HealthCheckInAutofillPolicy.plan(
            derived: ["2026-12-07": HealthDerivedDay(sleep: 7, energy: 6)],
            existing: [:],
            ownedFrom: "2026-12-08"
        )
        XCTAssertEqual(writes, [CheckInAutofillWrite(day: "2026-12-07", sleep: 7, energy: 6)])
    }

    /// The safety rule: scores people typed in before the switch are never replaced.
    func testPlan_neverReplacesHistoryTypedInBeforeTheSwitch() {
        let writes = HealthCheckInAutofillPolicy.plan(
            derived: [
                "2026-12-01": HealthDerivedDay(sleep: 4, energy: 3),
                "2026-12-02": HealthDerivedDay(sleep: 4, energy: 3)
            ],
            existing: [
                "2026-12-01": HealthDerivedDay(sleep: 9, energy: 9),
                "2026-12-02": HealthDerivedDay(sleep: 9, energy: nil)
            ],
            ownedFrom: "2026-12-08"
        )
        // 1 Dec is untouched. 2 Dec only gets the energy it never had.
        XCTAssertEqual(writes, [CheckInAutofillWrite(day: "2026-12-02", sleep: nil, energy: 3)])
    }

    /// From the switch onward Health owns the two scores, so a late Watch sync corrects them.
    func testPlan_updatesAChangedValueAfterTheSwitch() {
        let writes = HealthCheckInAutofillPolicy.plan(
            derived: ["2026-12-08": HealthDerivedDay(sleep: 8, energy: nil)],
            existing: ["2026-12-08": HealthDerivedDay(sleep: 2, energy: nil)],
            ownedFrom: "2026-12-08"
        )
        XCTAssertEqual(writes, [CheckInAutofillWrite(day: "2026-12-08", sleep: 8, energy: nil)])
    }

    func testPlan_writesNothingWhenNothingChanged() {
        let day = HealthDerivedDay(sleep: 8, energy: 6)
        let writes = HealthCheckInAutofillPolicy.plan(
            derived: ["2026-12-08": day, "2026-12-01": day],
            existing: ["2026-12-08": day, "2026-12-01": day],
            ownedFrom: "2026-12-08"
        )
        XCTAssertTrue(writes.isEmpty)
    }

    /// A missing Health value must never blank out a stored one.
    func testPlan_missingHealthValueNeverClearsAStoredOne() {
        let writes = HealthCheckInAutofillPolicy.plan(
            derived: ["2026-12-09": HealthDerivedDay(sleep: nil, energy: 5)],
            existing: ["2026-12-09": HealthDerivedDay(sleep: 7, energy: nil)],
            ownedFrom: "2026-12-08"
        )
        XCTAssertEqual(writes, [CheckInAutofillWrite(day: "2026-12-09", sleep: nil, energy: 5)])
    }

    func testStartDayKey_isPerUser() {
        let a = UUID(), b = UUID()
        XCTAssertNotEqual(HealthCheckInAutofill.startDayKey(for: a), HealthCheckInAutofill.startDayKey(for: b))
        XCTAssertEqual(HealthCheckInAutofill.startDayKey(for: a), HealthCheckInAutofill.startDayKey(for: a))
    }
}
