import Foundation

/// Any language model that runs on the phone. New models plug in here and nothing else changes.
public protocol TextModel: Sendable {
    var name: String { get }
    /// Tokens shared by the request and the answer.
    var contextTokens: Int { get async }
    func generate(instructions: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String
}

public enum ModelError: LocalizedError, Equatable {
    case unavailable(String), refused, tooLong, failed(String)
    public var errorDescription: String? {
        switch self {
        case .unavailable(let s), .failed(let s): return s
        case .refused: return "The model declined this passage. Your text is unchanged."
        case .tooLong: return "This passage is too long for the model in one piece."
        }
    }
}

public enum RewriteStyle: String, CaseIterable, Codable, Sendable {
    case conversational, cinematic, emotional, descriptive, suspenseful, readAloud, concise, immersive, engaging, myVoice

    var instruction: String {
        switch self {
        case .conversational: return "Make it sound like someone talking to one friend."
        case .cinematic: return "Make it more cinematic: concrete images, movement, light and sound."
        case .emotional: return "Bring the feeling closer to the surface through what people do and notice. Don't name emotions more than necessary."
        case .descriptive: return "Add specific sensory detail, using only what the passage already implies."
        case .suspenseful: return "Build suspense: shorter sentences, withheld information, a slower approach to the key moment."
        case .readAloud: return "Make it easy to read aloud: shorter sentences, plain words, clear pauses, no tongue-twisters."
        case .concise: return "Say the same in fewer words. Keep every fact and event."
        case .immersive: return "Put the listener inside the scene, close to the narrator's senses."
        case .engaging: return "Make every sentence earn the next one. Cut throat-clearing."
        case .myVoice: return "Lightly polish, staying as close as possible to the writer's own voice and word choices."
        }
    }
}

public enum AIOperation: Equatable, Sendable {
    case improve, natural, grammar, flow, dialogue, pacing, repetition
    case rewrite(RewriteStyle, strength: Double)
    case continueStory(words: Int, direction: String)
    case narration

    var instruction: String {
        switch self {
        case .improve: return "Improve clarity, grammar, rhythm and flow. Keep the meaning, the events and the writer's voice. Change only what needs changing."
        case .natural: return "Find sentences that sound stiff, robotic or overly formal and rewrite only those so a real person would say them. Leave the rest exactly as it is."
        case .grammar: return "Correct only objective mistakes: spelling, punctuation, grammar and capital letters. Do not change style, word choice or rhythm. If there is nothing to correct, return the text unchanged."
        case .flow: return "Smooth abrupt transitions between sentences and paragraphs and remove needless repetition. Keep every event and the paragraph order."
        case .dialogue: return "Improve only the spoken lines so each character sounds distinct and believable. Keep what each person means and who they are. Leave narration unchanged."
        case .pacing: return "Fix the pacing: tighten what drags, give rushed moments a little room. Keep every event."
        case .repetition: return "Remove repeated words, phrases and ideas. Keep one strong version of each. Leave everything else unchanged."
        case .rewrite(let style, let strength):
            let amount = strength < 0.34 ? "Make light changes only." : strength > 0.67 ? "You may rework sentences freely." : "Make moderate changes."
            return style.instruction + " " + amount + " Keep the meaning and events."
        case .continueStory(let words, let direction):
            return "Continue the story from exactly where the passage stops, in about \(words) words. Keep the same narrator, tense, tone and characters. Do not repeat or summarise what was already said."
                + (direction.trimmed.isEmpty ? "" : " Direction from the writer: \(direction.trimmed)")
        case .narration: return "Prepare this for reading aloud: split sentences too long for one breath, add punctuation where a pause belongs and replace hard-to-say phrases. Keep the meaning, events and tone."
        }
    }

    /// Acceptable length of an answer compared with its source.
    var lengthRange: ClosedRange<Double> {
        switch self {
        case .grammar: return 0.85...1.15
        case .natural, .dialogue, .improve, .narration: return 0.6...1.6
        case .repetition, .pacing, .flow: return 0.4...1.6
        case .rewrite(.concise, _): return 0.25...1.05
        case .rewrite: return 0.5...2.4
        case .continueStory: return 0...100
        }
    }
    var temperature: Double {
        switch self { case .grammar: return 0.1; case .continueStory: return 0.8; case .rewrite: return 0.6; default: return 0.4 }
    }
    var nature: Change.Nature { self == .grammar ? .correction : .creative }
}

/// What the model is told about the project besides the passage itself.
public struct AIContext: Sendable {
    public var before = ""
    public var after = ""
    public var synopsis = ""
    public var bible: [BibleEntry] = []
    public var style = ""
    public var dictionary: [String] = []
    public init() {}

