import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SessionRecord.startedAt, order: .reverse) private var records: [SessionRecord]
    @State private var error: String?

    private var finished: [SessionRecord] { records.filter { $0.status != .recording } }

    var body: some View {
        NavigationStack {
            List {
                if let error { NoticeBanner(text: error, color: Theme.error).listRowBackground(Color.clear) }
                ForEach(finished) { record in
                    NavigationLink(value: record) { SessionRow(record: record) }
                        .listRowBackground(Theme.surface)
                }
                .onDelete { offsets in
                    for record in offsets.map({ finished[$0] }) {
                        do { try model.store.delete(record) } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .overlay {
                if finished.isEmpty {
                    ContentUnavailableView("No sessions yet", systemImage: "figure.tennis",
                                           description: Text("Finished training sessions appear here."))
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: SessionRecord.self) { SessionDetailView(record: $0) }
        }
    }
}

struct SessionRow: View {
    let record: SessionRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(record.startedAt, format: .dateTime.weekday().day().month().hour().minute())
                    .font(.headline).foregroundStyle(Theme.text)
                if record.status == .recovered {
                    Text("Recovered").font(.caption2).foregroundStyle(Theme.warning)
                }
            }
            HStack(spacing: 14) {
                Label("\(record.swingCount) swings", systemImage: "figure.tennis")
                Label(Format.clock(record.duration), systemImage: "clock")
                Label("avg \(Format.angularSpeed(record.averageAngularSpeed)) °/s", systemImage: "gauge.with.needle")
            }
            .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            if !record.notes.isEmpty {
                Text(record.notes).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}
