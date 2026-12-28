import Foundation

enum RallyPlayer: String, Codable, CaseIterable, Sendable {
    /// Their phone runs the match. Plays at positive z.
    case host
    case guest

    var other: RallyPlayer { self == .host ? .guest : .host }
}

/// How the racket gets to the ball.
enum ReachHelp: String, Codable, CaseIterable, Sendable {
    /// The racket goes wherever the ball is. Only the swing counts.
    case justSwing
    /// The player has to walk near the ball; the last bit is automatic. Needs the camera.
    case moveToBall

    /// Largest distance the racket is helped over, m.
    var range: Double { self == .justSwing ? .infinity : 1.2 }
}

/// A ball on its way to a player, in that player's own court axes and in host time.
struct RallyBall: Codable, Equatable, Sendable {
    static let step = 0.02

    var hitTime: Double
    var points: [Vector3]
    var bounceTime: Double?
    var landing: Vector3?
    var outcome: ShotOutcome
    /// When and where to hit it. Nil if it never gets there.
    var arrival: Double?
    var contact: Vector3?

    var animation: BallAnimation {
        let bounce = bounceTime.flatMap { time in landing.map { BallPath.Bounce(time: time, position: $0) } }
        return BallAnimation(hitTime: hitTime, points: points, step: Self.step, outcome: outcome, bounce: bounce)
    }

    /// The same ball seen from the other end of the court.
    var turned: RallyBall {
        var copy = self
        copy.points = points.map(\.acrossTheNet)
        copy.landing = landing?.acrossTheNet
        copy.contact = contact?.acrossTheNet
        return copy
    }
}

extension SIMD3 where Scalar == Double {
    /// Half a turn around the vertical through the middle of the net.
    var acrossTheNet: Self { Self(-x, y, -z) }
}

/// What a phone has to do next. Times are host time.
enum RallyCommand: Codable, Equatable, Sendable {
    /// Toss the ball: hit it at this time.
    case serve(at: Double)
    /// The other player's ball.
    case receive(RallyBall)
    /// Your own ball, or a ball nobody can reach: only watch.
    case watch(RallyBall)
    case pointOver
}

struct RallyScore: Codable, Equatable, Sendable {
    var host = 0
    var guest = 0
    /// Hits in the current rally, and the longest so far.
    var hits = 0
    var best = 0
    /// Latest result, for example "Long. Point for Player 2".
    var message = ""
}

/// The rules of a two-player rally. Runs on the host's phone.
struct RallyMatch: Sendable {
    /// From the start or the end of a point to the next serve, s.
    static let pause = 4.5
    /// Where a player likes to meet the ball, distance from the net and heights, m.
    static let contactDepth = 11.3
    static let depthRange: ClosedRange<Double> = 5.5...14.5
    static let heightRange: ClosedRange<Double> = 0.35...1.6

    enum Phase: Equatable, Sendable {
        case waiting
        case serving(RallyPlayer, at: Double)
        case flying(to: RallyPlayer, arrival: Double)
        case pointOver(next: Double)
    }

    private(set) var phase: Phase = .waiting
    private(set) var score = RallyScore()
    private(set) var server: RallyPlayer = .host

    typealias Commands = [(player: RallyPlayer, command: RallyCommand)]

    /// Both players are ready.
    mutating func start(now: Double) -> Commands { serve(at: now + Self.pause) }

    mutating func stop() { phase = .waiting }

    private mutating func serve(at time: Double) -> Commands {
        phase = .serving(server, at: time)
        score.hits = 0
        return [(server, .serve(at: time)), (server.other, .pointOver)]
    }