    /// Only notes about people and places that this passage mentions, in the order they matter.
    func relevantNotes(for passage: String, limit: Int) -> String {
        let text = passage.lowercased()
        var lines: [String] = []
        for e in bible where !e.name.isEmpty {
            let named = ([e.name] + e.aliases).contains { n in
                !n.isEmpty && (text.contains(n.lowercased()) || (e.kind == .character && n.split(separator: " ").first.map { text.contains($0.lowercased()) } ?? false))
            }
            guard named || e.kind == .fact else { continue }
            let traits = e.traits.map { "\($0.name): \($0.value)" }.joined(separator: ", ")
            lines.append("- \(e.name)\(e.detail.isEmpty ? "" : ": \(e.detail)")\(traits.isEmpty ? "" : " (\(traits))")")
        }
        var out = "", used = 0
        for l in lines {
            let n = TextScan.words(l).count
            if used + n > limit { break }
            out += l + "\n"; used += n
        }
        return out.trimmed
    }
}

public enum Chunker {
    /// Splits at paragraph ends, and inside a paragraph only when it's too long on its own.
    /// Every character of the source is inside a chunk or is whitespace between chunks.
    public static func split(_ text: String, maxWords: Int) -> [TextRange] {
        var out: [TextRange] = []
        var current: TextRange?, count = 0
        func add(_ r: TextRange, _ n: Int) {
            if let c = current, count + n <= maxWords { current = c.lowerBound..<r.upperBound; count += n }
            else { if let c = current { out.append(c) }; current = r; count = n }
        }
        for p in TextScan.paragraphs(text) {
            let s = text.slice(p), n = TextScan.words(s).count
            if n <= maxWords { add(p, n); continue }
            if let c = current { out.append(c); current = nil; count = 0 }
            for r in TextScan.sentences(s) {
                add((p.lowerBound + r.lowerBound)..<(p.lowerBound + r.upperBound), TextScan.words(s.slice(r)).count)
            }
            if let c = current { out.append(c); current = nil; count = 0 }
        }
        if let c = current { out.append(c) }
        return out
    }
}

public struct ChunkOutcome: Equatable, Sendable {
    public let range: TextRange
    /// Nil when the piece was processed. Otherwise why its text was left alone.
    public let problem: String?
}

public struct EditResult: Sendable {
    public var changes: ChangeSet
    public var outcomes: [ChunkOutcome]
    public var warnings: [String]
    public var modelName: String
    public var processed: Int { outcomes.filter { $0.problem == nil }.count }
    public var isComplete: Bool { processed == outcomes.count }
}

public enum AnswerCheck {
    /// Removes chatter small models add around the text they were asked for.
    public static func clean(_ raw: String, source: String) -> String {
        var s = raw
        while let a = s.range(of: "<think>") {
            if let b = s.range(of: "</think>", range: a.upperBound..<s.endIndex) { s.removeSubrange(a.lowerBound..<b.upperBound) } else { s = String(s[..<a.lowerBound]) }
        }
        for tag in ["<passage>", "</passage>", "```text", "```"] where !source.contains(tag) { s = s.replacingOccurrences(of: tag, with: "") }
        s = s.trimmed
        let lines = s.components(separatedBy: "\n")
        if lines.count > 1, let f = lines.first?.trimmed, f.hasSuffix(":"), f.count < 120,
           ["here", "sure", "certainly", "of course", "revised", "corrected", "improved", "rewritten"].contains(where: f.lowercased().hasPrefix), !source.contains(f) {
            s = lines.dropFirst().joined(separator: "\n").trimmed
        }
        for (a, b) in [("\"", "\""), ("“", "”")] where s.hasPrefix(a) && s.hasSuffix(b) && !source.trimmed.hasPrefix(a) && s.count > 2 {
            let inner = String(s.dropFirst().dropLast())
            if !inner.contains(a), !inner.contains(b) { s = inner }
        }
        return s
    }

