import Foundation

/// Where body and racket will be a moment later. Hides the time the camera, the model and
/// the screen need. PREDICTED, only for drawing; measurements use the real positions.
struct MovementPrediction: Sendable {
    /// Beyond this a guess is worse than being late, s.
    static let limit = 0.1
    /// Movement is taken from this much of the past, s.
    private static let window = 0.07
    private var past: [(body: BodyPose, held: HeldPose?)] = []

    mutating func add(_ body: BodyPose, _ held: HeldPose?) {
        if let last = past.last, body.time - last.body.time > 0.2 { past = [] }
        past.append((body, held))
        past.removeAll { body.time - $0.body.time > Self.window }
    }

    mutating func reset() { past = [] }

    func ahead(by time: Double) -> (body: BodyPose, held: HeldPose?)? {
        guard let now = past.last else { return nil }
        let ahead = min(max(time, 0), Self.limit)
        guard let first = past.first, now.body.time - first.body.time > 0.02, ahead > 0 else { return now }
        // Nobody moves on at the same speed for ever, so the further ahead the more careful.
        let way = ahead * (1 - 0.25 * ahead / Self.limit)
        func speed(_ value: (BodyPose) -> Vector3?) -> Vector3 {
            var n = 0.0, sumT = 0.0, sumV = Vector3.zero
            for entry in past { if let v = value(entry.body) { n += 1; sumT += entry.body.time; sumV += v } }
            guard n > 1 else { return .zero }
            let middleT = sumT / n, middle = sumV * (1 / n)
            var top = Vector3.zero, bottom = 0.0
            for entry in past {
                guard let v = value(entry.body) else { continue }
                let t = entry.body.time - middleT
                top += (v - middle) * t
                bottom += t * t
            }
            guard bottom > 1e-9 else { return .zero }
            let result = top * (1 / bottom), size = result.magnitude
            // Slow "movement" is mostly measuring noise, and lateness doesn't show there.
            return result * min(max((size - 0.4) / 0.8, 0), 1)
        }
        var body = now.body
        body.time += ahead
        for joint in body.joints.keys { body.joints[joint]? += speed { $0.joints[joint] } * way }
        body.position += speed { $0.position } * way
        // Going straight on would stretch arms and legs.
        for (a, b) in Self.limbs {
            guard let from = now.body.joints[a], let to = now.body.joints[b], let newFrom = body.joints[a], let newTo = body.joints[b],
                  let direction = (newTo - newFrom).normalized else { continue }
            body.joints[b] = newFrom + direction * (to - from).magnitude
        }
        var held = now.held
        if let latest = now.held, let earlier = first.held {
            let turn = (latest.orientation * earlier.orientation.inverse).normalized
            let part = way / (now.body.time - first.body.time)
            // Half a turn or more is a jump between two readings of the same face.
            if turn.angle < 1.5, let axis = turn.axis {
                held?.orientation = (Quaternion(axis: axis, angle: min(turn.angle * part, 1.2)) * latest.orientation).normalized
            }
            held?.face += (latest.face - earlier.face) * part
        }
        return (body, held)
    }

    /// From the body outwards.
    private static let limbs: [(BodyJoint, BodyJoint)] = [
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]
}
