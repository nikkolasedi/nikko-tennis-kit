import Foundation
import SwiftData

/// Creates, saves, loads, exports and deletes sessions. Everything stays on the phone.
@MainActor
final class SessionStore {
    let container: ModelContainer
    private let folder: URL
    private var context: ModelContext { container.mainContext }

    init(inMemory: Bool = false, folder: URL? = nil) throws {
        container = try ModelContainer(for: SessionRecord.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory))
        self.folder = try folder ?? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    private func sampleURL(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).ntks") }

    /// The entry is saved before the first sample, so a crash can't lose the session.
    func create(_ manifest: SessionManifest) throws -> (SessionRecord, SampleFileWriter) {
        let writer = try SampleFileWriter(url: sampleURL(manifest.id))
        let record = try SessionRecord(manifest: manifest, status: .recording)
        context.insert(record)
        try context.save()
        return (record, writer)
    }

    func update(_ record: SessionRecord, manifest: SessionManifest, status: SessionStatus) throws {
        try record.update(manifest, status: status)
        try context.save()
    }

    func save() throws { try context.save() }

    func allRecords() throws -> [SessionRecord] {
        try context.fetch(FetchDescriptor<SessionRecord>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
    }

    func samples(_ record: SessionRecord) async throws -> [MotionSample] {
        let url = sampleURL(record.id)
        return try await Task.detached(priority: .userInitiated) { try SampleFile.read(url) }.value
    }

    func delete(_ record: SessionRecord) throws {
        let url = sampleURL(record.id)
        context.delete(record)
        try context.save()
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func deleteAll() throws {
        for record in try allRecords() where record.status != .recording { try delete(record) }
    }

    /// Writes the whole session as JSON to a temporary file for sharing.
    func export(_ record: SessionRecord) async throws -> URL {
        let manifest = try record.manifest()
        let notes = record.notes
        let source = sampleURL(record.id)
        let stamp = manifest.startedAt.formatted(.iso8601.dateSeparator(.dash).timeSeparator(.omitted))
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("NTK-002_\(stamp).json")
        return try await Task.detached(priority: .userInitiated) {
            let export = SessionExport(manifest: manifest, notes: notes, samples: try SampleFile.read(source))
            try export.jsonData().write(to: target, options: .atomic)
            return target
        }.value
    }

    /// Repairs sessions that were still recording when the app was closed.
    func recoverInterruptedSessions() async throws {
        for record in try allRecords() where record.status == .recording {
            guard let samples = try? await samples(record), !samples.isEmpty else {
                try delete(record)
                continue
            }
            var manifest = try record.manifest()
            manifest.reanalyze(samples: samples)
            try update(record, manifest: manifest, status: .recovered)
        }
    }
}
