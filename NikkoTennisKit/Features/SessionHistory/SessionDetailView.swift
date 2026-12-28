import SwiftUI

struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    @Bindable var record: SessionRecord
    @State private var manifest: SessionManifest?
    @State private var exportURL: URL?
    @State private var isExporting = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let error { NoticeBanner(text: error, color: Theme.error) }
                if let manifest { content(manifest) }
                notes
                actions
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(record.startedAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { manifest = try record.manifest() } catch { self.error = "The session details couldn't be read. \(error.localizedDescription)" }
        }
        .onDisappear { try? model.store.save() }
    }

    @ViewBuilder private func content(_ manifest: SessionManifest) -> some View {
        let statistics = manifest.statistics
        if statistics.clippedSampleCount > 0 {
            NoticeBanner(text: "The sensors probably reached their limit during \(statistics.clippedSampleCount) samples. Real peaks may be higher than shown.")
        }
        if manifest.calibration.source == .assumedAlignment {
            NoticeBanner(text: "Recorded without calibration.")
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            MetricTile(title: "Swings", value: "\(manifest.completeSwings.count)")
            MetricTile(title: "Recorded time", value: Format.clock(statistics.activeDuration))
            MetricTile(title: "Average angular speed", value: Format.angularSpeed(statistics.averageAngularSpeed), unit: "°/s")
            MetricTile(title: "Peak angular speed", value: Format.angularSpeed(statistics.peakAngularSpeed), unit: "°/s")
            MetricTile(title: "Sampling rate", value: statistics.measuredRate.map { String(format: "%.1f", $0) } ?? "–", unit: "Hz")
            MetricTile(title: "Gaps in the data", value: "\(statistics.gapCount)")
        }
        if let shots = manifest.shots, !shots.isEmpty {
            MetricTile(title: "Simulated balls in", value: "\(shots.filter { $0.outcome == .good }.count) of \(shots.count)")
            ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                ShotCard(number: index + 1, shot: shot)
            }
        }
        consistency(manifest)
        ForEach(Array(manifest.swings.enumerated()), id: \.element.id) { index, swing in
            SwingCard(number: index + 1, swing: swing)
        }
    }

    private func consistency(_ manifest: SessionManifest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Movement consistency").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                OriginBadge(origin: .measured)
            }
            if let report = ConsistencyReport(swings: manifest.swings) {
                Text("\(Int(report.score.rounded())) / 100").font(.title.weight(.bold)).foregroundStyle(Theme.accent)
                Text("How much your \(report.swingCount) swings vary: peak speed \(percent(report.peakSpeedVariation)), swing time \(percent(report.durationVariation)), turn \(percent(report.orientationVariation)). Less variation means a higher score. It doesn't judge technique.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            } else {
                Text("Needs at least \(ConsistencyReport.minimumSwings) complete swings.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        }
        .card()
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes").font(.headline).foregroundStyle(Theme.text)
            TextField("What did you work on?", text: $record.notes, axis: .vertical).lineLimit(2...6)
        }
        .card()
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button("Replay in 3D") { model.openReplay(record.id) }.buttonStyle(PrimaryButtonStyle())
            if let exportURL {
                ShareLink(item: exportURL) { Text("Share JSON file") }.buttonStyle(SecondaryButtonStyle())
            } else {
                Button(isExporting ? "Preparing…" : "Export as JSON") { export() }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(isExporting)
            }
        }
        .onChange(of: record.notes) { exportURL = nil }
    }

    private func export() {
        isExporting = true
        Task {
            defer { isExporting = false }
            do { exportURL = try await model.store.export(record) } catch { self.error = "Export failed. \(error.localizedDescription)" }
        }
    }
}

private struct SwingCard: View {
    let number: Int
    let swing: SwingEvent

    var body: some View {
        let m = swing.metrics
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Swing \(number)").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Text(swing.isComplete ? swing.direction.title : "Incomplete, not counted")
                    .font(.caption).foregroundStyle(swing.isComplete ? Theme.secondaryText : Theme.warning)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Peak angular speed", "\(m.sensorMayHaveClipped ? "≥ " : "")\(Format.angularSpeed(m.peakAngularSpeed)) °/s")
                row("Average angular speed", "\(Format.angularSpeed(m.averageAngularSpeed)) °/s")
                row("Peak acceleration", "\(m.sensorMayHaveClipped ? "≥ " : "")\(Format.acceleration(m.peakAcceleration)) g")
                row("Largest turn", Format.angle(m.orientationVariation))
                row("Total time", Format.seconds(m.duration))
                row("Preparation (est.)", Format.seconds(m.preparationDuration))
                row("Acceleration (est.)", Format.seconds(m.accelerationDuration))
                row("Follow-through (est.)", Format.seconds(m.followThroughDuration))
            }
            .font(.footnote)
        }
        .card()
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Theme.secondaryText)
            Text(value).monospacedDigit().foregroundStyle(Theme.text).gridColumnAlignment(.trailing)
        }
    }
}
