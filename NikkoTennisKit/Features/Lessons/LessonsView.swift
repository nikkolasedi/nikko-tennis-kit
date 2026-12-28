import SwiftUI

struct LessonsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var preferences = model.preferences
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    row(nil, title: "Free play", summary: "Hit as you like, without a lesson.")
                    ForEach(Lesson.allCases) { lesson in
                        row(lesson, title: "\(lesson.number). \(lesson.title)", summary: lesson.summary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Stance of the animated player").font(.headline).foregroundStyle(Theme.text)
                        Picker("Stance", selection: $preferences.value.stance) {
                            Text("Open").tag(Stance.open)
                            Text("Closed").tag(Stance.closed)
                        }
                        .pickerStyle(.segmented)
                        Text(preferences.value.stance == .open ? "Feet side by side along the baseline." : "Front foot stepped towards the net.")
                            .font(.footnote).foregroundStyle(Theme.secondaryText)
                        Text("The phone can check the racket, but not your feet, body or eyes. The limits for a good repeat are starting values, not yet reviewed by a coach.")
                            .font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                    .card()
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("Lessons")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func row(_ lesson: Lesson?, title: String, summary: String) -> some View {
        let levels = lesson?.levels.count ?? 0
        let passed = min(lesson.flatMap { model.preferences.value.lessonProgress[$0.rawValue] } ?? 0, levels)
        return Button { model.open(lesson) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(Theme.text)
                    Text(summary).font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.leading)
                    if levels > 0 {
                        Text(passed == levels ? "Completed" : "\(passed) of \(levels) levels")
                            .font(.caption.weight(.semibold)).foregroundStyle(passed == levels ? Theme.success : Theme.accent)
                    }
                }
                Spacer()
                Image(systemName: model.training.activeLesson == lesson ? "checkmark.circle.fill" : "chevron.right")
                    .foregroundStyle(Theme.accent)
            }
            .card()
        }
        .disabled(model.training.isSessionActive)
    }
}

/// Goal, progress and feedback of the running lesson.
struct LessonPanel: View {
    let training: TrainingController
    @Environment(AppModel.self) private var model

    var body: some View {
        if let lesson = training.activeLesson {
            VStack(alignment: .leading, spacing: 10) {
                if let status = training.snapshot.lesson, training.isSessionActive {
                    running(status)
                } else {
                    waiting(lesson)
                }
            }
            .card()
        }
    }

    private func waiting(_ lesson: Lesson) -> some View {
        let levels = lesson.levels
        let passed = model.preferences.value.lessonProgress[lesson.rawValue] ?? 0
        let next = passed < levels.count ? passed : 0
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(lesson.number). \(lesson.title)").font(.headline).foregroundStyle(Theme.text)
            Text(lesson.summary).font(.footnote).foregroundStyle(Theme.secondaryText)
            HStack {
                Text("Start with: \(levels[next].title)").font(.subheadline).foregroundStyle(Theme.accent)
                Spacer()
                Menu("Change") {
                    ForEach(Array(levels.indices), id: \.self) { index in
                        Button(levels[index].title) { training.start(level: index) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func running(_ status: LessonStatus) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(status.isFinished ? "Lesson complete" : status.title).font(.headline).foregroundStyle(Theme.text)
            Spacer()
            Text(status.isFinished ? "✓" : "\(status.count)/\(status.needed)")
                .font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(Theme.accent)
        }
        ProgressView(value: Double(status.count), total: Double(status.needed)).tint(Theme.accent)
        Text(status.instruction).font(.footnote).foregroundStyle(Theme.secondaryText)
        if let feedback = status.feedback {
            Label(feedback, systemImage: status.wasGood == true ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(status.wasGood == true ? Theme.success : Theme.warning)
        }
        if !status.checks.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 6) {
                ForEach(status.checks, id: \.title) { check in
                    HStack(spacing: 6) {
                        Image(systemName: check.isMet ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(check.isMet ? Theme.success : Theme.secondaryText)
                        Text(check.title).font(.caption).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer()
                    }
                }
            }
        }
        HStack {
            Button("Previous") { training.start(level: status.level - 1) }.disabled(status.level == 0)
            Spacer()
            Text("Level \(status.level + 1) of \(status.levelCount)").foregroundStyle(Theme.secondaryText)
            Spacer()
            Button("Next") { training.start(level: status.level + 1) }.disabled(status.level + 1 >= status.levelCount)
        }
        .font(.caption.weight(.semibold))
    }
}
