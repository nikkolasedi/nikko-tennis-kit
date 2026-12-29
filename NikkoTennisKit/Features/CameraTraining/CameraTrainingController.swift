import Foundation
import Observation
import UIKit

/// Training with the phone on a stand: the camera sees body and racket.
@MainActor @Observable
final class CameraTrainingController {
    enum Phase: Equatable {
        case setup, starting
        case calibrating
        case review(BodyProfile)
        case checking
        case checked([PoseCheck.Result])
        case playing
    }

    private(set) var phase = Phase.setup
    private(set) var snapshot = CameraRelay.Snapshot()
    private(set) var status = BodyCameraService.Status()
    private(set) var problem: String?
    /// Last thing said, also shown on the screens.
    private(set) var spoken = ""
    private(set) var swings: [CameraSwing] = []
    private(set) var shots: [Shot] = []
    private(set) var checkResults: [PoseCheck.Result] = []

    let cameras: [BodyCameraService.Camera]
    var camera: BodyCameraService.Camera? {
        didSet { rate = Self.bestRate(camera) }
    }
    var rate = 60

    @ObservationIgnored let service = BodyCameraService()
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let relay = CameraRelay()
    @ObservationIgnored private let voice = VoiceService()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var tracker: BodyTracker?
    @ObservationIgnored private var lastShotTime = -Double.infinity
    @ObservationIgnored private var lastPublished = 0.0
    /// How long a shot stays on the court, s.
    private static let showShot = 3.5

    init(model: AppModel) {
        self.model = model
        cameras = BodyCameraService.cameras()
        camera = cameras.first
        rate = Self.bestRate(cameras.first)
    }

    var screens: ScreenServer { model.screens }
    var preferences: PreferencesStore { model.preferences }
    var profile: BodyProfile? {
        // Learned for the other hand or with another model it would be wrong.
        let settings = preferences.value
        return settings.bodyProfile.flatMap { $0.handedness == settings.handedness && $0.engine == settings.bodyEngine ? $0 : nil }
    }
    var lastSwing: CameraSwing? { swings.last }
    var lastShot: Shot? { shots.last }

    /// 120 is the fastest that body tracking can make use of; the short exposure does the rest.
    private static func bestRate(_ camera: BodyCameraService.Camera?) -> Int {
        guard let camera else { return 60 }
        return camera.rates.last { $0 <= 120 } ?? camera.rates[0]
    }

    // MARK: Steps

    func calibrate() async {
        guard await startCamera() else { return }
        swings = []
        shots = []
        let settings = preferences.value
        service.search = .objects
        relay.isSpeaking = false
        relay.set(.calibration(BodyCalibration(handedness: settings.handedness, height: settings.playerHeight, focalLength: service.focalLength,
                                               engine: settings.bodyEngine)))
        phase = .calibrating
    }

    func skipStep() {
        voice.stop()
        relay.skip()
    }

    /// The player may know better than the camera what is in the hand.
    func setHeld(_ kind: HeldKind) {
        guard case .review(var profile) = phase else { return }
        profile.held = kind
        phase = .review(profile)
        preferences.value.bodyProfile = profile
    }

    func check() async {
        guard let profile, await startCamera() else { return }
        prepare(profile)
        checkResults = []
        relay.set(.check(makePlay(profile), PoseCheck(profile: profile)))
        phase = .checking
    }

    func play() async {
        guard let profile, await startCamera() else { return }
        prepare(profile)
        swings = []
        shots = []
        lastShotTime = -.infinity
        relay.set(.play(makePlay(profile)))
        phase = .playing
        say(tracker == nil ? "Stand in the middle and face the camera. Then swing whenever you like." : "Ready. Swing whenever you like.")
    }

    private func prepare(_ profile: BodyProfile) {
        service.search = profile.held == .palm ? .palm : .objects
        relay.isSpeaking = false
    }

    private func makePlay(_ profile: BodyProfile) -> CameraPlay {
        CameraPlay(profile: profile, tracker: tracker, geometry: preferences.value.geometry, focalLength: service.focalLength,
                   assist: BallAssist(power: 1.5, lift: preferences.value.netHelp))
    }

    func backToSetup() {
        stopCamera()
        phase = .setup
    }

    func leave() {
        stopCamera()
        model.sound.shutdown()
        UIApplication.shared.isIdleTimerDisabled = screens.isOn
    }

    // MARK: Camera

