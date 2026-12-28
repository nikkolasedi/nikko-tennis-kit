import Foundation
import Observation
import UIKit

/// Passes sensor samples to the current pipeline, so the pipeline can be swapped
/// without restarting the sensors.
final class PipelineRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var pipeline: TrainingPipeline?

    var target: TrainingPipeline? {
        get { lock.lock(); defer { lock.unlock() }; return pipeline }
        set { lock.lock(); defer { lock.unlock() }; pipeline = newValue }
    }
}

/// Runs a training session from countdown to saved record.
@MainActor @Observable
final class TrainingController {
    enum State: Equatable {
        case idle
        case countdown(Int)
        /// Waiting for the racket to point at the net.
        case aiming
        case recording
        case paused
    }

    static let countdownSeconds = 3

    private(set) var state: State = .idle
    /// Refreshed about 15 times a second. The 3D view reads the pipeline directly.
    private(set) var snapshot = LiveSnapshot()
    private(set) var sensorError: String?
    private(set) var notice: String?
    /// Set when a session has been saved, so the screen can offer its replay.
    private(set) var lastSavedID: UUID?

    var sensorsAvailable: Bool { motion.isAvailable }
    var hapticsActive: Bool { haptics.isSupported && preferences.value.hapticsEnabled }
    var isSessionActive: Bool { state != .idle }
    /// Nil is free play.
    private(set) var activeLesson: Lesson?
    var hitMode: HitMode {
        session?.manifest.hitMode ?? activeLesson.map { $0.usesBall ? .automatic : .off } ?? preferences.value.hitMode
    }

    /// The latest hit, once its ball has come down or hit the net.
    var decidedShot: Shot? {
        guard let shot = snapshot.shots.last else { return nil }
        guard let ball = snapshot.ball, let now = snapshot.latest?.timestamp else { return shot }
        return now >= ball.decided ? shot : nil
    }

    /// When the beeps of the current round are due, sensor time. Nil between rounds.
    private var beatTimes: [Double]? {
        guard state == .recording, hitMode == .automatic, let hit = snapshot.beat else { return nil }
        return ShotConfiguration().beats.map { hit - $0 }
    }

    /// Beeps are due or have just sounded and the ball hasn't been hit yet.
    var isCounting: Bool { beatTimes != nil && snapshot.ball == nil && !snapshot.lastBallMissed }

    /// Which beeps have just sounded.
    var beatsOn: [Bool] {
        guard let beats = beatTimes, let now = snapshot.latest?.timestamp else { return [] }
        return beats.map { now >= $0 && now < $0 + 0.5 }
    }

    /// What the player should do now, for this phone and every other screen.
    var hint: String {
        switch state {
        case .idle: return "Tap Start on the racket iPhone"
        case .countdown: return "Get ready"
        case .aiming: return "Point the racket at the net and hold still"
        case .paused: return "Paused"
        case .recording:
            if let lesson = snapshot.lesson { return lesson.feedback ?? lesson.instruction }
            switch hitMode {
            case .off: return "Swing freely"
            case .volumeButton: return "Swing and press at the hit"
            case .automatic:
                if snapshot.lastBallMissed { return "No swing at the gold beep" }
                return isCounting ? "Hit on the gold beep" : "Next one is coming"
            }
        }
    }

    @ObservationIgnored private let motion: MotionService
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let haptics: HapticService
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let sound: SoundService
    @ObservationIgnored private let screens: ScreenServer
    @ObservationIgnored private let camera: CameraService
    @ObservationIgnored private var screenTask: Task<Void, Never>?
    @ObservationIgnored private var resumeScreens = false
    @ObservationIgnored let volumeButtons = VolumeButtonService()
    @ObservationIgnored private let relay = PipelineRelay()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var session: (record: SessionRecord, manifest: SessionManifest)?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var announcedSwings = 0
    @ObservationIgnored private var savedShots = 0
    @ObservationIgnored private var lastSample: (timestamp: TimeInterval, seen: Date)?

    init(motion: MotionService, preferences: PreferencesStore, haptics: HapticService, store: SessionStore,
         sound: SoundService, screens: ScreenServer, camera: CameraService) {
        self.motion = motion
        self.preferences = preferences
        self.haptics = haptics
        self.store = store
        self.sound = sound
        self.screens = screens
        self.camera = camera
    }

    // MARK: Screen lifecycle

