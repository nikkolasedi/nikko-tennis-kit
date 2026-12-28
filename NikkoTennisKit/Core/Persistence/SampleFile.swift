import Foundation

/// Raw samples on disk: "NTKS", a UInt32 version, then 14 little-endian Float64 values
/// per sample. Fixed-size records let a recording cut off by a crash be read up to its
/// last whole sample.
enum SampleFile {
    static let magic = Data("NTKS".utf8)
    static let version: UInt32 = 1
    static let headerSize = 8
    static let valuesPerSample = 14
    static let recordSize = valuesPerSample * 8

    enum ReadError: Error, Equatable {
        case notASampleFile
        case unsupportedVersion(UInt32)
    }

    static var header: Data {
        var data = magic
        withUnsafeBytes(of: version.littleEndian) { data.append(contentsOf: $0) }
        return data
    }

    static func encode(_ sample: MotionSample, into data: inout Data) {
        let q = sample.attitude, r = sample.rotationRate, a = sample.userAcceleration, g = sample.gravity
        for value in [sample.timestamp, q.w, q.x, q.y, q.z, r.x, r.y, r.z, a.x, a.y, a.z, g.x, g.y, g.z] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
    }

    static func decode(_ data: Data) throws -> [MotionSample] {
        guard data.count >= headerSize, data.prefix(4) == magic else { throw ReadError.notASampleFile }
        return try data.withUnsafeBytes { bytes in
            let version = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            guard version == Self.version else { throw ReadError.unsupportedVersion(version) }
            let count = (bytes.count - headerSize) / recordSize
            return (0..<count).map { index in
                func value(_ i: Int) -> Double {
                    let offset = headerSize + index * recordSize + i * 8
                    return Double(bitPattern: UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)))
                }
                return MotionSample(
                    timestamp: value(0),
                    attitude: Quaternion(w: value(1), x: value(2), y: value(3), z: value(4)),
                    rotationRate: Vector3(value(5), value(6), value(7)),
                    userAcceleration: Vector3(value(8), value(9), value(10)),
                    gravity: Vector3(value(11), value(12), value(13)))
            }
        }
    }

    static func read(_ url: URL) throws -> [MotionSample] {
        try decode(Data(contentsOf: url))
    }
}

protocol SampleSink: AnyObject {
    func append(_ sample: MotionSample) throws
    func flush() throws
}

/// Appends samples to a file about once a second, so a crash loses very little.
/// Not thread-safe; `TrainingPipeline` guards it with its lock.
final class SampleFileWriter: SampleSink {
    private let handle: FileHandle
    private var buffer = Data()
    private let flushSize = 100 * SampleFile.recordSize

    init(url: URL) throws {
        try SampleFile.header.write(to: url)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    deinit { try? handle.close() }

    func append(_ sample: MotionSample) throws {
        SampleFile.encode(sample, into: &buffer)
        if buffer.count >= flushSize { try flush() }
    }

    func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
