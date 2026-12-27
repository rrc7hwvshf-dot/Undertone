import SwiftUI
import UndertoneCore

/// The editing panel. Every tool ends in a review screen; none of them touches the story directly.
struct AssistantView: View {
    let session: ProjectSession
    let selection: TextRange
    let apply: (_ newText: String, _ label: String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var review: Review?
    @State private var running: Tool?
    @State private var strength = 0.5
    @State private var continueWords = 150.0
    @State private var direction = ""
    @State private var problem: String?
    @State private var whole = false

    enum Tool: Hashable, Identifiable {
        case spelling, natural, pacing, flow, repetition // offline
        case ai(AITool), style(RewriteStyle), continueStory
        var id: Self { self }
    }
    enum AITool: String, CaseIterable, Identifiable {
        case improve, natural, grammar, dialogue, flow, pacing, repetition
        var id: String { rawValue }
        var label: String {
            switch self {
            case .improve: "Improve my writing"; case .natural: "Make it sound natural"; case .grammar: "Deep grammar pass"
            case .dialogue: "Realistic dialogue"; case .flow: "Smooth the flow"; case .pacing: "Fix the pacing"; case .repetition: "Remove repetition"
            }
        }
        var operation: AIOperation {
            switch self {
            case .improve: .improve; case .natural: .natural; case .grammar: .grammar; case .dialogue: .dialogue
            case .flow: .flow; case .pacing: .pacing; case .repetition: .repetition
            }
        }
    }

    private var full: String { session.text(session.current) }
    private var usesSelection: Bool { !selection.isEmpty && !whole }
    private var range: TextRange { usesSelection ? selection : 0..<full.utf16Count }
    private var passage: String { full.slice(range) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !selection.isEmpty { Picker("Work on", selection: $whole) { Text("Selection").tag(false); Text("Whole chapter").tag(true) }.pickerStyle(.segmented) }
                    Text("“\(preview)”").font(.system(.subheadline, design: .serif)).foregroundStyle(palette.quietColor).lineLimit(2)
                } header: { Text(Format.words(TextScan.words(passage).count)) }
                .listRowBackground(palette.raisedColor)

                Section {
                    tool("Spelling and grammar", "text.badge.checkmark", .spelling)
                    tool("Stiff phrases", "text.quote", .natural)
                    tool("Repeated words", "repeat", .repetition)
                    tool("Rhythm and pacing", "metronome", .pacing)
                    tool("Transitions", "arrow.turn.down.right", .flow)
                } header: { Text("Checks") } footer: { Text("Instant, offline, and they work without any AI model.") }
                .listRowBackground(palette.raisedColor)

                if case .off(let why) = app.ai.status {
                    Section("AI editing") { Text(why).foregroundStyle(palette.quietColor) }.listRowBackground(palette.raisedColor)
                } else {
                    Section {
                        ForEach(AITool.allCases) { t in tool(t.label, icon(t), .ai(t)) }
                    } header: { Text("AI editing") } footer: { Text("Runs on this iPhone with \(app.ai.modelName). You approve every change.") }
                    .listRowBackground(palette.raisedColor)

                    Section("Rewrite") {
                        LabeledSlider("How much to change", value: $strength, in: 0...1, step: 0.1) { $0 < 0.34 ? "Lightly" : $0 > 0.67 ? "Freely" : "Moderately" }
                        ForEach(RewriteStyle.allCases, id: \.self) { s in tool(s.label, s.icon, .style(s)) }
                    }
                    .listRowBackground(palette.raisedColor)

                    Section {
                        LabeledSlider("Length", value: $continueWords, in: 50...400, step: 25) { "about \(Int($0)) words" }
                        TextField("Where should it go? (optional)", text: $direction, axis: .vertical).lineLimit(1...4)
                        tool("Continue from here", "text.append", .continueStory)
                    } header: { Text("Continue writing") } footer: { Text(selection.isEmpty ? "New text is added at the end of the chapter." : "New text is added after your selection.") }
                    .listRowBackground(palette.raisedColor)
                }
            }
            .disabled(running != nil)
            .overlay { if running != nil { working } }
            .pageBackground(palette)
            .navigationTitle("Writing tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { app.ai.cancel(); dismiss() } }
            .navigationDestination(item: $review) { r in
                ReviewView(review: r) { result in
                    var changed = r.passageRange == nil ? result : full.replacing(r.passageRange!, with: result)
                    if changed == full { changed = full }
                    apply(changed, r.title)
                }
            }
            .alert("That didn’t work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(running != nil)
    }

    private var preview: String { EditText.oneLine(passage, 140) }

    private func icon(_ t: AITool) -> String {
        switch t {
        case .improve: "wand.and.sparkles"; case .natural: "bubble.left"; case .grammar: "checkmark.seal"; case .dialogue: "quote.bubble"
        case .flow: "water.waves"; case .pacing: "gauge.with.needle"; case .repetition: "minus.circle"
        }
    }

    private func tool(_ title: String, _ icon: String, _ t: Tool) -> some View {
        Button { start(t, title) } label: { Label { Text(title).foregroundStyle(palette.textColor) } icon: { Image(systemName: icon) } }
            .disabled(passage.trimmed.isEmpty && t != .continueStory)
    }

    private var working: some View {
        VStack(spacing: 16) {
            if case .working(let done, let total) = app.ai.phase, total > 1 {
                ProgressView(value: Double(done), total: Double(total)).frame(width: 200)
                Text("Part \(min(done + 1, total)) of \(total)").font(.subheadline).monospacedDigit()
            } else { ProgressView().controlSize(.large) }
            Button("Stop") { app.ai.cancel(); running = nil }.buttonStyle(QuietButton())
        }
        .padding(28)
        .background(palette.pageColor, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 8)
    }

    private func start(_ t: Tool, _ title: String) {
        running = t
        let text = passage, r = range
        func show(_ changes: ChangeSet, notes: [Finding] = [], warnings: [String] = [], coverage: String? = nil) {
            running = nil
            review = Review(title: title, changes: changes, notes: notes, warnings: warnings, coverage: coverage, passageRange: r)
        }
        func findings(_ body: @escaping @Sendable () -> [Finding]) {
            Task {
                let f = await Task.detached { body() }.value
                show(ChangeSet(original: text, findings: f), notes: f.filter { $0.replacement == nil })
            }
        }
        switch t {
        case .spelling:
            let dictionary = session.dictionary
            Task {
                let spelling = await SpellCheck.check(text, dictionary: dictionary)
                let grammar = Language.detect(text) == "en" ? GrammarCheck.check(text) : []
                let all = grammar + spelling.filter { s in !grammar.contains { $0.replacement != nil && $0.range.overlaps(s.range) } }
                show(ChangeSet(original: text, findings: all), notes: all.filter { $0.replacement == nil }.sorted { $0.range.lowerBound < $1.range.lowerBound })
            }
        case .natural: findings { StiffPhrases.check(text) }
        case .pacing: findings { PacingCheck.check(text) }
        case .flow: findings { FlowCheck.check(text) }
        case .repetition:
            let names = Set(session.dictionary.map { WordToken.normalize($0) })
            findings { RepetitionCheck.nearby(text, ignoring: names) }
        case .ai(let a): edit(a.operation, text, r, show)
        case .style(let s): edit(.rewrite(s, strength: strength), text, r, show)
        case .continueStory:
            let end = selection.isEmpty ? full.utf16Count : selection.upperBound
            let context = session.context(), before = full.slice(0..<end)
            let words = Int(continueWords), direction = direction
            app.ai.run({ model, progress in
                try await EditRunner(model: model).run(.continueStory(words: words, direction: direction), on: before, context: context, progress: progress)
            }) { result in
                running = nil
                switch result {
                case .success(let e): review = Review(title: title, changes: e.changes, notes: [], warnings: e.warnings, coverage: nil, passageRange: 0..<end)
                case .failure(let error): problem = error.localizedDescription
                }
            }
        }
    }

    private func edit(_ op: AIOperation, _ text: String, _ r: TextRange, _ show: @escaping (ChangeSet, [Finding], [String], String?) -> Void) {
        let context = session.context(before: full.slice(max(0, r.lowerBound - 600)..<r.lowerBound), after: full.slice(r.upperBound..<(r.upperBound + 300)))
        app.ai.run({ model, progress in try await EditRunner(model: model).run(op, on: text, context: context, progress: progress) }) { result in
            switch result {
            case .success(let e):
                var coverage: String?
                if !e.isComplete {
                    let why = Set(e.outcomes.compactMap(\.problem)).sorted().joined(separator: " ")
                    coverage = "\(e.processed) of \(e.outcomes.count) parts were edited. The rest is unchanged. \(why)"
                }
                show(e.changes, [], e.warnings, coverage)
            case .failure(let error): running = nil; problem = error.localizedDescription
            }
        }
    }
}

enum EditText {
    static func oneLine(_ s: String, _ limit: Int) -> String {
        let flat = s.slice(0..<(limit * 2)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > limit ? flat.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : flat
    }
}

extension RewriteStyle {
    var label: String {
        switch self {
        case .conversational: "More conversational"; case .cinematic: "More cinematic"; case .emotional: "More emotional"
        case .descriptive: "More descriptive"; case .suspenseful: "More suspenseful"; case .readAloud: "Easier to read aloud"
        case .concise: "More concise"; case .immersive: "More immersive"; case .engaging: "More engaging"; case .myVoice: "Polish, in my own voice"
        }
    }
    var icon: String {
        switch self {
        case .conversational: "person.2"; case .cinematic: "film"; case .emotional: "heart"; case .descriptive: "eye"
        case .suspenseful: "moon.stars"; case .readAloud: "speaker.wave.2"; case .concise: "arrow.down.right.and.arrow.up.left"
        case .immersive: "circle.dotted.circle"; case .engaging: "bolt"; case .myVoice: "signature"
        }
    }
}
