import Foundation

/// SIMULATED ball. Constants are typical published values for a hard court and an
/// ordinary racket, not measurements of the player's own equipment.
enum BallPhysics {
    static let radius = 0.033
    static let mass = 0.0577
    static let gravity = 9.80665
    static let airDensity = 1.21
    static let dragCoefficient = 0.55
    /// Moment of inertia divided by mass * radius², for a hollow ball.
    static let inertiaFactor = 0.55
    static let groundRestitution = 0.75
    static let groundFriction = 0.6
    /// Ball speed off a freely held racket relative to approach speed, for a centre hit.
    static let racketRestitution = 0.40
    static let stringFriction = 0.5

    /// m/s². Gravity, air drag and the Magnus force from spin.
    static func acceleration(velocity: Vector3, spin: Vector3) -> Vector3 {
        var result = Vector3(0, -gravity, 0)
        let speed = velocity.magnitude
        guard speed > 0.01 else { return result }
        let k = 0.5 * airDensity * .pi * radius * radius / mass
        result -= velocity * (k * dragCoefficient * speed)
        if let direction = spin.cross(velocity).normalized {
            let surfaceSpeed = spin.magnitude * radius
            let lift = surfaceSpeed / (2 * surfaceSpeed + speed)
            result += direction * (k * lift * speed * speed)
        }
        return result
    }

    /// Bounce off a surface at rest. `normal` points away from the surface.
    static func bounce(velocity: Vector3, spin: Vector3, normal: Vector3,
                       restitution: Double, friction: Double) -> (velocity: Vector3, spin: Vector3) {
        let approach = velocity.dot(normal)
        guard approach < 0 else { return (velocity, spin) }
        // Speed of the touching point across the surface, from travel and spin.
        let slip = velocity - normal * approach - spin.cross(normal) * radius
        // Friction pulls towards rolling but can't exceed its limit.
        var push = -slip * (inertiaFactor / (1 + inertiaFactor))
        let limit = friction * (1 + restitution) * -approach
        if push.magnitude > limit, let direction = push.normalized { push = direction * limit }
        return (velocity - normal * ((1 + restitution) * approach) + push,
                spin - normal.cross(push) / (inertiaFactor * radius))
    }

    /// Ball leaving the strings after a centre hit.
    static func hit(ballVelocity: Vector3, ballSpin: Vector3, racketVelocity: Vector3,
                    faceNormal: Vector3) -> (velocity: Vector3, spin: Vector3) {
        let relative = ballVelocity - racketVelocity
        // Either face can hit: use the one the ball is approaching.
        let normal = relative.dot(faceNormal) < 0 ? faceNormal : -faceNormal
        let result = bounce(velocity: relative, spin: ballSpin, normal: normal,
                            restitution: racketRestitution, friction: stringFriction)
        return (result.velocity + racketVelocity, result.spin)
    }
}

/// A simulated flight, including net contact and bounces.
struct BallPath: Equatable, Sendable {
    struct Bounce: Equatable, Sendable {
        var time: Double
        var position: Vector3
    }

    static let step = 0.005

    private(set) var points: [Vector3] = []
    private(set) var velocities: [Vector3] = []
    private(set) var spins: [Vector3] = []
    private(set) var bounces: [Bounce] = []
    private(set) var hitNet = false
    /// Gap between ball and net where the ball first crossed it, metres.
    private(set) var netClearance: Double?

    var duration: Double { Double(max(points.count - 1, 0)) * Self.step }

