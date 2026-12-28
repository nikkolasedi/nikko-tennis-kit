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
            if let first = loaded.markers.first { select(first) } else { seek(0) }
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
        path = timeline.path(from: marker.start, to: marker.end)
        pathID = marker.id
        seek(marker.start)
    }

    var currentMarker: ReplayTimeline.Marker? {
        timeline?.markers.last { $0.start <= time && time <= $0.end }
    }

    /// Moves the playhead and returns the recorded pose there.
    func sceneFrame(elapsed: Double) -> SceneFrame {
        guard let timeline else { return SceneFrame() }
        if isPlaying {
            playhead = min(playhead + elapsed * speed, timeline.duration)
            if abs(playhead - time) > 0.02 || playhead >= timeline.duration { time = playhead }
            if playhead >= timeline.duration { isPlaying = false }
        }
        return SceneFrame(pose: timeline.pose(at: playhead),
                          trail: timeline.path(from: max(playhead - 0.4, 0), to: playhead, limit: 40))
    }
}
