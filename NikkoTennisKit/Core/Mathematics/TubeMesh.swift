import Foundation

/// Triangles for a round tube along a path. Used for the racket frame and trajectories.
struct TubeMesh {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var indices: [UInt32] = []

    /// - Parameter closed: joins the last point to the first, for rings.
    init?(path: [Vector3], radius: Double, sides: Int = 10, closed: Bool = false) {
        var points: [Vector3] = []
        for point in path where points.last.map({ ($0 - point).magnitude > 1e-5 }) ?? true {
            points.append(point)
        }
        guard points.count >= 2, sides >= 3, radius > 0 else { return nil }
        let count = points.count

        var side = Vector3.zero
        for i in 0..<count {
            let previous = closed ? points[(i + count - 1) % count] : points[max(i - 1, 0)]
            let next = closed ? points[(i + 1) % count] : points[min(i + 1, count - 1)]
            let tangent = (next - previous).normalized ?? .unitY
            // Carry the side direction along the path so the tube doesn't twist.
            let fallback = abs(tangent.z) < 0.9 ? Vector3.unitZ : Vector3.unitX
            let carried = side - tangent * side.dot(tangent)
            side = carried.normalized ?? (fallback - tangent * fallback.dot(tangent)).normalized ?? .unitX
            let up = tangent.cross(side)
            for k in 0..<sides {
                let angle = 2 * Double.pi * Double(k) / Double(sides)
                let normal = side * cos(angle) + up * sin(angle)
                positions.append(SIMD3<Float>(points[i] + normal * radius))
                normals.append(SIMD3<Float>(normal))
            }
        }
        for ring in 0..<(closed ? count : count - 1) {
            let nextRing = (ring + 1) % count
            for k in 0..<sides {
                let a = UInt32(ring * sides + k)
                let b = UInt32(ring * sides + (k + 1) % sides)
                let c = UInt32(nextRing * sides + k)
                let d = UInt32(nextRing * sides + (k + 1) % sides)
                indices += [a, b, c, b, d, c]
            }
        }
        if !closed {
            addCap(center: points[0], ring: 0, sides: sides, facing: points[0] - points[1], reversed: true)
            addCap(center: points[count - 1], ring: count - 1, sides: sides,
                   facing: points[count - 1] - points[count - 2], reversed: false)
        }
    }

    private mutating func addCap(center: Vector3, ring: Int, sides: Int, facing: Vector3, reversed: Bool) {
        let normal = SIMD3<Float>(facing.normalized ?? .unitY)
        let base = UInt32(positions.count)
        positions.append(SIMD3<Float>(center))
        normals.append(normal)
        for k in 0..<sides {
            positions.append(positions[ring * sides + k])
            normals.append(normal)
        }
        for k in 0..<sides {
            let a = base + 1 + UInt32(k)
            let b = base + 1 + UInt32((k + 1) % sides)
            indices += reversed ? [base, b, a] : [base, a, b]
        }
    }
}
