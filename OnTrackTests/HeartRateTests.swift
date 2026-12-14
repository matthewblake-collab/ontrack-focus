import XCTest
@testable import OnTrack

final class HeartRateTests: XCTestCase {

    // MARK: - Parsing the strap's bytes (Bluetooth Heart Rate Measurement, 0x2A37)

    func testZoneNumbers_maxIsZoneOne() {
        XCTAssertEqual(HeartRateZone.max.shortLabel, "Zone 1")
        XCTAssertEqual(HeartRateZone.hard.shortLabel, "Zone 2")
        XCTAssertEqual(HeartRateZone.steady.shortLabel, "Zone 3")
        XCTAssertEqual(HeartRateZone.easy.shortLabel, "Zone 4")
        XCTAssertEqual(HeartRateZone.warmUp.shortLabel, "Zone 5")
        XCTAssertEqual(HeartRateZone.rest.shortLabel, "Rest")
        XCTAssertNil(HeartRateZone.rest.number)
    }

    func testParse_eightBitHeartRate() {
        let m = HeartRateMeasurement.parse(Data([0x00, 72]))
        XCTAssertEqual(m?.bpm, 72)
        XCTAssertNil(m?.sensorContact)
        XCTAssertEqual(m?.rrIntervals, [])
    }

    func testParse_sixteenBitHeartRate() {
        // 0x012C = 300; flag bit 0 says 16 bit.
        XCTAssertEqual(HeartRateMeasurement.parse(Data([0x01, 0x2C, 0x01]))?.bpm, 300)
    }

    func testParse_contactSupportedButLost() {
        // Bit 2 set (supported), bit 1 clear (no contact).
        XCTAssertEqual(HeartRateMeasurement.parse(Data([0x04, 0]))?.sensorContact, false)
        XCTAssertEqual(HeartRateMeasurement.parse(Data([0x06, 140]))?.sensorContact, true)
    }

    func testParse_skipsEnergyAndReadsRR() {
        // Energy present (bit 3) and RR present (bit 4): bpm 150, energy 0x0010, RR 1024 and 512.
        let data = Data([0x18, 150, 0x10, 0x00, 0x00, 0x04, 0x00, 0x02])
        let m = HeartRateMeasurement.parse(data)
        XCTAssertEqual(m?.bpm, 150)
        XCTAssertEqual(m?.rrIntervals ?? [], [1.0, 0.5], accuracy: 0.0001)
    }

    func testParse_tooShortIsNil() {
        XCTAssertNil(HeartRateMeasurement.parse(Data()))
        XCTAssertNil(HeartRateMeasurement.parse(Data([0x00])))
        XCTAssertNil(HeartRateMeasurement.parse(Data([0x01, 0x2C])))
    }

    // MARK: - Zones

    func testZones_boundaries() {
        let max = 200
        XCTAssertEqual(HeartRateZone.zone(bpm: 99, maxHeartRate: max), .rest)
        XCTAssertEqual(HeartRateZone.zone(bpm: 100, maxHeartRate: max), .warmUp)
        XCTAssertEqual(HeartRateZone.zone(bpm: 120, maxHeartRate: max), .easy)
        XCTAssertEqual(HeartRateZone.zone(bpm: 140, maxHeartRate: max), .steady)
        XCTAssertEqual(HeartRateZone.zone(bpm: 160, maxHeartRate: max), .hard)
        XCTAssertEqual(HeartRateZone.zone(bpm: 180, maxHeartRate: max), .max)
        XCTAssertEqual(HeartRateZone.zone(bpm: 230, maxHeartRate: max), .max)
    }

    func testEstimatedMax() {
        XCTAssertEqual(HeartRateMax.estimated(age: 40), 180)
        XCTAssertEqual(HeartRateMax.estimated(age: 30), 187)
    }

    // MARK: - Workout totals

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testStats_timeGoesToThePreviousReadingsZone() {
        var stats = HeartRateStats()
        stats.add(HeartRateSample(date: t0, bpm: 120), maxHeartRate: 200)                         // easy
        stats.add(HeartRateSample(date: t0.addingTimeInterval(2), bpm: 170), maxHeartRate: 200)   // hard
        stats.add(HeartRateSample(date: t0.addingTimeInterval(5), bpm: 170), maxHeartRate: 200)
        XCTAssertEqual(stats.secondsInZone[.easy], 2)
        XCTAssertEqual(stats.secondsInZone[.hard], 3)
        XCTAssertEqual(stats.peak, 170)
        // Time-weighted: (120×2 + 170×3) / 5 = 150.
        XCTAssertEqual(stats.average, 150)
    }

    func testStats_dropoutGapNotCounted() {
        var stats = HeartRateStats()
        stats.add(HeartRateSample(date: t0, bpm: 120), maxHeartRate: 200)
        stats.add(HeartRateSample(date: t0.addingTimeInterval(60), bpm: 125), maxHeartRate: 200)
        XCTAssertTrue(stats.secondsInZone.isEmpty)
        XCTAssertEqual(stats.average, 123) // falls back to a plain mean when no time was counted
    }

