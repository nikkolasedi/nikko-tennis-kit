import Foundation

/// The player's body at one moment, metres: x to the player's right, y up from the floor,
/// z away from the camera. The camera stands at the net, so z points to the player's back,
/// as on the court. ESTIMATED from one camera and the player's own limb lengths.
struct BodyPose: Equatable, Sendable {
    var time: Double
    var joints: [BodyJoint: Vector3]
    /// Middle of the hips from where the player stood when calibrating: x and z.
    var position: Vector3
    var features: PoseFeatures?
    /// Average speed of the body's joints, m/s.
    var movement: Double
    var confidence: Double
    /// True when a model saw the body in 3D, so depth is more than a guess.
    var hasDepth = false

    /// Direction out of the back of a hand. Nil without knuckles.
    func handBack(_ hand: Handedness) -> Vector3? {
        guard let wrist = joints[.wrist(hand)], let index = joints[.index(hand)], let pinky = joints[.pinky(hand)] else { return nil }
        let palm = (index - wrist).cross(pinky - wrist)
        return (hand == .right ? -palm : palm).normalized
    }

    /// Rough direction of a handle held in the hand, towards its far end: it lies along the
    /// knuckles, from the little finger to the index finger, and leaves the hand forwards.
    func grip(_ hand: Handedness) -> Vector3? {
        guard let wrist = joints[.wrist(hand)], let index = joints[.index(hand)], let pinky = joints[.pinky(hand)],
              let across = (index - pinky).normalized, let forward = ((index + pinky) * 0.5 - wrist).normalized else { return nil }
        return (across + forward * 0.6).normalized
    }

    subscript(_ joint: BodyJoint) -> Vector3 { joints[joint] ?? .zero }
}

/// Turns picture points into a body in space. One camera sees no depth, but a limb of known
/// length that looks short must point towards or away from the camera.
struct BodyTracker: Sendable {
    var lengths: BodyLengths
    /// Focal length in picture heights; tells distance from size.
    var focalLength: Double
    private(set) var pose: BodyPose?
    /// Picture heights per metre at the player.
    private(set) var scale: Double?
    /// Where the player stands when `position` is zero: sideways metres and distance.
    private var home: (x: Double, distance: Double)?
    private var filters: [BodyJoint: (x: SteadyFilter, y: SteadyFilter)] = [:]
    private var depthFilters: [String: Double] = [:]
    private var signs: [String: Double] = [:]
    private var lastTime: Double?
    private(set) var points: [BodyJoint: PicturePoint] = [:]
    private var spaceFilters: [String: Vector3] = [:]
    private var recent: [(time: Double, points: [BodyJoint: PicturePoint])] = []

    init(lengths: BodyLengths, focalLength: Double = 1.3) {
        self.lengths = lengths
        self.focalLength = focalLength
    }

    mutating func setHome() { home = here }

    /// Sets the size of the player in the picture from the standing height.
    mutating func measureScale(height: Double) {
        guard let nose = points[.nose], let left = points[.leftAnkle], let right = points[.rightAnkle] else { return }
        // Nose to ankle joints is about 88% of a person's height.
        scale = (nose - (left + right) * 0.5).length / (0.88 * height)
    }

    /// Length in the picture turned into metres, if the limb is seen from the side.
    func seenLength(_ a: BodyJoint, _ b: BodyJoint) -> Double? {
        guard let scale, let from = points[a], let to = points[b] else { return nil }
        return (to - from).length / scale
    }

    private var here: (x: Double, distance: Double)? {
        guard let scale, let left = points[.leftHip], let right = points[.rightHip] else { return nil }
        return ((left.x + right.x) / 2 / scale, focalLength / scale)
    }

    /// Nil when the body can't be seen.
    @discardableResult
    mutating func process(_ reading: BodyReading) -> BodyPose? {
        guard reading.seesBody else {
            if let last = lastTime, reading.time - last > 0.5 { reset() }
            return nil
        }
        let dt = lastTime.map { reading.time - $0 } ?? 0
        guard lastTime == nil || dt > 0 else { return pose }
        lastTime = reading.time
        for (joint, point) in reading.points where (reading.confidence[joint] ?? 0) > 0.15 {
            var filter = filters[joint] ?? (SteadyFilter(minimumCutoff: 3, speedFactor: 60), SteadyFilter(minimumCutoff: 3, speedFactor: 60))
            points[joint] = PicturePoint(filter.x.next(point.x, dt: dt), filter.y.next(point.y, dt: dt))
            filters[joint] = filter
        }
        updateScale(dt, reading.space)
        guard let scale else { return nil }
        let new = lift(reading, scale, dt)
        pose = new
        return new
    }