    init(position: Vector3, velocity: Vector3, spin: Vector3, maximumBounces: Int = 3, maximumTime: Double = 6) {
        var p = position, v = velocity, w = spin
        points.append(p); velocities.append(v); spins.append(w)
        let dt = Self.step
        for index in 1...Int(maximumTime / dt) {
            let before = p
            // Midpoint method.
            let a = BallPhysics.acceleration(velocity: v, spin: w)
            let middle = v + a * (dt / 2)
            p += middle * dt
            v += BallPhysics.acceleration(velocity: middle, spin: w) * dt

            if before.z * p.z < 0 || (before.z != 0 && p.z == 0) {
                let share = before.z / (before.z - p.z)
                let crossing = before + (p - before) * share
                let clearance = crossing.y - BallPhysics.radius - Court.netHeight(atX: crossing.x)
                if netClearance == nil { netClearance = clearance }
                if clearance < 0, abs(crossing.x) <= Court.netHalfWidth {
                    hitNet = true
                    p = crossing + Vector3(0, 0, before.z > 0 ? 0.04 : -0.04)
                    v = Vector3(v.x * 0.2, min(v.y, 0) * 0.3, v.z * -0.08)
                    w = .zero
                }
            }
            if p.y < BallPhysics.radius, v.y < 0 {
                p.y = BallPhysics.radius
                (v, w) = BallPhysics.bounce(velocity: v, spin: w, normal: .unitY,
                                            restitution: BallPhysics.groundRestitution,
                                            friction: BallPhysics.groundFriction)
                bounces.append(Bounce(time: Double(index) * dt, position: p))
            }
            points.append(p); velocities.append(v); spins.append(w)
            if bounces.count >= maximumBounces { break }
        }
    }

    private func index(_ time: Double) -> (Int, Double) {
        let exact = min(max(time, 0) / Self.step, Double(points.count - 1))
        let lower = min(Int(exact), max(points.count - 2, 0))
        return (lower, exact - Double(lower))
    }

    func position(at time: Double) -> Vector3 {
        let (i, share) = index(time)
        guard i + 1 < points.count else { return points[i] }
        return points[i] + (points[i + 1] - points[i]) * share
    }

    func state(at time: Double) -> (velocity: Vector3, spin: Vector3) {
        let i = index(time).0
        return (velocities[i], spins[i])
    }

    /// Singles rules for a ball hit by the player at positive z.
    var outcome: ShotOutcome {
        if hitNet { return .net }
        guard let landing = bounces.first?.position else { return .long }
        if landing.z > 0 { return .short }
        if landing.z < -(Court.halfLength + BallPhysics.radius) { return .long }
        if abs(landing.x) > Court.singlesHalfWidth + BallPhysics.radius { return .wide }
        return .good
    }
}

/// SIMULATED incoming ball: a gentle feed that bounces once and arrives at a
/// comfortable forehand contact point.
struct BallFeed: Sendable {
    let path: BallPath
    /// Seconds from launch to the contact point.
    let arrival: Double
    let contactPoint: Vector3

    static let rightForehand = BallFeed(contact: Vector3(0.75, 0.95, 11.3))
    static let leftForehand = BallFeed(contact: Vector3(-0.75, 0.95, 11.3))

    static func forehand(_ handedness: Handedness) -> BallFeed {
        handedness == .right ? rightForehand : leftForehand
    }

    private init(contact: Vector3) {
        let start = Vector3(0, 1.2, -11)
        var sideways = contact.x / 2
        var up = 4.0
        func simulate(_ up: Double) -> BallPath {
            BallPath(position: start, velocity: Vector3(sideways, up, 13.5), spin: Vector3(60, 0, 0),
                     maximumBounces: 3, maximumTime: 4)
        }
        /// Time and height at the contact plane, if the ball gets there after one bounce.
        func arrival(_ path: BallPath) -> (time: Double, point: Vector3)? {
            guard let i = path.points.firstIndex(where: { $0.z >= contact.z }) else { return nil }
            let time = Double(i) * BallPath.step
            return path.bounces.filter { $0.time < time }.count == 1 ? (time, path.points[i]) : nil
        }
        // Find the upward speed that brings the ball to the right height, then aim sideways.
        for _ in 0..<3 {
            let options = stride(from: 1.0, through: 9.0, by: 0.05).compactMap { candidate in
                arrival(simulate(candidate)).map { (candidate, abs($0.point.y - contact.y)) }
            }
            up = options.min { $0.1 < $1.1 }?.0 ?? up
            if let reached = arrival(simulate(up)) { sideways *= contact.x / reached.point.x }
        }
        path = simulate(up)
        self.arrival = arrival(path)?.time ?? path.duration
        contactPoint = path.position(at: self.arrival)
    }
}
