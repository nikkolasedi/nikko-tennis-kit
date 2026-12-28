import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class MotionTests: XCTestCase {
    func testMagnitudes() {
        let s = MotionSample(timestamp: 1, attitude: .identity, rotationRate: Vector3(2, 3, 6),
                             userAcceleration: Vector3(0, 3, 4), gravity: Vector3(0, 0, -1))
        XCTAssertEqual(s.angularSpeed, 7, accuracy: 1e-12)
        XCTAssertEqual(s.accelerationMagnitude, 5, accuracy: 1e-12)
        XCTAssertEqual(s.gravityMismatch, 0, accuracy: 1e-6)
        XCTAssertTrue(s.isValid)
    }

    func testInvalidSampleIsRecognised() {
        let s = MotionSample(timestamp: 1, attitude: .identity, rotationRate: Vector3(.nan, 0, 0),
                             userAcceleration: .zero, gravity: .zero)
        XCTAssertFalse(s.isValid)
    }

    func testClockUsesRealTimestamps() {
        var clock = SampleClock(maximumGap: 0.25)
        XCTAssertEqual(clock.process(10), .first)
        XCTAssertEqual(clock.process(10), .rejected)
        XCTAssertEqual(clock.process(9), .rejected)
        XCTAssertEqual(clock.process(10.125), .step(dt: 0.125))
        XCTAssertEqual(clock.process(11.125), .gap(dt: 1))
        clock.expectResume()
        XCTAssertEqual(clock.process(20), .gap(dt: 8.875))
        XCTAssertEqual(clock.gapCount, 1, "A pause is not lost data")
        XCTAssertEqual(clock.rejectedCount, 2)
        XCTAssertEqual(clock.activeDuration, 0.125, accuracy: 1e-12)
        XCTAssertEqual(clock.measuredRate!, 8, accuracy: 1e-9)
    }

    func testFilterSettlesRegardlessOfRate() {
        for rate in [50.0, 100.0] {
            var filter = LowPassFilter(cutoff: 12)
            _ = filter.process(0, dt: 0)
            for _ in 0..<Int(rate) { _ = filter.process(5, dt: 1 / rate) }
            XCTAssertEqual(filter.value!, 5, accuracy: 0.01)
        }
    }

    func testClippingIsFlagged() {
        func sample(_ rate: Double) -> MotionSample {
            MotionSample(timestamp: 0, attitude: .identity, rotationRate: Vector3(0, rate, 0),
                         userAcceleration: .zero, gravity: Vector3(0, 0, -1))
        }
        var detector = ClippingDetector()
        XCTAssertFalse([16, 20, 25, 22].map { detector.process(sample($0)) }.contains(true))
        XCTAssertEqual([28, 28, 28].map { detector.process(sample($0)) }, [false, false, true])
        XCTAssertTrue(detector.process(sample(34.9)))
        XCTAssertEqual([0, 0, 0, 0].map { detector.process(sample($0)) }, [false, false, false, false],
                       "A phone at rest is not clipped")
    }
}
