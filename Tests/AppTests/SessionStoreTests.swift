import SwiftData
import XCTest
@testable import NikkoTennisKit

@MainActor
final class SessionStoreTests: XCTestCase {
    private func makeStore() throws -> SessionStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try SessionStore(inMemory: true, folder: folder)
    }

    private func makeManifest() -> SessionManifest {
        SessionManifest(id: UUID(), startedAt: Date(), deviceModel: "test", systemVersion: "0", appVersion: "0",
                        requestedRate: 100, calibration: .assumedAlignment(handedness: .left),
                        geometry: .init(), detection: .init())
    }

    private var samples: [MotionSample] {
        SyntheticMotion.samples(duration: 4) { SyntheticMotion.stroke($0, contact: 2) }
    }

    func testCreateSaveLoadDelete() async throws {
        let store = try makeStore()
        var manifest = makeManifest()
        let (record, writer) = try store.create(manifest)
        try samples.forEach(writer.append)
        try writer.flush()
        manifest.reanalyze(samples: samples)
        try store.update(record, manifest: manifest, status: .completed)

        let loaded = try XCTUnwrap(try store.allRecords().first)
        XCTAssertEqual(loaded.swingCount, 1)
        XCTAssertEqual(try loaded.manifest(), manifest)
        let stored = try await store.samples(loaded)
        XCTAssertEqual(stored, samples)

        let url = try await store.export(loaded)
        XCTAssertEqual(try SessionExport.decode(Data(contentsOf: url)).samples, samples)

        try store.delete(loaded)
        XCTAssertTrue(try store.allRecords().isEmpty)
    }

    func testInterruptedSessionIsRecovered() async throws {
        let store = try makeStore()
        let (_, writer) = try store.create(makeManifest())
        try samples.forEach(writer.append)
        try writer.flush()
        _ = try store.create(makeManifest()) // Nothing recorded: should disappear.

        try await store.recoverInterruptedSessions()

        let records = try store.allRecords()
        XCTAssertEqual(records.map(\.status), [.recovered])
        XCTAssertEqual(records.first?.swingCount, 1)
    }
}
