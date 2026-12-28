import Foundation

/// What the screen needs to know about the live sensor stream.
struct LiveSnapshot: Sendable {
    /// Nil until the first sensor reading arrives. Never filled with made-up values.
    var latest: MotionSample?
    var pose: RacketPose?
    /// Recent ESTIMATED head positions relative to the hand's home, oldest first.
    var trail: [Vector3] = []
    var phase: SwingPhase = .ready
    var swings: [SwingEvent] = []
    var statistics = RecordingStatistics()
    var isRecording = false
    /// ESTIMATED movement of the hand from its home position, m.
    var handDisplacement = Vector3.zero
    var shots: [Shot] = []
    var lastBallMissed = false
    var ball: BallAnimation?
    /// When the last beep of the current round is due, sensor time.
    var beat: Double?
    /// Swings measured for power assist.
    var powerCalibration = PowerCalibration()
    var storageError: String?
}

/// Takes samples from the sensor thread and turns them into everything else.
///
/// Raw samples go to `sink` untouched; filtering and detection work on copies.
/// Thread-safe: the sensor queue calls `ingest`, the main thread everything else.
final class TrainingPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private let calibration: CalibrationProfile
    private let sink: SampleSink?
    private let trailDuration: Double
    private let home: Vector3
    private let onCue: (@Sendable (ShotCue) -> Void)?
    private var tracker = TranslationTracker()
    private var engine: ShotEngine
    private var previous: (timestamp: TimeInterval, lever: Vector3)?

    private var mapper: CoordinateMapper
    private var clock: SampleClock
    private var clipping = ClippingDetector()
    private var detector: SwingDetector
    private var state = LiveSnapshot()
    private var trail: [(time: TimeInterval, point: Vector3)] = []
    private var headings: [HeadingReference] = []
    private var needsHeading = true
    private var speedIntegral = 0.0
    private var previousSpeed = 0.0

    init(calibration: CalibrationProfile, geometry: RacketGeometry,
         detection: SwingDetectionConfiguration = .init(), sink: SampleSink? = nil,
         hitMode: HitMode = .off, assist: BallAssist = .real, interval: Double = ShotConfiguration().interval,
         trailDuration: Double = 0.6,
         onCue: (@Sendable (ShotCue) -> Void)? = nil) {
        self.onCue = onCue
        home = Court.handHome(calibration.handedness)
        engine = ShotEngine(mode: hitMode, handedness: calibration.handedness, assist: assist)
        engine.configuration.interval = interval
        self.calibration = calibration
        self.sink = sink
        self.trailDuration = trailDuration
        mapper = CoordinateMapper(calibration: calibration, geometry: geometry)
        clock = SampleClock(maximumGap: detection.maximumSampleGap)
        detector = SwingDetector(configuration: detection)
    }

    /// Runs on the sensor queue.
    func ingest(_ sample: MotionSample) {
        // Cues are sent after the lock is released, so a handler may call back in.
        process(sample).forEach { onCue?($0) }
    }

    private func process(_ sample: MotionSample) -> [ShotCue] {
        lock.lock()
        defer { lock.unlock() }
        guard sample.isValid else {
            if state.isRecording { state.statistics.rejectedSampleCount += 1 }
            return []
        }
        if needsHeading {
            mapper.headingYaw = CoordinateMapper.headingYaw(attitude: sample.attitude, calibration: calibration)
            headings.append(HeadingReference(timestamp: sample.timestamp, yaw: mapper.headingYaw))
            needsHeading = false
            tracker = TranslationTracker()
            previous = nil
            trail.removeAll() // Older points were drawn with the old heading.
        }
        let pose = mapper.pose(attitude: sample.attitude)
        state.latest = sample
        state.pose = pose
        let lever = mapper.phoneLever(attitude: sample.attitude)
        let elapsed = previous.map { sample.timestamp - $0.timestamp }
        if elapsed.map({ $0 > 0 }) ?? true {
            tracker.process(sample, dt: elapsed.flatMap { $0 <= clock.maximumGap ? $0 : nil },
                            acceleration: mapper.sceneAcceleration(sample), lever: lever,
                            previousLever: previous?.lever ?? lever)
            previous = (sample.timestamp, lever)
        }
        state.handDisplacement = tracker.displacement
        trail.append((sample.timestamp, pose.headCenter + tracker.displacement))
        trail.removeAll { sample.timestamp - $0.time > trailDuration || $0.time > sample.timestamp }
        let moment = mapper.moment(sample, tracker: tracker, home: home)
        guard state.isRecording else {
            state.powerCalibration.process(moment, isStill: tracker.isStill)
            return []
        }
        return record(sample, moment: moment)
    }

    private func record(_ sample: MotionSample, moment: RacketMoment) -> [ShotCue] {
        let verdict = clock.process(sample.timestamp)
        guard verdict != .rejected else {
            state.statistics.rejectedSampleCount += 1
            return []
        }
        do { try sink?.append(sample) } catch {
            state.storageError = state.storageError ?? error.localizedDescription
        }
        let clipped = clipping.process(sample)
        state.swings += detector.process(sample, verdict: verdict, clipped: clipped)
        state.phase = detector.livePhase

        let speed = sample.angularSpeed
        if case .step(let dt) = verdict { speedIntegral += (speed + previousSpeed) / 2 * dt }
        previousSpeed = speed
        state.statistics.sampleCount = clock.acceptedCount
        state.statistics.activeDuration = clock.activeDuration
        state.statistics.measuredRate = clock.measuredRate
        state.statistics.gapCount = clock.gapCount
        if clipped { state.statistics.clippedSampleCount += 1 }
        state.statistics.averageAngularSpeed = clock.activeDuration > 0 ? speedIntegral / clock.activeDuration : 0
        state.statistics.peakAngularSpeed = max(state.statistics.peakAngularSpeed, speed)

        let cues = engine.process(moment, clipped: clipped)
        updateShots()
        return cues
    }

    private func updateShots() {
        state.shots = engine.shots
        state.lastBallMissed = engine.lastMissed
        state.ball = engine.ball
        state.beat = engine.beat
    }

    /// Takes effect with the next hit.
    func update(assist: BallAssist, interval: Double) {
        lock.lock()
        defer { lock.unlock() }
        engine.assist = assist
        engine.configuration.interval = interval
    }

    func restartPowerCalibration() {
        lock.lock()
        defer { lock.unlock() }
        state.powerCalibration = PowerCalibration()
    }

    /// The player pressed the button: the hit is now, give or take.
    func registerPress() {
        lock.lock()
        defer { lock.unlock() }
        if state.isRecording { engine.pressed() }
    }

    /// Starts or resumes recording. The racket's direction at that moment becomes "forward".
    func startRecording() {
        lock.lock()
        defer { lock.unlock() }
        clock.expectResume()
        needsHeading = true
        state.isRecording = true
    }

    /// Pauses recording and makes sure everything so far is on disk.
    func stopRecording() {
        lock.lock()
        defer { lock.unlock() }
        guard state.isRecording else { return }
        state.swings += detector.finish()
        state.phase = .ready
        state.isRecording = false
        engine.reset()
        updateShots()
        do { try sink?.flush() } catch {
            state.storageError = state.storageError ?? error.localizedDescription
        }
    }

    /// The racket's current direction becomes "forward" and the hand goes back to its home
    /// position.
    func recenter() {
        lock.lock()
        defer { lock.unlock() }
        needsHeading = true
    }

    func snapshot() -> LiveSnapshot {
        lock.lock()
        defer { lock.unlock() }
        var copy = state
        copy.trail = trail.map(\.point)
        return copy
    }

    var headingReferences: [HeadingReference] {
        lock.lock()
        defer { lock.unlock() }
        return headings
    }
}

extension SessionManifest {
    /// Rebuilds swings and statistics from raw samples: after a crash, or to try other
    /// detection settings on an old recording.
    mutating func reanalyze(samples: [MotionSample]) {
        let pipeline = TrainingPipeline(calibration: calibration, geometry: geometry, detection: detection)
        pipeline.startRecording()
        samples.forEach(pipeline.ingest)
        pipeline.stopRecording()
        let result = pipeline.snapshot()
        swings = result.swings
        statistics = result.statistics
        if headings.isEmpty { headings = pipeline.headingReferences }
    }
}
