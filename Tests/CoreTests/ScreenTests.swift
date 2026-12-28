import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class ScreenTests: XCTestCase {
    private func state(_ time: Double, angle: Double = 0, shot: UUID? = nil) -> ScreenState {
        let q = Quaternion(axis: .unitY, angle: angle)
        return ScreenState(time: time, orientation: [q.x, q.y, q.z, q.w], hand: [angle, 1, 11.9], hint: "", countdown: nil,
                           isRecording: true, beats: nil, missed: false, ballsIn: 0, balls: 0, shotID: shot)
    }

    private var shot: Shot {
        Shot(mode: .automatic, handedness: .right,
             contact: RacketMoment(timestamp: 100, headPosition: Vector3(0.5, 1, 11), headVelocity: Vector3(-1, 2, -14),
                                   faceNormal: .unitZ, isReliable: true),
             timingOffset: 0, clipped: false, assist: .init(power: 1, lift: true))
    }

    func testBallOnScreenMatchesThePhone() throws {
        let sent = try ScreenMessage(shot: ScreenShot(shot)).data()
        XCTAssertLessThan(sent.count, 12_000, "Must stay small enough to arrive at once")
        var receiver = ScreenReceiver()
        try receiver.receive(sent, now: 0)
        let own = BallAnimation(hitTime: 100, shot: shot)
        let shown = try XCTUnwrap(receiver.ball)
        for time in stride(from: 100.0, to: 102, by: 0.07) {
            assertClose(try XCTUnwrap(shown.position(at: time)), try XCTUnwrap(own.position(at: time)), 0.12)
        }
        assertClose(try XCTUnwrap(shown.landing(at: 110)), try XCTUnwrap(shot.landing), 0.001)
    }

    func testClocksAreMatchedByTheFastestMessage() throws {
        var receiver = ScreenReceiver()
        // Network delay jumps between 5 and 80 ms; the phone's clock is 900 s behind.
        for i in 0..<100 {
            let time = 100 + Double(i) / 50
            try receiver.receive(try ScreenMessage(state: state(time, angle: Double(i) / 100)).data(),
                                 now: time + 900 + (i % 5 == 0 ? 0.005 : 0.08))
        }
        XCTAssertEqual(try XCTUnwrap(receiver.drawTime(now: 1001.5)), 101.5 - 0.005 - ScreenReceiver.delay, accuracy: 0.003)
        let racket = try XCTUnwrap(receiver.racket(at: 101.01))
        XCTAssertEqual(racket.orientation.angle, 0.505, accuracy: 0.001)
        XCTAssertEqual(racket.hand.x, 0.505, accuracy: 0.001)
        XCTAssertTrue(receiver.isStale(now: 1010))
    }

    func testBallDisappearsWhenTheCourtIsCleared() throws {
        var receiver = ScreenReceiver()
        let shot = shot
        try receiver.receive(try ScreenMessage(shot: ScreenShot(shot)).data(), now: 0)
        try receiver.receive(try ScreenMessage(state: state(100, shot: shot.id)).data(), now: 0)
        XCTAssertNotNil(receiver.visibleBall)
        try receiver.receive(try ScreenMessage(state: state(101)).data(), now: 1)
        XCTAssertNil(receiver.visibleBall)
    }

    func testNoSensorDataMeansNoRacket() throws {
        var receiver = ScreenReceiver()
        try receiver.receive(try ScreenMessage(state: state(100)).data(), now: 0)
        var silent = state(101)
        silent.orientation = nil
        try receiver.receive(try ScreenMessage(state: silent).data(), now: 1)
        XCTAssertNil(receiver.racket(at: 101))
    }

    func testPageRequests() {
        XCTAssertNil(ScreenPage.requestedPath(Data("GET / HTTP/1.1\r\nHost: a".utf8)))
        XCTAssertEqual(ScreenPage.requestedPath(Data("GET /?code=123456 HTTP/1.1\r\nHost: a\r\n\r\n".utf8)), "/")
        XCTAssertEqual(ScreenPage.requestedPath(Data("GET /favicon.ico HTTP/1.1\r\n\r\n".utf8)), "/favicon.ico")
        XCTAssertEqual(ScreenPage.requestedPath(Data("POST / HTTP/1.1\r\n\r\n".utf8)), "")
        let response = String(decoding: ScreenPage.response(status: "200 OK", type: "text/html", body: Data("hé".utf8)), as: UTF8.self)
        XCTAssertTrue(response.contains("Content-Length: 3\r\n"))
        XCTAssertTrue(response.hasSuffix("\r\n\r\nhé"))
    }
}
