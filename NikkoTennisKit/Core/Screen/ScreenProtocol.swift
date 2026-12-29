import Foundation

/// Messages from the racket phone to a second screen, as JSON. The web page in
/// `webscreen/` reads the same format. Positions are in court axes, metres; times are the
/// racket phone's sensor clock, seconds.
struct ScreenMessage: Codable, Equatable, Sendable {
    var setup: ScreenSetup?
    var state: ScreenState?
    var shot: ScreenShot?
    /// The animated player for the current lesson step.
    var demo: DemoMovie?
    /// The code was wrong.
    var denied: Bool?

    func data() throws -> Data { try JSONEncoder().encode(self) }
}

/// First thing a viewer sends.
struct ScreenHello: Codable, Sendable {
    var code: String
    /// True for a second racket instead of a screen.
    var isPlayer: Bool?
}

struct ScreenSetup: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = ScreenSetup.currentVersion
    var geometry: RacketGeometry
    var handedness: Handedness
}

/// Sent many times a second.
struct ScreenState: Codable, Equatable, Sendable {
    var time: Double
    /// Racket orientation x, y, z, w. Nil without sensor data: then no racket is drawn.
    var orientation: [Double]?
    var hand: [Double]?
    /// What the player should do now.
    var hint: String
    var countdown: Int?
    var isRecording: Bool
    /// When the beeps are due. The last one is the hit.
    var beats: [Double]?
    var missed: Bool
    var ballsIn: Int
    var balls: Int
    /// The shot to show; nil clears the court for the next ball.
    var shotID: UUID?
    var toss: BallToss?
    var lesson: LessonStatus?
    /// Whether to show the animated player.
    var showsDemo: Bool?
    var rally: ScreenRally?
    /// The live player seen by the camera, see `BodyFigure.numbers`.
    var body: [Double]?
    /// Look at the player from close by, to check a position.
    var closeUp: Bool?
}

/// Two players: the screen is divided. The first player's data is in the usual fields.
struct ScreenRally: Codable, Equatable, Sendable {
    var score: RallyScore
    /// The second racket in the first player's court axes.
    var second: RallyRacket?
}

/// The SIMULATED flight, sent once right after the hit so it never stutters.
struct ScreenShot: Codable, Equatable, Sendable {
    static let step = 0.02
    /// From this height on the peak is shown instead of the distance, m.
    static let highFrom = 5.0

    var id: UUID
    var hitTime: Double
    var step = ScreenShot.step
    var points: [[Double]]
    var bounceTime: Double?
    var landing: [Double]?
    var outcome: ShotOutcome
    var title: String
    var speed: Double
    var distance: Double?
    var assisted: Bool
    /// Highest point before the first bounce, m.
    var peak: Double?

    init(_ shot: Shot) {
        id = shot.id
        hitTime = shot.contact.timestamp
        let flight = shot.flight
        let stride = Int((Self.step / BallPath.step).rounded())
        points = Swift.stride(from: 0, to: flight.points.count, by: stride).map { flight.points[$0].rounded }
        bounceTime = flight.bounces.first?.time
        landing = shot.landing?.rounded
        outcome = shot.outcome
        title = shot.outcome.title
        speed = shot.ballSpeed * 3.6
        distance = shot.distance
        assisted = shot.assist.map { $0 != .real } ?? false
        peak = shot.peakHeight
    }

    /// A rally ball in the first player's court axes.
    init(_ ball: RallyBall, id: UUID) {
        self.id = id
        hitTime = ball.hitTime
        step = RallyBall.step
        points = ball.points.map(\.rounded)
        bounceTime = ball.bounceTime
        landing = ball.landing?.rounded
        outcome = ball.outcome
        title = ball.outcome.title
        speed = ball.points.count > 1 ? (ball.points[1] - ball.points[0]).magnitude / RallyBall.step * 3.6 : 0
        assisted = true
    }

    var animation: BallAnimation {
        let path = points.compactMap(Vector3.init(list:))
        let bounce = bounceTime.flatMap { time in
            landing.flatMap(Vector3.init(list:)).map { BallPath.Bounce(time: time, position: $0) }
        }
        return BallAnimation(hitTime: hitTime, points: path, step: step, outcome: outcome, bounce: bounce)
    }
}