    private mutating func reset() {
        filters = [:]
        points = [:]
        recent = []
        pose = nil
        lastTime = nil
        signs = [:]
        depthFilters = [:]
        spaceFilters = [:]
    }

    /// A 3D model knows how much of each limb points towards the camera, so every limb seen
    /// well enough from the side gives the scale.
    private func scale(from space: [BodyJoint: Vector3]) -> Double? {
        func middle(_ a: BodyJoint, _ b: BodyJoint) -> (PicturePoint, Vector3)? {
            guard let p = points[a], let q = points[b], let v = space[a], let w = space[b] else { return nil }
            return ((p + q) * 0.5, (v + w) * 0.5)
        }
        func single(_ a: BodyJoint) -> (PicturePoint, Vector3)? { middle(a, a) }
        let limbs = [(middle(.leftShoulder, .rightShoulder), middle(.leftHip, .rightHip), lengths.torso),
                     (single(.leftHip), single(.leftKnee), lengths.thigh), (single(.rightHip), single(.rightKnee), lengths.thigh),
                     (single(.leftKnee), single(.leftAnkle), lengths.shin), (single(.rightKnee), single(.rightAnkle), lengths.shin)]
        let ratios = limbs.compactMap { from, to, length -> Double? in
            guard let from, let to else { return nil }
            let line = to.1 - from.1, across = (line.x * line.x + line.y * line.y).squareRoot() / max(line.magnitude, 1e-6)
            return across > 0.6 ? (to.0 - from.0).length / (length * across) : nil
        }.sorted()
        return ratios.isEmpty ? nil : ratios[ratios.count / 2]
    }

    /// Nothing looks longer than it is, so the limbs that look longest give the scale.
    private mutating func updateScale(_ dt: Double, _ space: [BodyJoint: Vector3]) {
        if let new = scale(from: space) {
            scale = scale.map { $0 + (new - $0) * (1 - exp(-dt / 0.3)) } ?? new
            return
        }
        func ratio(_ a: BodyJoint, _ b: BodyJoint, _ length: Double) -> Double? {
            guard let from = points[a], let to = points[b] else { return nil }
            return (to - from).length / length
        }
        var ratios = [ratio(.leftHip, .leftKnee, lengths.thigh), ratio(.rightHip, .rightKnee, lengths.thigh),
                      ratio(.leftKnee, .leftAnkle, lengths.shin), ratio(.rightKnee, .rightAnkle, lengths.shin)].compactMap { $0 }
        if let a = points[.leftShoulder], let b = points[.rightShoulder], let c = points[.leftHip], let d = points[.rightHip] {
            ratios.append(((a + b) * 0.5 - (c + d) * 0.5).length / lengths.torso)
        }
        ratios.sort(by: >)
        guard let longest = ratios.first else { return }
        // The very longest is often a measuring error.
        let new = ratios.count > 2 ? (ratios[0] + ratios[1]) / 2 : longest
        guard let old = scale else { scale = new; return }
        let share = 1 - exp(-dt / (new > old ? 0.35 : 1.0))
        scale = old + (new - old) * share
    }

