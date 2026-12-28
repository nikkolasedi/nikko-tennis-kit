import Foundation

/// One position of player and racket in a demonstration, for a right-hander.
/// Scene axes: x right, y up, z towards the player's back.
struct DemoKey: Sendable {
    var time: Double
    /// From the grip to the tip.
    var tip: Vector3
    /// Out of the side of the strings that hits the ball.
    var face: Vector3
    /// Hand, from its home position, m.
    var hand: Vector3
    /// Turn of the upper body towards the racket side, radians.
    var turn: Double = 0
}

enum Stance: String, Codable, Sendable {
    /// Feet side by side along the baseline.
    case open
    /// Front foot stepped towards the net.
    case closed
}

/// A looped movement shown by the animated player.
enum DemoClip: String, Codable, CaseIterable, Sendable {
    case holdUpright, tipForward, aimAtNet
    case forehand, backhand
    case racketBack, openToNet, pushThrough, finish
    case topspin, backspin

    /// A backhand meets the ball with the other side of the strings.
    var isBackhand: Bool { self == .backhand }

    private static let ready = DemoKey(time: 0, tip: Vector3(-0.1, 0.8, -0.55), face: Vector3(0.1, -0.55, -0.8), hand: Vector3(-0.2, 0.05, -0.2))
    private static let back = DemoKey(time: 0, tip: Vector3(0.45, -0.1, 0.88), face: Vector3(0.25, -0.95, -0.2), hand: Vector3(0.20, -0.05, 0.40), turn: 1.2)
    private static let contact = DemoKey(time: 0, tip: Vector3(0.93, -0.35, 0), face: Vector3(0, -0.05, -1), hand: Vector3(0.15, -0.10, -0.20), turn: 0.3)
    private static let push = DemoKey(time: 0, tip: Vector3(0.95, -0.10, -0.20), face: Vector3(-0.15, 0, -1), hand: Vector3(0.05, 0.05, -0.55), turn: -0.1)
    private static let end = DemoKey(time: 0, tip: Vector3(-0.35, 0.45, 0.80), face: Vector3(-0.2, -0.85, 0.40), hand: Vector3(-0.50, 0.42, -0.12), turn: -0.9)

    private static func at(_ time: Double, _ key: DemoKey) -> DemoKey {
        var key = key
        key.time = time
        return key
    }

    private static func moved(_ key: DemoKey, hand: Vector3 = .zero, face: Vector3? = nil, tip: Vector3? = nil) -> DemoKey {
        var key = key
        key.hand += hand
        key.face = face ?? key.face
        key.tip = tip ?? key.tip
        return key
    }

