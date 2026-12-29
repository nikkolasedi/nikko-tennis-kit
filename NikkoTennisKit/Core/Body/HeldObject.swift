import Foundation

/// The racket, bat or hand in space. ESTIMATED.
struct HeldPose: Equatable, Sendable {
    /// Same axes as `RacketPose`: y along the racket to the tip, z out of the back of the
    /// strings in a forehand.
    var orientation: Quaternion
    /// Middle of the hitting face, body axes, metres.
    var face: Vector3
    /// Angle between the face and the camera, radians; 0 is flat towards it.
    var faceAngle: Double
    /// Seconds since the object itself was last seen. Until then it follows the forearm.
    var age: Double
    /// Where hand and forearm say the object points, length about 1 to 1.5. Zero if unknown.
    var guide = Vector3.zero

    /// The other body in space that gives exactly the same picture: pointing towards the
    /// camera instead of away from it, or the other way round.
    func mirrored(wrist: Vector3) -> HeldPose {
        func flip(_ v: Vector3) -> Vector3 { Vector3(v.x, v.y, -v.z) }
        let tip = flip(orientation.act(.unitY)), normal = -flip(orientation.act(.unitZ))
        var other = self
        other.orientation = Quaternion(columnsX: tip.cross(normal), y: tip, z: normal)
        other.face = wrist + flip(face - wrist)
        return other
    }
}

/// Works out how a flat object is turned from how long and how wide it looks. A face that
/// looks half as wide as it is has turned by 60°.
struct HeldObjectTracker: Sendable {
    var kind: HeldKind
    /// Hand to the far end, full width, hand to the middle of the face; metres.
    private(set) var reach: Double
    private(set) var width: Double
    private(set) var toFace: Double
    private var length: Double
    /// Wrist joint to the middle of the grip, m.
    private static let wristToHand = 0.07

    private var seenLength: Double
    private var seenWidth: Double
    /// Turn from the forearm to the object in the picture, radians.
    private var wristAngle = 0.0
    private var lastSeen: Double?
    private var normal = Vector3(0, 0, 1)
    private var lastTip: Vector3?
    private(set) var pose: HeldPose?

    init(kind: HeldKind, geometry: RacketGeometry = .init()) {
        self.kind = kind
        switch kind {
        case .racket:
            length = geometry.length
            reach = geometry.length - geometry.handOffset
            width = geometry.headWidth
            toFace = geometry.handToHeadCenter
        case .flatObject:
            // A table tennis bat: 26 cm long, 15 cm wide.
            (length, reach, width, toFace) = (0.26, 0.21, 0.15, 0.13)
        case .palm:
            (length, reach, width, toFace) = (0.09, 0.18, 0.075, 0.08)
        }
        seenLength = length
        seenWidth = width
    }

    /// Picks what is really in the hand from everything that was found.
    static func best(_ sightings: [HeldSighting], kind: HeldKind, hand: PicturePoint, scale: Double) -> HeldSighting? {
        let reach = kind == .racket ? 0.65 : 0.4
        return sightings.filter { sighting in
            switch kind {
            // Some bats and pans are taken for small rackets.
            case .racket: guard sighting.kind == .racket else { return false }
            case .flatObject: guard sighting.kind != .palm else { return false }
            case .palm: guard sighting.kind == .palm else { return false }
            }
            // Distance from the hand to the nearest edge, and to the middle.
            let offset = sighting.turned(sighting.center - hand)
            let gapX = max(abs(offset.across) - sighting.width / 2, 0)
            let gapY = max(abs(offset.along) - sighting.height / 2, 0)
            if sighting.kind == .palm { return true }
            return (gapX * gapX + gapY * gapY).squareRoot() / scale < 0.22 && (sighting.center - hand).length / scale < reach
        }.max { $0.confidence < $1.confidence }
    }

