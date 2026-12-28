import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class CalibrationTests: XCTestCase {
    private let geometry = RacketGeometry()

    /// Attitude of a phone mounted with the given offset on a racket in the given pose.
    private func attitude(racket: Quaternion, mounting: Quaternion) -> Quaternion { racket * mounting }

    func testUprightRacketIsUprightInScene() {
        let calibration = CalibrationProfile.assumedAlignment(handedness: .right)
        // Whatever Core Motion's heading happens to be, the result is the same.
        for heading in [0.0, 1.0, -2.5, 3.1] {
            let phone = Quaternion(axis: .unitZ, angle: heading) * SyntheticMotion.upright
            let yaw = CoordinateMapper.headingYaw(attitude: phone, calibration: calibration)
            let pose = CoordinateMapper(calibration: calibration, geometry: geometry, headingYaw: yaw).pose(attitude: phone)
            assertClose(pose.orientation.act(.unitY), Vector3(0, 1, 0), 1e-7)
            assertClose(pose.orientation.act(.unitZ), Vector3(0, 0, 1), 1e-7)
            assertClose(pose.headCenter, Vector3(0, geometry.handToHeadCenter, 0), 1e-7)
        }
    }

    func testTippingForwardMovesHeadAwayFromPlayer() {
        let calibration = CalibrationProfile.assumedAlignment(handedness: .right)
        let tipped = SyntheticMotion.upright * Quaternion(axis: .unitX, angle: -.pi / 2)
        let mapper = CoordinateMapper(calibration: calibration, geometry: geometry)
        assertClose(mapper.pose(attitude: tipped).headCenter, Vector3(0, 0, -geometry.handToHeadCenter), 1e-7)
        XCTAssertEqual(CoordinateMapper.headingYaw(attitude: tipped, calibration: calibration), 0, accuracy: 1e-7)
    }

    func testSolverRecoversMountingOffset() throws {
        let offsets = [Quaternion.identity, Quaternion(axis: .unitY, angle: (15.0).radians),
                       Quaternion(axis: Vector3(1, -2, 0.5), angle: (20.0).radians)]
        for mounting in offsets {
            let upright = attitude(racket: SyntheticMotion.upright, mounting: mounting)
            let end = attitude(racket: SyntheticMotion.upright * Quaternion(axis: .unitX, angle: -1.4), mounting: mounting)
            let profile = try CalibrationSession.solve(
                uprightAttitude: upright, uprightGravity: upright.inverse.act(-Vector3.unitZ),
                endAttitude: end, handedness: .left).get()
            XCTAssertLessThan(profile.deviceToRacket.angle(to: mounting), 1e-6)
            XCTAssertEqual(profile.handedness, .left)
        }
    }

    func testSolverRejectsWrongMovement() {
        let upright = SyntheticMotion.upright
        func solve(_ movement: Quaternion) -> Result<CalibrationProfile, CalibrationFailure> {
            CalibrationSession.solve(uprightAttitude: upright, uprightGravity: upright.inverse.act(-Vector3.unitZ),
                                     endAttitude: upright * movement, handedness: .right)
        }
        // Twisted around its own axis.
        XCTAssertThrowsError(try solve(Quaternion(axis: .unitY, angle: 1.5)).get()) {
            XCTAssertEqual($0 as? CalibrationFailure, .movementNotStraight)
        }
        // Tipped back towards the player: looks like a phone mounted back to front.
        XCTAssertThrowsError(try solve(Quaternion(axis: .unitX, angle: 1.5)).get()) {
            XCTAssertEqual($0 as? CalibrationFailure, .mountingOffsetTooLarge(degrees: 180))
        }
    }

    func testGuidedSessionFinishesFromSampleStream() {
        var session = CalibrationSession(handedness: .right)
        let samples = SyntheticMotion.samples(duration: 6, accelerationRadius: 0) { t in
            // Still for 2 s, tip forward by about 90 degrees, still again.
            Vector3(-SyntheticMotion.bump(t, at: 2.8, width: 0.25, height: .pi / 2 / (0.25 * (2 * Double.pi).squareRoot())), 0, 0)
        }
        samples.forEach { session.process($0) }
        guard case .finished(let profile) = session.step else { return XCTFail("\(session.step)") }
        XCTAssertLessThan(profile.mountingOffset, (1.0).radians)
        XCTAssertEqual(profile.source, .guidedCalibration)
    }

    func testGuidedSessionRejectsFlatPhone() {
        var session = CalibrationSession(handedness: .right)
        SyntheticMotion.samples(duration: 3, startAttitude: .identity) { _ in .zero }.forEach { session.process($0) }
        XCTAssertEqual(session.step, .failed(.notUpright))
    }

    func testGuidedSessionWaitsWhileMoving() {
        var session = CalibrationSession(handedness: .right)
        SyntheticMotion.samples(duration: 3) { _ in Vector3(0, 1, 0) }.forEach { session.process($0) }
        XCTAssertEqual(session.step, .holdUpright(progress: 0))
    }
}
