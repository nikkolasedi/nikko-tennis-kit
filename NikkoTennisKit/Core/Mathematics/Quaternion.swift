import Foundation

typealias Vector3 = SIMD3<Double>

extension SIMD3 where Scalar == Double {
    static var unitX: Self { Self(1, 0, 0) }
    static var unitY: Self { Self(0, 1, 0) }
    static var unitZ: Self { Self(0, 0, 1) }

    func dot(_ other: Self) -> Double { x * other.x + y * other.y + z * other.z }

    func cross(_ other: Self) -> Self {
        Self(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    }

    /// Euclidean length: sqrt(x*x + y*y + z*z).
    var magnitude: Double { dot(self).squareRoot() }

    /// Unit vector, or nil when the vector is too short to have a direction.
    var normalized: Self? {
        let length = magnitude
        return length > 1e-9 ? self / length : nil
    }

    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

/// Unit quaternion. `a * b` applies `b` first, then `a`.
struct Quaternion: Codable, Equatable, Sendable {
    var w: Double
    var x: Double
    var y: Double
    var z: Double

    static let identity = Quaternion(w: 1, x: 0, y: 0, z: 0)

    init(w: Double, x: Double, y: Double, z: Double) {
        self.w = w; self.x = x; self.y = y; self.z = z
    }

    /// Right-handed rotation of `angle` radians around `axis`.
    init(axis: Vector3, angle: Double) {
        guard let unit = axis.normalized else { self = .identity; return }
        let s = sin(angle / 2)
        self.init(w: cos(angle / 2), x: unit.x * s, y: unit.y * s, z: unit.z * s)
    }

    /// Shortest rotation from one unit vector to another.
    init(from a: Vector3, to b: Vector3) {
        let d = a.dot(b)
        if d < -0.99999 {
            // Opposite: any axis at right angles will do.
            let side = abs(a.x) < 0.9 ? Vector3.unitX : Vector3.unitY
            self.init(axis: a.cross(side), angle: .pi)
        } else {
            let c = a.cross(b)
            self = Quaternion(w: 1 + d, x: c.x, y: c.y, z: c.z).normalized
        }
    }

    /// Rotation that maps the standard axes onto the given orthonormal, right-handed
    /// axes (the matrix whose columns are `x`, `y`, `z`).
    init(columnsX cx: Vector3, y cy: Vector3, z cz: Vector3) {
        let trace = cx.x + cy.y + cz.z
        var q: Quaternion
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            q = Quaternion(w: s / 4, x: (cy.z - cz.y) / s, y: (cz.x - cx.z) / s, z: (cx.y - cy.x) / s)
        } else if cx.x > cy.y && cx.x > cz.z {
            let s = (1 + cx.x - cy.y - cz.z).squareRoot() * 2
            q = Quaternion(w: (cy.z - cz.y) / s, x: s / 4, y: (cy.x + cx.y) / s, z: (cz.x + cx.z) / s)
        } else if cy.y > cz.z {
            let s = (1 + cy.y - cx.x - cz.z).squareRoot() * 2
            q = Quaternion(w: (cz.x - cx.z) / s, x: (cy.x + cx.y) / s, y: s / 4, z: (cz.y + cy.z) / s)
        } else {
            let s = (1 + cz.z - cx.x - cy.y).squareRoot() * 2
            q = Quaternion(w: (cx.y - cy.x) / s, x: (cz.x + cx.z) / s, y: (cz.y + cy.z) / s, z: s / 4)
        }
        self = q.normalized
    }

    var norm: Double { (w * w + x * x + y * y + z * z).squareRoot() }

    var normalized: Quaternion {
        let n = norm
        guard n > 1e-12, n.isFinite else { return .identity }
        return Quaternion(w: w / n, x: x / n, y: y / n, z: z / n)
    }

    /// Inverse rotation (for a unit quaternion).
    var inverse: Quaternion { Quaternion(w: w, x: -x, y: -y, z: -z) }

    static func * (a: Quaternion, b: Quaternion) -> Quaternion {
        Quaternion(
            w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
            x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w
        )
    }

    /// Rotates a vector.
    func act(_ v: Vector3) -> Vector3 {
        let u = Vector3(x, y, z)
        let t = 2 * u.cross(v)
        return v + w * t + u.cross(t)
    }

    /// Rotation angle in radians, 0...pi.
    var angle: Double {
        2 * atan2(Vector3(x, y, z).magnitude, abs(w))
    }

    /// Axis of the shortest rotation, or nil when the rotation is almost zero.
    var axis: Vector3? {
        let v = Vector3(x, y, z).normalized
        return w < 0 ? v.map { -$0 } : v
    }

    /// Smallest angle in radians between two orientations.
    func angle(to other: Quaternion) -> Double { (inverse * other).angle }

    /// Spherical interpolation along the shorter arc.
    static func slerp(_ a: Quaternion, _ b: Quaternion, _ fraction: Double) -> Quaternion {
        var end = b
        var d = a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z
        if d < 0 {
            d = -d
            end = Quaternion(w: -b.w, x: -b.x, y: -b.y, z: -b.z)
        }
        let f = min(max(fraction, 0), 1)
        var wa = 1 - f
        var wb = f
        if d < 0.9995 {
            let theta = acos(d)
            wa = sin((1 - f) * theta) / sin(theta)
            wb = sin(f * theta) / sin(theta)
        }
        return Quaternion(w: wa * a.w + wb * end.w, x: wa * a.x + wb * end.x,
                          y: wa * a.y + wb * end.y, z: wa * a.z + wb * end.z).normalized
    }
}

extension Double {
    var degrees: Double { self * 180 / .pi }
    var radians: Double { self * .pi / 180 }
}