    /// Times in seconds. The last key equals the first, so the loop is smooth.
    var keys: [DemoKey] {
        let upright = DemoKey(time: 0, tip: .unitY, face: Vector3(0, 0, -1), hand: Vector3(-0.15, 0.10, -0.25))
        let level = DemoKey(time: 0, tip: Vector3(0, 0, -1), face: Vector3(0, -1, 0), hand: Vector3(-0.10, 0, -0.35))
        let hanging = DemoKey(time: 0, tip: Vector3(0.2, -0.75, -0.6), face: Vector3(0, -0.6, 0.75), hand: Vector3(0, -0.25, 0))
        switch self {
        case .holdUpright: return [Self.at(0, hanging), Self.at(1.2, upright), Self.at(3.2, upright), Self.at(4.2, hanging)]
        case .tipForward: return [Self.at(0, upright), Self.at(0.8, upright), Self.at(2, level), Self.at(3.6, level), Self.at(4.6, upright)]
        case .aimAtNet: return [Self.at(0, hanging), Self.at(1.2, level), Self.at(3.2, level), Self.at(4.2, hanging)]
        case .racketBack: return [Self.at(0, Self.ready), Self.at(1.2, Self.back), Self.at(2.6, Self.back), Self.at(3.8, Self.ready)]
        case .openToNet: return [Self.at(0, Self.back), Self.at(0.6, Self.back), Self.at(1.6, Self.contact), Self.at(2.8, Self.contact), Self.at(4, Self.back)]
        case .pushThrough: return [Self.at(0, Self.contact), Self.at(0.6, Self.contact), Self.at(1.6, Self.push), Self.at(2.8, Self.push), Self.at(4, Self.contact)]
        case .finish: return [Self.at(0, Self.push), Self.at(0.6, Self.push), Self.at(1.6, Self.end), Self.at(2.8, Self.end), Self.at(4, Self.push)]
        case .forehand:
            return [Self.at(0, Self.ready), Self.at(0.5, Self.ready), Self.at(1.4, Self.back), Self.at(1.75, Self.contact), Self.at(1.95, Self.push), Self.at(2.3, Self.end), Self.at(2.9, Self.end), Self.at(3.8, Self.ready)]
        case .topspin:
            let low = Self.moved(Self.back, hand: Vector3(0, -0.20, 0))
            let brush = Self.moved(Self.contact, hand: Vector3(0, -0.05, 0), face: Vector3(0, -0.15, -1))
            let high = Self.moved(Self.push, hand: Vector3(0, 0.40, 0.20))
            return [Self.at(0, Self.ready), Self.at(0.5, Self.ready), Self.at(1.4, low), Self.at(1.75, brush), Self.at(1.95, high), Self.at(2.3, Self.end), Self.at(2.9, Self.end), Self.at(3.8, Self.ready)]
        case .backspin:
            let high = Self.moved(Self.back, hand: Vector3(0, 0.40, 0), face: Vector3(0.6, 0.55, -0.6), tip: Vector3(0.5, 0.75, 0.45))
            let cut = Self.moved(Self.contact, hand: Vector3(0, 0.05, 0), face: Vector3(0, 0.25, -1))
            let low = Self.moved(Self.push, hand: Vector3(0, -0.20, 0), face: Vector3(0, 0.40, -0.9))
            return [Self.at(0, Self.ready), Self.at(0.5, Self.ready), Self.at(1.4, high), Self.at(1.8, cut), Self.at(2.1, low), Self.at(2.8, low), Self.at(3.8, Self.ready)]
        case .backhand:
            let back = DemoKey(time: 0, tip: Vector3(-0.45, 0.1, 0.88), face: Vector3(-0.35, -0.75, -0.2), hand: Vector3(-0.70, -0.05, 0.25), turn: -1.2)
            let contact = DemoKey(time: 0, tip: Vector3(-0.93, -0.3, 0), face: Vector3(0, 0, -1), hand: Vector3(-0.60, -0.10, -0.40), turn: -0.6)
            let end = DemoKey(time: 0, tip: Vector3(0.45, 0.75, -0.1), face: Vector3(0.5, 0.2, -0.8), hand: Vector3(0.30, 0.45, -0.35), turn: 0.2)
            return [Self.at(0, Self.ready), Self.at(0.5, Self.ready), Self.at(1.4, back), Self.at(1.8, contact), Self.at(2.3, end), Self.at(2.9, end), Self.at(3.8, Self.ready)]
        }
    }

    var duration: Double { keys.last?.time ?? 1 }

    func frame(at time: Double, handedness: Handedness, stance: Stance = .open) -> DemoFrame {
        let keys = keys
        let t = time.truncatingRemainder(dividingBy: duration)
        let next = keys.firstIndex { $0.time > t } ?? keys.count - 1
        let a = keys[max(next - 1, 0)], b = keys[next]
        let share = b.time > a.time ? (t - a.time) / (b.time - a.time) : 0
        let eased = share * share * (3 - 2 * share)
        let side = handedness == .right ? 1.0 : -1.0
        let orientation = Quaternion.slerp(orientation(a, side), orientation(b, side), eased)
        var hand = a.hand + (b.hand - a.hand) * eased
        hand.x *= side
        return DemoFrame(orientation: orientation, hand: Court.handHome(handedness) + hand,
                         turn: a.turn + (b.turn - a.turn) * eased, side: side, stance: stance)
    }

    private func orientation(_ key: DemoKey, _ side: Double) -> Quaternion {
        let mirror = Vector3(side, 1, 1)
        let tip = (key.tip * mirror).normalized ?? .unitY
        // Racket z is the screen's side, which is the strings' back in a forehand.
        let hittingSide: Double = isBackhand ? 1 : -1
        let mirrored: Vector3 = key.face * mirror
        let wanted: Vector3 = mirrored * hittingSide
        let z = (wanted - tip * wanted.dot(tip)).normalized ?? .unitZ
        return Quaternion(columnsX: tip.cross(z), y: tip, z: z)
    }
}

/// Player and racket at one moment, court axes, ready to draw.
struct DemoFrame: Codable, Equatable, Sendable {
    struct Bone: Codable, Equatable, Sendable {
        var from: Vector3
        var to: Vector3
        var radius: Double
    }

    var orientation: Quaternion
    var hand: Vector3
    var head: Vector3
    var bones: [Bone]

    static let headRadius = 0.11
    /// Always this many bones, so views can reuse their shapes.
    static let boneCount = 11