    func appear() {
        isVisible = true
        if state == .idle { startPreview() }
    }

    func disappear() {
        isVisible = false
        // A running session carries on if the player looks at another tab.
        if state == .idle { stopSensors() }
    }


    func enterBackground() {
        // iOS closes network connections in the background; screens reconnect by themselves.
        resumeScreens = screens.isOn
        screens.stop()
        guard isSessionActive else {
            stopSensors()
            return
        }
        if session != nil {
            notice = "Recording paused because the app left the screen. Everything up to then is saved."
        }
        pause()
        stopSensors()
    }

    func enterForeground() {
        if resumeScreens { screens.start() }
        resumeScreens = false
        // Control Center and banners only make the app inactive. The sensors kept running,
        // and restarting them would change the heading in the middle of a recording.
        guard refreshTask == nil else { return }
        if isSessionActive { startSensors() } else if isVisible { startPreview() }
    }

    // MARK: Controls

    func choose(_ lesson: Lesson?) {
        guard state == .idle else { return }
        activeLesson = lesson
    }

    /// Another level of the running lesson, or of the next one.
    func start(level: Int) {
        guard let activeLesson else { return }
        if isSessionActive { relay.target?.teach(activeLesson, level: level) }
        else { preferences.value.lessonProgress[activeLesson.rawValue] = level }
    }

    func start() {
        guard state == .idle, sensorsAvailable else { return }
        notice = nil
        lastSavedID = nil
        countDown { [weak self] in self?.beginSession() }
    }

    func resume() {
        guard state == .paused else { return }
        notice = nil
        countDown { [weak self] in
            guard let self else { return }
            startFeedback()
            aim()
        }
    }

    private func aim() {
        state = .aiming
        relay.target?.startWhenAimed()
    }

    private func aimed() {
        guard state == .aiming else { return }
        state = .recording
        haptics.play(.correctPhase)
    }

    func pause() {
        countdownTask?.cancel()
        guard session != nil else {
            // Countdown before the first recording: nothing to keep.
            state = .idle
            UIApplication.shared.isIdleTimerDisabled = screens.isOn
            return
        }
        relay.target?.stopRecording()
        stopFeedback()
        guard relay.target?.snapshot().statistics.sampleCount ?? 0 > 0 else {
            stop() // Cancelled while aiming for the first time: nothing to keep.
            return
        }
        state = .paused
        refresh()
        save(status: .recording)
    }

    func stop() {
        countdownTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = screens.isOn
        guard let session else {
            state = .idle
            return
        }
        relay.target?.stopRecording()
        stopFeedback()
        refresh()
        if snapshot.statistics.sampleCount == 0 {
            // Usually cancelled before the racket was pointed at the net.
            do { try store.delete(session.record) } catch { notice = error.localizedDescription }
        } else if save(status: .completed) {
            lastSavedID = session.manifest.id
            haptics.play(.trainingCompleted)
        }
        self.session = nil
        state = .idle
        if isVisible { startPreview() } else { stopSensors() }
    }

    func recenter() { relay.target?.recenter() }

    /// Read by the 3D view before each frame.
    func courtFrame() -> CourtFrame {
        guard sensorError == nil, let live = relay.target?.snapshot(), let now = live.latest?.timestamp else {
            return CourtFrame()
        }
        let hand = preferences.value.handedness
        var frame = CourtFrame(pose: live.pose, displacement: live.handDisplacement, trail: live.trail,
                               handedness: hand, ball: live.ball, time: now)
        if frame.ball == nil, let toss = live.toss {
            let head = live.pose.map { Court.handHome(hand) + live.handDisplacement + $0.headCenter }
            frame.ball = toss.position(at: now, racketHead: head)
        }
        if let lesson = live.lesson, !lesson.isFinished {
            frame.target = lesson.target
            frame.demo = lesson.clip.frame(at: now, handedness: hand, stance: preferences.value.stance)
                .moved(by: lesson.lesson.demoOffset(hand))
        }
        return frame
    }

    // MARK: Hits

    private func startFeedback() {
        guard hitMode != .off else { return }
        haptics.prepare()
        do {
            try sound.prepare()
        } catch {
            notice = "Sound couldn't be started. \(error.localizedDescription)"
        }
        if hitMode == .volumeButton { volumeButtons.start { [weak self] in self?.volumePressed() } }
    }

    private func stopFeedback() {
        volumeButtons.stop()
        sound.shutdown()
    }

