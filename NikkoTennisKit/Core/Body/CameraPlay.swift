import Foundation

/// Runs the whole camera chain after calibration: body, held object, stance, swings, ball.
struct CameraPlay: Sendable {
    let profile: BodyProfile
    let assist: BallAssist
    private(set) var tracker: BodyTracker
    private(set) var held: HeldObjectTracker
    private var detector: CameraSwingDetector
    private(set) var body: BodyPose?
    private(set) var heldPose: HeldPose?
    private(set) var stance: LearnedPose?
    private(set) var prediction = MovementPrediction()
    private(set) var swings: [CameraSwing] = []
    private(set) var shots: [Shot] = []
    private var candidate: (pose: LearnedPose?, since: Double)?
    /// The last stance before the swing: during it the body passes through others.
    private var steadyStance: (pose: LearnedPose, time: Double)?

    /// - Parameter tracker: from calibration, so that place and scale carry on.
    init(profile: BodyProfile, tracker: BodyTracker? = nil, geometry: RacketGeometry, focalLength: Double, assist: BallAssist) {
        self.profile = profile
        self.assist = assist
        self.tracker = tracker ?? BodyTracker(lengths: profile.lengths, focalLength: focalLength)
        held = HeldObjectTracker(kind: profile.held, geometry: geometry)
        detector = CameraSwingDetector(kind: profile.held, handedness: profile.handedness)
        needsHome = tracker == nil
    }

    private var needsHome: Bool

    /// Where the middle of the player stands on the court, as in the demonstrations.
    static func center(_ handedness: Handedness) -> Vector3 {
        let home = Court.handHome(handedness)
        return Vector3(home.x - (handedness == .right ? 0.30 : -0.30), 0, home.z + 0.12)
    }

    var speed: Double { detector.speed }

    /// Returns a swing in the moment it is over.
    mutating func process(_ reading: BodyReading) -> CameraSwing? {
        guard let body = tracker.process(reading), let scale = tracker.scale else {
            if let last = self.body, reading.time - last.time > 0.5 { self.body = nil; heldPose = nil; stance = nil; prediction.reset() }
            return nil
        }
        if needsHome, body.movement < 0.3 {
            tracker.setHome()
            needsHome = false
        }
        self.body = body
        heldPose = held.process(reading, body: body, picture: tracker.points, scale: scale, focalLength: tracker.focalLength, handedness: profile.handedness)
        updateStance(body)
        prediction.add(body, heldPose)
        guard let heldPose else { return nil }
        let recent = steadyStance.flatMap { body.time - $0.time < 1.2 ? $0.pose : nil }
        guard let swing = detector.process(body: body, held: heldPose, stance: recent) else { return nil }
        swings.append(swing)
        let shift = Self.center(profile.handedness) + body.position
        shots.append(Shot(mode: .automatic, handedness: profile.handedness, contact: swing.moment(shift: shift), timingOffset: nil,
                          clipped: false, assist: assist))
        return swing
    }

    private mutating func updateStance(_ body: BodyPose) {
        let new = body.features.flatMap(profile.pose(for:))
        if candidate == nil || candidate?.pose != new { candidate = (new, body.time) }
        // Shown once it has lasted a moment, so the label doesn't flicker.
        if let candidate, body.time - candidate.since >= 0.15 {
            stance = candidate.pose
            if let pose = candidate.pose { steadyStance = (pose, body.time) }
        }
    }
}
