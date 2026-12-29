import Foundation

/// One swing seen by the camera.
struct CameraSwing: Equatable, Identifiable, Sendable {
    var id = UUID()
    /// Moment the racket reaches furthest out to its side, taken as the hit.
    var time: Double
    var isForehand: Bool
    /// Highest speed of the middle of the face around the hit, m/s. ESTIMATED.
    var speed: Double
    /// False when only the movement across the picture was seen: then the real speed is at least this.
    var speedHasDepth = false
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
    private struct Entry {
        var time: Double
        /// Middle of the face, from where the player stood at first.
        var face: Vector3
        var wrist: Vector3
        var body: BodyPose
        var held: HeldPose
        var speed: Double
    }

    private var history: [Entry] = []
    private var blockedUntil = -Double.infinity
    private var last: (time: Double, speed: Double)?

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
        history.append(Entry(time: body.time, face: face, wrist: body[.wrist(handedness)], body: body, held: held, speed: now))
        history.removeAll { body.time - $0.time > 1.5 }
        guard body.time > blockedUntil, let top = history.indices.filter({ history[$0].time > blockedUntil }).max(by: { history[$0].speed < history[$1].speed }),
              history[top].speed > minimumSpeed, now < 0.6 * history[top].speed, body.time - history[top].time < 0.5 else { return nil }
        var swing = judge(top, stance)
        // Bringing the racket back after a hard swing can be as fast as a gentle one.
        if let found = swing, let last, found.time - last.time < 1.5, found.speed < 0.65 * last.speed { swing = nil }
        if let swing { last = (swing.time, swing.speed) }
        // A rejected backswing must not hide the swing that follows.
        blockedUntil = body.time + (swing == nil ? 0.02 : 0.6)
        return swing
    }

    /// Movement in the picture; depth is too rough for speed.
    private static func across(_ a: Vector3, _ b: Vector3) -> Double { Vector3(b.x - a.x, b.y - a.y, 0).magnitude }

    /// Decides for every picture whether the racket pointed towards or away from the camera.
    /// Live this is a guess from one moment to the next; over the whole swing the hand gives
    /// many hints, and the racket can only change sides where it lies across the picture.
    private static func settled(_ entries: [Entry]) -> [Entry] {
        guard entries.count > 2 else { return entries }
        let options = entries.map { entry -> [HeldPose] in
            [entry.held, entry.held.mirrored(wrist: entry.wrist)]
        }
        func fit(_ pose: HeldPose) -> Double { pose.orientation.act(.unitY).dot(pose.guide) }
        var best = options[0].map(fit), from: [[Int]] = [[0, 1]]
        for i in entries.indices.dropFirst() {
            var next = [Double](), back = [Int]()
            for now in options[i] {
                let tip = now.orientation.act(.unitY)
                let ways = options[i - 1].indices.map { k -> Double in
                    let step = tip - options[i - 1][k].orientation.act(.unitY)
                    return best[k] - 4 * step.dot(step)
                }
                let k = ways[0] >= ways[1] ? 0 : 1
                next.append(ways[k] + fit(now))
                back.append(k)
            }
            best = next
            from.append(back)
        }
        var k = best[0] >= best[1] ? 0 : 1, result = entries
        for i in entries.indices.reversed() {
            result[i].held = options[i][k]
            result[i].face = options[i][k].face + entries[i].body.position
            k = from[i][k]
        }
        return result
    }

    /// Velocity from everything shortly before and after: a swing is judged when it is
    /// over, so later pictures help too.
    private static func velocity(_ history: [Entry], at index: Int, within window: Double) -> Vector3? {
        let time = history[index].time
        let near = history.filter { abs($0.time - time) <= window + 0.002 }
        guard near.count >= 3 else { return nil }
        let n = Double(near.count), middleT = near.reduce(0) { $0 + $1.time } / n
        let middle = near.reduce(Vector3.zero) { $0 + $1.face } * (1 / n)
        let bottom = near.reduce(0) { $0 + pow($1.time - middleT, 2) }
        guard bottom > 1e-7 else { return nil }
        return near.reduce(Vector3.zero) { $0 + ($1.face - middle) * ($1.time - middleT) } * (1 / bottom)
    }

    private func judge(_ top: Int, _ stance: LearnedPose?) -> CameraSwing? {
        let history = history[top].body.hasDepth ? Self.settled(self.history) : self.history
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
        var speed = hit.speed
        // From shortly before the hit to the fastest moment across the picture.
        let hasDepth = history[reach...top].allSatisfy(\.body.hasDepth)
        if hasDepth {
            let around = history.indices.filter { history[$0].time >= contact.time - 0.1 && history[$0].time <= hit.time }
            // The second highest, because a single misplaced picture makes the highest.
            // A slow swing changes little within a moment, so more pictures can be averaged.
            let window = min(max(0.6 / hit.speed, 0.02), 0.055)
            let speeds = around.compactMap { i in Self.velocity(history, at: i, within: window).map { (time: history[i].time, speed: $0.magnitude) } }
            // A hit goes towards the net. Backswing and recovery go the other way. The wrist
            // tells, because its depth comes from the body model and not from a guess.
            guard let fastest = speeds.max(by: { $0.speed < $1.speed }), let from = around.first, let to = around.last,
                  history[to].wrist.z - history[from].wrist.z < -0.05 else { return nil }
            // Averaged over the moments around the fastest: a single misplaced picture would
            // otherwise always make the swing look faster than it was.
            let near = speeds.filter { abs($0.time - fastest.time) <= 0.022 }
            speed = near.reduce(0) { $0 + $1.speed } / Double(near.count)
        }
        let isSeen = contact.held.age < 0.06
        var path = 0.0
        if let first = history.last(where: { contact.time - $0.time >= 0.025 }), let last = history.first(where: { $0.time - contact.time >= 0.025 }) {
            path = atan2((last.face.y - first.face.y) / (last.time - first.time), speed)
        }
        return CameraSwing(time: contact.time, isForehand: isForehand, speed: speed, speedHasDepth: hasDepth, path: path,
                           shoulderTurn: contact.body.features?.shoulderTurn ?? 0,
                           faceAngle: isSeen ? contact.held.faceAngle : nil, contact: contact.held.face, stance: stance)
    }
}