    private mutating func lift(_ reading: BodyReading, _ scale: Double, _ dt: Double) -> BodyPose {
        func flat(_ joint: BodyJoint) -> Vector3? { points[joint].map { Vector3($0.x / scale, $0.y / scale, 0) } }
        let leftHip = flat(.leftHip) ?? .zero, rightHip = flat(.rightHip) ?? .zero
        let middle = (leftHip + rightHip) * 0.5
        var joints: [BodyJoint: Vector3] = [:]

        func known(_ a: BodyJoint, _ b: BodyJoint) -> Vector3? {
            guard let from = reading.space[a], let to = reading.space[b] else { return nil }
            return to - from
        }
        /// Depth of `b` seen from `a`.
        func depth(_ a: BodyJoint, _ b: BodyJoint, _ length: Double, usually sign: Double) -> Double {
            guard let from = flat(a), let to = flat(b) else { return 0 }
            let key = a.rawValue + b.rawValue
            if let line = known(a, b) {
                // The model's own size doesn't matter, only the direction.
                let new = line.z / max(line.magnitude, 1e-6) * length
                let old = depthFilters[key] ?? new
                let value = old + (new - old) * (dt > 0 ? 1 - exp(-dt / 0.02) : 1)
                depthFilters[key] = value
                return value
            }
            // Up to 3% short is measuring error, not depth.
            let seen = min((to - from).magnitude / (length * 0.97), 1)
            let hidden = length * (1 - seen * seen).squareRoot()
            var known = signs[key] ?? sign
            var amount = hidden
            if let near = reading.depth[a], let far = reading.depth[b] {
                let hint = far - near
                if abs(hint) > 0.04 { known = hint > 0 ? 1 : -1 }
                amount = 0.7 * hidden + 0.3 * min(abs(hint), length)
            }
            signs[key] = known
            let old = depthFilters[key] ?? known * amount
            let new = old + (known * amount - old) * (dt > 0 ? 1 - exp(-dt / 0.05) : 1)
            depthFilters[key] = new
            return new
        }

        let hips = depth(.leftHip, .rightHip, lengths.hips, usually: 1)
        joints[.leftHip] = leftHip - middle - Vector3(0, 0, hips / 2)
        joints[.rightHip] = rightHip - middle + Vector3(0, 0, hips / 2)
        let shoulders = depth(.leftShoulder, .rightShoulder, lengths.shoulders, usually: 1)
        let leftShoulder = flat(.leftShoulder) ?? .zero, rightShoulder = flat(.rightShoulder) ?? .zero
        joints[.leftShoulder] = leftShoulder - middle - Vector3(0, 0, shoulders / 2)
        joints[.rightShoulder] = rightShoulder - middle + Vector3(0, 0, shoulders / 2)

        func chain(_ a: BodyJoint, _ b: BodyJoint, _ length: Double, usually sign: Double) {
            guard let start = joints[a], let from = flat(a) else { return }
            // A hidden joint hangs straight down.
            guard let to = flat(b) else { joints[b] = start - Vector3(0, length, 0); return }
            let away = depth(a, b, length, usually: sign)
            guard known(a, b) != nil else { joints[b] = start + (to - from) + Vector3(0, 0, away); return }
            // Nearer to the camera everything looks bigger. With real depth that can be undone.
            let bigger = 1 + (start.z + away) * scale / focalLength
            let place = Vector3(to.x * bigger - middle.x, to.y * bigger - middle.y, start.z + away)
            // A limb keeps its length.
            joints[b] = start + ((place - start).normalized ?? .zero) * length
        }
        for side in [Handedness.left, .right] {
            chain(.shoulder(side), .elbow(side), lengths.upperArm, usually: 1)
            chain(.elbow(side), .wrist(side), lengths.forearm, usually: -1)
        }
        // Knees bend towards the camera, shins back again.
        chain(.leftHip, .leftKnee, lengths.thigh, usually: -1)
        chain(.rightHip, .rightKnee, lengths.thigh, usually: -1)
        chain(.leftKnee, .leftAnkle, lengths.shin, usually: 1)
        chain(.rightKnee, .rightAnkle, lengths.shin, usually: 1)
        let neck = (joints[.leftShoulder, default: .zero] + joints[.rightShoulder, default: .zero]) * 0.5
        // Hands and feet are small, so their shape comes from the model alone.
        for (a, b) in Self.small {
            guard let start = joints[a], let line = known(a, b) else { continue }
            let key = a.rawValue + b.rawValue, old = spaceFilters[key] ?? line
            let new = old + (line - old) * (dt > 0 ? 1 - exp(-dt / 0.03) : 1)
            spaceFilters[key] = new
            joints[b] = start + new
        }
        joints[.nose] = flat(.nose).map { $0 - middle + Vector3(0, 0, neck.z - 0.08) } ?? neck + Vector3(0, 0.25, -0.08)

        let lowest = min(joints[.leftAnkle]?.y ?? 0, joints[.rightAnkle]?.y ?? 0)
        for key in joints.keys { joints[key]?.y -= lowest - 0.06 }

        // Over a quarter of a second and without the rough depth, or noise looks like movement.
        recent.append((reading.time, points))
        recent.removeAll { reading.time - $0.time > 0.25 }
        var movement = 0.0
        if let first = recent.first, reading.time - first.time > 0.1 {
            let distances = points.compactMap { joint, point in first.points[joint].map { (point - $0).length } }
            movement = distances.reduce(0, +) / Double(max(distances.count, 1)) / scale / (reading.time - first.time)
        }
        let place = here ?? (0, 0)
        let start = home ?? place
        let position = Vector3(place.x - start.x, 0, place.distance - start.distance)
        let seen = BodyJoint.main.map { reading.confidence[$0] ?? 0 }
        return BodyPose(time: reading.time, joints: joints, position: position, features: features(joints, reading), movement: movement,
                        confidence: seen.reduce(0, +) / Double(seen.count), hasDepth: !reading.space.isEmpty)
    }

