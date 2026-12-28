import Foundation

struct RecordingStatistics: Codable, Equatable, Sendable {
    var sampleCount = 0
    /// Recorded time without pauses, seconds.
    var activeDuration = 0.0
    /// Mean rate actually delivered, Hz.
    var measuredRate: Double?
    var gapCount = 0
    var rejectedSampleCount = 0
    var clippedSampleCount = 0
    /// rad/s, time-weighted over the recorded time.
    var averageAngularSpeed = 0.0
    var peakAngularSpeed = 0.0
}

/// Everything about a session except the raw samples.
struct SessionManifest: Codable, Equatable, Sendable {
    static let currentFormatVersion = 2

    var formatVersion = SessionManifest.currentFormatVersion
    var id: UUID
    var startedAt: Date
    var deviceModel: String
    var systemVersion: String
    var appVersion: String
    /// Hz asked for; see `statistics.measuredRate` for what was delivered.
    var requestedRate: Double
    var calibration: CalibrationProfile
    var geometry: RacketGeometry
    var detection: SwingDetectionConfiguration
    var headings: [HeadingReference] = []
    var swings: [SwingEvent] = []
    var statistics = RecordingStatistics()
    /// Since format 2; nil in older sessions.
    var hitMode: HitMode?
    var shots: [Shot]?
    /// Camera positions, if the camera was on. Never any pictures.
    var camera: [CameraSample]?

    var completeSwings: [SwingEvent] { swings.filter(\.isComplete) }

    /// Heading that applies at a sensor timestamp.
    func headingYaw(at timestamp: TimeInterval) -> Double {
        (headings.last { $0.timestamp <= timestamp } ?? headings.first)?.yaw ?? 0
    }
}

/// A complete session as JSON, for debugging and algorithm work.
struct SessionExport: Codable, Sendable {
    struct Field: Codable, Sendable {
        var unit: String
        var origin: DataOrigin
    }

    var manifest: SessionManifest
    var notes: String
    var fields: [String: Field] = SessionExport.fieldDescriptions
    var samples: [MotionSample]

    static let fieldDescriptions: [String: Field] = [
        "samples.timestamp": Field(unit: "seconds since device boot", origin: .measured),
        "samples.attitude": Field(unit: "unit quaternion, device to reference frame (z up)", origin: .measured),
        "samples.rotationRate": Field(unit: "rad/s, device axes", origin: .measured),
        "samples.userAcceleration": Field(unit: "g, device axes", origin: .measured),
        "samples.gravity": Field(unit: "g, device axes", origin: .measured),
        "manifest.swings.metrics": Field(unit: "seconds, rad/s, g, radians", origin: .measured),
        "manifest.swings.phases": Field(unit: "seconds since device boot", origin: .estimated),
        "manifest.shots.contact": Field(unit: "m, m/s, court axes (origin below net centre, x right, y up, z to player)", origin: .estimated),
        "manifest.shots.ball": Field(unit: "m, m/s, rad/s, court axes; also landing, outcome, netClearance", origin: .simulated),
        "manifest.calibration.deviceToRacket": Field(unit: "unit quaternion", origin: .estimated)
    ]

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> SessionExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SessionExport.self, from: data)
    }
}
