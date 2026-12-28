import RealityKit
import UIKit

/// Full-size court with net, in court axes.
@MainActor
enum CourtEntity {
    static func make() -> Entity {
        let root = Entity()
        let width = 2 * Court.doublesHalfWidth, length = 2 * Court.halfLength
        box(root, size: Vector3(24, 0.02, 40), at: Vector3(0, -0.03, 0), SceneColor.surround)
        box(root, size: Vector3(width, 0.02, length), at: Vector3(0, -0.01, 0), SceneColor.court)
        // Walls behind and beside the court give the eye something to judge distance by.
        box(root, size: Vector3(24, 3, 0.1), at: Vector3(0, 1.5, -20), SceneColor.wall)
        for side in [-1.0, 1.0] {
            box(root, size: Vector3(0.1, 1, 40), at: Vector3(side * 12, 0.5, 0), SceneColor.wall)
        }

        let line = 0.06, y = 0.006
        for side in [-1.0, 1.0] {
            box(root, size: Vector3(line, 0.012, length), at: Vector3(side * Court.doublesHalfWidth, y, 0), SceneColor.line)
            box(root, size: Vector3(line, 0.012, length), at: Vector3(side * Court.singlesHalfWidth, y, 0), SceneColor.line)
            box(root, size: Vector3(width, 0.012, 0.1), at: Vector3(0, y, side * Court.halfLength), SceneColor.line)
            box(root, size: Vector3(2 * Court.singlesHalfWidth, 0.012, line), at: Vector3(0, y, side * Court.serviceLine), SceneColor.line)
            box(root, size: Vector3(line, 0.012, 0.3), at: Vector3(0, y, side * (Court.halfLength - 0.15)), SceneColor.line)
        }
        box(root, size: Vector3(line, 0.012, 2 * Court.serviceLine), at: Vector3(0, y, 0), SceneColor.line)
        addNet(root)
        return root
    }

    private static func addNet(_ root: Entity) {
        let w = Court.netHalfWidth
        func row(_ share: Double) -> [Vector3] {
            [-w, 0, w].map { Vector3($0, Court.netHeight(atX: $0) * share, 0) }
        }
        var cords: [TubeMesh?] = (1...7).map { TubeMesh(path: row(Double($0) / 8), radius: 0.004, sides: 3) }
        for x in stride(from: -w, through: w, by: 0.2) {
            cords.append(TubeMesh(path: [Vector3(x, 0, 0), Vector3(x, Court.netHeight(atX: x), 0)], radius: 0.004, sides: 3))
        }
        RacketEntity.add(root, cords, UnlitMaterial(color: SceneColor.net))
        RacketEntity.add(root, [TubeMesh(path: row(1), radius: 0.03, sides: 8)], UnlitMaterial(color: SceneColor.line))
        for side in [-1.0, 1.0] {
            RacketEntity.add(root, [TubeMesh(path: [Vector3(side * w, 0, 0), Vector3(side * w, Court.netPostHeight + 0.03, 0)], radius: 0.05)],
                             UnlitMaterial(color: SceneColor.gold))
        }
    }

    /// Highlighted area where the ball should land.
    static func target(_ target: CourtTarget) -> Entity {
        let root = Entity()
        let w = target.halfWidth, d = target.halfDepth
        for side in [-1.0, 1.0] {
            box(root, size: Vector3(2 * w, 0.02, 0.12), at: Vector3(target.x, 0.02, target.z + side * d), SceneColor.gold)
            box(root, size: Vector3(0.12, 0.02, 2 * d), at: Vector3(target.x + side * w, 0.02, target.z), SceneColor.gold)
        }
        var fill = UnlitMaterial(color: SceneColor.gold)
        fill.blending = .transparent(opacity: 0.28)
        let area = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(Vector3(2 * w, 0.01, 2 * d))), materials: [fill])
        area.position = SIMD3<Float>(Vector3(target.x, 0.014, target.z))
        root.addChild(area)
        return root
    }

    /// Flat round marker lying on the ground.
    static func disc(radius: Double, color: UIColor) -> Entity {
        let root = Entity()
        RacketEntity.add(root, [TubeMesh(path: [Vector3(0, 0.014, 0), Vector3(0, 0.020, 0)], radius: radius, sides: 28)],
                         UnlitMaterial(color: color))
        return root
    }

    private static func box(_ parent: Entity, size: Vector3, at position: Vector3, _ color: UIColor) {
        let entity = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(size)), materials: [UnlitMaterial(color: color)])
        entity.position = SIMD3<Float>(position)
        parent.addChild(entity)
    }
}
