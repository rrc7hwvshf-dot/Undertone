import XCTest
@testable import UndertoneCore

private struct FakeModel: TextModel {
    var name = "Fake"
    var window = 4096
    var reply: @Sendable (_ instructions: String, _ prompt: String) throws -> String
    var contextTokens: Int { get async { window } }
    func generate(instructions: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String { try reply(instructions, prompt) }
}

private func passage(_ prompt: String) -> String {
    guard let a = prompt.range(of: "<passage>\n"), let b = prompt.range(of: "\n</passage>") else { return "" }
    return String(prompt[a.upperBound..<b.lowerBound])
}

final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

final class AssistantTests: XCTestCase {
    func testChunksCoverEverything() {
        let text = (0..<40).map { "Paragraph \($0). " + String(repeating: "Words go here and there. ", count: $0 % 30) }.joined(separator: "\n\n")
        let chunks = Chunker.split(text, maxWords: 60)
        var covered = "", last = 0
        for c in chunks {
            XCTAssertTrue(text.slice(last..<c.lowerBound).trimmed.isEmpty, "lost text between chunks")
            covered += text.slice(c); last = c.upperBound
            XCTAssertLessThanOrEqual(TextScan.words(text.slice(c)).count, 65)
        }
        XCTAssertTrue(text.slice(last..<text.utf16Count).trimmed.isEmpty)
    }

    func testLongEditIsPreviewedAndComplete() async throws {
        let text = (0..<60).map { "Mara counted window number \($0) and and then she moved on, slowly, to the next one." }.joined(separator: "\n\n")
        let seen = Box(0)
        let m = FakeModel { _, p in seen.value += 1; return "Here is the corrected passage:\n\n" + passage(p).replacingOccurrences(of: "and and", with: "and") }
        let r = try await EditRunner(model: m).run(.grammar, on: text, context: AIContext())
        XCTAssertGreaterThan(seen.value, 1)
        XCTAssertTrue(r.isComplete)
        XCTAssertEqual(r.changes.changes.count, 60)
        XCTAssertEqual(r.changes.original, text)
        XCTAssertEqual(r.changes.revised, text.replacingOccurrences(of: "and and", with: "and"))
        XCTAssertTrue(r.changes.changes.allSatisfy { text.slice($0.range) == $0.old })
    }

    func testFailedPartsAreReportedAndLeftAlone() async throws {
        let text = (0..<30).map { "Paragraph \($0) tells how the lamp was lit and carried across the yard before supper was ready that evening in the cold." }.joined(separator: "\n\n")
        let n = Box(0)
        let m = FakeModel(window: 1200) { _, p in
            n.value += 1
            switch n.value % 4 {
            case 0: throw ModelError.refused
            case 1: return "I'm sorry, but I can't help with that."
            case 2: return "Short."
            default: return passage(p).replacingOccurrences(of: "lamp", with: "lantern")
            }
        }
        let r = try await EditRunner(model: m).run(.improve, on: text, context: AIContext())
        XCTAssertFalse(r.isComplete)
        XCTAssertGreaterThan(r.processed, 0)
        for o in r.outcomes where o.problem != nil {
            XCTAssertFalse(r.changes.changes.contains { $0.range.overlaps(o.range) })
        }
    }

    func testCheckRejectsLoopsAndWarnsAboutNames() {
        let loop = String(repeating: "She opened the door and looked outside. ", count: 4)
        XCTAssertNotNil(AnswerCheck.problem(loop, source: "She opened the door and looked outside, and then she went back to her chair by the fire and waited.", operation: .improve))
        XCTAssertEqual(AnswerCheck.nameWarnings(source: "Then Mara left.", answer: "Then Clara left."), ["“Mara” is no longer mentioned.", "“Clara” wasn’t in your text."])
        XCTAssertEqual(AnswerCheck.clean("<think>hmm</think>\nSure, here it is:\n\"Hello there.\"", source: "Hello."), "Hello there.")
        XCTAssertEqual(AnswerCheck.clean("“Go,” she said. “Now.”", source: "“Go,” she said."), "“Go,” she said. “Now.”")
    }

    func testContinueOnlyAdds() async throws {
        let asked = Box("")
        let m = FakeModel { _, p in asked.value = p; return "The lamp went out." }
        var c = AIContext()
        var e = BibleEntry(kind: .character, name: "Mara Voss", detail: "keeps the lamp"); e.traits = [Trait(name: "eyes", value: "grey")]
        c.bible = [e, BibleEntry(kind: .character, name: "Unmentioned", detail: "secret")]
        let r = try await EditRunner(model: m).run(.continueStory(words: 50, direction: ""), on: "Mara waited.", context: c)
        XCTAssertEqual(r.changes.revised, "Mara waited.\n\nThe lamp went out.")
        XCTAssertTrue(asked.value.contains("eyes: grey"))
        XCTAssertFalse(asked.value.contains("secret"))
    }

    func testReviewOnlyShowsQuotesThatExist() async throws {
        let a = UUID(), b = UUID()
        let one = "Mara’s father died when she was six. She kept his watch in a tin.", two = "On Sunday her father called from the harbour to say he was well."
        let m = FakeModel { i, p in
            if p.hasPrefix("About") { return "CONFLICT | 1 | 2 | A dead man cannot call." }
            if p.contains("Sunday") { return "FACT | Mara's father | alive, calls her | her father called from the harbour\nISSUE | unclear | this sentence is invented by me | nonsense" }
            return "FACT | Mara’s father | dead | Mara's father died when she was six\nISSUE | missing context | kept his watch in a tin | Why a tin?"
        }
        let r = try await StoryReviewer(model: m).review(sections: [(a, "One", one), (b, "Two", two)], context: AIContext())
        XCTAssertEqual(r.checkedParts, 2)
        XCTAssertEqual(r.discarded, 1)
        XCTAssertEqual(r.items.count, 2)
        let conflict = try XCTUnwrap(r.items.first { $0.kind == "contradiction" })
        XCTAssertEqual(conflict.section, b)
        XCTAssertTrue(conflict.note.contains("died when she was six"))
        XCTAssertEqual(two.slice(conflict.range), conflict.quote)
    }

    func testStyleProfile() {
        let p = StyleProfile.measure([story, story])
        XCTAssertGreaterThan(p.averageSentence, 8)
        XCTAssertTrue(p.promptLine.contains("words"))
        XCTAssertEqual(StyleProfile.measure(["too short"]).promptLine, "")
    }
}
