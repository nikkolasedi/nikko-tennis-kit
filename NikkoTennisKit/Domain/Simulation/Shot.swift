import Foundation

enum HitMode: String, Codable, CaseIterable, Sendable {
    /// Beeps set the rhythm; the hit is taken from the swing near the last beep.
    case automatic
    /// The player presses a volume button at the hit.
    case volumeButton
    /// Swings only, no ball.
    case off
}

/// Help for gentle swings. It changes only the SIMULATED ball, never the racket data.
struct BallAssist: Codable, Equatable, Sendable {
    /// Multiplies racket speed when working out the ball.
    var power: Double
    /// Pulls ordinary launch angles towards one that clears the net and lands deep. Steep
    /// shots, up or down, are left alone.
    var lift: Bool
    /// Nil means `deep`.
    var aim: Aim?
    /// Power for hits with the other side of the strings. Nil means the same.
    var backhandPower: Double?

    enum Aim: String, Codable, Sendable {
        case deep, overNet
        /// Keeps the ball playable for two: not too fast, not too slow and inside the court.
        case rally
    }

    static let real = BallAssist(power: 1, lift: false)
    static let powerRange: ClosedRange<Double> = 1...8
    /// How much of the player's own launch angle error is kept with `lift`.
    static let keptAngleError = 0.35
    /// Racket head speed of a relaxed rally forehand, m/s (about 60 km/h).
    static let rallySpeed = 17.0
    /// Ball speeds in a rally, m/s.
    static let rallySpeeds: ClosedRange<Double> = 13...19
    /// Helped balls pass the net with at least this much room, m.
    static let clearance = 0.25
    static let maximumRacketSpeed = 45.0
    /// Launch angles that get full help, and where it has faded to nothing.
    static let fullHelp: ClosedRange<Double> = (-15.0).radians...(30.0).radians
    static let noHelp: ClosedRange<Double> = (-30.0).radians...(50.0).radians

    /// 1 for full help, 0 for none.
    static func help(launchAngle angle: Double) -> Double {
        if angle > fullHelp.upperBound {
            return max(1 - (angle - fullHelp.upperBound) / (noHelp.upperBound - fullHelp.upperBound), 0)
        }
        if angle < fullHelp.lowerBound {
            return max(1 - (fullHelp.lowerBound - angle) / (fullHelp.lowerBound - noHelp.lowerBound), 0)
        }
        return 1
    }

    /// - Parameter faceNormal: out of the screen's side, which faces the net in a backhand.
    func racketVelocity(_ velocity: Vector3, faceNormal: Vector3) -> Vector3 {
        let boosted = velocity * (faceNormal.z < 0 ? backhandPower ?? power : power)
        let speed = boosted.magnitude
        return speed > Self.maximumRacketSpeed ? boosted * (Self.maximumRacketSpeed / speed) : boosted
    }

    /// Left and right stay the player's choice within the court; height is worked out.
    private func rallyVelocity(_ velocity: Vector3, from position: Vector3, spin: Vector3) -> Vector3 {
        let speed = min(max(velocity.magnitude, Self.rallySpeeds.lowerBound), Self.rallySpeeds.upperBound)
        let reach = position.z + 0.65 * Court.halfLength
        let limit = 3.3
        let sideways = min(max(velocity.x / -velocity.z, (-limit - position.x) / reach), (limit - position.x) / reach)
        let level = Vector3(sideways, 0, -1).normalized ?? Vector3(0, 0, -1)
        var best = (velocity: velocity, miss: Double.infinity)
        for degrees in stride(from: 0.0, through: 45, by: 3) {
            let angle = degrees.radians
            let launch = level * (speed * cos(angle)) + .unitY * (speed * sin(angle))
            let path = BallPath(position: position, velocity: launch, spin: spin, maximumBounces: 1, maximumTime: 4)
            guard !path.hitNet, let landing = path.bounces.first?.position else { continue }
            let miss = abs(landing.z + 0.65 * Court.halfLength) + max(0.4 - (path.netClearance ?? 0), 0) * 5
            if miss < best.miss { best = (launch, miss) }
        }
        return best.velocity
    }

