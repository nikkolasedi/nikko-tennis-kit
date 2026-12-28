import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class SessionDataTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func manifest() -> SessionManifest {
        SessionManifest(id: UUID(), startedAt: Date(timeIntervalSince1970: 1_800_000_000), deviceModel: "test",
                        systemVersion: "0", appVersion: "0", requestedRate: 100,
                        calibration: .assumedAlignment(handedness: .right, date: Date(timeIntervalSince1970: 1_800_000_000)),
                        geometry: .init(), detection: .init())
    }

    private var strokes: [MotionSample] {
        SyntheticMotion.samples(duration: 8, jitter: 0.2) {
            SyntheticMotion.stroke($0, contact: 2) + SyntheticMotion.stroke($0, contact: 5)
        }
    }

    func testSampleFileIsExact() throws {
        let url = folder.appendingPathComponent("a.ntks")
        let writer = try SampleFileWriter(url: url)
        try strokes.forEach(writer.append)
        try writer.flush()
        XCTAssertEqual(try SampleFile.read(url), strokes)
    }

    func testTruncatedFileKeepsWholeSamples() throws {
        var data = SampleFile.header
        strokes.prefix(3).forEach { SampleFile.encode($0, into: &data) }
        XCTAssertEqual(try SampleFile.decode(data.dropLast(5)), Array(strokes.prefix(2)))
    }

    func testForeignAndNewerFilesAreRefused() {
        XCTAssertThrowsError(try SampleFile.decode(Data("hello world".utf8)))
        var newer = SampleFile.header
        newer[4] = 9
        XCTAssertThrowsError(try SampleFile.decode(newer)) {
            XCTAssertEqual($0 as? SampleFile.ReadError, .unsupportedVersion(9))
        }
    }

    func testPipelineRecordsOnlyWhileRecording() throws {
        let url = folder.appendingPathComponent("b.ntks")
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init(),
                                        sink: try SampleFileWriter(url: url))
        let all = strokes
        all[..<50].forEach(pipeline.ingest)
        XCTAssertNotNil(pipeline.snapshot().pose, "The live racket moves before recording starts")
        XCTAssertEqual(pipeline.snapshot().statistics.sampleCount, 0)
        pipeline.startRecording()
        all[50..<350].forEach(pipeline.ingest)
        pipeline.stopRecording()
        all[350..<400].forEach(pipeline.ingest)
        pipeline.startRecording()
        all[400...].forEach(pipeline.ingest)
        pipeline.stopRecording()

        let result = pipeline.snapshot()
        XCTAssertEqual(result.swings.count, 2)
        XCTAssertEqual(result.statistics.gapCount, 0)
        XCTAssertEqual(result.statistics.measuredRate!, 100, accuracy: 2)
        XCTAssertNil(result.storageError)
        XCTAssertEqual(pipeline.headingReferences.count, 3)
        XCTAssertEqual(try SampleFile.read(url), Array(all[50..<350]) + Array(all[400...]))
    }

    func testReanalysisMatchesLiveResult() {
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init())
        pipeline.startRecording()
        strokes.forEach(pipeline.ingest)
        pipeline.stopRecording()
        var recovered = manifest()
        recovered.reanalyze(samples: strokes)
        XCTAssertEqual(recovered.statistics, pipeline.snapshot().statistics)
        XCTAssertEqual(recovered.swings.map(\.metrics), pipeline.snapshot().swings.map(\.metrics))
        XCTAssertEqual(recovered.headings, pipeline.headingReferences)
    }

    func testExportRoundTrip() throws {
        var m = manifest()
        m.reanalyze(samples: strokes)
        let export = SessionExport(manifest: m, notes: "wind", samples: strokes)
        let decoded = try SessionExport.decode(export.jsonData())
        XCTAssertEqual(decoded.manifest, m)
        XCTAssertEqual(decoded.samples, strokes)
        XCTAssertEqual(decoded.notes, "wind")
    }

    func testReplayShowsTheRecording() throws {
        var m = manifest()
        m.reanalyze(samples: strokes)
        let timeline = ReplayTimeline(manifest: m, samples: strokes)
        XCTAssertEqual(timeline.duration, strokes.last!.timestamp - strokes[0].timestamp, accuracy: 1e-9)
        let mapper = CoordinateMapper(calibration: m.calibration, geometry: m.geometry, headingYaw: m.headings[0].yaw)
        for i in stride(from: 0, to: strokes.count, by: 37) {
            let pose = try XCTUnwrap(timeline.pose(at: timeline.times[i]))
            XCTAssertLessThan(pose.orientation.angle(to: mapper.pose(attitude: strokes[i].attitude).orientation), 1e-6)
        }
        XCTAssertEqual(timeline.markers.count, 2)
        XCTAssertEqual(timeline.markers[0].peak, m.swings[0].peak - strokes[0].timestamp, accuracy: 0.011)
        XCTAssertLessThanOrEqual(timeline.path(from: 0, to: timeline.duration, limit: 100).count, 101)
    }

    func testReplayCutsOutPauses() {
        let later = strokes.map {
            MotionSample(timestamp: $0.timestamp + 60, attitude: $0.attitude, rotationRate: $0.rotationRate,
                         userAcceleration: $0.userAcceleration, gravity: $0.gravity)
        }
        let one = ReplayTimeline(manifest: manifest(), samples: strokes)
        let two = ReplayTimeline(manifest: manifest(), samples: strokes + later)
        XCTAssertEqual(two.duration, 2 * one.duration, accuracy: 1e-6)
    }

    func testEmptyReplayIsSafe() {
        let timeline = ReplayTimeline(manifest: manifest(), samples: [])
        XCTAssertNil(timeline.pose(at: 1))
        XCTAssertEqual(timeline.duration, 0)
    }
}
