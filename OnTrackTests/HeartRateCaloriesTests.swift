import XCTest
@testable import OnTrack

final class HeartRateCaloriesTests: XCTestCase {
    private let man = HeartRateBody(weightKg: 80, age: 40, sex: .male)

    func testPerMinute_matchesKeytelForAMan() {
        // (-55.0969 + 0.6309*150 + 0.1988*80 + 0.2017*40) / 4.184 = 15.18 kcal/min
        XCTAssertEqual(HeartRateCalories.perMinute(bpm: 150, body: man), 15.18, accuracy: 0.01)
    }

    func testPerMinute_neverNegative() {
        XCTAssertEqual(HeartRateCalories.perMinute(bpm: 40, body: man), 0)
    }

    func testUnspecifiedSex_isBetweenTheTwo() {
        var woman = man; woman.sex = .female
        var either = man; either.sex = .unspecified
        let m = HeartRateCalories.perMinute(bpm: 140, body: man)
        let f = HeartRateCalories.perMinute(bpm: 140, body: woman)
        XCTAssertEqual(HeartRateCalories.perMinute(bpm: 140, body: either), (m + f) / 2, accuracy: 0.001)
    }

    func testTotal_tenMinutesAt150() {
        let start = Date()
        let samples = (0...600).map { HeartRateSample(date: start.addingTimeInterval(Double($0)), bpm: 150) }
        XCTAssertEqual(HeartRateCalories.total(samples: samples, body: man), 151.8, accuracy: 0.5)
    }

    func testTotal_skipsStrapDropouts() {
        let start = Date()
        let samples = [HeartRateSample(date: start, bpm: 150),
                       HeartRateSample(date: start.addingTimeInterval(600), bpm: 150)]
        XCTAssertEqual(HeartRateCalories.total(samples: samples, body: man), 0)
    }

    func testBuckets_addUpToTheTotal() {
        let start = Date()
        let samples = (0...300).map { HeartRateSample(date: start.addingTimeInterval(Double($0)), bpm: 120 + $0 % 30) }
        let total = HeartRateCalories.total(samples: samples, body: man)
        let buckets = HeartRateCalories.buckets(samples: samples, body: man, every: 60)
        XCTAssertEqual(buckets.count, 5)
        XCTAssertEqual(buckets.map(\.kcal).reduce(0, +), total, accuracy: 0.001)
    }
}