    func ballVelocity(_ velocity: Vector3, from position: Vector3, spin: Vector3) -> Vector3 {
        // Only for balls that go towards the net.
        guard lift, velocity.z < -1 else { return velocity }
        if aim == .rally { return rallyVelocity(velocity, from: position, spin: spin) }
        let speed = velocity.magnitude
        let own = asin(min(max(velocity.y / speed, -1), 1))
        let help = Self.help(launchAngle: own)
        guard help > 0 else { return velocity }
        let level = Vector3(velocity.x, 0, velocity.z).normalized ?? Vector3(0, 0, -1)
        func launch(_ angle: Double) -> Vector3 { level * (speed * cos(angle)) + .unitY * (speed * sin(angle)) }

        let options = stride(from: -3.0, through: 48, by: 3).compactMap { degrees -> (angle: Double, depth: Double)? in
            let path = BallPath(position: position, velocity: launch(degrees.radians), spin: spin, maximumBounces: 1, maximumTime: 4)
            guard !path.hitNet, (path.netClearance ?? -1) >= Self.clearance, let landing = path.bounces.first else { return nil }
            return (degrees.radians, landing.position.z)
        }
        // Too slow to get over at any angle: that is the player's to change.
        guard let lowest = options.first else { return velocity }
        let ideal: Double
        switch aim ?? .deep {
        case .deep, .rally:
            // Flat first: take a higher arc only when it is clearly better.
            let target = -0.7 * Court.halfLength
            ideal = options.dropFirst().reduce(lowest) { abs($1.depth - target) < abs($0.depth - target) - 0.3 ? $1 : $0 }.angle
        case .overNet:
            // Just over, so that the speed alone decides how far the ball goes.
            ideal = lowest.angle
        }
        let blended = own + (ideal - own) * help * (1 - Self.keptAngleError)
        // With full help the ball does clear the net.
        let floor = own + (lowest.angle - own) * help
        return launch(max(blended, floor))
    }
}

/// The racket at one instant, in court axes. ESTIMATED.
struct RacketMoment: Codable, Equatable, Sendable {
    /// Sensor time, seconds.
    var timestamp: TimeInterval
    /// Centre of the racket head.
    var headPosition: Vector3
    /// m/s, movement of the hand and rotation together.
    var headVelocity: Vector3
    /// Unit vector out of the face on the screen's side.
    var faceNormal: Vector3
    /// False when the phone hadn't been still recently, so the speed may have drifted.
    var isReliable: Bool

    /// Speed of the head towards the net, m/s.
    var forwardSpeed: Double { -headVelocity.z }
}

