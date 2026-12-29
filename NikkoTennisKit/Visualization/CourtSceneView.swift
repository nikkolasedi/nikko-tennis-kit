import Combine
import RealityKit
import SwiftUI

enum Viewpoint: String, CaseIterable, Identifiable {
    case player, follow, side, top, racket
    /// Close behind the player, to copy the animation. Chosen by lessons, not by hand.
    case coach

    static let choices: [Viewpoint] = [.player, .follow, .side, .top, .racket]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .player: return "Player"
        case .follow: return "Ball"
        case .side: return "Side"
        case .top: return "Top"
        case .racket: return "Racket"
        case .coach: return "Coach"
        }
    }
}

/// Everything that moves, in court axes.
struct CourtFrame {
    /// Nil hides the racket: there is no sensor data to draw.
    var pose: RacketPose?
    var hand = Vector3.zero
    var racketTrail: [Vector3] = []
    var ball: Vector3?
    var ballTrail: [Vector3] = []
    var landing: Vector3?
    var landedIn = false
    /// True from the hit until the next ball: time to look at the whole court.
    var ballWasHit = false
    var demo: DemoFrame?
    var target: CourtTarget?
    /// The other player in a rally.
    var opponent: RallyRacket?
    /// The player seen by the camera.
    var player: BodyFigure?

    init() {}

    /// - Parameters:
    ///   - trail: head positions relative to the hand's home position.
    ///   - time: on the same clock as `ball`.
    init(pose: RacketPose?, displacement: Vector3, trail: [Vector3], handedness: Handedness,
         ball: BallAnimation?, time: Double) {
        let home = Court.handHome(handedness)
        self.pose = pose
        hand = home + displacement
        racketTrail = trail.map { home + $0 }
        show(ball, at: time)
    }

    /// What another phone's racket looks like at one of its moments.
    init(_ receiver: ScreenReceiver, time: Double) {
        if let racket = receiver.racket(at: time) {
            pose = RacketPose(orientation: racket.orientation, headCenter: .zero)
            hand = racket.hand
            racketTrail = receiver.trail(at: time)
        }
        show(receiver.visibleBall, at: time)
        guard let state = receiver.state else { return }
        if ball == nil, let toss = state.toss { ball = toss.position(at: time, racketHead: nil) }
        opponent = state.rally?.second
        player = state.body.flatMap(BodyFigure.init(numbers:))
        if let lesson = state.lesson, !lesson.isFinished {
            target = lesson.target
            let handedness = receiver.setup?.handedness ?? .right
            demo = lesson.clip.frame(at: time, handedness: handedness).moved(by: lesson.lesson.demoOffset(handedness))
        }
    }

    /// The same moment seen by the other player.
    var turned: CourtFrame {
        var frame = CourtFrame()
        if let opponent {
            let own = opponent.turned
            frame.pose = RacketPose(orientation: own.orientation, headCenter: .zero)
            frame.hand = own.hand
        }
        if let pose { frame.opponent = RallyRacket(orientation: pose.orientation, hand: hand).turned }
        frame.ball = ball?.acrossTheNet
        frame.ballTrail = ballTrail.map(\.acrossTheNet)
        frame.landing = landing?.acrossTheNet
        frame.landedIn = landedIn
        return frame
    }

    private mutating func show(_ ball: BallAnimation?, at time: Double) {
        guard let ball else { return }
        self.ball = ball.position(at: time)
        ballTrail = ball.trail(at: time, count: 100)
        landing = ball.landing(at: time)
        ballWasHit = time >= ball.hitTime
        landedIn = ball.outcome == .good
    }
}

/// Court, racket and ball. It draws what it is given and has no motion of its own.
struct CourtSceneView: UIViewRepresentable {
    let geometry: RacketGeometry
    var viewpoint: Viewpoint = .player
    var showsAxes = false
    /// ESTIMATED head path to draw as a line, court axes. Change `pathID` when it changes.
    var path: [Vector3] = []
    var pathID: UUID?
    /// Called before every rendered frame with the seconds since the last one.
    let nextFrame: @MainActor (Double) -> CourtFrame

    func makeCoordinator() -> CourtSceneCoordinator { CourtSceneCoordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) { context.coordinator.configure(self) }

    static func dismantleUIView(_ view: ARView, coordinator: CourtSceneCoordinator) { coordinator.detach() }
}