    func testStats_bucketsAverageReadings() {
        var stats = HeartRateStats()
        for i in 0..<10 {
            stats.add(HeartRateSample(date: t0.addingTimeInterval(Double(i)), bpm: 100 + i), maxHeartRate: 200)
        }
        let buckets = stats.bucketed(every: 5)
        XCTAssertEqual(buckets.count, 2)
        XCTAssertEqual(buckets[0].bpm, 102, accuracy: 0.001)
        XCTAssertEqual(buckets[1].bpm, 107, accuracy: 0.001)
        XCTAssertTrue(buckets.allSatisfy { $0.end > $0.start })
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}

final class HeartRateMinuteBarTests: XCTestCase {
    func testMinuteBars_averageEachMinuteAndKeepGaps() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var stats = HeartRateStats()
        // Minute 0: 110 and 130 (120 is 63% of 190, Easy). Minute 1: nothing. Minute 2: 171 (max zone for 190).
        stats.add(HeartRateSample(date: start.addingTimeInterval(10), bpm: 110), maxHeartRate: 190)
        stats.add(HeartRateSample(date: start.addingTimeInterval(20), bpm: 130), maxHeartRate: 190)
        stats.add(HeartRateSample(date: start.addingTimeInterval(130), bpm: 171), maxHeartRate: 190)
        let bars = stats.minuteBars(from: start, to: start.addingTimeInterval(150), maxHeartRate: 190)
        XCTAssertEqual(bars.count, 3)
        XCTAssertEqual(bars[0].bpm, 120)
        XCTAssertEqual(bars[0].zone, .easy)
        XCTAssertNil(bars[1].bpm)
        XCTAssertEqual(bars[2].zone, .max)
    }

    func testEffort_isAverageShareOfMax() {
        var stats = HeartRateStats()
        let start = Date()
        stats.add(HeartRateSample(date: start, bpm: 133), maxHeartRate: 190)
        stats.add(HeartRateSample(date: start.addingTimeInterval(1), bpm: 133), maxHeartRate: 190)
        XCTAssertEqual(stats.effort(maxHeartRate: 190), 70)
    }
}

final class HeartRateBrandTests: XCTestCase {
    func testBrandFromAdvertisedName() {
        XCTAssertEqual(HeartRateMonitor.brand(forName: "MZ-Switch"), "Myzone")
        XCTAssertEqual(HeartRateMonitor.brand(forName: "MZ-3 12345"), "Myzone")
        XCTAssertEqual(HeartRateMonitor.brand(forName: "Polar H10 1A2B3C4D"), "Polar")
        XCTAssertEqual(HeartRateMonitor.brand(forName: "HRM-Pro:123456"), "Garmin")
        XCTAssertEqual(HeartRateMonitor.brand(forName: "Forerunner 265"), "Garmin")
        XCTAssertEqual(HeartRateMonitor.brand(forName: "TICKR 1234"), "Wahoo")
        XCTAssertNil(HeartRateMonitor.brand(forName: "Some Strap"))
    }

    // MARK: - Automatic start and end (HeartRateAutoWorkout)

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Feeds one contact reading a second from `from` for `seconds` seconds.
    private func feed(_ auto: inout HeartRateAutoWorkout, from: TimeInterval, seconds: Int,
                      recording: Bool = false, enabled: Bool = true) -> [HeartRateAutoWorkout.Decision] {
        (0..<seconds).map { auto.contact(at: t0.addingTimeInterval(from + Double($0)), recording: recording, enabled: enabled) }
    }

    func testAuto_startsAfterTwentySecondsBackdatedToFirstReading() {
        var auto = HeartRateAutoWorkout()
        let decisions = feed(&auto, from: 0, seconds: 21)
        XCTAssertTrue(decisions.dropLast().allSatisfy { $0.startFrom == nil })
        XCTAssertEqual(decisions.last?.startFrom, t0)
    }

    func testAuto_countdownCountsDown() {
        var auto = HeartRateAutoWorkout()
        _ = feed(&auto, from: 0, seconds: 6)
        XCTAssertEqual(auto.countdown(now: t0.addingTimeInterval(5), recording: false, enabled: true), 15)
        XCTAssertNil(auto.countdown(now: t0.addingTimeInterval(5), recording: false, enabled: false))
        XCTAssertNil(auto.countdown(now: t0.addingTimeInterval(5), recording: true, enabled: true))
    }

    func testAuto_offNeverStarts() {
        var auto = HeartRateAutoWorkout()
        XCTAssertTrue(feed(&auto, from: 0, seconds: 60, enabled: false).allSatisfy { $0.startFrom == nil })
    }

    func testAuto_gapInContactRestartsCountdown() {
        var auto = HeartRateAutoWorkout()
        _ = feed(&auto, from: 0, seconds: 15)
        // 20 s off (wet the pads, adjust the strap), then back on.
        let after = feed(&auto, from: 35, seconds: 19)
        XCTAssertTrue(after.allSatisfy { $0.startFrom == nil })
        XCTAssertEqual(auto.contact(at: t0.addingTimeInterval(55), recording: false, enabled: true).startFrom,
                       t0.addingTimeInterval(35))
    }

