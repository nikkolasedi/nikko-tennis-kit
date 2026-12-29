import Foundation

/// A square cut out of the picture and turned.
struct CloseUp: Equatable, Sendable {
    var center: PicturePoint
    /// Direction in the picture that points up in the close-up, radians.
    var angle: Double
    /// In picture heights.
    var side: Double

    var up: PicturePoint { PicturePoint(cos(angle), sin(angle)) }
    /// The player faces the camera, so right in the close-up is the player's left.
    var right: PicturePoint { PicturePoint(-sin(angle), cos(angle)) }

    /// Back to the picture from 0...1, origin bottom left.
    func point(_ u: Double, _ v: Double) -> PicturePoint { center + right * ((u - 0.5) * side) + up * ((v - 0.5) * side) }

    /// The person found by another detector: from the hips to the furthest joint and a bit more.
    init?(around points: [BodyJoint: PicturePoint]) {
        guard let left = points[.leftHip], let right = points[.rightHip] else { return nil }
        center = (left + right) * 0.5
        let hips = center
        let reach = points.values.map { ($0 - hips).length }.max() ?? 0
        guard reach > 0.05 else { return nil }
        angle = .pi / 2
        side = reach * 2.6
    }

    init(center: PicturePoint, angle: Double, side: Double) {
        self.center = center
        self.angle = angle
        self.side = side
    }
}

/// Reads the output of Google's BlazePose model (the one behind MediaPipe and QuickPose).
/// Each picture also tells where to cut the next one, so the person is followed.
struct BlazePoseResult: Sendable {
    static let pictureSize = 256.0
    static let points = 39, heatSize = 64

    var reading: BodyReading
    /// Where to look in the next picture.
    var next: CloseUp

    private static let joints: [(BodyJoint, Int)] = [
        (.nose, 0), (.leftShoulder, 11), (.rightShoulder, 12), (.leftElbow, 13), (.rightElbow, 14), (.leftWrist, 15), (.rightWrist, 16),
        (.leftPinky, 17), (.rightPinky, 18), (.leftIndex, 19), (.rightIndex, 20), (.leftHip, 23), (.rightHip, 24),
        (.leftKnee, 25), (.rightKnee, 26), (.leftAnkle, 27), (.rightAnkle, 28), (.leftHeel, 29), (.rightHeel, 30), (.leftToe, 31), (.rightToe, 32)
    ]

    /// Nil when nobody is in the close-up.
    /// - Parameters:
    ///   - points: 39 × (x, y, z, visibility, presence); pixels of the close-up from its top left.
    ///   - heat: 39 × 64 × 64, how likely a point is at each place.
    ///   - space: 39 × (x, y, z) in metres around the hips.
    init?(points: [Float], score: Float, heat: [Float], space: [Float], closeUp: CloseUp, time: Double) {
        guard score > 0.5, points.count == Self.points * 5, heat.count == Self.points * Self.heatSize * Self.heatSize,
              space.count == Self.points * 3 else { return nil }
        reading = BodyReading(time: time)
        func place(_ i: Int) -> PicturePoint {
            let (x, y) = Self.refined(i, Double(points[i * 5]), Double(points[i * 5 + 1]), heat)
            return closeUp.point(x / Self.pictureSize, 1 - y / Self.pictureSize)
        }
        let up = closeUp.up, right = closeUp.right
        for (joint, i) in Self.joints {
            reading.points[joint] = place(i)
            reading.confidence[joint] = Self.share(points[i * 5 + 3])
            // The model's axes are the close-up's: x right, y down, z away from the camera.
            let x = Double(space[i * 3]), y = -Double(space[i * 3 + 1]), z = Double(space[i * 3 + 2])
            reading.space[joint] = Vector3(right.x * x + up.x * y, right.y * x + up.y * y, z)
        }
        // Two extra points: the hips, and a point on a circle around the whole body.
        let hips = closeUp.point(Double(points[33 * 5]) / Self.pictureSize, 1 - Double(points[33 * 5 + 1]) / Self.pictureSize)
        let rim = closeUp.point(Double(points[34 * 5]) / Self.pictureSize, 1 - Double(points[34 * 5 + 1]) / Self.pictureSize)
        let line = rim - hips
        guard line.length > 0.03, line.length < 1.5 else { return nil }
        next = CloseUp(center: hips, angle: atan2(line.y, line.x), side: 2.5 * line.length)
    }

    private static func share(_ value: Float) -> Double { 1 / (1 + exp(-Double(value))) }

    /// Moves a point to the middle of the warm spot around it, as Google's own code does.
    private static func refined(_ i: Int, _ x: Double, _ y: Double, _ heat: [Float]) -> (Double, Double) {
        let cell = pictureSize / Double(heatSize)
        guard x >= 0, y >= 0, x < pictureSize, y < pictureSize else { return (x, y) }
        let column = Int(x / cell), row = Int(y / cell), start = i * heatSize * heatSize
        var sum = 0.0, sumX = 0.0, sumY = 0.0, most = 0.0
        for r in max(row - 4, 0)...min(row + 4, heatSize - 1) {
            for c in max(column - 4, 0)...min(column + 4, heatSize - 1) {
                let value = share(heat[start + r * heatSize + c])
                sum += value
                sumX += value * Double(c)
                sumY += value * Double(r)
                most = max(most, value)
            }
        }
        return most >= 0.5 && sum > 0 ? (sumX / sum * cell, sumY / sum * cell) : (x, y)
    }
}

/// Which model finds the body.
enum BodyEngine: String, Codable, CaseIterable, Sendable {
    case blazePose, apple

    var title: String { self == .blazePose ? "BlazePose 3D" : "Apple" }
}