    /// Why an answer can't be offered, or nil when it's fine.
    public static func problem(_ answer: String, source: String, operation: AIOperation) -> String? {
        if answer.trimmed.isEmpty { return "The model returned nothing." }
        let low = answer.lowercased().prefix(80)
        if ["i'm sorry", "i’m sorry", "i cannot", "i can't", "i can’t", "as an ai", "sorry, i"].contains(where: low.hasPrefix), !source.lowercased().hasPrefix(low.prefix(8)) {
            return "The model declined this part."
        }
        let a = TextScan.words(source).count, b = TextScan.words(answer).count
        if case .continueStory = operation {} else if a >= 12 {
            let ratio = Double(b) / Double(a)
            if ratio < operation.lengthRange.lowerBound { return "The answer dropped too much of the original." }
            if ratio > operation.lengthRange.upperBound { return "The answer added far more than was asked." }
        }
        if loops(answer), !loops(source) { return "The model started repeating itself." }
        return nil
    }

    static func loops(_ s: String) -> Bool {
        let sentences = TextScan.sentences(s).map { s.slice($0).lowercased() }.filter { $0.count > 20 }
        var counts: [String: Int] = [:]
        for x in sentences { counts[x, default: 0] += 1 }
        return counts.values.contains { $0 >= 3 }
    }

    /// Names that vanished or appeared, which are the mistakes that hurt a story most.
    public static func nameWarnings(source: String, answer: String) -> [String] {
        func names(_ t: String) -> Set<String> { Set(ContinuityCheck.properNames([(UUID(), "", t)]).keys) }
        let a = names(source), b = names(answer), lowerA = source.lowercased(), lowerB = answer.lowercased()
        return a.filter { !lowerB.contains($0.lowercased()) }.sorted().map { "“\($0)” is no longer mentioned." }
            + b.filter { !lowerA.contains($0.lowercased()) }.sorted().map { "“\($0)” wasn’t in your text." }
    }
}

public struct EditRunner: Sendable {
    let model: TextModel
    public init(model: TextModel) { self.model = model }

    static func estimateTokens(_ s: String) -> Int { max(s.utf8.count / 4, TextScan.words(s).count * 14 / 10) + 8 }

    static func instructions(_ op: AIOperation, _ c: AIContext) -> String {
        var s = "You are a careful line editor working on someone's own story. " + op.instruction
        s += " Never invent facts about the story. Keep names spelled as given."
        if !c.style.isEmpty { s += " The writer's voice: \(c.style)." }
        if !c.dictionary.isEmpty { s += " These invented words are correct: \(c.dictionary.prefix(30).joined(separator: ", "))." }
        if case .continueStory = op { s += " Reply with only the new text." }
        else { s += " Keep the paragraph breaks. Reply with only the edited passage, no comments." }
        return s
    }

    static func prompt(_ passage: String, before: String, after: String, notes: String, synopsis: String, op: AIOperation) -> String {
        var s = ""
        if !synopsis.isEmpty { s += "Story: \(synopsis)\n\n" }
        if !notes.isEmpty { s += "Notes on this story:\n\(notes)\n\n" }
        if case .continueStory = op { return s + "The story so far ends with:\n<passage>\n\(passage)\n</passage>\n\nContinue:" }
        if !before.isEmpty { s += "For context only, the text just before it: …\(before)\n\n" }
        if !after.isEmpty { s += "For context only, the text just after it: \(after)…\n\n" }
        return s + "Edit this passage:\n<passage>\n\(passage)\n</passage>"
    }

    static func tail(_ s: String, _ words: Int) -> String {
        let w = TextScan.words(s)
        return w.count <= words ? s.trimmed : s.slice(w[w.count - words].range.lowerBound..<s.utf16Count).trimmed
    }
    static func head(_ s: String, _ words: Int) -> String {
        let w = TextScan.words(s)
        return w.count <= words ? s.trimmed : s.slice(0..<w[words - 1].range.upperBound).trimmed
    }

