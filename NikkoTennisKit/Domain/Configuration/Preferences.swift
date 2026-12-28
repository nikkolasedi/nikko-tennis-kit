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
    var hitMode: HitMode = .automatic
    var soundEnabled = true
    var phoneOffset = RacketGeometry().phoneOffset
    /// Racket speed multiplier for the ball; 1 is real. Learned during calibration.
    var assistPower = 3.0
    /// Helps ordinary shots over the net.
    var netHelp = true
    /// From one hit to the next in rhythm mode, s.
    var rhythmInterval = ShotConfiguration().interval

    init() {}

    /// Settings saved by an older version keep their values; new ones get defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        handedness = try c.decodeIfPresent(Handedness.self, forKey: .handedness) ?? d.handedness
        racketLength = try c.decodeIfPresent(Double.self, forKey: .racketLength) ?? d.racketLength
        samplingRate = try c.decodeIfPresent(Double.self, forKey: .samplingRate) ?? d.samplingRate
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? d.hapticsEnabled
        hapticIntensity = try c.decodeIfPresent(Double.self, forKey: .hapticIntensity) ?? d.hapticIntensity
        minimumPeakAngularSpeed = try c.decodeIfPresent(Double.self, forKey: .minimumPeakAngularSpeed) ?? d.minimumPeakAngularSpeed
        calibration = try c.decodeIfPresent(CalibrationProfile.self, forKey: .calibration)
        hitMode = try c.decodeIfPresent(HitMode.self, forKey: .hitMode) ?? d.hitMode
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? d.soundEnabled
        phoneOffset = try c.decodeIfPresent(Double.self, forKey: .phoneOffset) ?? d.phoneOffset
        // Version 0.3 had one switch for both kinds of help.
        let wasReal = try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Bool.self, forKey: .assistEnabled) == false
        assistPower = wasReal ? 1 : try c.decodeIfPresent(Double.self, forKey: .assistPower) ?? d.assistPower
        netHelp = try c.decodeIfPresent(Bool.self, forKey: .netHelp) ?? !wasReal
        rhythmInterval = try c.decodeIfPresent(Double.self, forKey: .rhythmInterval) ?? d.rhythmInterval
    }

    var geometry: RacketGeometry {
        var geometry = RacketGeometry()
        geometry.length = racketLength
        geometry.phoneOffset = phoneOffset
        return geometry
    }

    var detection: SwingDetectionConfiguration {
        var configuration = SwingDetectionConfiguration()
        configuration.minimumPeakAngularSpeed = minimumPeakAngularSpeed
        return configuration
    }

    private enum OldKeys: String, CodingKey { case assistEnabled }

    var assist: BallAssist { BallAssist(power: assistPower, lift: netHelp) }

    /// The saved calibration, or perfect alignment clearly marked as an assumption.
    var activeCalibration: CalibrationProfile {
        var active = calibration ?? .assumedAlignment(handedness: handedness)
        active.handedness = handedness // May have been changed since calibrating.
        return active
    }
}
