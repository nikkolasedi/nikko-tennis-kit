import Foundation
import Observation
import UIKit

/// One phone's side of a two-player rally. The host's phone also runs the match.
@MainActor @Observable
final class RallySession {
    enum Stage: Equatable {
        case lobby
        /// Host waits for the second racket, or guest looks for the host.
        case connecting
        /// Both connected: point at the net.
        case aiming
        /// This player is ready, the other isn't yet.
        case waiting
        case playing
    }

    private(set) var stage: Stage = .lobby
    private(set) var player: RallyPlayer = .host
    private(set) var score = RallyScore()
    private(set) var notice: String?
    private(set) var isMyBall = false
    private(set) var isMissed = false
    var reach: ReachHelp = .justSwing
    let client = ScreenClient()

    var screens: ScreenServer { model.screens }
    var sensorsAvailable: Bool { model.motion.isAvailable }
    var isCalibrated: Bool { model.preferences.value.calibration != nil }
    var geometry: RacketGeometry { model.preferences.value.geometry }
    private var handedness: Handedness { model.preferences.value.handedness }

    var hint: String {
        switch stage {
        case .lobby: return ""
        case .connecting: return player == .host ? "Waiting for the second racket" : "Looking for the first racket"
        case .aiming: return "Point the racket at the net and hold still"
        case .waiting: return "Ready. Waiting for the other player"
        case .playing:
            if !score.message.isEmpty { return score.message }
            if isMissed { return "Missed" }
            return isMyBall ? "Your ball! Hit on the last beep" : "Other player's ball"
        }
    }

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let relay = PipelineRelay()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var match = RallyMatch()
    @ObservationIgnored private var clock = ClockMatch()
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var otherIsReady = false
    @ObservationIgnored private var otherRacket: RallyRacket?
    /// Own axes and own time.
    @ObservationIgnored private var ball: RallyBall?
    @ObservationIgnored private var ballID = UUID()
    @ObservationIgnored private var toss: BallToss?

    init(model: AppModel) { self.model = model }

    // MARK: Lobby

    func host() {
        player = .host
        stage = .connecting
        screens.onPlayerMessage = { [weak self] in self?.receive($0) }
        if !screens.isOn { screens.start() }
        run()
    }

    func join() {
        player = .guest
        stage = .connecting
        client.onPlayerMessage = { [weak self] in self?.receive($0) }
        client.search()
        run()
    }

    func leave() {
        task?.cancel()
        task = nil
        screens.onPlayerMessage = nil
        client.stop()
        model.motion.stop()
        model.camera.stop()
        model.sound.shutdown()
        relay.target = nil
        UIApplication.shared.isIdleTimerDisabled = screens.isOn
        stage = .lobby
    }

    private var isConnected: Bool { player == .host ? screens.hasPlayer : client.state == .connected }

    // MARK: Playing

