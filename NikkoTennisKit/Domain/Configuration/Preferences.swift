import Foundation

struct Preferences: Codable, Equatable, Sendable {
    static let samplingRates: [Double] = [50, 100]

    var handedness: Handedness = .right
    var racketLength = RacketGeometry().length
    /// Requested sampling rate, Hz. The phone may deliver less.
    var samplingRate = 100.0
    var hapticsEnabled = true
    /// 0...1
    var hapticIntensity = 0.7
    /// rad/s
    var minimumPeakAngularSpeed = SwingDetectionConfiguration().minimumPeakAngularSpeed
    var calibration: CalibrationProfile?

    var geometry: RacketGeometry {
        var geometry = RacketGeometry()
        geometry.length = racketLength
        return geometry
    }

    var detection: SwingDetectionConfiguration {
        var configuration = SwingDetectionConfiguration()
        configuration.minimumPeakAngularSpeed = minimumPeakAngularSpeed
        return configuration
    }

    /// The saved calibration, or perfect alignment clearly marked as an assumption.
    var activeCalibration: CalibrationProfile {
        var active = calibration ?? .assumedAlignment(handedness: handedness)
        active.handedness = handedness // May have been changed since calibrating.
        return active
    }
}
