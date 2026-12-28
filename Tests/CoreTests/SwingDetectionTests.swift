import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class SwingDetectionTests: XCTestCase {
    func testOneStrokeIsOneSwing() throws {
        for jitter in [0.0, 0.3] {
            for rate in [50.0, 100.0] {
                let samples = SyntheticMotion.samples(duration: 4, rate: rate, jitter: jitter) {
                    SyntheticMotion.stroke($0, contact: 2)
                }
                let swings = SyntheticMotion.detect(samples)
                XCTAssertEqual(swings.count, 1)
                let swing = try XCTUnwrap(swings.first)
                XCTAssertTrue(swing.isComplete)
                XCTAssertEqual(swing.peak, 1002, accuracy: 0.03)
                XCTAssertEqual(swing.metrics.peakAngularSpeed, 20, accuracy: 0.7)
            }
        }
    }

    func testPhasesAreOrderedAndContiguous() throws {
        let samples = SyntheticMotion.samples(duration: 4) { SyntheticMotion.stroke($0, contact: 2) }
        let swing = try XCTUnwrap(SyntheticMotion.detect(samples).first)
        XCTAssertEqual(swing.phases.map(\.phase),
                       [.preparation, .acceleration, .estimatedContact, .followThrough, .recovery])
        XCTAssertEqual(swing.phases.first?.start, swing.start)
        XCTAssertEqual(swing.phases.last?.end, swing.end)
        for (a, b) in zip(swing.phases, swing.phases.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        XCTAssertTrue(swing.phases.allSatisfy { $0.duration >= 0 })
        XCTAssertGreaterThan(swing.metrics.preparationDuration, 0.4, "The backswing belongs to preparation")
        let contact = swing.phases[2]
        XCTAssertTrue((contact.start...contact.end).contains(swing.peak))
    }

    func testStrongBackswingIsNotASecondSwing() {
        let samples = SyntheticMotion.samples(duration: 5) { t in
            Vector3(0, SyntheticMotion.bump(t, at: 3, width: 0.09, height: 22)
                    - SyntheticMotion.bump(t, at: 1.9, width: 0.15, height: 11), 0)
        }
        XCTAssertEqual(SyntheticMotion.detect(samples).count, 1)
    }

    func testSeparateSwingsAreCountedOnce() {
        let samples = SyntheticMotion.samples(duration: 24, jitter: 0.2) { t in
            (0..<10).reduce(Vector3.zero) { $0 + SyntheticMotion.stroke(t, contact: 2 + 2.2 * Double($1), peak: 18) }
        }
        XCTAssertEqual(SyntheticMotion.detect(samples).count, 10)
    }

    func testNonStopSwingingIsCountedOnce() {
        // Alternating strokes with never a quiet moment, longer than one analysis segment.
        let samples = SyntheticMotion.samples(duration: 32) { t in
            Vector3(0, 4, 0) + (0..<20).reduce(Vector3.zero) {
                $0 + Vector3(0, SyntheticMotion.bump(t, at: 1 + 1.5 * Double($1), width: 0.1, height: 16), 0)
            }
        }
        XCTAssertEqual(SyntheticMotion.detect(samples).count, 20)
    }

    func testSmallMovementsAreRejected() {
        let wobble = SyntheticMotion.samples(duration: 10) { t in
            Vector3(3 * sin(6 * t), 2 * cos(9 * t), sin(4 * t))
        }
        XCTAssertTrue(SyntheticMotion.detect(wobble).isEmpty)
        // Fast but tiny: a knock against the cradle.
        let knock = SyntheticMotion.samples(duration: 3) { t in
            Vector3(SyntheticMotion.bump(t, at: 1.5, width: 0.012, height: 18), 0, 0)
        }
        XCTAssertTrue(SyntheticMotion.detect(knock).isEmpty)
    }

    func testRecordingCutMidSwingIsIncomplete() throws {
        let samples = SyntheticMotion.samples(duration: 2.06) { SyntheticMotion.stroke($0, contact: 2) }
        let swing = try XCTUnwrap(SyntheticMotion.detect(samples).first)
        XCTAssertFalse(swing.isComplete)
    }

    func testThresholdIsConfigurable() {
        let samples = SyntheticMotion.samples(duration: 4) { SyntheticMotion.stroke($0, contact: 2, peak: 12) }
        XCTAssertEqual(SyntheticMotion.detect(samples).count, 1)
        var strict = SwingDetectionConfiguration()
        strict.minimumPeakAngularSpeed = 15
        XCTAssertEqual(SyntheticMotion.detect(samples, configuration: strict).count, 0)
    }

    func testDirectionSeenFromAbove() {
        func direction(_ sign: Double) -> SwingDirection? {
            SyntheticMotion.detect(SyntheticMotion.samples(duration: 4) {
                SyntheticMotion.stroke($0, contact: 2, direction: sign)
            }).first?.direction
        }
        // Racket upright: device +y is up, and a positive turn is counterclockwise from above.
        XCTAssertEqual(direction(1), .rightToLeft)
        XCTAssertEqual(direction(-1), .leftToRight)
    }

    func testLivePhasesFollowTheStroke() {
        var detector = SwingDetector()
        var clock = SampleClock(maximumGap: 0.25)
        var seen: [SwingPhase] = []
        for sample in SyntheticMotion.samples(duration: 4, angularVelocity: { SyntheticMotion.stroke($0, contact: 2) }) {
            _ = detector.process(sample, verdict: clock.process(sample.timestamp))
            if seen.last != detector.livePhase { seen.append(detector.livePhase) }
        }
        XCTAssertEqual(seen.first, .ready)
        XCTAssertEqual(Array(seen.suffix(5)), [.acceleration, .estimatedContact, .followThrough, .recovery, .ready])
    }
}

final class MetricTests: XCTestCase {
    func testMeanIsWeightedByTime() {
        func sample(_ t: Double, _ speed: Double) -> MotionSample {
            MotionSample(timestamp: t, attitude: .identity, rotationRate: Vector3(speed, 0, 0),
                         userAcceleration: .zero, gravity: .zero)
        }
        let samples = [sample(0, 0), sample(1, 2), sample(1.5, 2), sample(3, 2)]
        XCTAssertEqual(SwingMath.timeWeightedMean(samples, \.angularSpeed), 5.0 / 3, accuracy: 1e-12)
    }

    func testOrientationVariation() {
        let samples = SyntheticMotion.samples(duration: 1) { _ in Vector3(0, 1.2, 0) }
        XCTAssertEqual(SwingMath.orientationVariation(samples), 1.2, accuracy: 0.02)
    }

    func testCoefficientOfVariation() {
        XCTAssertEqual(ConsistencyReport.variation([5, 5, 5]), 0)
        XCTAssertEqual(ConsistencyReport.variation([8, 10, 12]), 0.2, accuracy: 1e-12)
    }

    func testConsistencyNeedsThreeSwingsAndRewardsRepetition() throws {
        func swings(_ peaks: [Double]) -> [SwingEvent] {
            SyntheticMotion.detect(SyntheticMotion.samples(duration: 3 * Double(peaks.count) + 1) { t in
                peaks.enumerated().reduce(Vector3.zero) {
                    $0 + SyntheticMotion.stroke(t, contact: 2 + 3 * Double($1.offset), peak: $1.element)
                }
            })
        }
        XCTAssertNil(ConsistencyReport(swings: swings([20, 20])))
        let same = try XCTUnwrap(ConsistencyReport(swings: swings([20, 20, 20, 20])))
        let mixed = try XCTUnwrap(ConsistencyReport(swings: swings([12, 25, 14, 30])))
        XCTAssertGreaterThan(same.score, 97)
        XCTAssertLessThan(mixed.score, same.score - 5)
    }
}