    mutating func process(_ reading: BodyReading, body: BodyPose, picture: [BodyJoint: PicturePoint], scale bodyScale: Double, focalLength: Double, handedness: Handedness) -> HeldPose? {
        guard let wristPoint = picture[.wrist(handedness)], let elbowPoint = picture[.elbow(handedness)] else { return nil }
        // A racket held out in front is nearer to the camera and so looks bigger.
        let distance = focalLength / bodyScale
        let scale = bodyScale * distance / max(distance + body[.wrist(handedness)].z, 0.5 * distance)
        let forearm = body[.wrist(handedness)] - body[.elbow(handedness)]
        let forearmPicture = wristPoint - elbowPoint
        let forearmAngle = atan2(forearmPicture.y, forearmPicture.x)
        var axisAngle = forearmAngle + wristAngle

        if let seen = Self.best(reading.held, kind: kind, hand: wristPoint, scale: scale) {
            let line = seen.center - wristPoint
            if line.length > 0.02 * scale {
                axisAngle = atan2(line.y, line.x)
                measure(seen, axisAngle, line.length, scale)
                // Straight down the arm the forearm has no direction in the picture.
                if forearmPicture.length > 0.08 * scale {
                    let turn = Self.wrapped(axisAngle - forearmAngle)
                    wristAngle += Self.wrapped(turn - wristAngle) * 0.5
                }
            }
            lastSeen = reading.time
        }

        // Along the object: the seen part from the picture, the rest towards or away from the camera.
        let along = min(seenLength / length, 1)
        // Which of the two: the one near the last moment and not bent far off the forearm.
        let hidden = (1 - along * along).squareRoot()
        let hint = (body.grip(handedness) ?? .zero) + (forearm.normalized ?? .zero) * 0.5
        let guide = (lastTip ?? .zero) * 1.5 + hint
        let tips = [hidden, -hidden].map { Vector3(cos(axisAngle) * along, sin(axisAngle) * along, $0) }
        let tip = tips.max { $0.dot(guide) < $1.dot(guide) }?.normalized ?? .unitY
        lastTip = tip
        // Out of the face: towards the player's back, turned by what the width tells.
        let angle = acos(min(max(seenWidth / width, 0), 1))
        guard let flat = (Vector3.unitZ - tip * tip.z).normalized else { return pose }
        let options = [Quaternion(axis: tip, angle: angle).act(flat), Quaternion(axis: tip, angle: -angle).act(flat)]
        // Width alone can't tell open from closed. The back of the hand can, roughly: the
        // strings face where the palm faces. Otherwise take the side that fits the last moment.
        let hand = body.handBack(handedness) ?? .zero
        normal = options.max { $0.dot(normal + hand) < $1.dot(normal + hand) } ?? flat
        let new = HeldPose(orientation: Quaternion(columnsX: tip.cross(normal), y: tip, z: normal),
                           face: body[.wrist(handedness)] + tip * (Self.wristToHand + toFace), faceAngle: angle,
                           age: lastSeen.map { reading.time - $0 } ?? .infinity, guide: hint)
        pose = new
        return new
    }

    /// Reads length and width off the box. The object is an oval head on a handle.
    private mutating func measure(_ seen: HeldSighting, _ angle: Double, _ distance: Double, _ scale: Double) {
        if seen.kind == .palm {
            seenLength += (min(distance / scale, length) - seenLength) * 0.4
            seenWidth += (min(seen.width / scale, width) - seenWidth) * 0.4
            return
        }
        // How far the object still leans in the turned close-up.
        let lean = abs(Self.wrapped(angle - seen.angle))
        guard lean < 0.45 else { return }
        let c = cos(lean), s = sin(lean), w = seen.width / scale, h = seen.height / scale
        let headShare = 2 * (reach - toFace) / length
        var along = min(h / c, length), across = w
        // Each side of the box depends a little on the other; three rounds settle it.
        for _ in 0..<3 {
            let halfHead = headShare * along / 2
            // Butt to the middle of the head, sideways.
            let handle = (along - halfHead) * s
            // The box ends at the head on both sides, or on one side at the butt if that sticks out.
            let edge = max(min(w - handle, w / 2), 0)
            across = 2 * max(edge * edge - halfHead * halfHead * s * s, 0).squareRoot() / c
            if lean < 0.03 { across = w }
            across = min(max(across, 0), width)
            let top = (halfHead * halfHead * c * c + across * across / 4 * s * s).squareRoot()
            along = min(max((h - top + halfHead * c) / c, 0.1 * length), length)
        }
        seenLength += (along - seenLength) * 0.6
        seenWidth += (across - seenWidth) * 0.6
    }

    static func wrapped(_ angle: Double) -> Double { atan2(sin(angle), cos(angle)) }
}

/// Decides during calibration what the player holds.
struct HeldObjectVote: Sendable {
    private(set) var pictures = 0
    private var rackets = 0
    private var objects = 0

    mutating func add(_ reading: BodyReading, hand: PicturePoint?, scale: Double?) {
        guard reading.lookedAtHand, let hand, let scale else { return }
        pictures += 1
        if let racket = HeldObjectTracker.best(reading.held, kind: .racket, hand: hand, scale: scale) {
            // Table tennis bats are often taken for rackets, but are far smaller.
            if max(racket.width, racket.height) / scale > 0.38 { rackets += 1 } else { objects += 1 }
        } else if HeldObjectTracker.best(reading.held, kind: .flatObject, hand: hand, scale: scale) != nil {
            objects += 1
        }
    }

    var result: HeldKind {
        guard pictures > 0 else { return .palm }
        if Double(rackets) >= 0.3 * Double(pictures), rackets >= objects { return .racket }
        if Double(rackets + objects) >= 0.3 * Double(pictures) { return .flatObject }
        return .palm
    }
}
