import Foundation

/// One swing seen by the camera.
struct CameraSwing: Equatable, Identifiable, Sendable {
    var id = UUID()
    /// Moment the racket reaches furthest out to its side, taken as the hit.
    var time: Double
    var isForehand: Bool
    /// Speed of the middle of the face, m/s. ESTIMATED: movement straight towards the camera
    /// is hard to see, so the real speed is at least this.
    var speed: Double
    /// Upward path at the hit, radians. Positive is low to high.
    var path: Double
    /// Turn of the shoulders at the hit, radians; positive to the player's right.
    var shoulderTurn: Double
    /// Angle between face and camera at the hit, radians. Nil when it wasn't seen close enough to the hit.
    var faceAngle: Double?
    /// Middle of the face at the hit, body axes.
    var contact: Vector3
    var stance: LearnedPose?

    /// Racket at the hit for the SIMULATED ball, court axes.
    /// - Parameter shift: from body to court axes.
    func moment(shift: Vector3) -> RacketMoment {
        // A racket swings on an arc: the speed seen across the picture just after the hit is
        // about the speed it had towards the net. Turned shoulders send the ball sideways.
        let sideways = min(max(shoulderTurn * 0.3, -0.26), 0.26)
        let rise = min(max(path, -0.6), 0.9)
        let level = Vector3(sin(sideways), 0, -cos(sideways))
        let velocity = level * (speed * cos(rise)) + .unitY * (speed * sin(rise))
        // Only the size of the face angle is seen, not open or closed, so the ball gets a square face.
        let towardsNet = Vector3(sin(sideways), 0.05, -cos(sideways)).normalized ?? Vector3(0, 0, -1)
        // The racket's z axis comes out of the back of the strings in a forehand.
        let normal = isForehand ? -towardsNet : towardsNet
        return RacketMoment(timestamp: time, headPosition: contact + shift, headVelocity: velocity, faceNormal: normal, isReliable: faceAngle != nil)
    }
}

/// Finds swings in the movement of the racket face or hand.
struct CameraSwingDetector: Sendable {
    /// Speed that starts a swing, m/s.
    var minimumSpeed: Double
    var handedness: Handedness
    private var history: [(time: Double, face: Vector3, body: BodyPose, held: HeldPose, speed: Double)] = []
    private var blockedUntil = -Double.infinity

    init(kind: HeldKind, handedness: Handedness) {
        minimumSpeed = kind == .racket ? 6 : 3.5
        self.handedness = handedness
    }

    private(set) var speed = 0.0

    mutating func process(body: BodyPose, held: HeldPose, stance: LearnedPose?) -> CameraSwing? {
        let face = held.face + body.position
        var now = 0.0
        // Over about 50 ms, so that one misplaced joint isn't a swing.
        if let old = history.last(where: { body.time - $0.time >= 0.04 }), body.time - old.time < 0.2 {
            now = Self.across(old.face, face) / (body.time - old.time)
        }
        speed = now
        history.append((body.time, face, body, held, now))
        history.removeAll { body.time - $0.time > 1.5 }
        guard body.time > blockedUntil, let top = history.indices.filter({ history[$0].time > blockedUntil }).max(by: { history[$0].speed < history[$1].speed }),
              history[top].speed > minimumSpeed, now < 0.6 * history[top].speed, body.time - history[top].time < 0.5 else { return nil }
        let swing = judge(top, stance)
        // A rejected backswing must not hide the swing that follows.
        blockedUntil = body.time + (swing == nil ? 0.02 : 0.6)
        return swing
    }

    /// Movement in the picture; depth is too rough for speed.
    private static func across(_ a: Vector3, _ b: Vector3) -> Double { Vector3(b.x - a.x, b.y - a.y, 0).magnitude }

    private func judge(_ top: Int, _ stance: LearnedPose?) -> CameraSwing? {
        let hit = history[top]
        guard let before = history.last(where: { hit.time - $0.time >= 0.04 }) else { return nil }
        let side: Double = handedness == .right ? 1 : -1
        let move = hit.face - before.face
        // Turn of the shoulders to the racket side before the swing; negative for a backhand.
        let earlier = history.filter { hit.time - $0.time < 0.6 && $0.time <= hit.time }
        let turns = earlier.compactMap { $0.body.features?.shoulderTurn }.map { $0 * side }
        let most = turns.max() ?? 0, least = turns.min() ?? 0
        let towardsOther = move.x * side < 0
        let isForehand: Bool
        if towardsOther, most > 0.2 { isForehand = true }
        else if !towardsOther, least < -0.2 { isForehand = false }
        // Without a turn it is a backswing, or a swing with the arm only: those must be fast.
        else if hit.speed > 1.6 * minimumSpeed, towardsOther { isForehand = true }
        else { return nil }
        // The camera looks at the player from the net, so the racket seems fastest only after
        // the hit, when it crosses the body. At the hit it points out to the side.
        let out = isForehand ? side : -side
        let reach = history.indices.filter { $0 <= top && hit.time - history[$0].time < 0.6 }
            .max { history[$0].held.face.x * out < history[$1].held.face.x * out } ?? top
        let contact = history[reach]
        var path = 0.0
        if let first = history.last(where: { contact.time - $0.time >= 0.025 }), let last = history.first(where: { $0.time - contact.time >= 0.025 }) {
            path = atan2((last.face.y - first.face.y) / (last.time - first.time), hit.speed)
        }
        return CameraSwing(time: contact.time, isForehand: isForehand, speed: hit.speed, path: path,
                           shoulderTurn: contact.body.features?.shoulderTurn ?? 0,
                           faceAngle: contact.held.age < 0.06 ? contact.held.faceAngle : nil, contact: contact.held.face, stance: stance)
    }
}