    private func startCamera() async -> Bool {
        if task != nil { return true }
        guard let camera else {
            problem = "This device has no rear camera the app can use."
            return false
        }
        problem = nil
        phase = .starting
        try? model.sound.prepare()
        let relay = relay
        let isRunning = await service.start(camera: camera, rate: rate, engine: preferences.value.bodyEngine, handedness: preferences.value.handedness,
                                            onReading: { relay.process($0) },
                                            onProblem: { text in Task { @MainActor [weak self] in self?.problem = text } })
        // The screen may have been closed in the meantime.
        guard isRunning, phase == .starting else {
            service.stop()
            if phase == .starting { phase = .setup }
            return false
        }
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
        // Wait for the first pictures: they tell which way up the phone stands.
        try? await Task.sleep(for: .milliseconds(400))
        return task != nil
    }

    private func stopCamera() {
        task?.cancel()
        task = nil
        voice.stop()
        service.stop()
        relay.set(.idle)
        tracker = nil
        phase = .setup
    }

    private func say(_ text: String, interrupts: Bool = false) {
        spoken = text
        voice.say(text, interrupts: interrupts)
        relay.isSpeaking = true
    }

    private func refresh() {
        for event in relay.takeEvents() { handle(event) }
        relay.isSpeaking = voice.isSpeaking
        snapshot = relay.snapshot
        let new = service.status
        if new != status { status = new }
        publish()
    }

    private func handle(_ event: CameraRelay.Event) {
        switch event {
        case .calibration(.say(let text)): say(text, interrupts: true)
        case .calibration(.done): break
        case .calibration(.finished(let profile)):
            tracker = relay.tracker
            preferences.value.bodyProfile = profile
            phase = .review(profile)
            relay.set(.idle)
            say("Calibration done. I see \(profile.held == .palm ? "no racket, so I follow your hand" : profile.held == .racket ? "a racket" : "a small bat or something similar").")
        case .check(.say(let text)): say(text)
        case .check(.judged(let pose, let isRight)):
            checkResults.append(PoseCheck.Result(pose: pose, wasRecognised: isRight))
            say(isRight ? "Yes." : "Not recognised.")
        case .check(.finished):
            let count = checkResults.filter(\.wasRecognised).count
            phase = .checked(checkResults)
            relay.set(.idle)
            say("I recognised \(count) of \(checkResults.count).")
        case .swing(let swing, let shot):
            swings.append(swing)
            shots.append(shot)
            lastShotTime = swing.time
            model.sound.playHit()
        }
    }

    // MARK: Second screen

    var hint: String {
        switch phase {
        case .setup, .starting: return "Getting ready"
        case .calibrating, .checking: return spoken
        case .review, .checked: return spoken
        case .playing:
            if snapshot.body == nil { return "Step into the picture" }
            let stance = snapshot.stance.map(\.title) ?? "Moving"
            guard let swing = lastSwing, snapshot.time - swing.time < Self.showShot else { return stance }
            return "\(swing.isForehand ? "Forehand" : "Backhand") · racket \(swing.speedHasDepth ? "" : "≥ ")\(Format.kilometresPerHour(swing.speed)) km/h"
        }
    }

    private func publish() {
        guard screens.viewerCount > 0, snapshot.time > 0, snapshot.time != lastPublished else { return }
        lastPublished = snapshot.time
        let settings = preferences.value
        screens.publish(setup: ScreenSetup(geometry: settings.geometry, handedness: settings.handedness))
        if let shot = shots.last { screens.publish(shot: shot) }
        let center = CameraPlay.center(settings.handedness)
        // Drawn where the player will be when the picture appears, to hide the delay.
        let late = ProcessInfo.processInfo.systemUptime - snapshot.time + ScreenReceiver.delay
        let ahead = phase == .playing ? snapshot.prediction.ahead(by: late) : nil
        let body = ahead?.body ?? snapshot.body, heldPose = ahead?.held ?? snapshot.heldPose
        let shift = center + (body?.position ?? .zero)
        // A bare hand or a small bat must not look like a racket.
        let racket = profile?.held == .racket ? heldPose : nil
        let hand = racket.map { shift + $0.face - $0.orientation.act(Vector3(0, settings.geometry.handToHeadCenter, 0)) }
        var state = ScreenState(time: snapshot.time, orientation: racket?.orientation.rounded, hand: hand?.rounded, hint: hint, countdown: nil,
                                isRecording: phase == .playing, beats: nil, missed: false, ballsIn: shots.filter { $0.outcome == .good }.count,
                                balls: shots.count, shotID: snapshot.time - lastShotTime < Self.showShot ? shots.last?.id : nil)
        state.body = body.map { BodyFigure($0, center: center).numbers }
        state.closeUp = phase != .playing
        screens.publish(state: state)
    }
}