/// One hit. The racket is ESTIMATED; the ball is SIMULATED from it. The ball is taken to
/// hang in the middle of the racket face, at rest, at the moment of the hit.
struct Shot: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var mode: HitMode
    var handedness: Handedness
    /// Without any assist.
    var contact: RacketMoment
    /// Seconds from the beat to the hit; negative is early. Only in rhythm mode.
    var timingOffset: Double?
    /// The sensors probably reached their limit during the swing.
    var sensorMayHaveClipped: Bool
    /// Nil in recordings from before it existed.
    var assist: BallAssist?

    // Ball just after the hit: enough to recompute the whole flight.
    var ballPosition: Vector3
    /// m/s
    var ballVelocity: Vector3
    /// rad/s
    var ballSpin: Vector3

    var outcome: ShotOutcome
    var landing: Vector3?
    /// Metres; negative means below the top of the net. Nil if the ball never got there.
    var netClearance: Double?
    /// Highest point of the flight before the first bounce, m. Nil in older recordings.
    var peakHeight: Double?

    init(mode: HitMode, handedness: Handedness, contact: RacketMoment, timingOffset: Double?, clipped: Bool,
         assist: BallAssist, ballAt: Vector3? = nil) {
        self.mode = mode
        self.handedness = handedness
        self.contact = contact
        self.timingOffset = timingOffset
        self.assist = assist
        sensorMayHaveClipped = clipped
        let ball = BallPhysics.hit(ballVelocity: .zero, ballSpin: .zero,
                                   racketVelocity: assist.racketVelocity(contact.headVelocity, faceNormal: contact.faceNormal),
                                   faceNormal: contact.faceNormal)
        ballPosition = ballAt ?? contact.headPosition
        // Drift can put the hand underground; the ball can't start there.
        ballPosition.y = min(max(ballPosition.y, 0.3), 3)
        ballSpin = ball.spin
        // Too much spin would make the bounce unplayable for the other player.
        if assist.aim == .rally, ball.spin.magnitude > 150 { ballSpin = ball.spin * (150 / ball.spin.magnitude) }
        ballVelocity = assist.ballVelocity(ball.velocity, from: ballPosition, spin: ball.spin)
        let path = BallPath(position: ballPosition, velocity: ballVelocity, spin: ballSpin)
        outcome = path.outcome
        landing = path.bounces.first?.position
        netClearance = path.netClearance
        let untilBounce = path.bounces.first.map { Int($0.time / BallPath.step) } ?? path.points.count
        peakHeight = path.points.prefix(max(untilBounce, 1)).map(\.y).max()
    }

    var flight: BallPath { BallPath(position: ballPosition, velocity: ballVelocity, spin: ballSpin) }

    /// A real hit that left more than 75° beside the net's direction.
    var wentAstray: Bool {
        let level = (ballVelocity.x * ballVelocity.x + ballVelocity.z * ballVelocity.z).squareRoot()
        return level > 3 && -ballVelocity.z < level * cos((75.0).radians)
    }

    /// m/s
    var ballSpeed: Double { ballVelocity.magnitude }
    /// Upward angle at which the ball leaves the strings, radians.
    var launchAngle: Double { asin(ballSpeed > 0 ? ballVelocity.y / ballSpeed : 0) }
    /// Horizontal distance from the hit to the first bounce, metres.
    var distance: Double? {
        landing.map { Vector3($0.x - ballPosition.x, 0, $0.z - ballPosition.z).magnitude }
    }
    /// Topspin is positive, backspin negative, rad/s.
    var topspin: Double {
        guard let travel = Vector3(ballVelocity.x, 0, ballVelocity.z).normalized else { return 0 }
        return ballSpin.dot(Vector3.unitY.cross(travel))
    }
}

/// The hit ball at any moment.
struct BallAnimation: Sendable {
    let hitTime: Double
    /// Evenly spaced positions from the hit on.
    let points: [Vector3]
    let step: Double
    let outcome: ShotOutcome
    private let bounce: BallPath.Bounce?
    /// Starts the ball on the racket as drawn. Fades out, so the landing is unchanged.
    private let contactShift: Vector3

    /// - Parameter drawnHead: racket head as drawn at the hit, if it differs from the shot.
    init(hitTime: Double, shot: Shot, drawnHead: Vector3? = nil) {
        let flight = shot.flight
        self.init(hitTime: hitTime, points: flight.points, step: BallPath.step, outcome: shot.outcome,
                  bounce: flight.bounces.first, contactShift: drawnHead.map { $0 - shot.ballPosition } ?? .zero)
    }

    init(hitTime: Double, points: [Vector3], step: Double, outcome: ShotOutcome, bounce: BallPath.Bounce?,
         contactShift: Vector3 = .zero) {
        self.hitTime = hitTime
        self.points = points
        self.step = step
        self.outcome = outcome
        self.bounce = bounce
        self.contactShift = contactShift
    }

    var end: Double { hitTime + Double(max(points.count - 1, 0)) * step }
    /// When the result is known: first bounce, or shortly after hitting the net.
    var decided: Double { min(hitTime + (bounce?.time ?? .infinity), end) }

    /// Nil before the hit. Afterwards the ball stays where it ended up.
    func position(at time: Double) -> Vector3? {
        guard time >= hitTime, let last = points.last else { return nil }
        let exact = (time - hitTime) / step
        let i = min(Int(exact), points.count - 1)
        guard i + 1 < points.count else { return last }
        let onPath = points[i] + (points[i + 1] - points[i]) * (exact - Double(i))
        return onPath + contactShift * exp(-(time - hitTime) / 0.15)
    }

    /// Path flown since the hit, oldest first.
    func trail(at time: Double, count: Int = 60) -> [Vector3] {
        let to = min(time, end)
        guard to > hitTime else { return [] }
        return (0..<count).compactMap { position(at: hitTime + (to - hitTime) * Double($0) / Double(count - 1)) }
    }

    /// First bounce, once it has happened.
    func landing(at time: Double) -> Vector3? {
        guard let bounce, time >= hitTime + bounce.time else { return nil }
        return bounce.position
    }
}
