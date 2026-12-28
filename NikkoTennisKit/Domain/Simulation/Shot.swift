import Foundation

enum HitMode: String, Codable, CaseIterable, Sendable {
    /// A simulated ball arrives on a rhythm; the hit is taken from the swing.
    case automatic
    /// The player presses a volume button at the hit.
    case volumeButton
    /// Swings only, no ball.
    case off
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

/// One hit. The racket is ESTIMATED; the ball is SIMULATED from it.
struct Shot: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var mode: HitMode
    var handedness: Handedness
    var contact: RacketMoment
    /// Seconds from the beat to the hit; negative is early. Only in automatic mode.
    var timingOffset: Double?
    /// The sensors probably reached their limit during the swing.
    var sensorMayHaveClipped: Bool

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

    init(mode: HitMode, handedness: Handedness, contact: RacketMoment, timingOffset: Double?, clipped: Bool) {
        self.mode = mode
        self.handedness = handedness
        self.contact = contact
        self.timingOffset = timingOffset
        sensorMayHaveClipped = clipped
        let feed = BallFeed.forehand(handedness)
        let incoming = feed.path.state(at: feed.arrival)
        let ball = BallPhysics.hit(ballVelocity: incoming.velocity, ballSpin: incoming.spin,
                                   racketVelocity: contact.headVelocity, faceNormal: contact.faceNormal)
        ballPosition = contact.headPosition
        // Drift can put the hand underground; the ball can't start there.
        ballPosition.y = min(max(ballPosition.y, 0.15), 3)
        ballVelocity = ball.velocity
        ballSpin = ball.spin
        let path = BallPath(position: ballPosition, velocity: ballVelocity, spin: ballSpin)
        outcome = path.outcome
        landing = path.bounces.first?.position
        netClearance = path.netClearance
    }

    var flight: BallPath { BallPath(position: ballPosition, velocity: ballVelocity, spin: ballSpin) }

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

/// Where the ball is at a given moment around a shot.
struct BallAnimation: Sendable {
    let hitTime: Double
    let incoming: BallFeed
    let outgoing: BallPath?
    /// Moves the ball onto the racket at the hit. Fades out on both sides, so the
    /// landing point is unchanged.
    let contactShift: Vector3
    let incomingShift: Vector3

    /// - Parameter drawnHead: racket head as drawn at the hit, if it differs from the shot.
    init(hitTime: Double, shot: Shot?, handedness: Handedness, drawnHead: Vector3? = nil) {
        self.hitTime = hitTime
        incoming = .forehand(handedness)
        outgoing = shot?.flight
        let target = drawnHead ?? shot?.ballPosition
        contactShift = shot.map { (target ?? $0.ballPosition) - $0.ballPosition } ?? .zero
        incomingShift = target.map { $0 - BallFeed.forehand(handedness).contactPoint } ?? .zero
    }

    var start: Double { hitTime - incoming.arrival }
    var end: Double { hitTime + (outgoing?.duration ?? incoming.path.duration - incoming.arrival) }

    func position(at time: Double) -> Vector3? {
        guard time >= start, time <= end else { return nil }
        let sinceHit = time - hitTime
        if let outgoing, sinceHit >= 0 {
            return outgoing.position(at: sinceHit) + contactShift * exp(-sinceHit / 0.15)
        }
        let bounce = incoming.path.bounces.first?.time ?? 0
        let pathTime = incoming.arrival + sinceHit
        let share = min(max((pathTime - bounce) / (incoming.arrival - bounce), 0), 1)
        return incoming.path.position(at: pathTime) + incomingShift * (outgoing == nil ? 0 : share)
    }

    /// Path flown since the hit (or since the feed, before it), oldest first.
    func trail(at time: Double, count: Int = 60) -> [Vector3] {
        guard time >= start else { return [] }
        let from = outgoing != nil && time >= hitTime ? hitTime : max(start, time - 0.5)
        let to = min(time, end)
        guard to > from else { return [] }
        return (0..<count).compactMap { position(at: from + (to - from) * Double($0) / Double(count - 1)) }
    }

    /// First bounce of the hit ball, once it has happened.
    func landing(at time: Double) -> Vector3? {
        guard let bounce = outgoing?.bounces.first, time >= hitTime + bounce.time else { return nil }
        return bounce.position
    }
}
