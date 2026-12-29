import Foundation
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

/// A made-up player in front of a made-up camera, to test the camera chain without one.
struct SyntheticPlayer {
    var height = 1.80
    var distance = 3.2
    var cameraHeight = 1.0
    var focalLength = 1.3
    /// Of picture points, in picture heights. 0.003 is about 3 pixels in 1080.
    var noise = 0.002
    /// Of the rough depth, m.
    var depthNoise = 0.06
    /// Error of a 3D model's joints, m. Nil leaves the 3D shape out, as with Apple's model.
    var spaceNoise: Double?
    /// Half the picture's width; joints outside are not seen.
    var halfWidth = 0.89
    var generator = SplitMix(seed: 7)

    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// Feet as right and left ankle: x and z.
    struct Pose {
        var shoulders = 0.0, hips = 0.0
        var right = (x: 0.12, z: 0.0), left = (x: -0.12, z: 0.0)
        var drop = 0.0
        /// Hands relative to their shoulder.
        var rightHand = Vector3(0.05, -0.55, 0), leftHand = Vector3(-0.05, -0.55, 0)
    }

    static let poses: [BodyCalibration.Step: Pose] = [
        .sideRight: Pose(shoulders: 1.45, hips: 1.4, right: (0, 0.15), left: (0, -0.15)),
        .sideLeft: Pose(shoulders: -1.45, hips: -1.4, right: (0, -0.15), left: (0, 0.15)),
        .openStance: Pose(shoulders: 1.0, hips: 0.4, right: (0.32, 0.02), left: (-0.32, 0)),
        .closedStance: Pose(shoulders: 1.1, hips: 0.8, right: (0.12, 0.2), left: (0, -0.42)),
        .squat: Pose(right: (0.2, 0), left: (-0.2, 0), drop: 0.3),
        .armsOut: Pose(rightHand: Vector3(0.57, 0, 0), leftHand: Vector3(-0.57, 0, 0)),
        .holdObject: Pose(rightHand: Vector3(0.2, 0.15, -0.3))
    ]

    static func joints(_ pose: Pose, height: Double) -> [BodyJoint: Vector3] {
        let l = BodyLengths(height: height)
        let hipHeight = 0.06 + l.thigh + l.shin - 0.005 - pose.drop
        let pelvis = Vector3(0, hipHeight, 0), neck = pelvis + Vector3(0, l.torso, 0)
        func across(_ width: Double, _ turn: Double) -> Vector3 { Vector3(cos(turn), 0, sin(turn)) * (width / 2) }
        let rs = neck + across(l.shoulders, pose.shoulders), ls = neck - across(l.shoulders, pose.shoulders)
        let rh = pelvis + across(l.hips, pose.hips), lh = pelvis - across(l.hips, pose.hips)
        func bend(_ a: Vector3, _ b: Vector3, _ first: Double, _ second: Double, _ way: Vector3) -> (Vector3, Vector3) {
            let line = b - a, length = min(line.magnitude, (first + second) * 0.999), direction = line.normalized ?? .unitY
            let along = (first * first - second * second + length * length) / (2 * length)
            let up = max(first * first - along * along, 0).squareRoot()
            let side = (way - direction * way.dot(direction)).normalized ?? .zero
            return (a + direction * along + side * up, a + direction * length)
        }
        let (rk, ra) = bend(rh, Vector3(pose.right.x, 0.06, pose.right.z), l.thigh, l.shin, Vector3(0, 0, -1))
        let (lk, la) = bend(lh, Vector3(pose.left.x, 0.06, pose.left.z), l.thigh, l.shin, Vector3(0, 0, -1))
        let (re, rw) = bend(rs, rs + pose.rightHand, l.upperArm, l.forearm, Vector3(0.2, -1, 0.3))
        let (le, lw) = bend(ls, ls + pose.leftHand, l.upperArm, l.forearm, Vector3(-0.2, -1, 0.3))
        return [.nose: Vector3(0, 0.06 + 0.88 * height, -0.09) - Vector3(0, pose.drop, 0), .rightShoulder: rs, .leftShoulder: ls, .rightHip: rh, .leftHip: lh,
                .rightKnee: rk, .leftKnee: lk, .rightAnkle: ra, .leftAnkle: la, .rightElbow: re, .rightWrist: rw, .leftElbow: le, .leftWrist: lw]
    }