    func testAuto_afterAWorkoutEndsTheCoolDownDoesNotStartAnother() {
        var auto = HeartRateAutoWorkout()
        _ = feed(&auto, from: 0, seconds: 21)
        auto.disarm()   // a workout started, then the person pressed End
        XCTAssertTrue(feed(&auto, from: 21, seconds: 300).allSatisfy { $0.startFrom == nil })
    }

    func testAuto_strapOffTwoMinutesRearms() {
        var auto = HeartRateAutoWorkout()
        _ = feed(&auto, from: 0, seconds: 10)
        auto.disarm()
        _ = feed(&auto, from: 130, seconds: 20)
        XCTAssertEqual(auto.contact(at: t0.addingTimeInterval(150), recording: false, enabled: true).startFrom,
                       t0.addingTimeInterval(130))
    }

    func testAuto_quietTenMinutesEndsAtLastReading() {
        var auto = HeartRateAutoWorkout()
        _ = feed(&auto, from: 0, seconds: 60, recording: true)
        let last = t0.addingTimeInterval(59)
        XCTAssertNil(auto.quietEnd(now: last.addingTimeInterval(9 * 60), recording: true))
        XCTAssertEqual(auto.quietEnd(now: last.addingTimeInterval(10 * 60), recording: true), last)
        XCTAssertNil(auto.quietEnd(now: last.addingTimeInterval(10 * 60), recording: false))
    }

    func testAuto_readingAfterLongQuietEndsOldWorkoutThere() {
        var auto = HeartRateAutoWorkout()
        _ = feed(&auto, from: 0, seconds: 60, recording: true)
        let decision = auto.contact(at: t0.addingTimeInterval(59 + 11 * 60), recording: true, enabled: true)
        XCTAssertEqual(decision.endAt, t0.addingTimeInterval(59))
        XCTAssertNil(decision.startFrom)
    }

    // MARK: - Workouts kept on the phone (HeartRateWorkoutStore)

    @MainActor
    func testStore_keepsAWorkoutAndReadsItBackTheSame() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var stats = HeartRateStats()
        let start = t0
        for second in 0..<600 {
            stats.add(HeartRateSample(date: start.addingTimeInterval(Double(second)), bpm: 110 + second % 60), maxHeartRate: 190)
        }
        let summary = HeartRateWorkoutSummary(start: start, end: start.addingTimeInterval(600), stats: stats,
                                              maxHeartRate: 190, strapName: "MZ-Switch")
        HeartRateWorkoutStore(directory: dir).add(summary)

        let reopened = HeartRateWorkoutStore(directory: dir)
        reopened.loadIfNeeded()
        let stored = try XCTUnwrap(reopened.workouts.first)
        XCTAssertEqual(stored.id, summary.id)
        let again = reopened.summary(for: stored)
        XCTAssertEqual(again.stats.average, stats.average)
        XCTAssertEqual(again.stats.peak, stats.peak)
        XCTAssertEqual(again.stats.secondsInZone, stats.secondsInZone)

        reopened.markSavedToHealth(id: stored.id, activityName: "HIIT")
        let third = HeartRateWorkoutStore(directory: dir)
        third.loadIfNeeded()
        XCTAssertEqual(third.workouts.first?.activityName, "HIIT")
        XCTAssertNotNil(third.workouts.first?.savedToHealthAt)

        third.delete(id: stored.id)
        let fourth = HeartRateWorkoutStore(directory: dir)
        fourth.loadIfNeeded()
        XCTAssertTrue(fourth.workouts.isEmpty)
    }

    // MARK: - Bringing workouts in from Apple Health

    func testImport_fillsShortGapsSoZoneTimeCounts() {
        let readings = [HeartRateSample(date: t0, bpm: 150),
                        HeartRateSample(date: t0.addingTimeInterval(30), bpm: 150),
                        HeartRateSample(date: t0.addingTimeInterval(200), bpm: 150)]
        let filled = HeartRateHealthImport.filled(readings)
        var stats = HeartRateStats()
        for sample in filled { stats.add(sample, maxHeartRate: 190) }
        // 30 s counted; the 170 s gap is the strap off, not counted.
        XCTAssertEqual(stats.secondsInZone.values.reduce(0, +), 30, accuracy: 0.01)
    }

    func testImport_skipsAWorkoutAlreadyListed() {
        let listed = StoredHeartRateWorkout(id: UUID(), start: t0, end: t0.addingTimeInterval(1800),
                                            maxHeartRate: 190, strapName: nil, samples: [])
        // Its Health copy: new id, starts a minute later.
        XCTAssertTrue(HeartRateHealthImport.isAlreadyListed(start: t0.addingTimeInterval(60), end: t0.addingTimeInterval(1860),
                                                            id: UUID(), in: [listed]))
        // A different workout that afternoon.
        XCTAssertFalse(HeartRateHealthImport.isAlreadyListed(start: t0.addingTimeInterval(6 * 3600), end: t0.addingTimeInterval(7 * 3600),
                                                             id: UUID(), in: [listed]))
    }
}
