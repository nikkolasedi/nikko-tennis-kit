import Combine
import RealityKit
import SwiftUI

enum Viewpoint: String, CaseIterable, Identifiable {
    case player, side, front, top

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Orbit angles in radians. Zero yaw looks from behind the player towards the net.
    var angles: (yaw: Double, pitch: Double) {
        switch self {
        case .player: return (0, (12.0).radians)
        case .side: return ((90.0).radians, (8.0).radians)
        case .front: return (.pi, (12.0).radians)
        case .top: return (0, (85.0).radians)
        }
    }
}

struct SceneFrame {
    var pose: RacketPose?
    var trail: [Vector3] = []
}

/// Draws whatever pose it is given and has no motion of its own. Without a pose there
/// is no racket.
struct RacketSceneView: UIViewRepresentable {
    let geometry: RacketGeometry
    var viewpoint: Viewpoint = .player
    var showsAxes = false
    /// ESTIMATED head path to draw as a line. Change `pathID` when it changes.
    var path: [Vector3] = []
    var pathID: UUID?
    /// Called before every rendered frame with the seconds since the last one.
    let nextFrame: @MainActor (Double) -> SceneFrame

    func makeCoordinator() -> SceneCoordinator { SceneCoordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        context.coordinator.configure(self)
    }

    static func dismantleUIView(_ view: ARView, coordinator: SceneCoordinator) {
        coordinator.detach()
    }
}

@MainActor
final class SceneCoordinator: NSObject {
    private static let trailCount = 40
    private let anchor = AnchorEntity(world: .zero)
    private let camera = PerspectiveCamera()
    private var racket = Entity()
    private var axes = Entity()
    private var pathEntity: Entity?
    private var trail: [ModelEntity] = []
    private var subscription: Cancellable?

    private var geometry: RacketGeometry?
    private var viewpoint: Viewpoint?
    private var pathID: UUID?
    private var frame: (@MainActor (Double) -> SceneFrame)?
    private var yaw = 0.0
    private var pitch = 0.0

    func attach(to view: ARView) {
        view.environment.background = .color(UIColor(red: 0.043, green: 0.051, blue: 0.071, alpha: 1))
        for (position, strength) in [(SIMD3<Float>(1, 2, 2), Float(4000)), (SIMD3<Float>(-2, 1, -1.5), Float(2000))] {
            let light = DirectionalLight()
            light.light.intensity = strength
            light.look(at: .zero, from: position, relativeTo: nil)
            anchor.addChild(light)
        }
        camera.camera.fieldOfViewInDegrees = 45
        anchor.addChild(camera)
        anchor.addChild(RacketEntity.grid())
        axes = RacketEntity.axes()

        let dot = MeshResource.generateSphere(radius: 0.012)
        let material = UnlitMaterial(color: UIColor(red: 0.95, green: 0.84, blue: 0.54, alpha: 1))
        for _ in 0..<Self.trailCount {
            let entity = ModelEntity(mesh: dot, materials: [material])
            entity.isEnabled = false
            anchor.addChild(entity)
            trail.append(entity)
        }
        view.scene.addAnchor(anchor)
        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(orbit(_:))))
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            let elapsed = event.deltaTime
            MainActor.assumeIsolated { self?.render(elapsed) }
        }
    }

    func detach() {
        subscription?.cancel()
        subscription = nil
        frame = nil
    }

    func configure(_ view: RacketSceneView) {
        frame = view.nextFrame
        if geometry != view.geometry {
            geometry = view.geometry
            racket.removeFromParent()
            racket = RacketEntity.make(view.geometry)
            racket.addChild(axes)
            racket.isEnabled = false
            anchor.addChild(racket)
        }
        axes.isEnabled = view.showsAxes
        if viewpoint != view.viewpoint {
            viewpoint = view.viewpoint
            (yaw, pitch) = view.viewpoint.angles
            moveCamera()
        }
        if pathID != view.pathID {
            pathID = view.pathID
            pathEntity?.removeFromParent()
            pathEntity = nil
            if view.path.count > 1 {
                let entity = RacketEntity.tube(path: view.path, radius: 0.004, color: .systemTeal)
                anchor.addChild(entity)
                pathEntity = entity
            }
        }
    }

    private func render(_ elapsed: Double) {
        guard let frame else { return }
        let current = frame(elapsed)
        if let pose = current.pose {
            let q = pose.orientation
            racket.orientation = simd_quatf(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w))
            racket.isEnabled = true
        } else {
            racket.isEnabled = false
        }
        // Spread the dots over the whole trail; older ones are smaller.
        for (i, dot) in trail.enumerated() {
            let index = current.trail.count * i / Self.trailCount
            dot.isEnabled = current.trail.count > 1
            guard dot.isEnabled else { continue }
            dot.position = SIMD3<Float>(current.trail[index])
            dot.scale = SIMD3<Float>(repeating: 0.2 + 0.8 * Float(i) / Float(Self.trailCount))
        }
    }

    @objc private func orbit(_ gesture: UIPanGestureRecognizer) {
        guard let view = gesture.view else { return }
        let move = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        yaw -= Double(move.x) * 0.01
        pitch = min(max(pitch + Double(move.y) * 0.01, -1.4), 1.48)
        moveCamera()
    }

    private func moveCamera() {
        let distance = 2.0
        let target = SIMD3<Float>(0, 0.05, 0)
        let offset = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
        camera.look(at: target, from: target + SIMD3<Float>(offset), relativeTo: nil)
    }
}
