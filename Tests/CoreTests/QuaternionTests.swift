import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class QuaternionTests: XCTestCase {
    func testRotatesRightHanded() {
        let q = Quaternion(axis: .unitZ, angle: .pi / 2)
        assertClose(q.act(.unitX), .unitY)
        assertClose(q.inverse.act(.unitY), .unitX)
    }

    func testProductAppliesRightmostFirst() {
        let a = Quaternion(axis: .unitZ, angle: 0.7)
        let b = Quaternion(axis: .unitX, angle: -1.1)
        let v = Vector3(0.3, -2, 1)
        assertClose((a * b).act(v), a.act(b.act(v)))
    }

    func testColumnsRoundTripInEveryBranch() {
        let rotations = [Quaternion.identity,
                         Quaternion(axis: .unitX, angle: 3.1), Quaternion(axis: .unitY, angle: 3.1),
                         Quaternion(axis: .unitZ, angle: 3.1), Quaternion(axis: Vector3(1, 2, 3), angle: 1)]
        for q in rotations {
            let rebuilt = Quaternion(columnsX: q.act(.unitX), y: q.act(.unitY), z: q.act(.unitZ))
            XCTAssertLessThan(q.angle(to: rebuilt), 1e-6)
        }
    }

    func testShortestRotationBetweenDirections() {
        for (a, b) in [(Vector3.unitY, Vector3.unitX), (.unitY, -.unitY), (.unitY, .unitY), (.unitX, Vector3(-0.6, 0.8, 0))] {
            assertClose(Quaternion(from: a, to: b).act(a), b, 1e-6)
        }
    }

    func testAngleIgnoresSign() {
        let q = Quaternion(axis: .unitY, angle: 0.4)
        let negated = Quaternion(w: -q.w, x: -q.x, y: -q.y, z: -q.z)
        XCTAssertEqual(q.angle(to: negated), 0, accuracy: 1e-9)
        assertClose(negated.axis!, .unitY)
    }

    func testSlerpHalfwayAndShortWay() {
        let a = Quaternion(axis: .unitZ, angle: 0.2)
        let b = Quaternion(axis: .unitZ, angle: 1.0)
        let negated = Quaternion(w: -b.w, x: -b.x, y: -b.y, z: -b.z)
        let expected = Quaternion(axis: .unitZ, angle: 0.6)
        XCTAssertLessThan(Quaternion.slerp(a, b, 0.5).angle(to: expected), 1e-7)
        XCTAssertLessThan(Quaternion.slerp(a, negated, 0.5).angle(to: expected), 1e-7)
    }
}

final class TubeMeshTests: XCTestCase {
    /// RealityKit hides triangles seen from behind, so they must all face outwards.
    private func assertFacesOutward(_ mesh: TubeMesh, file: StaticString = #filePath, line: UInt = #line) {
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let t = (0..<3).map { Int(mesh.indices[i + $0]) }
            let p = t.map { Vector3(mesh.positions[$0]) }
            let n = Vector3(mesh.normals[t[0]] + mesh.normals[t[1]] + mesh.normals[t[2]])
            XCTAssertGreaterThan((p[1] - p[0]).cross(p[2] - p[0]).dot(n), 0, file: file, line: line)
        }
    }

    func testTrianglesFaceOutward() throws {
        assertFacesOutward(try XCTUnwrap(TubeMesh(path: [.zero, .unitY], radius: 0.1)))
        let ring = (0..<24).map { i -> Vector3 in
            let a = Double(i) / 24 * 2 * .pi
            return Vector3(cos(a), sin(a), 0)
        }
        assertFacesOutward(try XCTUnwrap(TubeMesh(path: ring, radius: 0.05, closed: true)))
    }

    func testRejectsPathWithoutLength() {
        XCTAssertNil(TubeMesh(path: [.zero, .zero], radius: 0.1))
    }
}
