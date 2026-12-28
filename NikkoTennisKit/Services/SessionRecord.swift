import Foundation
import SwiftData

enum SessionStatus: String {
    /// Being recorded. Found at launch, it means the app was closed mid-session.
    case recording
    case completed
    /// Rebuilt from the samples that reached the disk.
    case recovered
}

/// Database entry for a session. Raw samples live in a separate file.
@Model
final class SessionRecord {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var statusValue: String
    /// Seconds, pauses excluded.
    var duration: Double
    var swingCount: Int
    /// rad/s
    var averageAngularSpeed: Double
    var notes: String
    /// `SessionManifest` as JSON: calibration, swings, metrics and settings.
    var manifestData: Data

    init(manifest: SessionManifest, status: SessionStatus) throws {
        id = manifest.id
        startedAt = manifest.startedAt
        statusValue = status.rawValue
        duration = 0
        swingCount = 0
        averageAngularSpeed = 0
        notes = ""
        manifestData = Data()
        try update(manifest, status: status)
    }

    var status: SessionStatus { SessionStatus(rawValue: statusValue) ?? .completed }

    func manifest() throws -> SessionManifest {
        try JSONDecoder().decode(SessionManifest.self, from: manifestData)
    }

    func update(_ manifest: SessionManifest, status: SessionStatus) throws {
        manifestData = try JSONEncoder().encode(manifest)
        statusValue = status.rawValue
        duration = manifest.statistics.activeDuration
        swingCount = manifest.completeSwings.count
        averageAngularSpeed = manifest.statistics.averageAngularSpeed
    }
}
