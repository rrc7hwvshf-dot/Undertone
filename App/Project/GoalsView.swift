import SwiftUI
import UndertoneCore

/// Goals, the session timer and writing statistics.
struct GoalsView: View {
    let session: ProjectSession?
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    private var today: WritingDay { app.log.day(Date()) }

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            Form {
                Section("Today") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(today.words.formatted()).font(.system(size: 44, weight: .semibold, design: .serif)).monospacedDigit()
                            Text("of \(app.settings.dailyGoal.formatted()) words").foregroundStyle(palette.quietColor)
                        }
                        ProgressView(value: min(1, Double(today.words) / Double(max(1, app.settings.dailyGoal))))
                        let streak = app.log.streak(goal: app.settings.dailyGoal)
                        Text(streak == 0 ? "Reach the goal today to start a streak." : streak == 1 ? "1 day in a row" : "\(streak) days in a row").font(.subheadline).foregroundStyle(palette.quietColor)
                    }
                    .padding(.vertical, 6)
                    Stepper("Daily goal: \(app.settings.dailyGoal)", value: $app.settings.dailyGoal, in: 50...10_000, step: 50)
                }
                .listRowBackground(palette.raisedColor)

                if let session {
                    Section("This session") {
                        if let end = session.timerEnds, end > Date() {
                            HStack {
                                Text(end, style: .timer).font(.title2.monospacedDigit())
                                Spacer()
                                Button("Stop") { session.timerEnds = nil }
                            }
                        } else {
                            Stepper("\(app.settings.sessionMinutes) minutes", value: $app.settings.sessionMinutes, in: 5...180, step: 5)
                            Button("Start writing timer") { session.timerEnds = Date().addingTimeInterval(Double(app.settings.sessionMinutes) * 60); dismiss() }
                        }
                        LabeledContent("Written since opening", value: Format.words(session.sessionWords))
                    }
                    .listRowBackground(palette.raisedColor)
                    Section("“\(session.project.title)”") {
                        let words = session.project.wordCount, goal = session.project.settings.wordGoal
                        LabeledContent("Words", value: words.formatted())
                        LabeledContent("Read aloud", value: Format.duration(Double(words) / max(40, session.pace) * 60))
                        if goal > 0 { ProgressView(value: min(1, Double(words) / Double(goal))) { Text("\(Int(Double(words) / Double(goal) * 100))% of \(goal.formatted())").font(.footnote) } }
                        Stepper(goal == 0 ? "No project goal" : "Goal: \(goal.formatted())", value: Binding(get: { session.project.settings.wordGoal }, set: { v in session.update { $0.settings.wordGoal = v } }), in: 0...300_000, step: 500)
                        ChapterStats(session: session)
                    }
                    .listRowBackground(palette.raisedColor)
                }

                Section("Last 14 days") { DayBars(log: app.log, goal: app.settings.dailyGoal).padding(.vertical, 8) }.listRowBackground(palette.raisedColor)
                Section("All time") {
                    let days = app.log.days.values
                    LabeledContent("Words written", value: days.reduce(0) { $0 + $1.words }.formatted())
                    LabeledContent("Time writing", value: Format.duration(days.reduce(0) { $0 + $1.seconds }))
                    LabeledContent("Best day", value: Format.words(days.map(\.words).max() ?? 0))
                    LabeledContent("Days with writing", value: "\(days.filter { $0.words > 0 }.count)")
                }
                .listRowBackground(palette.raisedColor)
            }
            .pageBackground(palette)
            .navigationTitle("Goals and statistics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

private struct ChapterStats: View {
    let session: ProjectSession
    @State private var stats: TextStats?
    var body: some View {
        Group {
            LabeledContent("This chapter", value: Format.words(stats?.words ?? 0))
            LabeledContent("Characters", value: (stats?.characters ?? 0).formatted())
            LabeledContent("Paragraphs", value: (stats?.paragraphs ?? 0).formatted())
            LabeledContent("Sentences", value: (stats?.sentences ?? 0).formatted())
        }
        .task {
            let t = session.text(session.current)
            stats = await Task.detached { TextScan.stats(t) }.value
        }
    }
}

private struct DayBars: View {
    let log: WritingLog
    let goal: Int
    @Environment(\.palette) private var palette

    var body: some View {
        let days = (0..<14).reversed().map { Calendar.current.date(byAdding: .day, value: -$0, to: Date())! }
        let top = max(goal, days.map { log.day($0).words }.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(days, id: \.self) { d in
                let n = log.day(d).words
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(n >= goal ? palette.accentColor : palette.quietColor.opacity(0.5))
                        .frame(height: max(3, 96 * CGFloat(n) / CGFloat(top)))
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(palette.quietColor)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(d.formatted(date: .abbreviated, time: .omitted))
                .accessibilityValue(Format.words(n))
            }
        }
        .frame(height: 122, alignment: .bottom)
    }
}