    private func run() {
        UIApplication.shared.isIdleTimerDisabled = true
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func startSensors() {
        stage = .aiming
        isReady = false
        let settings = model.preferences.value
        let pipeline = TrainingPipeline(calibration: settings.activeCalibration, geometry: settings.geometry, hitMode: .automatic,
                                        assist: settings.assist(aim: .rally),
                                        onAimed: { [weak self] in Task { @MainActor [weak self] in self?.aimed() } },
                                        onCue: { [weak self] cue in Task { @MainActor [weak self] in self?.handle(cue) } })
        pipeline.playRally(reach: reach.range)
        pipeline.startWhenAimed()
        relay.target = pipeline
        let relay = relay
        model.motion.start(rate: settings.samplingRate, onSample: { relay.target?.ingest($0) }, onError: { [weak self] message in
            Task { @MainActor [weak self] in self?.notice = message }
        })
        if reach == .moveToBall {
            model.camera.start(onSample: { relay.target?.ingest($0) }, onProblem: { [weak self] message in
                Task { @MainActor [weak self] in self?.notice = message }
            })
        }
        model.haptics.prepare()
        do { try model.sound.prepare() } catch { notice = "Sound couldn't be started. \(error.localizedDescription)" }
    }

    private func aimed() {
        guard stage == .aiming else { return }
        model.haptics.play(.correctPhase)
        isReady = true
        stage = .waiting
        if player == .guest { send(RallyMessage(isReady: true)) }
    }

    private func tick() {
        if stage == .connecting, isConnected {
            // The guest first needs to know how the host wants to play.
            if player == .host { startSensors() } else if clock.toLocal(0) != nil { startSensors() }
        }
        if stage != .lobby, stage != .connecting, !isConnected {
            notice = "The other phone has left. Waiting for it to come back."
            match.stop()
            otherIsReady = false
            ball = nil
            relay.target?.cancelBall()
            model.motion.stop()
            model.camera.stop()
            stage = .connecting
        }
        guard stage != .lobby else { return }
        let live = relay.target?.snapshot()
        let now = live?.latest?.timestamp
        if player == .host {
            let time = now ?? ProcessInfo.processInfo.systemUptime
            if stage == .waiting, isReady, otherIsReady, let now {
                notice = nil
                stage = .playing
                perform(match.start(now: now))
            }
            if stage == .playing, let now { perform(match.tick(now: now)) }
            if stage == .playing { score = match.score }
            screens.sendToPlayer(RallyMessage(time: time, racket: racket(live)?.turned, score: score, reach: reach), canSkip: true)
            showOnScreens(live, now: time)
        } else if let racket = racket(live) {
            send(RallyMessage(racket: racket.turned), canSkip: true)
        }
    }

    private func perform(_ commands: RallyMatch.Commands) {
        score = match.score
        for (target, command) in commands {
            if target == player {
                obey(command) { $0 }
            } else if let now = relay.target?.snapshot().latest?.timestamp {
                screens.sendToPlayer(RallyMessage(time: now, commands: [command], score: score))
            }
        }
    }

    /// - Parameter toOwn: turns host time into this phone's time.
    private func obey(_ command: RallyCommand, _ toOwn: (Double) -> Double?) {
        func own(_ ball: RallyBall) -> RallyBall? {
            guard let hit = toOwn(ball.hitTime) else { return nil }
            var copy = ball
            copy.hitTime = hit
            copy.arrival = ball.arrival.flatMap(toOwn)
            return copy
        }
        isMissed = false
        ballID = UUID()
        switch command {
        case .serve(let time):
            guard let time = toOwn(time) else { return }
            ball = nil
            isMyBall = true
            toss = BallToss(apexTime: time, handedness: handedness)
            relay.target?.expectBall(at: time, contact: nil)
        case .receive(let incoming):
            guard let incoming = own(incoming), let arrival = incoming.arrival else { return }
            ball = incoming
            toss = nil
            isMyBall = true
            relay.target?.expectBall(at: arrival, contact: incoming.contact)
        case .watch(let other):
            ball = own(other)
            toss = nil
            isMyBall = false
        case .pointOver:
            ball = nil
            toss = nil
            isMyBall = false
            relay.target?.cancelBall()
        }
    }

    private func handle(_ cue: ShotCue) {
        guard stage == .playing || player == .guest else { return }
        switch cue {
        case .rhythm(let beats):
            model.sound.playBeats(beats)
        case .hit(let shot):
            model.haptics.play(.ballHit)
            model.sound.playHit()
            isMyBall = false
            let time = shot.contact.timestamp
            if player == .host {
                perform(match.hit(by: .host, shot: shot, time: time))
            } else if let hostTime = clock.toRemote(time) {
                send(RallyMessage(shot: shot, hitTime: hostTime))
            }
        case .missed:
            isMissed = true
            let reason = (relay.target?.snapshot().contactPoint).map { _ in "Missed" } ?? "No serve"
            if player == .host, let now = relay.target?.snapshot().latest?.timestamp {
                perform(match.miss(by: .host, reason: reason, now: now))
            } else {
                send(RallyMessage(missed: reason))
            }
        case .lesson:
            break
        }
    }

    // MARK: Messages

    private func send(_ message: RallyMessage, canSkip: Bool = false) {
        guard let data = try? message.data() else { return }
        client.send(data, canSkip: canSkip)
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONDecoder().decode(RallyMessage.self, from: data) else { return }
        if let racket = message.racket { otherRacket = racket }
        if player == .host {
            if message.isReady == true { otherIsReady = true }
            guard let now = relay.target?.snapshot().latest?.timestamp else { return }
            if let shot = message.shot, let time = message.hitTime { perform(match.hit(by: .guest, shot: shot, time: time)) }
            if let reason = message.missed { perform(match.miss(by: .guest, reason: reason, now: now)) }
        } else {
            // Sensor times are seconds since start-up, the same as this clock.
            if let time = message.time { clock.note(remote: time, local: ProcessInfo.processInfo.systemUptime) }
            if let reach = message.reach, stage == .connecting { self.reach = reach }
            if let score = message.score { self.score = score }
            if let commands = message.commands {
                notice = nil
                if stage == .waiting { stage = .playing }
                for command in commands { obey(command) { clock.toLocal($0) } }
            }
        }
    }

    // MARK: Drawing

    /// How far the racket is brought towards an incoming ball.
    private func help(now: Double, displacement: Vector3) -> Vector3 {
        guard isMyBall, !isMissed, let ball, let arrival = ball.arrival, let contact = ball.contact else { return .zero }
        let own = BallToss(apexTime: 0, handedness: handedness, displacement: displacement).apex
        let way = contact - own
        guard abs(way.x) <= reach.range else { return .zero }
        let share = min(max((now - ball.hitTime) / max(arrival - 0.25 - ball.hitTime, 0.1), 0), 1)
        return way * (share * share * (3 - 2 * share))
    }

    private func racket(_ live: LiveSnapshot?) -> RallyRacket? {
        guard let live, let pose = live.pose, let now = live.latest?.timestamp else { return nil }
        let moved = live.handDisplacement + help(now: now, displacement: live.hasCamera ? live.handDisplacement : .zero)
        return RallyRacket(orientation: pose.orientation, hand: Court.handHome(handedness) + moved)
    }

    func courtFrame() -> CourtFrame {
        guard let live = relay.target?.snapshot(), let now = live.latest?.timestamp else { return CourtFrame() }
        var frame = CourtFrame(pose: live.pose, displacement: live.handDisplacement + help(now: now, displacement: live.hasCamera ? live.handDisplacement : .zero),
                               trail: [], handedness: handedness, ball: ball?.animation, time: now)
        if ball == nil, let toss { frame.ball = toss.position(at: now, racketHead: nil) }
        frame.opponent = otherRacket
        // Stay low behind the player: the ball comes back.
        frame.ballWasHit = false
        return frame
    }

    private func showOnScreens(_ live: LiveSnapshot?, now: Double) {
        guard screens.viewerCount > 0 else { return }
        screens.publish(setup: ScreenSetup(geometry: geometry, handedness: handedness))
        if let ball { screens.publish(shot: ScreenShot(ball, id: ballID)) }
        let own = racket(live)
        screens.publish(state: ScreenState(time: now, orientation: own?.orientation.rounded, hand: own?.hand.rounded,
                                           hint: stage == .playing && !score.message.isEmpty ? score.message : (stage == .playing ? "Rally: \(score.hits)" : "Two players: point your rackets at the net"),
                                           countdown: nil, isRecording: stage == .playing, beats: nil, missed: false, ballsIn: 0, balls: 0,
                                           shotID: ball == nil ? nil : ballID, toss: ball == nil ? toss : nil,
                                           rally: ScreenRally(score: score, second: otherRacket)))
    }
}