    private func volumePressed() {
        guard state == .recording else { return }
        relay.target?.registerPress()
        // Feel the hit now; which way the ball goes is known a few hundredths later.
        haptics.play(.ballHit)
        sound.playHit()
    }

    private func handle(_ cue: ShotCue) {
        guard state == .recording else { return }
        switch cue {
        case .rhythm(let beats):
            sound.playBeats(beats)
        case .hit(let shot):
            guard shot.mode == .automatic else { return }
            haptics.play(.ballHit)
            sound.playHit()
        case .missed:
            break
        case .lesson(let event):
            handle(event)
        }
    }

    private func handle(_ event: LessonEvent) {
        guard let lesson = activeLesson else { return }
        func passed(_ level: Int) {
            let before = preferences.value.lessonProgress[lesson.rawValue] ?? 0
            preferences.value.lessonProgress[lesson.rawValue] = max(before, level + 1)
        }
        switch event {
        case .good: haptics.play(.correctPhase)
        // The ball lessons show misses well enough.
        case .tryAgain: if !lesson.usesBall { haptics.play(.warning) }
        case .levelDone(let level):
            passed(level)
            haptics.play(.trainingCompleted)
        case .lessonDone:
            passed(lesson.levels.count - 1)
            haptics.play(.trainingCompleted)
        }
    }

    // MARK: Session

