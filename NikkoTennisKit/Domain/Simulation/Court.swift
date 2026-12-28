import Foundation

/// Tennis court in scene axes, metres: x to the player's right, y up, z towards the
/// player. The origin is on the ground below the middle of the net.
enum Court {
    static let halfLength = 11.885
    static let singlesHalfWidth = 4.115
    static let doublesHalfWidth = 5.485
    static let serviceLine = 6.40
    static let netCenterHeight = 0.914
    static let netPostHeight = 1.07
    static let netHalfWidth = 6.40

    static func netHeight(atX x: Double) -> Double {
        netCenterHeight + (netPostHeight - netCenterHeight) * min(abs(x) / netHalfWidth, 1)
    }

    /// Where the hand is assumed to be in the ready position. The phone can't know where
    /// the player stands, so this is an assumption.
    static func handHome(_ handedness: Handedness) -> Vector3 {
        Vector3(handedness == .right ? 0.25 : -0.25, 1.05, 11.9)
    }
}

enum ShotOutcome: String, Codable, Sendable {
    case good, net, long, wide
    /// Came down on the player's own side.
    case short

    var title: String {
        switch self {
        case .good: return "In"
        case .net: return "Net"
        case .long: return "Long"
        case .wide: return "Wide"
        case .short: return "Own side"
        }
    }
}
