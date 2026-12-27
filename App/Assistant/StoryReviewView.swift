import SwiftUI
import UndertoneCore

/// Checks that need the whole story: continuity, repetition across chapters, and an AI read-through.
struct StoryReviewView: View {
    let session: ProjectSession
    let go: (UUID, TextRange) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var continuity: [ContinuityIssue]?
    @State private var phrases: [RepeatedPhrase]?
    @State private var duplicates: [DuplicatePassage]?
    @State private var report: StoryReport?
    @State private var reading = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let continuity {
                        if continuity.isEmpty { quiet("Names, eyes and hair agree everywhere.") }
                        ForEach(continuity) { i in
                            if let s = i.section, let r = i.range { place(s, r, i.quote, i.message, i.certainty == .likely ? "Contradicts your notes" : "Possible slip") }
                        }
                    } else { ProgressView() }
                } header: { Text("Continuity") } footer: { Text("Add characters and traits to Story notes for a sharper check.") }

                Section("Told twice") {
                    if let duplicates {
                        if duplicates.isEmpty { quiet("No passage is told twice.") }
                        ForEach(duplicates.prefix(30)) { d in
                            place(d.second.section, d.second.range, text(d.second), "Close to this in “\(title(d.first.section))”: “\(EditText.oneLine(text(d.first), 110))”", nil)
                        }
                    } else { ProgressView() }
                }
                Section("Favourite phrases") {
                    if let phrases {
                        if phrases.isEmpty { quiet("No phrase is overused.") }
                        ForEach(phrases.prefix(30)) { p in
                            DisclosureGroup {
                                ForEach(Array(p.places.enumerated()), id: \.offset) { _, x in
                                    Button { go(x.section, x.range) } label: { Text("\(title(x.section)): “\(EditText.oneLine(session.text(x.section).slice((x.range.lowerBound - 30)..<(x.range.upperBound + 30)), 90))”").font(.footnote) }
                                }
                            } label: { Text("“\(p.phrase)”, \(p.places.count) times") }
                        }
                    } else { ProgressView() }
                }
                readThrough
            }
            .listRowBackground(palette.raisedColor)
            .pageBackground(palette)
            .navigationTitle("Story review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { if reading { app.ai.cancel() }; dismiss() } }
            .task { await check() }
        }
        .interactiveDismissDisabled(reading)
    }

    @ViewBuilder private var readThrough: some View {
        Section {
            if case .off(let why) = app.ai.status { quiet(why) }
            else if reading {
                if case .working(let done, let total) = app.ai.phase { ProgressView(value: Double(done), total: Double(total)) { Text("Reading part \(min(done + 1, total)) of \(total)").font(.footnote).monospacedDigit() } }
                Button("Stop") { app.ai.cancel(); reading = false }
            } else {
                Button(report == nil ? "Read the whole story" : "Read it again") { read() }
            }
            if let problem { quiet(problem) }
            if let report {
                Text(report.checkedParts == report.totalParts ? "All \(report.totalParts) parts were read." : "\(report.checkedParts) of \(report.totalParts) parts were read. The rest could not be checked.").font(.footnote).foregroundStyle(palette.quietColor)
                ForEach(report.failures, id: \.self) { quiet($0) }
                if report.items.isEmpty { quiet("The model had no remarks it could back up with a quote.") }
                ForEach(report.items) { i in place(i.section, i.range, i.quote, i.note, i.kind.capitalized) }
            }
        } header: { Text("AI read-through") } footer: {
            Text("\(app.ai.status.isReady ? app.ai.modelName : "The model") reads every chapter in parts, then compares what it learned. Remarks are suggestions, and any remark whose quote isn’t in your story is thrown away. A long story takes several minutes; keep Undertone open.")
        }
    }

    private func quiet(_ s: String) -> some View { Text(s).font(.subheadline).foregroundStyle(palette.quietColor) }
    private func title(_ id: UUID) -> String { session.project.section(id)?.title ?? "" }
    private func text(_ p: RepeatedPhrase.Place) -> String { session.text(p.section).slice(p.range) }

    private func place(_ s: UUID, _ r: TextRange, _ quote: String, _ message: String, _ tag: String?) -> some View {
        Button { go(s, r) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    if let tag { Text(tag).font(.caption.weight(.semibold)).foregroundStyle(palette.accentColor) }
                    Spacer()
                    Text(title(s)).font(.caption).foregroundStyle(palette.quietColor)
                }
                Text("“\(EditText.oneLine(quote, 160))”").font(.system(.body, design: .serif)).foregroundStyle(palette.textColor)
                Text(message).font(.footnote).foregroundStyle(palette.quietColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func check() async {
        let texts = session.allTexts, bible = session.project.bible
        continuity = await Task.detached { ContinuityCheck.check(sections: texts, bible: bible) }.value
        let pairs = texts.map { (id: $0.id, text: $0.text) }
        duplicates = await Task.detached { RepetitionCheck.duplicates(pairs) }.value
        phrases = await Task.detached { RepetitionCheck.phrases(pairs) }.value
    }

    private func read() {
        problem = nil
        report = nil
        reading = true
        let texts = session.allTexts, context = session.context()
        app.ai.run({ model, progress in try await StoryReviewer(model: model).review(sections: texts, context: context, progress: progress) }) { r in
            reading = false
            switch r {
            case .success(let x): report = x
            case .failure(let e): problem = e.localizedDescription
            }
        }
    }
}
