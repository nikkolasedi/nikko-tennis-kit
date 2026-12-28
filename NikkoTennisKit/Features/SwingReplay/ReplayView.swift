import SwiftData
import SwiftUI

struct ReplayView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SessionRecord.startedAt, order: .reverse) private var records: [SessionRecord]
    @State private var controller = ReplayController()
    @State private var viewpoint: Viewpoint = .player
    @State private var showsAxes = false

    private var playable: [SessionRecord] { records.filter { $0.status != .recording } }
    private var selected: SessionRecord? {
        playable.first { $0.id == model.replaySessionID } ?? playable.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if selected == nil {
                    ContentUnavailableView("Nothing to replay yet", systemImage: "play.rectangle",
                                           description: Text("Record a training session first."))
                } else if let error = controller.error {
                    ContentUnavailableView("Recording couldn't be opened", systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                } else {
                    player
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle(controller.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Swing Replay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Toggle("Axes", systemImage: "move.3d", isOn: $showsAxes) }
        }
        .task(id: selected?.id) { await controller.load(selected, from: model.store) }
        .onDisappear { controller.pause() }
    }

    private var player: some View {
        VStack(spacing: 12) {
            CourtSceneView(geometry: controller.geometry, viewpoint: viewpoint, showsAxes: showsAxes,
                            path: controller.path, pathID: controller.pathID) { elapsed in
                controller.courtFrame(elapsed: elapsed)
            }
            .overlay { if controller.isLoading { ProgressView() } }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    OriginBadge(origin: .estimated)
                    if controller.timeline?.shots.isEmpty == false { OriginBadge(origin: .simulated) }
                }
                .padding(10)
            }
            .overlay(alignment: .bottom) { if let shot = controller.currentShot { ShotBadge(shot: shot).padding(10) } }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .frame(maxHeight: .infinity)

            Picker("Viewpoint", selection: $viewpoint) {
                ForEach(Viewpoint.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            readout
            swings
            timeline
            playback
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var readout: some View {
        let sample = controller.timeline?.sample(at: controller.time)
        return HStack(spacing: 8) {
            MetricTile(title: "Angular speed", value: sample.map { Format.angularSpeed($0.angularSpeed) } ?? "–", unit: "°/s")
            MetricTile(title: "Acceleration", value: sample.map { Format.acceleration($0.accelerationMagnitude) } ?? "–", unit: "g")
        }
    }

    @ViewBuilder private var swings: some View {
        let markers = controller.timeline?.markers ?? []
        let shots = controller.timeline?.shots ?? []
        if !shots.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(shots.indices), id: \.self) { index in
                        chip("Shot \(index + 1) · \(shots[index].shot.outcome.title)",
                             isShown: shots[index].shot.id == controller.pathID) { controller.selectShot(index) }
                    }
                }
            }
        } else if markers.isEmpty {
            Text(controller.isLoading ? " " : "No swings were detected in this session.")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(markers) { marker in
                        chip("Swing \(marker.number)", isShown: marker.id == controller.pathID) { controller.select(marker) }
                    }
                }
            }
        }
    }

    private func chip(_ title: String, isShown: Bool, action: @escaping @MainActor () -> Void) -> some View {
        Button(title) { action() }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isShown ? Theme.background : Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(isShown ? Theme.accent : Theme.secondarySurface, in: Capsule())
    }

    private var timeline: some View {
        let duration = controller.timeline?.duration ?? 0
        return VStack(spacing: 4) {
            GeometryReader { proxy in
                ForEach(controller.timeline?.markers ?? []) { marker in
                    Capsule().fill(marker.id == controller.pathID ? Theme.accent : Theme.secondaryText)
                        .frame(width: 3, height: 10)
                        .position(x: duration > 0 ? proxy.size.width * marker.peak / duration : 0, y: 5)
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            Slider(value: Binding(get: { controller.time }, set: { controller.pause(); controller.seek($0) }),
                   in: 0...max(duration, 0.01))
                .accessibilityLabel("Position")
            HStack {
                Text(Format.seconds(controller.time))
                Spacer()
                Text(controller.currentMarker.map { "Swing \($0.number)" } ?? "")
                Spacer()
                Text(Format.seconds(duration))
            }
            .font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
        }
    }

    private var playback: some View {
        HStack(spacing: 16) {
            Button { controller.togglePlay() } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2).foregroundStyle(Theme.background)
                    .frame(width: 56, height: 56)
                    .background(Theme.accent, in: Circle())
            }
            .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")
            Picker("Speed", selection: $controller.speed) {
                ForEach(ReplayController.speeds, id: \.self) { Text("\($0.formatted())×").tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}