    private static let small: [(BodyJoint, BodyJoint)] = [
        (.leftWrist, .leftIndex), (.leftWrist, .leftPinky), (.rightWrist, .rightIndex), (.rightWrist, .rightPinky),
        (.leftAnkle, .leftHeel), (.leftAnkle, .leftToe), (.rightAnkle, .rightHeel), (.rightAnkle, .rightToe)
    ]

    private func features(_ joints: [BodyJoint: Vector3], _ reading: BodyReading) -> PoseFeatures? {
        guard reading.sees([.leftAnkle, .rightAnkle], atLeast: 0.2),
              let ls = joints[.leftShoulder], let rs = joints[.rightShoulder], let lh = joints[.leftHip], let rh = joints[.rightHip],
              let la = joints[.leftAnkle], let ra = joints[.rightAnkle] else { return nil }
        return PoseFeatures(shoulderTurn: atan2(rs.z - ls.z, rs.x - ls.x), hipTurn: atan2(rh.z - lh.z, rh.x - lh.x),
                            feetAcross: ra.x - la.x, feetInDepth: ra.y - la.y, hipHeight: (lh.y + rh.y) / 2 - min(la.y, ra.y))
    }
}

/// The live player as plain numbers for drawing, court axes: head, then both ends of each
/// bone in the order of `DemoFrame`, so the same shapes can be used.
struct BodyFigure: Codable, Equatable, Sendable {
    var head: Vector3
    var bones: [DemoFrame.Bone]

    /// - Parameter center: where the middle of the player is on the court at `position` zero.
    init(_ pose: BodyPose, center: Vector3) {
        let shift = center + pose.position
        func at(_ joint: BodyJoint) -> Vector3 { pose[joint] + shift }
        let pelvis = (at(.leftHip) + at(.rightHip)) * 0.5
        let neck = (at(.leftShoulder) + at(.rightShoulder)) * 0.5
        head = at(.nose) + Vector3(0, 0.04, 0.08)
        func bone(_ a: BodyJoint, _ b: BodyJoint, _ radius: Double) -> DemoFrame.Bone { .init(from: at(a), to: at(b), radius: radius) }
        bones = [
            .init(from: pelvis, to: neck, radius: 0.11), bone(.leftShoulder, .rightShoulder, 0.065), bone(.leftHip, .rightHip, 0.08),
            bone(.rightShoulder, .rightElbow, 0.042), bone(.rightElbow, .rightWrist, 0.034),
            bone(.leftShoulder, .leftElbow, 0.042), bone(.leftElbow, .leftWrist, 0.034),
            bone(.rightHip, .rightKnee, 0.065), bone(.rightKnee, .rightAnkle, 0.045),
            bone(.leftHip, .leftKnee, 0.065), bone(.leftKnee, .leftAnkle, 0.045)
        ]
    }

    static let radii = [0.11, 0.065, 0.08, 0.042, 0.034, 0.042, 0.034, 0.065, 0.045, 0.065, 0.045]

    var numbers: [Double] { head.rounded + bones.flatMap { $0.from.rounded + $0.to.rounded } }

    init?(numbers: [Double]) {
        guard numbers.count == 3 + 6 * Self.radii.count else { return nil }
        func point(_ i: Int) -> Vector3 { Vector3(numbers[i], numbers[i + 1], numbers[i + 2]) }
        head = point(0)
        bones = Self.radii.indices.map { .init(from: point(3 + 6 * $0), to: point(6 + 6 * $0), radius: Self.radii[$0]) }
    }
}
