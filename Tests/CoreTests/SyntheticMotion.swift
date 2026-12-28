import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

/// SIMULATED sensor data, for tests only. The app never uses it.
enum SyntheticMotion {
    /// Racket upright, screen towards the player, who faces the reference frame's +y.
    static let upright = Quaternion(columnsX: Vector3(1, 0, 0), y: Vector3(0, 0, 1), z: Vector3(0, -1, 0))

    /// Integrates an angular velocity (rad/s, device axes) into a consistent sample stream.
    static func samples(duration: Double, rate: Double = 100, startTime: Double = 1000,
                        startAttitude: Quaternion = upright, jitter: Double = 0,
                        accelerationRadius: Double = 0.3,
                        angularVelocity: (Double) -> Vector3) -> [MotionSample] {
        var attitude = startAttitude
        var result: [MotionSample] = []
        var time = 0.0
        var generator = SplitMix(state: 42)
        while time <= duration {
            let omega = angularVelocity(time)
            let centripetal = omega.dot(omega) * accelerationRadius / 9.80665
            result.append(MotionSample(
                timestamp: startTime + time, attitude: attitude, rotationRate: omega,
                // Core Motion reports the opposite of the real, inward acceleration.
                userAcceleration: Vector3(0, centripetal, 0),
                gravity: attitude.inverse.act(-Vector3.unitZ)))
            let dt = (1 / rate) * (1 + jitter * (generator.unit() * 2 - 1))
            // Small steps keep the integration accurate at high speed.
            for step in 0..<10 {
                let w = angularVelocity(time + dt * (Double(step) + 0.5) / 10)
                attitude = (attitude * Quaternion(axis: w, angle: w.magnitude * dt / 10)).normalized
            }
            time += dt
        }
        return result
    }

    static func bump(_ t: Double, at center: Double, width: Double, height: Double) -> Double {
        height * exp(-pow((t - center) / width, 2) / 2)
    }

    /// Backswing, short pause, fast forward swing, around the vertical axis.
    static func stroke(_ t: Double, contact: Double, peak: Double = 20, direction: Double = 1) -> Vector3 {
        let back = bump(t, at: contact - 0.75, width: 0.14, height: 5)
        let forward = bump(t, at: contact, width: 0.09, height: peak)
        return Vector3(0, direction * (forward - back), 0)
    }

    static func detect(_ samples: [MotionSample],
                       configuration: SwingDetectionConfiguration = .init()) -> [SwingEvent] {
        var detector = SwingDetector(configuration: configuration)
        var clock = SampleClock(maximumGap: configuration.maximumSampleGap)
        var events: [SwingEvent] = []
        for sample in samples {
            events += detector.process(sample, verdict: clock.process(sample.timestamp))
        }
        return events + detector.finish()
    }

    struct SplitMix {
        var state: UInt64
        mutating func unit() -> Double {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }
}

func assertClose(_ a: Vector3, _ b: Vector3, _ accuracy: Double = 1e-9,
                 file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThan((a - b).magnitude, accuracy, "\(a) is not close to \(b)", file: file, line: line)
}
