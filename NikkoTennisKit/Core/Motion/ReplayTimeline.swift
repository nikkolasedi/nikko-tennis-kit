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
    /// One entry per shot, in order.
    let shots: [(shot: Shot, time: Double)]
    private let balls: [BallAnimation]
    /// ESTIMATED hand movement at each sample.
    private let hand: [Vector3]
    private let manifest: SessionManifest

    /// Includes the flight of a ball that was still in the air when recording stopped.
    var duration: Double { max(times.last ?? 0, balls.last?.end ?? 0) }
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
        let hand = HandTrack.displacements(samples: samples, maximumGap: manifest.detection.maximumSampleGap) {
            CoordinateMapper(calibration: manifest.calibration, geometry: manifest.geometry,
                             headingYaw: manifest.headingYaw(at: $0))
        }
        self.hand = hand
        let home = Court.handHome(manifest.calibration.handedness)
        let shots = samples.isEmpty ? [] : (manifest.shots ?? []).map { (shot: $0, time: replayTime($0.contact.timestamp)) }
        self.shots = shots
        balls = shots.map { entry in
            // Put the ball where the replayed racket is, which differs slightly from live.
            let i = Self.lastIndex(in: times.count) { times[$0] <= entry.time }
            let head = CoordinateMapper(calibration: manifest.calibration, geometry: manifest.geometry,
                                        headingYaw: manifest.headingYaw(at: samples[i].timestamp))
                .pose(attitude: samples[i].attitude).headCenter
            return BallAnimation(hitTime: entry.time, shot: entry.shot, handedness: entry.shot.handedness,
                                 drawnHead: home + hand[i] + head)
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

    /// ESTIMATED movement of the hand from its home position, m.
    func handDisplacement(at time: Double) -> Vector3 {
        guard !samples.isEmpty else { return .zero }
        let i = index(at: time)
        guard i + 1 < samples.count, times[i + 1] > times[i] else { return hand[i] }
        return hand[i] + (hand[i + 1] - hand[i]) * min((time - times[i]) / (times[i + 1] - times[i]), 1)
    }

    /// The ball to draw at a time, if any.
    func ball(at time: Double) -> BallAnimation? {
        balls.last { $0.start <= time && time <= $0.end + 1 }
    }

    var handedness: Handedness { manifest.calibration.handedness }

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
            hand[$0] + mapper(at: samples[$0].timestamp).pose(attitude: samples[$0].attitude).headCenter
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
