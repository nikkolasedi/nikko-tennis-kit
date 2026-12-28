import Foundation

/// Every threshold used by swing detection.
///
/// These are starting values chosen by reasoning, NOT validated against labelled
/// tennis recordings. Tune them with exported sessions.
struct SwingDetectionConfiguration: Codable, Equatable, Sendable {
    /// Low-pass cutoff applied to angular speed before detection, Hz.
    var filterCutoff = 12.0
    /// Movement starts above this angular speed, rad/s.
    var startAngularSpeed = 2.5
    /// Movement ends after staying below `startAngularSpeed` this long, seconds.
    /// Long enough to bridge the pause between backswing and forward swing.
    var quietDuration = 0.7
    /// A swing's filtered peak must reach this, rad/s (9 rad/s is about 515 °/s).
    var minimumPeakAngularSpeed = 9.0
    /// A swing must also reach this user acceleration, g.
    var minimumPeakAcceleration = 1.0
    /// The racket must turn at least this far around the peak, radians.
    var minimumOrientationChange = (60.0).radians
    /// Shortest and longest active part of a swing (acceleration to follow-through), seconds.
    var activeDuration: ClosedRange<Double> = 0.08...1.5
    /// Two peaks closer than this belong to one swing, seconds.
    var minimumPeakSeparation = 0.9
    /// A weaker peak turning the other way this shortly before a stronger one is its
    /// backswing, seconds.
    var backswingWindow = 1.6
    /// ...provided it is at most this share of the stronger peak.
    var backswingPeakShare = 0.7
    /// Acceleration begins and follow-through ends at this share of the peak.
    var activeFraction = 0.3
    /// Half the width of the estimated contact zone around the peak, seconds.
    var contactHalfWidth = 0.03
    /// Continuous movement is analysed at least this often, seconds.
    var maximumSegmentDuration = 8.0
    /// Samples further apart than this are treated as separate recordings, seconds.
    var maximumSampleGap = 0.25

    static let peakRange: ClosedRange<Double> = 4...20
}
