import Foundation

/// Carries camera readings through calibration or play, off the main thread. The screen
/// reads the latest state and collects what happened since.
final class CameraRelay: @unchecked Sendable {
    enum Work: Sendable {
        case idle
        case calibration(BodyCalibration)
        case check(CameraPlay, PoseCheck)
        case play(CameraPlay)
    }

    enum Event: Sendable {
        case calibration(BodyCalibration.Event)
        case check(PoseCheck.Event)
        case swing(CameraSwing, Shot)
    }

    struct Snapshot: Sendable {
        var time = 0.0
        /// For the lines over the picture.
        var points: [BodyJoint: PicturePoint] = [:]
        var held: HeldSighting?
        var body: BodyPose?
        var heldPose: HeldPose?
        var stance: LearnedPose?
        var speed = 0.0
        var prediction = MovementPrediction()
        var step: BodyCalibration.Step?
        var progress = 0.0
    }

    private let lock = NSLock()
    private var work = Work.idle
    private var events: [Event] = []
    private var latest = Snapshot()
    private var speaking = false

    func set(_ new: Work) {
        lock.withLock {
            work = new
            events = []
            latest = Snapshot()
        }
    }

    var isSpeaking: Bool {
        get { lock.withLock { speaking } }
        set { lock.withLock { speaking = newValue } }
    }

    var snapshot: Snapshot { lock.withLock { latest } }

    func takeEvents() -> [Event] {
        lock.withLock {
            defer { events = [] }
            return events
        }
    }

    func skip() {
        lock.withLock {
            guard case .calibration(var calibration) = work else { return }
            add(calibration.skip(at: latest.time))
            work = .calibration(calibration)
        }
    }

    /// The tracker of a finished calibration knows where the player stands.
    var tracker: BodyTracker? {
        lock.withLock { if case .calibration(let calibration) = work { return calibration.tracker } else { return nil } }
    }

    func process(_ reading: BodyReading) {
        lock.withLock {
            var new = Snapshot(time: reading.time, points: reading.points.filter { (reading.confidence[$0.key] ?? 0) > 0.3 },
                               held: reading.held.max { $0.confidence < $1.confidence })
            if !reading.lookedAtHand { new.held = latest.held }
            switch work {
            case .idle: break
            case .calibration(var calibration):
                add(calibration.process(reading, isSpeaking: speaking))
                new.step = calibration.step
                new.progress = calibration.progress
                new.body = calibration.tracker.pose
                work = .calibration(calibration)
            case .check(var play, var check):
                _ = play.process(reading)
                let found = check.process(play.stance, time: reading.time, isSpeaking: speaking)
                if found.contains(where: { if case .say = $0 { return true } else { return false } }) { speaking = true }
                events += found.map(Event.check)
                show(play, in: &new)
                work = .check(play, check)
            case .play(var play):
                if let swing = play.process(reading), let shot = play.shots.last { events.append(.swing(swing, shot)) }
                show(play, in: &new)
                work = .play(play)
            }
            latest = new
        }
    }

    private func add(_ found: [BodyCalibration.Event]) {
        // Judging stops at once, not only when the voice has started.
        if found.contains(where: { if case .say = $0 { return true } else { return false } }) { speaking = true }
        events += found.map(Event.calibration)
    }

    private func show(_ play: CameraPlay, in new: inout Snapshot) {
        new.body = play.body
        new.heldPose = play.heldPose
        new.stance = play.stance
        new.speed = play.speed
        new.prediction = play.prediction
    }
}
