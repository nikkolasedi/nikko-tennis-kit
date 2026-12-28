import Foundation
import Observation

@MainActor @Observable
final class ReplayController {
    static let speeds: [Double] = [0.1, 0.25, 0.5, 1]

    private(set) var timeline: ReplayTimeline?
    private(set) var sessionID: UUID?
    private(set) var startedAt: Date?
    private(set) var geometry = RacketGeometry()
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var isPlaying = false
    /// Position shown by the slider, seconds.
    private(set) var time = 0.0
    private(set) var path: [Vector3] = []
    private(set) var pathID: UUID?
    var speed = 0.5

    /// Exact position. `time` follows in larger steps so the screen isn't redrawn every frame.
    @ObservationIgnored private var playhead = 0.0

    func load(_ record: SessionRecord?, from store: SessionStore) async {
        guard record?.id != sessionID || timeline == nil else { return }
        isPlaying = false
        timeline = nil
        error = nil
        path = []
        pathID = nil
        sessionID = record?.id
        guard let record else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let manifest = try record.manifest()
            let samples = try await store.samples(record)
            guard sessionID == manifest.id else { return } // Another session was chosen meanwhile.
            let loaded = ReplayTimeline(manifest: manifest, samples: samples)
            timeline = loaded
            geometry = manifest.geometry
            startedAt = manifest.startedAt
            if loaded.shots.isEmpty, let first = loaded.markers.first { select(first) } else if !loaded.shots.isEmpty { selectShot(0) } else { seek(0) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func togglePlay() {
        guard let timeline, !timeline.isEmpty else { return }
        if !isPlaying, playhead >= timeline.duration { seek(0) }
        isPlaying.toggle()
    }

    func pause() { isPlaying = false }

    func seek(_ newTime: Double) {
        playhead = min(max(newTime, 0), timeline?.duration ?? 0)
        time = playhead
    }

    /// Jumps to a swing and draws the path of its head.
    func select(_ marker: ReplayTimeline.Marker) {
        guard let timeline else { return }
        path = courtPath(timeline, from: marker.start, to: marker.end)
        pathID = marker.id
        seek(marker.start)
    }

    /// Jumps to just before a hit, with the path of the swing around it.
    func selectShot(_ index: Int) {
        guard let timeline, timeline.shots.indices.contains(index) else { return }
        let entry = timeline.shots[index]
        path = courtPath(timeline, from: max(entry.time - 0.7, 0), to: entry.time + 0.5)
        pathID = entry.shot.id
        seek(entry.time - 1.2)
    }

    private func courtPath(_ timeline: ReplayTimeline, from: Double, to: Double) -> [Vector3] {
        timeline.path(from: from, to: to).map { Court.handHome(timeline.handedness) + $0 }
    }

    /// The hit being shown, if any.
    var currentShot: Shot? {
        timeline?.shots.last { time >= $0.time && time <= $0.time + 5 }?.shot
    }

    var currentMarker: ReplayTimeline.Marker? {
        timeline?.markers.last { $0.start <= time && time <= $0.end }
    }

    /// Moves the playhead and returns the recorded pose there.
    func courtFrame(elapsed: Double) -> CourtFrame {
        guard let timeline else { return CourtFrame() }
        if isPlaying {
            playhead = min(playhead + elapsed * speed, timeline.duration)
            if abs(playhead - time) > 0.02 || playhead >= timeline.duration { time = playhead }
            if playhead >= timeline.duration { isPlaying = false }
        }
        return CourtFrame(pose: timeline.pose(at: playhead), displacement: timeline.handDisplacement(at: playhead),
                          trail: timeline.path(from: max(playhead - 0.4, 0), to: playhead, limit: 40),
                          handedness: timeline.handedness, ball: timeline.ball(at: playhead), time: playhead)
    }
}
