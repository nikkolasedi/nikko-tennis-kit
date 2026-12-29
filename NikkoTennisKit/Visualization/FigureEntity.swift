import RealityKit
import UIKit

/// The animated player with a see-through racket.
@MainActor
final class FigureEntity {
    private let root = Entity()
    private var racket = Entity()
    private var head = Entity()
    private var bones: [ModelEntity] = []

    func build(_ geometry: RacketGeometry, in parent: Entity) {
        root.removeFromParent()
        racket.removeFromParent()
        racket = RacketEntity.make(geometry, tint: .systemTeal)
        root.addChild(racket)
        if bones.isEmpty { buildBody() }
        root.isEnabled = false
        parent.addChild(root)
    }

    private func buildBody() {
        let skin = SimpleMaterial(color: UIColor(red: 0.62, green: 0.68, blue: 0.80, alpha: 1), roughness: 0.7, isMetallic: false)
        head = ModelEntity(mesh: .generateSphere(radius: Float(DemoFrame.headRadius)), materials: [skin])
        root.addChild(head)
        // One rod of length and radius 1, stretched to fit every limb.
        guard let tube = TubeMesh(path: [.zero, .unitY], radius: 1, sides: 14), let mesh = try? RacketEntity.mesh([tube]) else { return }
        for _ in 0..<DemoFrame.boneCount {
            let bone = ModelEntity(mesh: mesh, materials: [skin])
            root.addChild(bone)
            bones.append(bone)
        }
    }

    /// The live player. The racket is drawn separately.
    func show(_ figure: BodyFigure?) {
        root.isEnabled = figure != nil
        racket.isEnabled = false
        guard let figure else { return }
        head.position = SIMD3<Float>(figure.head)
        place(figure.bones)
    }

    func show(_ frame: DemoFrame?) {
        root.isEnabled = frame != nil
        guard let frame else { return }
        racket.orientation = simd_quatf(frame.orientation)
        racket.position = SIMD3<Float>(frame.hand)
        head.position = SIMD3<Float>(frame.head)
        place(frame.bones)
    }

    private func place(_ frames: [DemoFrame.Bone]) {
        for (entity, bone) in zip(bones, frames) {
            let line = bone.to - bone.from
            let direction = line.normalized ?? .unitY
            entity.position = SIMD3<Float>(bone.from)
            entity.scale = SIMD3<Float>(Vector3(bone.radius, line.magnitude, bone.radius))
            entity.orientation = simd_quatf(Quaternion(from: .unitY, to: direction))
        }
    }
}
