import Combine
import RealityKit
import SwiftUI

/// The animated player, and the user's own racket next to the example to copy.
struct DemoSceneView: UIViewRepresentable {
    let clip: DemoClip
    let handedness: Handedness
    var stance: Stance = .open
    var geometry = RacketGeometry()
    /// The user's racket, scene axes. Nil hides it.
    var own: (@MainActor () -> (orientation: Quaternion, hand: Vector3)?)?

    func makeCoordinator() -> DemoSceneCoordinator { DemoSceneCoordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        context.coordinator.attach(to: view, geometry: geometry)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) { context.coordinator.configure(self) }

    static func dismantleUIView(_ view: ARView, coordinator: DemoSceneCoordinator) { coordinator.detach() }
}

@MainActor
final class DemoSceneCoordinator {
    private let figure = FigureEntity()
    private var racket = Entity()
    private var view: DemoSceneView?
    private var time = 0.0
    private var subscription: Cancellable?

    func attach(to view: ARView, geometry: RacketGeometry) {
        view.environment.background = .color(SceneColor.background)
        let anchor = AnchorEntity(world: .zero)
        SceneLights.add(to: anchor)
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 42
        // Behind the player and a little to the side, so front and back can be told apart.
        camera.look(at: SIMD3<Float>(0.05, 1.0, 11.8), from: SIMD3<Float>(-1.5, 1.9, 15.2), relativeTo: nil)
        anchor.addChild(camera)
        let grid = RacketEntity.grid()
        grid.position = SIMD3<Float>(0, 0.65, 11.9)
        anchor.addChild(grid)
        anchor.addChild(RacketEntity.netArrow())
        figure.build(geometry, in: anchor)
        racket = RacketEntity.make(geometry)
        racket.isEnabled = false
        anchor.addChild(racket)
        view.scene.addAnchor(anchor)
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            let elapsed = event.deltaTime
            MainActor.assumeIsolated { self?.render(elapsed) }
        }
    }

    func configure(_ new: DemoSceneView) {
        if view?.clip != new.clip { time = 0 }
        view = new
    }

    func detach() {
        subscription?.cancel()
        subscription = nil
        view = nil
    }

    private func render(_ elapsed: Double) {
        guard let view else { return }
        time += elapsed
        figure.show(view.clip.frame(at: time, handedness: view.handedness, stance: view.stance))
        let own = view.own?()
        racket.isEnabled = own != nil
        if let own {
            racket.orientation = simd_quatf(own.orientation)
            racket.position = SIMD3<Float>(own.hand)
        }
    }
}