extension Quaternion {
    /// x, y, z, w with four decimals, for messages.
    var rounded: [Double] { [x, y, z, w].map { ($0 * 10_000).rounded() / 10_000 } }
}

extension SIMD3 where Scalar == Double {
    /// Millimetres are plenty for drawing and keep messages short.
    var rounded: [Double] { [x, y, z].map { ($0 * 1000).rounded() / 1000 } }

    init?(list: [Double]) {
        guard list.count == 3 else { return nil }
        self.init(list[0], list[1], list[2])
    }
}

/// Turns received messages into smooth pictures. Everything is drawn a moment late, so
/// that uneven network delays don't show.
struct ScreenReceiver: Sendable {
    static let delay = 0.05
    static let trailDuration = 0.6

    private(set) var setup: ScreenSetup?
    private(set) var state: ScreenState?
    private(set) var shot: ScreenShot?
    private(set) var ball: BallAnimation?
    private(set) var wasDenied = false
    private var history: [ScreenState] = []
    /// Local clock minus racket clock, from the fastest message so far.
    private var offset: Double?
    private var lastArrival: Double?

    init() {}

    /// - Parameter now: local clock, seconds.
    mutating func receive(_ data: Data, now: Double) throws {
        let message = try JSONDecoder().decode(ScreenMessage.self, from: data)
        if message.denied == true { wasDenied = true }
        if let setup = message.setup { self.setup = setup }
        if let shot = message.shot {
            self.shot = shot
            ball = shot.animation
        }
        if let state = message.state {
            // The racket app was restarted or the phone rebooted.
            if let last = self.state, state.time < last.time - 1 { history.removeAll(); offset = nil }
            self.state = state
            history.append(state)
            history.removeAll { state.time - $0.time > 1.5 }
            // Creep up slowly, so clocks that run at different speeds stay matched.
            let elapsed = lastArrival.map { now - $0 } ?? 0
            offset = min(offset.map { $0 + elapsed * 0.001 } ?? .infinity, now - state.time)
            lastArrival = now
        }
    }

    /// Racket time to draw at a local time.
    func drawTime(now: Double) -> Double? { offset.map { now - $0 - Self.delay } }

    func isStale(now: Double) -> Bool { lastArrival.map { now - $0 > 1.5 } ?? true }

    func racket(at time: Double) -> (orientation: Quaternion, hand: Vector3)? {
        guard state?.orientation != nil else { return nil }
        let after = history.first { $0.time >= time } ?? history.last
        let before = history.last { $0.time <= time } ?? history.first
        guard let before, let after, let a = Self.pose(before), let b = Self.pose(after) else { return nil }
        let span = after.time - before.time
        let share = span > 0 ? min(max((time - before.time) / span, 0), 1) : 0
        return (Quaternion.slerp(a.0, b.0, share), a.1 + (b.1 - a.1) * share)
    }

    /// ESTIMATED head positions over the last moments, oldest first.
    func trail(at time: Double) -> [Vector3] {
        guard let geometry = setup?.geometry else { return [] }
        return history.filter { $0.time <= time && time - $0.time < Self.trailDuration }.compactMap(Self.pose).map {
            $0.1 + $0.0.act(Vector3(0, geometry.handToHeadCenter, 0))
        }
    }

    /// The ball to draw, unless the court has been cleared for the next one.
    var visibleBall: BallAnimation? { state?.shotID != nil && state?.shotID == shot?.id ? ball : nil }

    private static func pose(_ state: ScreenState) -> (Quaternion, Vector3)? {
        guard let q = state.orientation, q.count == 4, let hand = state.hand.flatMap(Vector3.init(list:)) else { return nil }
        return (Quaternion(w: q[3], x: q[0], y: q[1], z: q[2]).normalized, hand)
    }
}

/// The small part of HTTP needed to hand out one page.
enum ScreenPage {
    /// Path of a GET request, once its header is complete. Nil while more data is needed.
    static func requestedPath(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") else { return nil }
        let parts = text.prefix { $0 != "\r\n" }.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return "" }
        return String(parts[1].prefix { $0 != "?" })
    }

    static func response(status: String, type: String, body: Data) -> Data {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(type); charset=utf-8\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        return Data(header.utf8) + body
    }
}
