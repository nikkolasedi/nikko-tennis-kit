import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class CameraTests: XCTestCase {
    /// Steps two metres to the right and back while turning the racket a little.
    private func path(_ t: Double) -> Vector3 {
        Vector3(2 * (SyntheticStroke.ramp(t, 2, 4) - SyntheticStroke.ramp(t, 7, 9)), 0.03 * sin(5 * t), -0.5 * SyntheticStroke.ramp(t, 3, 4))
    }

    private func orientation(_ t: Double) -> Quaternion {
        Quaternion(axis: .unitY, angle: 0.4 * sin(t)) * SyntheticStroke.forehandBase
    }

    private let lever = RacketGeometry().phoneOffset

    /// - Parameter error: steady sensor error, m/s².
    private func run(camera: Bool, error: Vector3 = Vector3(0.15, 0.05, 0.1), blind: ClosedRange<Double>? = nil) -> [(Double, Vector3)] {
        let calibration = CalibrationProfile.assumedAlignment(handedness: .right)
        let mapper = CoordinateMapper(calibration: calibration, geometry: .init())
        var tracker = TranslationTracker()
        var fusion = CameraFusion()
        // The camera's own world: turned, and with its origin elsewhere.
        let world = Quaternion(axis: .unitY, angle: 2.2)
        let h = 0.001
        var previous: Vector3?
        var pictures: [CameraSample] = []
        func phone(_ t: Double) -> Vector3 { path(t) + orientation(t).act(Vector3(0, lever, 0)) }
        return (0...1000).map { i in
            let t = Double(i) / 100
            let q = orientation(t)
            let change = orientation(t - h).inverse * orientation(t + h)
            let acceleration = (phone(t + h) + phone(t - h) - phone(t) * 2) / (h * h) + error
            let attitude = SyntheticStroke.sceneToReference * q
            let sample = MotionSample(timestamp: t, attitude: attitude, rotationRate: (change.axis ?? .zero) * (change.angle / (2 * h)),
                                      userAcceleration: -q.inverse.act(acceleration) / 9.80665, gravity: attitude.inverse.act(-Vector3.unitZ))
            let arm = mapper.phoneLever(attitude: attitude)
            tracker.process(sample, dt: i == 0 ? nil : 0.01, acceleration: mapper.sceneAcceleration(sample), lever: arm, previousLever: previous ?? arm)
            previous = arm
            fusion.add(time: t, deviceToScene: mapper.referenceToScene * attitude, lever: arm)
            if camera {
                if i % 2 == 0 {
                    pictures.append(CameraSample(timestamp: t, position: world.act(phone(t)) + Vector3(5, 1, -3), orientation: world * q,
                                                 isReliable: !(blind?.contains(t) ?? false)))
                }
                // Pictures arrive 60 ms late.
                while let first = pictures.first, first.timestamp <= t - 0.06 {
                    if let fix = fusion.process(first) { tracker.correct(fix) }
                    pictures.removeFirst()
                }
            }
            return (t, tracker.displacement)
        }
    }

    private func worst(_ track: [(Double, Vector3)]) -> Double {
        track.filter { $0.0 > 0.5 }.map { ($0.1 - path($0.0)).magnitude }.max() ?? 0
    }

    func testCameraFollowsStepsThatSensorsAloneCannot() {
        let without = worst(run(camera: false)), with = worst(run(camera: true))
        print("CAMERA worst error without \(without) m, with \(with) m")
        XCTAssertGreaterThan(without, 0.8)
        XCTAssertLessThan(with, 0.1)
    }

    func testShortBlindnessDuringASwingIsBridged() {
        let error = worst(run(camera: true, blind: 3.0...3.6))
        print("CAMERA with 0.6 s blind \(error) m")
        XCTAssertLessThan(error, 0.25)
    }

    func testCameraWithAnotherIdeaOfUpIsIgnored() {
        var fusion = CameraFusion()
        fusion.add(time: 1, deviceToScene: .identity, lever: .zero)
        XCTAssertNil(fusion.process(CameraSample(timestamp: 1, position: .zero, orientation: Quaternion(axis: .unitX, angle: 0.5), isReliable: true)))
    }
}