    init(orientation: Quaternion, hand: Vector3, turn: Double, side: Double, stance: Stance) {
        self.orientation = orientation
        self.hand = hand
        let home = Court.handHome(side > 0 ? .right : .left)
        let center = Vector3(home.x - side * 0.30, 0, home.z + 0.12)
        let body = Quaternion(axis: .unitY, angle: -side * turn)
        let hips = Quaternion(axis: .unitY, angle: -side * turn * 0.5)
        func at(_ x: Double, _ y: Double, _ z: Double, _ rotation: Quaternion) -> Vector3 {
            center + rotation.act(Vector3(x * side, y, z))
        }
        let pelvis = center + Vector3(0, 0.95, 0), neck = center + Vector3(0, 1.45, -0.03)
        let shoulder = at(0.20, 1.40, 0, body), other = at(-0.20, 1.40, 0, body)
        let hip = at(0.11, 0.93, 0, hips), otherHip = at(-0.11, 0.93, 0, hips)
        let foot: Vector3, otherFoot: Vector3
        switch stance {
        case .open: (foot, otherFoot) = (center + Vector3(0.30 * side, 0.04, 0.05), center + Vector3(-0.32 * side, 0.04, 0))
        case .closed: (foot, otherFoot) = (center + Vector3(0.18 * side, 0.04, 0.22), center + Vector3(-0.02 * side, 0.04, -0.42))
        }
        let elbow = Self.joint(shoulder, hand, 0.31, 0.33, bend: Vector3(0.3 * side, -1, 0.5))
        let otherHand = at(-0.28, 1.12, -0.38, body)
        let otherElbow = Self.joint(other, otherHand, 0.30, 0.28, bend: Vector3(-0.3 * side, -1, 0.3))
        let knee = Self.joint(hip, foot, 0.46, 0.47, bend: Vector3(0, 0, -1))
        let otherKnee = Self.joint(otherHip, otherFoot, 0.46, 0.47, bend: Vector3(0, 0, -1))
        head = center + Vector3(0, 1.66, -0.05)
        bones = [
            Bone(from: pelvis, to: neck, radius: 0.11), Bone(from: shoulder, to: other, radius: 0.065),
            Bone(from: hip, to: otherHip, radius: 0.08),
            Bone(from: shoulder, to: elbow, radius: 0.042), Bone(from: elbow, to: hand, radius: 0.034),
            Bone(from: other, to: otherElbow, radius: 0.042), Bone(from: otherElbow, to: otherHand, radius: 0.034),
            Bone(from: hip, to: knee, radius: 0.065), Bone(from: knee, to: foot, radius: 0.045),
            Bone(from: otherHip, to: otherKnee, radius: 0.065), Bone(from: otherKnee, to: otherFoot, radius: 0.045)
        ]
    }

    /// Elbow or knee between two ends, bent towards `bend`.
    private static func joint(_ a: Vector3, _ b: Vector3, _ upper: Double, _ lower: Double, bend: Vector3) -> Vector3 {
        let line = b - a
        let length = line.magnitude
        guard let direction = line.normalized, length < upper + lower else { return a + line * (upper / (upper + lower)) }
        let along = (upper * upper - lower * lower + length * length) / (2 * length)
        let height = max(upper * upper - along * along, 0).squareRoot()
        let sideways = (bend - direction * bend.dot(direction)).normalized ?? .zero
        return a + direction * along + sideways * height
    }
}

extension DemoFrame {
    /// The same player standing elsewhere.
    func moved(by offset: Vector3) -> DemoFrame {
        var copy = self
        copy.hand += offset
        copy.head += offset
        copy.bones = bones.map { Bone(from: $0.from + offset, to: $0.to + offset, radius: $0.radius) }
        return copy
    }
}

/// A whole loop as plain numbers, so a web page can play it.
struct DemoMovie: Codable, Equatable, Sendable {
    static let step = 0.05

    var clip: DemoClip
    var step = DemoMovie.step
    var radii: [Double]
    /// Per picture: racket x, y, z, w; hand; head; then both ends of every bone.
    var frames: [[Double]]

    init(clip: DemoClip, handedness: Handedness, stance: Stance, offset: Vector3) {
        self.clip = clip
        let pictures = stride(from: 0.0, to: clip.duration, by: Self.step).map {
            clip.frame(at: $0, handedness: handedness, stance: stance).moved(by: offset)
        }
        radii = pictures.first?.bones.map(\.radius) ?? []
        frames = pictures.map { frame in
            var numbers = frame.orientation.rounded
            numbers += frame.hand.rounded
            numbers += frame.head.rounded
            for bone in frame.bones {
                numbers += bone.from.rounded
                numbers += bone.to.rounded
            }
            return numbers
        }
    }
}
