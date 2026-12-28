import RealityKit
import UIKit

/// The virtual racket, in racket axes with the hand at the origin.
@MainActor
enum RacketEntity {
    /// - Parameter tint: draws the whole racket in one see-through color, as an example to copy.
    static func make(_ g: RacketGeometry, tint: UIColor? = nil) -> Entity {
        let root = Entity()
        var ghost = UnlitMaterial(color: tint ?? .systemTeal)
        ghost.blending = .transparent(opacity: 0.55)
        let gold: any RealityKit.Material = tint != nil ? ghost : SimpleMaterial(color: UIColor(red: 0.84, green: 0.71, blue: 0.35, alpha: 1), roughness: 0.35, isMetallic: false)
        let dark: any RealityKit.Material = tint != nil ? ghost : SimpleMaterial(color: UIColor(white: 0.16, alpha: 1), roughness: 0.8, isMetallic: false)
        let strings: any RealityKit.Material = tint != nil ? ghost : UnlitMaterial(color: UIColor(white: 0.75, alpha: 1))

        let center = Vector3(0, g.handToHeadCenter, 0)
        let halfWidth = g.headWidth / 2
        let halfLength = g.headLength / 2
        func rim(_ angle: Double) -> Vector3 {
            center + Vector3(halfWidth * cos(angle), halfLength * sin(angle), 0)
        }

        let gripTop = Vector3(0, 0.09, 0)
        add(root, [TubeMesh(path: [Vector3(0, -g.handOffset, 0), gripTop], radius: 0.017, sides: 8)], dark)
        // Head and the two sides of the throat.
        let ring = (0..<64).map { rim(Double($0) / 64 * 2 * .pi) }
        add(root, [TubeMesh(path: ring, radius: 0.010, closed: true),
                   TubeMesh(path: [gripTop, rim((-125.0).radians)], radius: 0.010),
                   TubeMesh(path: [gripTop, rim((-55.0).radians)], radius: 0.010)], gold)

        var lines: [TubeMesh?] = []
        for i in -5...5 {
            let x = Double(i) / 6 * halfWidth
            let y = halfLength * (1 - (x / halfWidth) * (x / halfWidth)).squareRoot()
            lines.append(TubeMesh(path: [center + Vector3(x, -y, 0), center + Vector3(x, y, 0)], radius: 0.0009, sides: 4))
        }
        for i in -7...7 {
            let y = Double(i) / 8 * halfLength
            let x = halfWidth * (1 - (y / halfLength) * (y / halfLength)).squareRoot()
            lines.append(TubeMesh(path: [center + Vector3(-x, y, 0), center + Vector3(x, y, 0)], radius: 0.0009, sides: 4))
        }
        add(root, lines, strings)
        // Gold disc on the screen's side, so the two faces can be told apart.
        add(root, [TubeMesh(path: [center + Vector3(0, 0, 0.002), center + Vector3(0, 0, 0.005)], radius: 0.03, sides: 24)], gold)
        return root
    }

    /// Racket axes: x red, y green, z blue.
    static func axes() -> Entity {
        let root = Entity()
        for (axis, color) in [(Vector3.unitX, UIColor.systemRed), (.unitY, .systemGreen), (.unitZ, .systemBlue)] {
            add(root, [TubeMesh(path: [.zero, axis * 0.22], radius: 0.004, sides: 6)], UnlitMaterial(color: color))
        }
        return root
    }

    /// Reference grid under the racket. It is not the height of the real court.
    static func grid() -> Entity {
        let root = Entity()
        var lines: [TubeMesh?] = []
        for i in -5...5 {
            let p = Double(i) * 0.25
            lines.append(TubeMesh(path: [Vector3(p, -0.65, -1.25), Vector3(p, -0.65, 1.25)], radius: 0.0015, sides: 3))
            lines.append(TubeMesh(path: [Vector3(-1.25, -0.65, p), Vector3(1.25, -0.65, p)], radius: 0.0015, sides: 3))
        }
        add(root, lines, UnlitMaterial(color: UIColor(red: 0.2, green: 0.24, blue: 0.32, alpha: 1)))
        return root
    }

    static func tube(path: [Vector3], radius: Double, color: UIColor) -> Entity {
        let root = Entity()
        add(root, [TubeMesh(path: path, radius: radius, sides: 6)], UnlitMaterial(color: color))
        return root
    }

    static func add(_ parent: Entity, _ tubes: [TubeMesh?], _ material: any RealityKit.Material) {
        guard let mesh = try? mesh(tubes.compactMap { $0 }) else { return }
        parent.addChild(ModelEntity(mesh: mesh, materials: [material]))
    }

    /// Arrow on the ground that points at the net.
    static func netArrow() -> Entity {
        let root = Entity()
        let y = 0.02
        add(root, [TubeMesh(path: [Vector3(0, y, 11.2), Vector3(0, y, 10.2)], radius: 0.02, sides: 8),
                   TubeMesh(path: [Vector3(-0.18, y, 10.45), Vector3(0, y, 10.2), Vector3(0.18, y, 10.45)], radius: 0.02, sides: 8)],
            UnlitMaterial(color: SceneColor.gold))
        return root
    }

    static func mesh(_ tubes: [TubeMesh]) throws -> MeshResource {
        let descriptors = tubes.map { tube in
            var descriptor = MeshDescriptor()
            descriptor.positions = MeshBuffers.Positions(tube.positions)
            descriptor.normals = MeshBuffers.Normals(tube.normals)
            descriptor.primitives = .triangles(tube.indices)
            return descriptor
        }
        return try MeshResource.generate(from: descriptors)
    }
}
