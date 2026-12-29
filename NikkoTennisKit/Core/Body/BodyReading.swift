import Foundation

/// Joints the camera can see. "Left" and "right" are the player's own.
enum BodyJoint: String, Codable, CaseIterable, Sendable {
    case nose
    case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle
    // Only from BlazePose: knuckles and feet.
    case leftIndex, rightIndex, leftPinky, rightPinky, leftHeel, rightHeel, leftToe, rightToe

    static func shoulder(_ h: Handedness) -> BodyJoint { h == .right ? .rightShoulder : .leftShoulder }
    static func elbow(_ h: Handedness) -> BodyJoint { h == .right ? .rightElbow : .leftElbow }
    static func wrist(_ h: Handedness) -> BodyJoint { h == .right ? .rightWrist : .leftWrist }
    static func index(_ h: Handedness) -> BodyJoint { h == .right ? .rightIndex : .leftIndex }
    static func pinky(_ h: Handedness) -> BodyJoint { h == .right ? .rightPinky : .leftPinky }
    /// Found by every model.
    static let main: [BodyJoint] = [.nose, .leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist] + [.leftHip, .rightHip] + legs
    static let essential: [BodyJoint] = [.leftShoulder, .rightShoulder, .leftHip, .rightHip]
    static let legs: [BodyJoint] = [.leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
}

/// A point in the camera picture seen from the player's side: x to the player's right,
/// y up, origin in the middle of the picture. The picture is 1 unit high.
struct PicturePoint: Equatable, Sendable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    static func + (a: Self, b: Self) -> Self { Self(a.x + b.x, a.y + b.y) }
    static func - (a: Self, b: Self) -> Self { Self(a.x - b.x, a.y - b.y) }
    static func * (a: Self, s: Double) -> Self { Self(a.x * s, a.y * s) }
    var length: Double { (x * x + y * y).squareRoot() }
}

/// What the camera saw at one moment. MEASURED, apart from `depth`.
struct BodyReading: Sendable {
    /// Seconds, same clock as the motion sensors.
    var time: Double
    var points: [BodyJoint: PicturePoint] = [:]
    /// 0...1
    var confidence: [BodyJoint: Double] = [:]
    /// Rough distance from the camera in metres, from Apple's 3D body model. It is slower
    /// than the picture and only used to tell front from back.
    var depth: [BodyJoint: Double] = [:]
    /// Shape of the body in metres around the hips, from a model that sees in 3D. Axes as in `BodyPose`.
    var space: [BodyJoint: Vector3] = [:]
    /// Objects near the playing hand.
    var held: [HeldSighting] = []
    /// False when nobody looked, which at rest happens in most pictures.
    var lookedAtHand = true

    func sees(_ joints: [BodyJoint], atLeast limit: Double = 0.3) -> Bool {
        joints.allSatisfy { points[$0] != nil && (confidence[$0] ?? 0) >= limit }
    }

    var seesBody: Bool { sees(BodyJoint.essential) }
    var seesWholeBody: Bool { seesBody && sees([.nose] + BodyJoint.legs) }
}

/// Something the picture shows in or near the playing hand.
struct HeldSighting: Equatable, Sendable {
    enum Kind: String, Sendable {
        case racket
        /// Any other known object, such as a bat, bowl or disc.
        case object
        /// The bare hand: wrist to knuckles.
        case palm
    }

    var kind: Kind
    var confidence: Double
    /// Middle of the box around it; for a palm, the middle of the knuckles.
    var center: PicturePoint
    /// Size across and along `angle`. For a palm, `width` is the distance between the outer knuckles.
    var width: Double
    var height: Double
    /// The close-up is turned so that the object stands upright in it; this is the direction
    /// in the picture that was up, radians. A box around a slanted racket says little about
    /// how wide it looks, a box around an upright one says it exactly.
    var angle = Double.pi / 2

    /// A picture offset split into across and along.
    func turned(_ p: PicturePoint) -> (across: Double, along: Double) {
        (p.x * sin(angle) - p.y * cos(angle), p.x * cos(angle) + p.y * sin(angle))
    }
}

/// Where to look for the held object in the next picture.
struct HeldAim: Sendable {
    private var last: (time: Double, angle: Double)?
    private var turning = 0.0

    init() {}

    mutating func found(_ sighting: HeldSighting, wrist: PicturePoint, time: Double) {
        let line = sighting.center - wrist
        guard line.length > 1e-6 else { return }
        let angle = atan2(line.y, line.x)
        if let last, time > last.time, time - last.time < 0.1 {
            turning = HeldObjectTracker.wrapped(angle - last.angle) / (time - last.time)
        } else { turning = 0 }
        last = (time, angle)
    }

    /// Direction of the object expected at `time`, from its turning; the forearm's if it was lost.
    func angle(at time: Double, wrist: PicturePoint, elbow: PicturePoint) -> Double {
        if let last, time - last.time < 0.15 { return last.angle + turning * min(time - last.time, 0.05) }
        return atan2(wrist.y - elbow.y, wrist.x - elbow.x)
    }
}

/// Steady when still, quick when moving ("1 euro filter").
struct SteadyFilter: Sendable {
    var minimumCutoff: Double
    var speedFactor: Double
    private(set) var value: Double?
    private var speed = 0.0

    init(minimumCutoff: Double, speedFactor: Double) {
        self.minimumCutoff = minimumCutoff
        self.speedFactor = speedFactor
    }

    mutating func next(_ new: Double, dt: Double) -> Double {
        guard let old = value, dt > 0 else { value = new; return new }
        func share(_ cutoff: Double) -> Double { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }
        speed += ((new - old) / dt - speed) * share(2)
        let result = old + (new - old) * share(minimumCutoff + speedFactor * abs(speed))
        value = result
        return result
    }
}
