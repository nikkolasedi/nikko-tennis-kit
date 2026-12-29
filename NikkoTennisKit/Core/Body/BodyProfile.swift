import Foundation

/// Limb lengths, metres.
struct BodyLengths: Codable, Equatable, Sendable {
    var torso: Double
    var shoulders: Double
    var hips: Double
    var upperArm: Double
    var forearm: Double
    var thigh: Double
    var shin: Double

    /// Average proportions, until calibration has measured the player.
    init(height: Double) {
        torso = 0.29 * height
        shoulders = 0.20 * height
        hips = 0.11 * height
        upperArm = 0.172 * height
        forearm = 0.150 * height
        thigh = 0.245 * height
        shin = 0.246 * height
    }
}

/// A position the player showed during calibration.
enum LearnedPose: String, Codable, CaseIterable, Sendable {
    case standing, sideRight, sideLeft, openStance, closedStance, squat

    var title: String {
        switch self {
        case .standing: return "Standing"
        case .sideRight: return "Side-on right"
        case .sideLeft: return "Side-on left"
        case .openStance: return "Open stance"
        case .closedStance: return "Closed stance"
        case .squat: return "Squat"
        }
    }
}

/// The few numbers that tell one position from another.
struct PoseFeatures: Codable, Equatable, Sendable {
    /// Turn of the shoulders, radians; positive to the player's right.
    var shoulderTurn: Double
    var hipTurn: Double
    /// Right foot minus left foot, sideways, m.
    var feetAcross: Double
    /// Right foot minus left foot, up in the picture, m. The foot further from the camera
    /// stands higher, so this shows which foot is in front without knowing the depth.
    var feetInDepth: Double
    /// Hips above the lower foot, m.
    var hipHeight: Double

    /// Differences that matter equally much.
    static let scale: [Double] = [0.45, 0.6, 0.16, 0.055, 0.10]

    var list: [Double] { [shoulderTurn, hipTurn, feetAcross, feetInDepth, hipHeight] }

    /// About 1 for clearly different positions.
    func distance(to other: PoseFeatures) -> Double {
        let sum = zip(zip(list, other.list), Self.scale).reduce(0.0) { $0 + pow(($1.0.0 - $1.0.1) / $1.1, 2) }
        return (sum / Double(Self.scale.count)).squareRoot()
    }

    static func average(_ all: [PoseFeatures]) -> PoseFeatures? {
        guard !all.isEmpty else { return nil }
        let n = Double(all.count)
        func mean(_ key: KeyPath<PoseFeatures, Double>) -> Double { all.reduce(0) { $0 + $1[keyPath: key] } / n }
        return PoseFeatures(shoulderTurn: mean(\.shoulderTurn), hipTurn: mean(\.hipTurn), feetAcross: mean(\.feetAcross),
                            feetInDepth: mean(\.feetInDepth), hipHeight: mean(\.hipHeight))
    }
}

enum HeldKind: String, Codable, CaseIterable, Sendable {
    case racket, flatObject, palm

    var title: String {
        switch self {
        case .racket: return "Racket"
        case .flatObject: return "Bat, pan or similar"
        case .palm: return "Hand only"
        }
    }
}

/// Everything the camera calibration learned about player, room and racket.
struct BodyProfile: Codable, Equatable, Sendable {
    var createdAt = Date()
    var handedness: Handedness
    /// As entered by the player, m. All distances and speeds depend on it.
    var height: Double
    var lengths: BodyLengths
    var poses: [LearnedPose: PoseFeatures] = [:]
    /// 0...100 per position.
    var scores: [LearnedPose: Int] = [:]
    /// How far the player can go from the middle before leaving the picture, m.
    var reachLeft: Double?
    var reachRight: Double?
    var held = HeldKind.palm
    /// Each model places the joints a little differently, so a calibration fits only one.
    var engine = BodyEngine.apple

    init(handedness: Handedness, height: Double) {
        self.handedness = handedness
        self.height = height
        lengths = BodyLengths(height: height)
    }

    /// The learned position that fits best, or nil while moving or in between.
    func pose(for features: PoseFeatures) -> LearnedPose? {
        let ranked = poses.map { (pose: $0.key, distance: features.distance(to: $0.value)) }.sorted { $0.distance < $1.distance }
        guard let best = ranked.first, best.distance < 0.75 else { return nil }
        // Two positions fit about equally well: better no answer than a wrong one.
        if ranked.count > 1, ranked[1].distance - best.distance < 0.08 { return nil }
        return best.pose
    }

    var averageScore: Int? { scores.isEmpty ? nil : scores.values.reduce(0, +) / scores.count }
}