    /// Works through a passage piece by piece. A piece that fails is left exactly as written and reported.
    public func run(_ op: AIOperation, on text: String, context: AIContext, progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> EditResult {
        let window = await model.contextTokens
        let system = Self.instructions(op, context)

        if case .continueStory(let words, _) = op {
            // As much of the story's end as fits, after room for the answer.
            let answer = words * 2 + 80
            let room = max(120, (window - answer - Self.estimateTokens(system) - 250) * 10 / 16)
            let passage = Self.tail(context.before + text, min(room, 1400))
            let notes = context.relevantNotes(for: passage, limit: 150)
            progress(0, 1)
            let raw = try await model.generate(instructions: system, prompt: Self.prompt(passage, before: "", after: "", notes: notes, synopsis: Self.head(context.synopsis, 80), op: op), maxTokens: answer, temperature: op.temperature)
            let clean = AnswerCheck.clean(raw, source: passage)
            if let p = AnswerCheck.problem(clean, source: passage, operation: op) { throw ModelError.failed(p) }
            let end = text.utf16Count
            let joint = text.isEmpty || text.last!.isWhitespace ? "" : (".!?”\"…".contains(text.trimmed.last ?? " ") ? "\n\n" : " ")
            progress(1, 1)
            let change = Change(id: 0, range: end..<end, old: "", new: joint + clean, nature: .creative, reason: "New text written by \(model.name). Nothing you wrote has changed.")
            return EditResult(changes: ChangeSet(original: text, changes: [change]), outcomes: [.init(range: 0..<end, problem: nil)], warnings: AnswerCheck.nameWarnings(source: context.before + text + context.synopsis + context.bible.map(\.name).joined(separator: " "), answer: clean).filter { $0.contains("wasn’t") }, modelName: model.name)
        }

        // Request and answer share the window. Small pieces also keep small models honest.
        let overhead = Self.estimateTokens(system) + 420
        let maxWords = min(320, max(60, Int(Double(window - overhead) / 1.5 / 2.4)))
        let chunks = Chunker.split(text, maxWords: maxWords)
        var outcomes: [ChunkOutcome] = [], changes: [Change] = [], warnings: [String] = []

        for (i, r) in chunks.enumerated() {
            try Task.checkCancellation()
            progress(i, chunks.count)
            let source = text.slice(r)
            let before = Self.tail(context.before + text.slice(0..<r.lowerBound), 60)
            let after = Self.head(text.slice(r.upperBound..<text.utf16Count) + "\n" + context.after, 30)
            let prompt = Self.prompt(source, before: before, after: after, notes: context.relevantNotes(for: source, limit: 110), synopsis: "", op: op)
            do {
                let limit = Int(Double(Self.estimateTokens(source)) * min(2.2, op.lengthRange.upperBound + 0.3)) + 60
                let raw = try await model.generate(instructions: system, prompt: prompt, maxTokens: limit, temperature: op.temperature)
                let answer = AnswerCheck.clean(raw, source: source)
                if let p = AnswerCheck.problem(answer, source: source, operation: op) { outcomes.append(.init(range: r, problem: p)); continue }
                warnings += AnswerCheck.nameWarnings(source: source, answer: answer).filter { !warnings.contains($0) }
                for c in ChangeSet(original: source, revised: answer, defaultNature: op.nature).changes {
                    var nature = c.nature
                    // Asked for corrections only, but the words themselves changed: call it what it is.
                    if op == .grammar, !Diff.looksLikeCorrection(c.old, c.new), TextScan.words(c.old).count > 3 { nature = .creative }
                    changes.append(Change(id: changes.count, range: (r.lowerBound + c.range.lowerBound)..<(r.lowerBound + c.range.upperBound), old: c.old, new: c.new, nature: nature, reason: c.reason))
                }
                outcomes.append(.init(range: r, problem: nil))
            } catch is CancellationError { throw CancellationError() }
            catch let e as ModelError {
                if case .unavailable = e { throw e }
                outcomes.append(.init(range: r, problem: e.localizedDescription))
            } catch { outcomes.append(.init(range: r, problem: error.localizedDescription)) }
        }
        progress(chunks.count, chunks.count)
        return EditResult(changes: ChangeSet(original: text, changes: changes), outcomes: outcomes, warnings: warnings, modelName: model.name)
    }

    /// Asks why one change helps. The answer is commentary and never touches the text.
    public func explain(_ c: Change) async throws -> String {
        let raw = try await model.generate(
            instructions: "You explain edits to a writer in one or two plain sentences. Say what the change does for the reader, and what might be lost. Do not flatter.",
            prompt: "Before: \(Self.head(c.old, 120))\n\nAfter: \(Self.head(c.new, 120))\n\nExplain:", maxTokens: 140, temperature: 0.3)
        return AnswerCheck.clean(raw, source: "")
    }

    public func summarize(_ text: String, progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> String {
        let window = await model.contextTokens
        let chunks = Chunker.split(text, maxWords: min(900, max(200, (window - 500) * 10 / 16)))
        guard !chunks.isEmpty else { return "" }
        var notes: [String] = []
        for (i, r) in chunks.enumerated() {
            try Task.checkCancellation()
            progress(i, chunks.count)
            let raw = try await model.generate(instructions: "Summarise this part of a story in at most three sentences. State only what the text says.",
                                               prompt: text.slice(r), maxTokens: 180, temperature: 0.2)
            notes.append(AnswerCheck.clean(raw, source: ""))
        }
        progress(chunks.count, chunks.count)
        if notes.count == 1 { return notes[0] }
        // Reduce in batches so the joined notes always fit.
        while notes.count > 1 {
            var next: [String] = []
            for i in stride(from: 0, to: notes.count, by: 6) {
                let batch = notes[i..<min(i + 6, notes.count)]
                let raw = try await model.generate(instructions: "Combine these notes on consecutive parts of a chapter into one summary of at most four sentences. Add nothing.",
                                                   prompt: batch.joined(separator: "\n\n"), maxTokens: 220, temperature: 0.2)
                next.append(AnswerCheck.clean(raw, source: ""))
            }
            notes = next
        }
        return notes[0]
    }
}

// MARK: Whole-story review

public struct StoryReport: Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public var id: String { "\(section.uuidString)-\(range.lowerBound)-\(StableHash.of(note))" }
        public let section: UUID
        public let range: TextRange
        public let quote: String
        public let kind: String
        public let note: String
    }
    public var items: [Item] = []
    public var checkedParts = 0
    public var totalParts = 0
    public var failures: [String] = []
    /// Comments whose quotation could not be found in the story. They are counted, not shown.
    public var discarded = 0
    public init() {}
}

public struct StoryReviewer: Sendable {
    let model: TextModel
    public init(model: TextModel) { self.model = model }