    /// - Parameters:
    ///   - shot: in the player's own court axes.
    ///   - time: host time of the hit.
    mutating func hit(by player: RallyPlayer, shot: Shot, time: Double) -> Commands {
        switch phase {
        case .serving(player, _), .flying(to: player, _): break
        default: return [] // Too late, or not this player's ball.
        }
        let flight = shot.flight
        let stride = Int((RallyBall.step / BallPath.step).rounded())
        var ball = RallyBall(hitTime: time,
                             points: Swift.stride(from: 0, to: flight.points.count, by: stride).map { flight.points[$0] },
                             bounceTime: flight.bounces.first?.time, landing: flight.bounces.first?.position, outcome: flight.outcome)
        guard flight.outcome == .good, let meeting = Self.meetingPoint(flight) else {
            let reason = flight.outcome == .good ? "Out of reach" : flight.outcome.title
            return [(player, .watch(ball)), (player.other, .watch(ball.turned))]
                + pointOver(winner: flight.outcome == .good ? player : player.other, reason: reason, at: time + min(flight.duration, 2.5))
        }
        score.hits += 1
        score.best = max(score.best, score.hits)
        score.message = ""
        ball.arrival = time + meeting.time
        ball.contact = meeting.point
        phase = .flying(to: player.other, arrival: time + meeting.time)
        return [(player, .watch(ball)), (player.other, .receive(ball.turned))]
    }

    mutating func miss(by player: RallyPlayer, reason: String, now: Double) -> Commands {
        switch phase {
        case .serving(player, _), .flying(to: player, _): return pointOver(winner: player.other, reason: reason, at: now)
        default: return []
        }
    }

    /// Call a few times a second. Starts the next point and notices phones that fall silent.
    mutating func tick(now: Double) -> Commands {
        switch phase {
        case .pointOver(let next) where now >= next - Self.pause + 1:
            return serve(at: next)
        case .serving(let player, let time) where now > time + 2.5,
             .flying(let player, let time) where now > time + 2.5:
            return pointOver(winner: player.other, reason: "No answer", at: now)
        default:
            return []
        }
    }

    private mutating func pointOver(winner: RallyPlayer, reason: String, at time: Double) -> Commands {
        if winner == .host { score.host += 1 } else { score.guest += 1 }
        score.message = "\(reason). Point for player \(winner == .host ? 1 : 2)"
        server = server.other
        phase = .pointOver(next: time + Self.pause)
        return []
    }

    /// Best moment for the receiver after the first bounce, seen from the hitter.
    static func meetingPoint(_ flight: BallPath) -> (time: Double, point: Vector3)? {
        guard let first = flight.bounces.first?.time else { return nil }
        let last = flight.bounces.dropFirst().first?.time ?? flight.duration
        let begin = Int(first / BallPath.step) + 1, end = min(Int(last / BallPath.step), flight.points.count - 1)
        guard begin < end else { return nil }
        let best = (begin..<end).filter { depthRange.contains(-flight.points[$0].z) && heightRange.contains(flight.points[$0].y) }
            .min { abs(-flight.points[$0].z - contactDepth) < abs(-flight.points[$1].z - contactDepth) }
        return best.map { (Double($0) * BallPath.step, flight.points[$0]) }
    }
}

/// Matches another phone's clock to this one. The fastest message wins, because delays only
/// ever make a clock look late.
struct ClockMatch: Sendable {
    private var offset: Double?
    private var lastSeen: Double?

    init() {}

    /// - Parameters:
    ///   - remote: time in the message.
    ///   - local: own time of arrival.
    mutating func note(remote: Double, local: Double) {
        let elapsed = lastSeen.map { local - $0 } ?? 0
        lastSeen = local
        offset = min(offset.map { $0 + elapsed * 0.001 } ?? .infinity, local - remote)
    }

    func toLocal(_ remote: Double) -> Double? { offset.map { remote + $0 } }
    func toRemote(_ local: Double) -> Double? { offset.map { local - $0 } }
}

/// Racket of the other player, in the receiver's court axes.
struct RallyRacket: Codable, Equatable, Sendable {
    var orientation: Quaternion
    var hand: Vector3

    var turned: RallyRacket {
        RallyRacket(orientation: (Quaternion(axis: .unitY, angle: .pi) * orientation).normalized, hand: hand.acrossTheNet)
    }
}

/// Between the two racket phones, as JSON. Every host message carries the host's time.
struct RallyMessage: Codable, Equatable, Sendable {
    /// Host time when sent.
    var time: Double?
    var racket: RallyRacket?

    // Host to guest.
    var commands: [RallyCommand]?
    var score: RallyScore?
    var reach: ReachHelp?

    // Guest to host.
    var isReady: Bool?
    /// Hit in the guest's own axes, and when, in host time.
    var shot: Shot?
    var hitTime: Double?
    var missed: String?

    func data() throws -> Data { try JSONEncoder().encode(self) }
}
