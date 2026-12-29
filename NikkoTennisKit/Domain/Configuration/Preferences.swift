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
    /// Backhand power as a multiple of the forehand's. Learned during calibration.
    var backhandRatio = 1.0
    /// Helps ordinary shots over the net.
    var netHelp = true
    var timing = TimingHelp.easy
    /// How the animated player stands.
    var stance = Stance.open
    /// Follows the player's steps with the rear camera.
    var usesCamera = false
    /// Highest level passed per lesson, counted from 1.
    var lessonProgress: [String: Int] = [:]
    /// From one hit to the next in rhythm mode, s.
    var rhythmInterval = ShotConfiguration().interval
    /// Learned by the camera screen.
    var bodyProfile: BodyProfile?
    /// The player's height, m. Camera distances and speeds depend on it.
    var playerHeight = 1.75
    /// Model that finds the body in the camera picture.
    var bodyEngine = BodyEngine.blazePose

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
        backhandRatio = try c.decodeIfPresent(Double.self, forKey: .backhandRatio) ?? d.backhandRatio
        netHelp = try c.decodeIfPresent(Bool.self, forKey: .netHelp) ?? !wasReal
        timing = try c.decodeIfPresent(TimingHelp.self, forKey: .timing) ?? d.timing
        stance = try c.decodeIfPresent(Stance.self, forKey: .stance) ?? d.stance
        usesCamera = try c.decodeIfPresent(Bool.self, forKey: .usesCamera) ?? d.usesCamera
        lessonProgress = try c.decodeIfPresent([String: Int].self, forKey: .lessonProgress) ?? d.lessonProgress
        rhythmInterval = try c.decodeIfPresent(Double.self, forKey: .rhythmInterval) ?? d.rhythmInterval
        // Shape may change between versions; then the player calibrates again.
        bodyProfile = try? c.decodeIfPresent(BodyProfile.self, forKey: .bodyProfile)
        playerHeight = try c.decodeIfPresent(Double.self, forKey: .playerHeight) ?? d.playerHeight
        bodyEngine = try c.decodeIfPresent(BodyEngine.self, forKey: .bodyEngine) ?? d.bodyEngine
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

    var assist: BallAssist { assist(aim: nil, lift: netHelp) }

    func assist(aim: BallAssist.Aim?, lift: Bool = true) -> BallAssist {
        var assist = BallAssist(power: assistPower, lift: lift, aim: aim)
        if abs(backhandRatio - 1) > 0.01 { assist.backhandPower = max(assistPower * backhandRatio, 1) }
        return assist
    }

    /// The saved calibration, or perfect alignment clearly marked as an assumption.
    var activeCalibration: CalibrationProfile {
        var active = calibration ?? .assumedAlignment(handedness: handedness)
        active.handedness = handedness // May have been changed since calibrating.
        return active
    }
}
