import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SessionRecord.startedAt, order: .reverse) private var records: [SessionRecord]

    private var finished: [SessionRecord] { records.filter { $0.status != .recording } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    brand
                    Button("Start Training") { model.selectedTab = .training }.buttonStyle(PrimaryButtonStyle())
                    HStack(spacing: 12) {
                        Button("Lessons") { model.showsLessons = true }.buttonStyle(SecondaryButtonStyle())
                        Button("Two players") { model.startRally() }.buttonStyle(SecondaryButtonStyle())
                            .disabled(model.training.isSessionActive)
                    }
                    Button { model.startCameraTraining() } label: {
                        VStack(spacing: 2) {
                            Text("Camera Training")
                            Text("Phone on a stand, real racket or bare hand").font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.training.isSessionActive)
                    HStack(spacing: 8) {
                        MetricTile(title: "Sessions", value: "\(finished.count)")
                        MetricTile(title: "Swings", value: "\(finished.reduce(0) { $0 + $1.swingCount })")
                    }
                    status
                    latest
                    activity
                }
                .padding(16)
            }
            .background(Theme.background)
        }
    }

    private var brand: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("NIKKO").font(.system(size: 40, weight: .heavy)).kerning(6).foregroundStyle(Theme.accent)
            Text("Tennis KIT · NTK-002").font(.subheadline).foregroundStyle(Theme.secondaryText)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private var status: some View {
        let calibration = model.preferences.value.calibration
        return VStack(alignment: .leading, spacing: 12) {
            statusRow("Motion sensors", model.motion.isAvailable ? "Available" : "Not available",
                      model.motion.isAvailable ? Theme.success : Theme.error)
            Button { model.startCalibration() } label: {
                statusRow("Calibration", calibration.map { $0.createdAt.formatted(date: .abbreviated, time: .omitted) } ?? "Needed",
                          calibration == nil ? Theme.warning : Theme.success)
            }
            .disabled(model.training.isSessionActive)
        }
        .card()
    }

    private func statusRow(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Text(value).foregroundStyle(color)
        }
        .font(.subheadline)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var latest: some View {
        if let record = finished.first {
            Text("Latest session").font(.headline).foregroundStyle(Theme.text)
            Button { model.openReplay(record.id) } label: { SessionRow(record: record).card() }
                .buttonStyle(.plain)
        }
    }

    /// Swings per day over the last seven days.
    @ViewBuilder private var activity: some View {
        let calendar = Calendar.current
        let days = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: Date()) }
        let counts = days.map { day in
            finished.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }.reduce(0) { $0 + $1.swingCount }
        }
        let highest = max(counts.max() ?? 0, 1)
        Text("Swings in the last 7 days").font(.headline).foregroundStyle(Theme.text)
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(Array(zip(days, counts)), id: \.0) { day, count in
                VStack(spacing: 6) {
                    Text(count > 0 ? "\(count)" : " ").font(.caption2).foregroundStyle(Theme.secondaryText)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(count > 0 ? Theme.accent : Theme.secondarySurface)
                        .frame(height: 4 + 60 * CGFloat(count) / CGFloat(highest))
                    Text(day, format: .dateTime.weekday(.narrow)).font(.caption2).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 110, alignment: .bottom)
        .card()
    }
}