    private func countDown(then action: @escaping @MainActor () -> Void) {
        let previous = state
        UIApplication.shared.isIdleTimerDisabled = true
        countdownTask?.cancel()
        state = .countdown(Self.countdownSeconds)
        countdownTask = Task { [weak self] in
            for remaining in stride(from: Self.countdownSeconds, to: 0, by: -1) {
                self?.state = .countdown(remaining)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            // Never start recording while the sensors are silent.
            if sensorError != nil {
                state = previous
                haptics.play(.warning)
            } else {
                action()
            }
        }
    }

    private func beginSession() {
        let settings = preferences.value
        let info = Bundle.main.infoDictionary
        var manifest = SessionManifest(
            id: UUID(), startedAt: Date(), deviceModel: Self.deviceModel,
            systemVersion: UIDevice.current.systemVersion,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "unknown",
            requestedRate: settings.samplingRate, calibration: settings.activeCalibration,
            geometry: settings.geometry, detection: settings.detection)
        manifest.hitMode = hitMode
        do {
            let (record, writer) = try store.create(manifest)
            let pipeline = TrainingPipeline(calibration: manifest.calibration, geometry: manifest.geometry,
                                            detection: manifest.detection, sink: writer,
                                            hitMode: hitMode, assist: assist, interval: settings.rhythmInterval,
                                            onAimed: { [weak self] in Task { @MainActor [weak self] in self?.aimed() } },
                                            onCue: { [weak self] cue in Task { @MainActor [weak self] in self?.handle(cue) } })
            if let activeLesson {
                let level = settings.lessonProgress[activeLesson.rawValue] ?? 0
                pipeline.teach(activeLesson, level: level < activeLesson.levels.count ? level : 0)
            }
            session = (record, manifest)
            announcedSwings = 0
            savedShots = 0
            startFeedback()
            relay.target = pipeline
            aim()
        } catch {
            state = .idle
            UIApplication.shared.isIdleTimerDisabled = screens.isOn
            notice = "The recording couldn't be created. \(error.localizedDescription)"
            haptics.play(.warning)
        }
    }

    @discardableResult
    private func save(status: SessionStatus) -> Bool {
        guard let current = session, let pipeline = relay.target else { return false }
        var manifest = current.manifest
        let result = pipeline.snapshot()
        manifest.swings = result.swings
        manifest.statistics = result.statistics
        manifest.headings = pipeline.headingReferences
        manifest.shots = result.shots
        let positions = pipeline.recordedCamera
        if !positions.isEmpty { manifest.camera = positions }
        session?.manifest = manifest
        do {
            try store.update(current.record, manifest: manifest, status: status)
            if let problem = result.storageError {
                notice = "Some samples couldn't be saved. \(problem)"
                haptics.play(.warning)
            }
            return true
        } catch {
            notice = "The session couldn't be saved. \(error.localizedDescription)"
            haptics.play(.warning)
            return false
        }
    }

    // MARK: Sensors

    private func startPreview() {
        let settings = preferences.value
        relay.target = TrainingPipeline(calibration: settings.activeCalibration, geometry: settings.geometry)
        startSensors()
    }

    private func startSensors() {
        guard motion.isAvailable else { return }
        sensorError = nil
        lastSample = nil
        let relay = relay
        motion.start(rate: preferences.value.samplingRate,
                     onSample: { relay.target?.ingest($0) },
                     onError: { [weak self] message in
                         Task { @MainActor [weak self] in self?.sensorError = message }
                     })
        if preferences.value.usesCamera, CameraService.isSupported {
            camera.start(onSample: { relay.target?.ingest($0) }, onProblem: { [weak self] message in
                Task { @MainActor [weak self] in self?.notice = message }
            })
        }
        startStreaming()
        let started = Date()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                self?.checkSensors(startedAt: started)
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }

    /// The camera switch was used.
    func cameraChanged() {
        guard state == .idle, isVisible else { return }
        camera.stop()
        startPreview()
    }

    private func stopSensors() {
        motion.stop()
        camera.stop()
        screenTask?.cancel()
        screenTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        if state == .idle {
            relay.target = nil
            snapshot = LiveSnapshot()
        }
    }

    /// Sends the racket to other screens, 50 times a second while someone is watching.
    private func startStreaming() {
        screenTask?.cancel()
        screenTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.publish()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func publish() {
        // A dark or locked racket phone would end the show.
        let staysAwake = isSessionActive || screens.isOn
        if UIApplication.shared.isIdleTimerDisabled != staysAwake { UIApplication.shared.isIdleTimerDisabled = staysAwake }
        guard screens.viewerCount > 0, let live = relay.target?.snapshot(), let latest = live.latest else { return }
        let settings = preferences.value
        screens.publish(setup: ScreenSetup(geometry: session?.manifest.geometry ?? settings.geometry, handedness: settings.handedness))
        if let shot = live.shots.last { screens.publish(shot: shot) }
        let q = sensorError == nil ? live.pose?.orientation : nil
        var countdown: Int?
        if case .countdown(let seconds) = state { countdown = seconds }
        screens.publish(state: ScreenState(
            time: latest.timestamp,
            orientation: q?.rounded,
            hand: (Court.handHome(settings.handedness) + live.handDisplacement).rounded,
            hint: hint, countdown: countdown, isRecording: state == .recording, beats: isCounting ? beatTimes : nil,
            missed: live.lastBallMissed, ballsIn: live.shots.filter { $0.outcome == .good }.count,
            balls: live.shots.count, shotID: live.ball == nil ? nil : live.shots.last?.id,
            toss: live.ball == nil ? live.toss : nil, lesson: live.lesson, showsDemo: live.lesson.map { !$0.isFinished }))
        if let lesson = live.lesson {
            screens.publish(demo: lesson.clip, handedness: settings.handedness, stance: settings.stance,
                            offset: lesson.lesson.demoOffset(settings.handedness))
        }
    }

    private var assist: BallAssist {
        guard let activeLesson else { return preferences.value.assist }
        return preferences.value.assist(aim: activeLesson.aim)
    }

    private func refresh() {
        guard let pipeline = relay.target else { return }
        // The sliders work during a session too.
        pipeline.update(assist: assist, interval: preferences.value.rhythmInterval, timing: preferences.value.timing)
        snapshot = pipeline.snapshot()
        let complete = snapshot.swings.filter(\.isComplete).count
        if state == .recording, hitMode == .off, activeLesson == nil, complete > announcedSwings { haptics.play(.swingCompleted) }
        announcedSwings = complete
        // Shots can't be rebuilt from the samples, so keep them safe right away.
        if state == .recording, snapshot.shots.count > savedShots {
            savedShots = snapshot.shots.count
            save(status: .recording)
        }
    }

    /// Reports silence from the sensors instead of leaving old values on screen.
    private func checkSensors(startedAt: Date) {
        let now = Date()
        if let latest = snapshot.latest, latest.timestamp != lastSample?.timestamp {
            lastSample = (latest.timestamp, now)
            if sensorError != nil { sensorError = nil }
        } else if now.timeIntervalSince(lastSample?.seen ?? startedAt) > 1.5, sensorError == nil {
            sensorError = "The motion sensors stopped sending data."
            if state == .recording { haptics.play(.warning) }
        }
    }

    /// Hardware identifier such as "iPhone16,1".
    private static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