    func project(_ p: Vector3) -> PicturePoint {
        PicturePoint(p.x * focalLength / (distance + p.z), (p.y - cameraHeight) * focalLength / (distance + p.z))
    }

    private mutating func random(_ size: Double) -> Double {
        (0..<3).reduce(0) { sum, _ in sum + Double.random(in: -1...1, using: &generator) } * size
    }

    /// - Parameter racket: orientation and hand, same axes as the joints.
    mutating func reading(_ joints: [BodyJoint: Vector3], time: Double, shift: Vector3 = .zero, racket: (Quaternion, Vector3)? = nil,
                          kind: HeldSighting.Kind = .racket, geometry g: RacketGeometry = .init()) -> BodyReading {
        var reading = BodyReading(time: time)
        for (joint, place) in joints.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let p = project(place + shift)
            guard abs(p.x) < halfWidth, abs(p.y) < 0.5 else { continue }
            reading.points[joint] = PicturePoint(p.x + random(noise), p.y + random(noise))
            reading.confidence[joint] = 0.8
            reading.depth[joint] = distance + place.z + shift.z + random(depthNoise)
        }
        if let spaceNoise, let left = joints[.leftHip], let right = joints[.rightHip] {
            // A model sees shapes, not sizes: make everything 6% too small.
            for (joint, place) in joints.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where reading.points[joint] != nil {
                let error = Vector3(random(spaceNoise), random(spaceNoise), random(spaceNoise * 1.5))
                reading.space[joint] = (place - (left + right) * 0.5) * 0.94 + error
            }
        }
        if let (q, hand) = racket {
            let outline = (0..<24).map { i -> Vector3 in
                let t = Double(i) / 24 * 2 * .pi
                return Vector3(g.headWidth / 2 * cos(t), g.handToHeadCenter + g.headLength / 2 * sin(t), 0)
            } + [Vector3(0, -g.handOffset, 0)]
            let seen = outline.map { project(hand + shift + q.act($0)) }
            // The close-up is turned to where the racket was expected, a few degrees off.
            let axis = project(hand + shift + q.act(Vector3(0, 0.3, 0))) - project(hand + shift)
            var sighting = HeldSighting(kind: kind, confidence: 0.8, center: PicturePoint(0, 0), width: 0, height: 0,
                                        angle: atan2(axis.y, axis.x) + Double.random(in: -0.17...0.17, using: &generator))
            let turned = seen.map { sighting.turned($0) }, across = turned.map(\.across), along = turned.map(\.along)
            sighting.width = across.max()! - across.min()! + random(noise)
            sighting.height = along.max()! - along.min()! + random(noise)
            let u = (across.max()! + across.min()!) / 2, v = (along.max()! + along.min()!) / 2
            sighting.center = PicturePoint(u * sin(sighting.angle) + v * cos(sighting.angle), -u * cos(sighting.angle) + v * sin(sighting.angle))
            reading.held = [sighting]
        }
        return reading
    }

    /// The player from the app's own demonstrations, moved to stand in front of the camera.
    static func demo(_ clip: DemoClip, at time: Double, handedness: Handedness = .right, stance: Stance = .open) -> (joints: [BodyJoint: Vector3], racket: (Quaternion, Vector3)) {
        let f = clip.frame(at: time, handedness: handedness, stance: stance), c = CameraPlay.center(handedness)
        let b = f.bones, own: [BodyJoint], other: [BodyJoint]
        let right: [BodyJoint] = [.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle]
        let left: [BodyJoint] = [.leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle]
        (own, other) = handedness == .right ? (right, left) : (left, right)
        var joints: [BodyJoint: Vector3] = [.nose: f.head + Vector3(0, -0.04, -0.09) - c]
        for (list, start) in [(own, [3, 3, 4, 7, 7, 8]), (other, [5, 5, 6, 9, 9, 10])] {
            for (i, joint) in list.enumerated() {
                let bone = b[start[i]]
                joints[joint] = (i == 0 || i == 3 ? bone.from : bone.to) - c
            }
        }
        // Knuckles as they lie around the grip: palm and strings face the same way.
        for hand in [handedness] {
            let wrist = joints[.wrist(hand)]!, tip = f.orientation.act(.unitY), side = f.orientation.act(.unitX)
            joints[.index(hand)] = wrist + tip * 0.09 + side * (hand == .right ? -0.025 : 0.025)
            joints[.pinky(hand)] = wrist + tip * 0.04 + side * (hand == .right ? 0.03 : -0.03)
        }
        return (joints, (f.orientation, f.hand - c))
    }

    /// One forehand on a smooth arc, as a real arm does it: half a second back, the swing, and
    /// a slow way home. Right-handed; the hit is where the arm passes the side of the body.
    struct Swing {
        /// Highest speed wanted in the middle of the strings, about, m/s.
        var speed: Double
        /// From low to high over the whole swing, m.
        var rise = 0.5
        let geometry = RacketGeometry()

        private static let back = -1.2, front = 2.6
        private var radius: Double { 0.52 + 0.07 + geometry.handToHeadCenter }
        private var swingTime: Double { 1.875 * (Self.front - Self.back) * radius / speed }
        var duration: Double { 0.9 + swingTime + 1.2 }

        private static func ease(_ x: Double) -> Double {
            let t = min(max(x, 0), 1)
            return t * t * t * (t * (6 * t - 15) + 10)
        }

        func at(_ time: Double, height: Double) -> (joints: [BodyJoint: Vector3], racket: (Quaternion, Vector3)) {
            let there = Self.ease((time - 0.9) / swingTime), home = Self.ease((time - 0.9 - swingTime - 0.2) / 0.9)
            let prepared = Self.ease((time - 0.3) / 0.5)
            // Ready: racket in front, a little to the right.
            let ready = 0.9
            let going = ready + (Self.back - ready) * prepared + (Self.front - Self.back) * there
            let angle = going + (ready - Self.front) * home
            var pose = Pose(right: (0.28, 0.05), left: (-0.28, 0))
            pose.shoulders = 1.2 * prepared - 1.5 * there + 0.3 * home
            pose.hips = 0.5 * pose.shoulders
            let up = rise * (there - home) - 0.35
            func ray(_ a: Double) -> Vector3 { Vector3(cos(a), 0, -sin(a)) }
            pose.rightHand = ray(angle) * 0.5 + Vector3(0, up, 0)
            pose.leftHand = Vector3(-0.1, -0.35, -0.25)
            var joints = SyntheticPlayer.joints(pose, height: height)
            let wrist = joints[.rightWrist]!, tip = (ray(angle - 0.25) + Vector3(0, 0.35 * (up + 0.1), 0)).normalized!
            // Strings across the way of the swing; z comes out of their back.
            let way = Vector3(-sin(angle - 0.25), 0, -cos(angle - 0.25)), z = (tip * way.dot(tip) - way).normalized!
            let q = Quaternion(columnsX: tip.cross(z), y: tip, z: z), side = q.act(.unitX)
            joints[.rightIndex] = wrist + tip * 0.09 - side * 0.025
            joints[.rightPinky] = wrist + tip * 0.04 + side * 0.03
            return (joints, (q, wrist + tip * 0.07))
        }

        func face(_ time: Double, height: Double) -> Vector3 {
            let r = at(time, height: height).racket
            return r.1 + r.0.act(Vector3(0, geometry.handToHeadCenter, 0))
        }

        func peak(height: Double) -> Double {
            (0..<3000).map { i in
                let t = 0.9 + swingTime * Double(i) / 3000
                return (face(t + 0.0005, height: height) - face(t - 0.0005, height: height)).magnitude / 0.001
            }.max()!
        }
    }
}