    struct Fact { let name: String; let detail: String; let section: UUID; let range: TextRange; let quote: String }

    /// Finds the quote a model claims to be quoting. Tolerates different quote marks and case, nothing else.
    static func locate(_ quote: String, in text: String) -> TextRange? {
        let q = quote.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'‘’….\n"))
        guard TextScan.words(q).count >= 2 else { return nil }
        if let r = Search.ranges(of: q, in: text).first { return r }
        let keys = TextScan.words(q).map(\.normalized), words = TextScan.words(text)
        guard keys.count <= words.count, keys.count >= 3 else { return nil }
        for i in 0...(words.count - keys.count) where words[i].normalized == keys[0] {
            if (0..<keys.count).allSatisfy({ words[i + $0].normalized == keys[$0] }) {
                return words[i].range.lowerBound..<words[i + keys.count - 1].range.upperBound
            }
        }
        return nil
    }

    static func fields(_ line: String) -> [String] { line.components(separatedBy: "|").map { $0.trimmed } }

    public func review(sections: [(id: UUID, title: String, text: String)], context: AIContext, progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> StoryReport {
        let window = await model.contextTokens
        let maxWords = min(700, max(150, (window - 1100) * 10 / 16))
        var report = StoryReport(), facts: [Fact] = []
        let parts = sections.flatMap { s in Chunker.split(s.text, maxWords: maxWords).map { (s, $0) } }
        report.totalParts = parts.count
        let system = """
        You review one part of a longer story for its writer. Report only real problems you can quote. Use one line per item, in exactly this form:
        ISSUE | kind | exact quote of 4 to 12 words | what is wrong and a suggestion
        FACT | name | one concrete fact about that person, place or object | exact quote of 4 to 12 words
        Kinds: contradiction, pacing, missing context, repetition, unclear. At most 3 ISSUE lines and 5 FACT lines. If there are no problems, write only FACT lines.
        """
        var previous = ""
        for (i, (s, r)) in parts.enumerated() {
            try Task.checkCancellation()
            progress(i, parts.count + 1)
            let text = s.text.slice(r)
            let notes = context.relevantNotes(for: text, limit: 120)
            var prompt = "Chapter: \(s.title)\n"
            if !notes.isEmpty { prompt += "The writer's own notes, which are true:\n\(notes)\n" }
            if !previous.isEmpty { prompt += "Just before this part: …\(previous)\n" }
            prompt += "\n<passage>\n\(text)\n</passage>"
            previous = EditRunner.tail(text, 40)
            do {
                let raw = try await model.generate(instructions: system, prompt: prompt, maxTokens: 480, temperature: 0.2)
                for line in AnswerCheck.clean(raw, source: "").components(separatedBy: "\n") {
                    let f = Self.fields(line)
                    guard f.count >= 4 else { continue }
                    if f[0].uppercased().hasSuffix("ISSUE") {
                        guard let q = Self.locate(f[2], in: text) else { report.discarded += 1; continue }
                        let range = (r.lowerBound + q.lowerBound)..<(r.lowerBound + q.upperBound)
                        report.items.append(.init(section: s.id, range: range, quote: s.text.slice(range), kind: f[1].lowercased(), note: f[3...].joined(separator: " ")))
                    } else if f[0].uppercased().hasSuffix("FACT") {
                        guard let q = Self.locate(f[3], in: text) else { continue }
                        let range = (r.lowerBound + q.lowerBound)..<(r.lowerBound + q.upperBound)
                        facts.append(Fact(name: f[1], detail: f[2], section: s.id, range: range, quote: s.text.slice(range)))
                    }
                }
                report.checkedParts += 1
            } catch is CancellationError { throw CancellationError() }
            catch { report.failures.append("“\(s.title)”: \(error.localizedDescription)") }
        }
        progress(parts.count, parts.count + 1)
        report.items += try await contradictions(facts, report: &report)
        progress(parts.count + 1, parts.count + 1)
        return report
    }

    /// Compares facts about the same name across the whole story, which no single part can show.
    private func contradictions(_ facts: [Fact], report: inout StoryReport) async throws -> [StoryReport.Item] {
        var out: [StoryReport.Item] = []
        let groups = Dictionary(grouping: facts) { WordToken.normalize($0.name) }
        for (_, group) in groups.sorted(by: { $0.key < $1.key }) where group.count >= 2 {
            for start in stride(from: 0, to: group.count, by: 14) {
                // Overlap by keeping the first facts, so late facts are compared with early ones.
                let batch = start == 0 ? Array(group.prefix(18)) : Array(group.prefix(4) + group[start..<min(start + 14, group.count)])
                if start > 0, start < 18, group.count <= 18 { break }
                try Task.checkCancellation()
                let list = batch.enumerated().map { "\($0 + 1). \($1.detail) (“\($1.quote)”)" }.joined(separator: "\n")
                do {
                    let raw = try await model.generate(
                        instructions: "These statements come from different places in one story, in order. Find pairs that cannot both be true. People and moods can change; that is not a contradiction. One line per pair, exactly: CONFLICT | number | number | why. If there are none, write NONE.",
                        prompt: "About \(group[0].name):\n\(list)", maxTokens: 220, temperature: 0.1)
                    for line in raw.components(separatedBy: "\n") {
                        let f = Self.fields(line)
                        guard f.count >= 4, f[0].uppercased().hasSuffix("CONFLICT"), let a = Int(f[1]), let b = Int(f[2]), a != b,
                              batch.indices.contains(a - 1), batch.indices.contains(b - 1) else { continue }
                        let first = batch[min(a, b) - 1], second = batch[max(a, b) - 1]
                        out.append(.init(section: second.section, range: second.range, quote: second.quote, kind: "contradiction", note: "Earlier: “\(first.quote)”. \(f[3...].joined(separator: " "))"))
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { report.failures.append("Comparing facts about \(group[0].name): \(error.localizedDescription)") }
            }
        }
        return out
    }
}
