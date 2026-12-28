import Combine
import RealityKit
import SwiftUI

/// The racket on its own, seen from behind the player. Used to check a calibration.
/// Without a pose there is no racket.
struct RacketSceneView: UIViewRepresentable {
    let geometry: RacketGeometry
    /// Called before every rendered frame.
    let pose: @MainActor () -> RacketPose?

    func makeCoordinator() -> RacketSceneCoordinator { RacketSceneCoordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        context.coordinator.attach(to: view, geometry: geometry)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) { context.coordinator.pose = pose }

    static func dismantleUIView(_ view: ARView, coordinator: RacketSceneCoordinator) { coordinator.detach() }
}

@MainActor
final class RacketSceneCoordinator {
    var pose: (@MainActor () -> RacketPose?)?
    private var racket = Entity()
    private var subscription: Cancellable?

    func attach(to view: ARView, geometry: RacketGeometry) {
        view.environment.background = .color(SceneColor.background)
        let anchor = AnchorEntity(world: .zero)
        SceneLights.add(to: anchor)
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 45
        camera.look(at: SIMD3<Float>(0, 0.05, 0), from: SIMD3<Float>(0, 0.45, 2), relativeTo: nil)
        anchor.addChild(camera)
        anchor.addChild(RacketEntity.grid())
        racket = RacketEntity.make(geometry)
        racket.addChild(RacketEntity.axes())
        racket.isEnabled = false
        anchor.addChild(racket)
        view.scene.addAnchor(anchor)
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
    }

    func detach() {
        subscription?.cancel()
        subscription = nil
        pose = nil
    }

    private func render() {
        let current = pose?()
        racket.isEnabled = current != nil
        if let current { racket.orientation = simd_quatf(current.orientation) }
    }
}

extension simd_quatf {
    init(_ q: Quaternion) { self.init(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w)) }
}

enum SceneColor {
    static let background = UIColor(red: 0.043, green: 0.051, blue: 0.071, alpha: 1)
    static let surround = UIColor(red: 0.07, green: 0.14, blue: 0.13, alpha: 1)
    static let court = UIColor(red: 0.10, green: 0.24, blue: 0.42, alpha: 1)
    static let wall = UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1)
    static let line = UIColor(white: 0.92, alpha: 1)
    static let net = UIColor(white: 0.45, alpha: 1)
    static let ball = UIColor(red: 0.85, green: 0.95, blue: 0.25, alpha: 1)
    static let gold = UIColor(red: 0.95, green: 0.84, blue: 0.54, alpha: 1)
    static let good = UIColor(red: 0.31, green: 0.85, blue: 0.55, alpha: 1)
    static let bad = UIColor(red: 0.89, green: 0.36, blue: 0.42, alpha: 1)
}

@MainActor
enum SceneLights {
    static func add(to parent: Entity) {
        for (position, strength) in [(SIMD3<Float>(1, 2, 2), Float(4000)), (SIMD3<Float>(-2, 1, -1.5), Float(2000))] {
            let light = DirectionalLight()
            light.light.intensity = strength
            light.look(at: .zero, from: position, relativeTo: nil)
            parent.addChild(light)
        }
    }
}