@MainActor
final class CourtSceneCoordinator: NSObject {
    /// A real ball would be only a few pixels wide at the far baseline.
    private static let ballScale = 2.2

    private let anchor = AnchorEntity(world: .zero)
    private let camera = PerspectiveCamera()
    private var racket = Entity()
    private var axes = Entity()
    private var pathEntity: Entity?
    private var racketDots: [ModelEntity] = []
    private var ballDots: [ModelEntity] = []
    private var ball = Entity()
    private var shadow = Entity()
    private var goodMark = Entity()
    private var badMark = Entity()
    private var opponent = Entity()
    private var figure = FigureEntity()
    private var player = FigureEntity()
    private var targetMark: Entity?
    private var targetArea: CourtTarget?
    private var subscription: Cancellable?

    private var geometry: RacketGeometry?
    private var viewpoint: Viewpoint?
    private var pathID: UUID?
    private var nextFrame: (@MainActor (Double) -> CourtFrame)?
    private var orbit = (yaw: 0.0, pitch: 0.0)
    private var eye = Vector3(0, 2.6, 16.2)
    private var target = Vector3(0, 0.6, 2)

    func attach(to view: ARView) {
        view.environment.background = .color(SceneColor.background)
        SceneLights.add(to: anchor)
        camera.camera.fieldOfViewInDegrees = 50
        anchor.addChild(camera)
        anchor.addChild(CourtEntity.make())
        axes = RacketEntity.axes()

        racketDots = makeDots(count: 30, radius: 0.014, color: SceneColor.gold)
        ballDots = makeDots(count: 100, radius: 0.05, color: SceneColor.ball)
        ball = ModelEntity(mesh: .generateSphere(radius: Float(BallPhysics.radius * Self.ballScale)),
                           materials: [UnlitMaterial(color: SceneColor.ball)])
        shadow = CourtEntity.disc(radius: 0.09, color: UIColor(white: 0.02, alpha: 1))
        goodMark = CourtEntity.disc(radius: 0.22, color: SceneColor.good)
        badMark = CourtEntity.disc(radius: 0.22, color: SceneColor.bad)
        for entity in [ball, shadow, goodMark, badMark] {
            entity.isEnabled = false
            anchor.addChild(entity)
        }
        view.scene.addAnchor(anchor)
        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            let elapsed = event.deltaTime
            MainActor.assumeIsolated { self?.render(elapsed) }
        }
    }

    func detach() {
        subscription?.cancel()
        subscription = nil
        nextFrame = nil
    }

    func configure(_ view: CourtSceneView) {
        nextFrame = view.nextFrame
        if geometry != view.geometry {
            geometry = view.geometry
            racket.removeFromParent()
            racket = RacketEntity.make(view.geometry)
            racket.addChild(axes)
            racket.isEnabled = false
            anchor.addChild(racket)
            opponent.removeFromParent()
            opponent = RacketEntity.make(view.geometry)
            opponent.isEnabled = false
            anchor.addChild(opponent)
            figure.build(view.geometry, in: anchor)
            player.build(view.geometry, in: anchor)
        }
        axes.isEnabled = view.showsAxes
        if viewpoint != view.viewpoint {
            viewpoint = view.viewpoint
            orbit = (0, 0)
        }
        if pathID != view.pathID {
            pathID = view.pathID
            pathEntity?.removeFromParent()
            pathEntity = nil
            if view.path.count > 1 {
                let entity = RacketEntity.tube(path: view.path, radius: 0.006, color: .systemTeal)
                anchor.addChild(entity)
                pathEntity = entity
            }
        }
    }

    private func makeDots(count: Int, radius: Float, color: UIColor) -> [ModelEntity] {
        let mesh = MeshResource.generateSphere(radius: radius)
        let material = UnlitMaterial(color: color)
        return (0..<count).map { _ in
            let dot = ModelEntity(mesh: mesh, materials: [material])
            dot.isEnabled = false
            anchor.addChild(dot)
            return dot
        }
    }

    private func render(_ elapsed: Double) {
        guard let nextFrame else { return }
        let frame = nextFrame(elapsed)
        racket.isEnabled = frame.pose != nil
        if let pose = frame.pose {
            racket.orientation = simd_quatf(pose.orientation)
            racket.position = SIMD3<Float>(frame.hand)
        }
        opponent.isEnabled = frame.opponent != nil
        if let other = frame.opponent {
            opponent.orientation = simd_quatf(other.orientation)
            opponent.position = SIMD3<Float>(other.hand)
        }
        figure.show(frame.demo)
        player.show(frame.player)
        if targetArea != frame.target {
            targetArea = frame.target
            targetMark?.removeFromParent()
            targetMark = frame.target.map { CourtEntity.target($0) }
            if let targetMark { anchor.addChild(targetMark) }
        }
        place(racketDots, along: frame.racketTrail)
        place(ballDots, along: frame.ballTrail)

        ball.isEnabled = frame.ball != nil
        shadow.isEnabled = frame.ball != nil
        if let position = frame.ball {
            ball.position = SIMD3<Float>(position)
            shadow.position = SIMD3<Float>(Vector3(position.x, 0, position.z))
        }
        goodMark.isEnabled = frame.landing != nil && frame.landedIn
        badMark.isEnabled = frame.landing != nil && !frame.landedIn
        if let landing = frame.landing {
            goodMark.position = SIMD3<Float>(Vector3(landing.x, 0, landing.z))
            badMark.position = goodMark.position
        }
        moveCamera(frame, elapsed)
    }

    /// Spreads the dots over the whole trail; older ones are smaller.
    private func place(_ dots: [ModelEntity], along trail: [Vector3]) {
        for (i, dot) in dots.enumerated() {
            dot.isEnabled = trail.count > 1
            guard dot.isEnabled else { continue }
            dot.position = SIMD3<Float>(trail[trail.count * i / dots.count])
            dot.scale = SIMD3<Float>(repeating: 0.3 + 0.7 * Float(i) / Float(dots.count))
        }
    }

    private func moveCamera(_ frame: CourtFrame, _ elapsed: Double) {
        var wantedEye = Vector3(0, 2.6, 16.2)
        var wantedTarget = Vector3(0, 0.6, 2)
        switch viewpoint ?? .player {
        case .player:
            // Rise after the hit: from low down the far half is only a thin strip.
            if frame.ballWasHit {
                wantedEye = Vector3(0, 9, 21)
                wantedTarget = Vector3(0, 0, 4)
                // Look up and step back for balls that fly high.
                if let ball = frame.ball, ball.y > 4 {
                    wantedEye.z += (ball.y - 4) * 0.7
                    wantedTarget.y = (ball.y - 4) * 0.7
                }
            }
        case .follow:
            if let ball = frame.ball {
                wantedEye = Vector3(ball.x * 0.7, max(ball.y, 0.5) + 1.6, ball.z + 5.5)
                wantedTarget = ball
            }
        case .side:
            wantedEye = Vector3(29, 13, 0)
            wantedTarget = Vector3(0, 0, 0)
        case .top:
            wantedEye = Vector3(0, 29, 1)
            wantedTarget = .zero
        case .coach:
            let side = frame.demo.map { $0.head.x < 0 ? -1.0 : 1.0 } ?? -1
            wantedEye = Vector3(0.35 * side, 2.0, 15.6)
            wantedTarget = Vector3(0.35 * side, 1.05, 11.8)
        case .racket:
            let home = Vector3(frame.hand.x, 1.1, 11.9)
            wantedEye = home + Vector3(0, 0.6, 2.4)
            wantedTarget = home
        }
        let offset = wantedEye - wantedTarget
        let yaw = Quaternion(axis: .unitY, angle: orbit.yaw)
        let sideways = Vector3.unitY.cross(offset).normalized ?? .unitX
        var turned = yaw.act(Quaternion(axis: sideways, angle: -orbit.pitch).act(offset))
        turned.y = max(turned.y, 0.2 - wantedTarget.y) // Stay above the ground.
        wantedEye = wantedTarget + turned

        let share = 1 - exp(-elapsed * 5)
        eye += (wantedEye - eye) * share
        target += (wantedTarget - target) * share
        camera.look(at: SIMD3<Float>(target), from: SIMD3<Float>(eye), relativeTo: nil)
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        guard let view = gesture.view else { return }
        let move = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        orbit.yaw -= Double(move.x) * 0.008
        orbit.pitch = min(max(orbit.pitch + Double(move.y) * 0.006, -0.8), 0.8)
    }
}
