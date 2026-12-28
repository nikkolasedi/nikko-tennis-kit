import Foundation

/// Plays back recorded samples. Every pose comes from the recording; between two samples
/// the orientation is interpolated.
///
/// Time runs from 0 to `duration` with pauses cut out.
struct ReplayTimeline: Sendable {
    struct Marker: Identifiable, Equatable, Sendable {
        var id: UUID
        var number: Int
        var start: Double
        var peak: Double
        var end: Double
    }

    let samples: [MotionSample]
    let times: [Double]
    let markers: [Marker]
    private let manifest: SessionManifest

    var duration: Double { times.last ?? 0 }
    var isEmpty: Bool { samples.isEmpty }

    init(manifest: SessionManifest, samples: [MotionSample]) {
        self.manifest = manifest
        self.samples = samples
        var times: [Double] = []
        times.reserveCapacity(samples.count)
        var elapsed = 0.0
        for (index, sample) in samples.enumerated() {
            if index > 0 {
                let dt = sample.timestamp - samples[index - 1].timestamp
                if dt > 0, dt <= manifest.detection.maximumSampleGap { elapsed += dt }
            }
            times.append(elapsed)
        }
        self.times = times
        func replayTime(_ timestamp: TimeInterval) -> Double {
            guard !samples.isEmpty else { return 0 }
            return times[Self.lastIndex(in: samples.count) { samples[$0].timestamp <= timestamp }]
        }
        markers = manifest.swings.enumerated().map { index, swing in
            Marker(id: swing.id, number: index + 1, start: replayTime(swing.start),
                   peak: replayTime(swing.peak), end: replayTime(swing.end))
        }
    }

    func pose(at time: Double) -> RacketPose? {
        guard !samples.isEmpty else { return nil }
        let index = index(at: time)
        var attitude = samples[index].attitude
        if index + 1 < samples.count, times[index + 1] > times[index] {
            let fraction = (time - times[index]) / (times[index + 1] - times[index])
            attitude = Quaternion.slerp(attitude, samples[index + 1].attitude, fraction)
        }
        return mapper(at: samples[index].timestamp).pose(attitude: attitude)
    }

    func sample(at time: Double) -> MotionSample? {
        samples.isEmpty ? nil : samples[index(at: time)]
    }

    /// ESTIMATED head positions between two replay times, at most `limit` of them.
    func path(from start: Double, to end: Double, limit: Int = 240) -> [Vector3] {
        guard !samples.isEmpty, end > start else { return [] }
        let first = index(at: start)
        let last = index(at: end)
        let step = max(1, (last - first + limit) / limit)
        return stride(from: first, through: last, by: step).map {
            mapper(at: samples[$0].timestamp).pose(attitude: samples[$0].attitude).headCenter
        }
    }

    private func mapper(at timestamp: TimeInterval) -> CoordinateMapper {
        CoordinateMapper(calibration: manifest.calibration, geometry: manifest.geometry,
                         headingYaw: manifest.headingYaw(at: timestamp))
    }

    private func index(at time: Double) -> Int {
        Self.lastIndex(in: samples.count) { times[$0] <= time }
    }

    /// Binary search for the last index that satisfies a condition true only for a prefix.
    private static func lastIndex(in count: Int, where condition: (Int) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if condition(middle) { low = middle + 1 } else { high = middle }
        }
        return max(low - 1, 0)
    }
}
