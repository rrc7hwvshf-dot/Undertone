import XCTest
@testable import UndertoneCore

final class TextTests: XCTestCase {
    func testWordsKeepApostrophesHyphensAndOffsets() {
        let s = "Don’t — the well-worn 'path' 😀 isn't."
        let w = TextScan.words(s)
        XCTAssertEqual(w.map(\.text), ["Don’t", "the", "well-worn", "path", "isn't"])
        for t in w { XCTAssertEqual(s.slice(t.range), t.text) }
    }

    func testSentences() {
        let s = "Dr. Hale waited... and waited. “Are you there?” she asked. It was 3.5 miles! J. Moss agreed.\n\nNew one"
        XCTAssertEqual(TextScan.sentences(s).map { s.slice($0) },
                       ["Dr. Hale waited... and waited.", "“Are you there?” she asked.", "It was 3.5 miles!", "J. Moss agreed.", "New one"])
        let t = "It was I. He left."
        XCTAssertEqual(TextScan.sentences(t).count, 2)
    }

    func testSliceNeverTraps() {
        XCTAssertEqual("abc".slice(-4..<99), "abc")
        XCTAssertEqual("abc".slice(5..<9), "")
    }

    func testStats() {
        let s = TextScan.stats("One two.\n\nThree  four five.")
        XCTAssertEqual([s.words, s.paragraphs, s.sentences], [5, 2, 2])
        XCTAssertEqual(TextScan.stats("").words, 0)
    }

    func testDiffRoundTrips() {
        let a = "The old house stood on the hill, and nobody went there. It was quiet."
        let b = "The house stood alone on a hill; nobody ever went there. It was very quiet."
        let set = ChangeSet(original: a, revised: b)
        XCTAssertGreaterThan(set.changes.count, 1)
        XCTAssertEqual(set.revised, b)
        XCTAssertEqual(set.applying([]), a)
        for c in set.changes { XCTAssertEqual(a.slice(c.range), c.old) }
        let one = set.applying([set.changes.last!.id])
        XCTAssertTrue(one.hasPrefix("The old house"))
        XCTAssertTrue(one.contains("very quiet"))
    }

    func testDiffRandomRoundTrip() {
        var g = SystemRandomNumberGenerator()
        let vocabulary = ["a", "river", "ran", "“low”", "don’t", "😀", ",", ".", "\n\n", "stone", "the"]
        for _ in 0..<300 {
            func make() -> String { (0..<Int.random(in: 0...30, using: &g)).map { _ in vocabulary.randomElement(using: &g)! }.joined(separator: " ") }
            let a = make(), b = make()
            let s = ChangeSet(original: a, revised: b)
            XCTAssertEqual(s.revised, b)
            let some = Set(s.changes.map(\.id).filter { _ in Bool.random(using: &g) })
            _ = s.applying(some)
        }
    }

    func testCorrectionVersusCreative() {
        let s = ChangeSet(original: "she went to the libary and wandered about for ages", revised: "She went to the library and drifted between shelves for ages")
        XCTAssertEqual(s.changes.first?.nature, .correction)
        XCTAssertEqual(s.changes.last?.nature, .creative)
    }

    func testSearchAndReplace() {
        let t = "Mara saw mara's marathon. MARA!"
        XCTAssertEqual(Search.ranges(of: "mara", in: t).count, 4)
        XCTAssertEqual(Search.ranges(of: "mara", in: t, options: .init(wholeWords: true)).count, 3)
        XCTAssertEqual(Search.ranges(of: "Mara", in: t, options: .init(matchCase: true)).count, 1)
        XCTAssertEqual(Search.replaceAll("mara", with: "Nell", in: t, options: .init(wholeWords: true)).text, "Nell saw Nell's marathon. Nell!")
        let r = Search.ranges(of: "mara", in: t, options: .init(wholeWords: true))
        XCTAssertEqual(Search.replace([r[1]], with: "Nell", in: t).text, "Mara saw Nell's marathon. MARA!")
    }

    func testAnnotationsFollowTheirPassage() {
        let t = "One two three four"
        let a = Annotation(kind: .note, range: 8..<13, quote: "three")
        XCTAssertEqual(Annotations.shift([a], edited: 0..<0, newLength: 5)[0].location, 13)
        XCTAssertEqual(Annotations.shift([a], edited: 14..<18, newLength: 0)[0].range, 8..<13)
        XCTAssertEqual(Annotations.shift([a], edited: 10..<11, newLength: 3)[0].range, 8..<15)
        XCTAssertEqual(Annotations.reanchor([a], in: "Zero. " + t)[0].location, 14)
        XCTAssertEqual(Annotations.reanchor([a], in: "x")[0].range, 1..<1)
    }

    func testRepetitionAcrossChapters() {
        let a = UUID(), b = UUID()
        let one = "The lamp in the window burned all night. The lamp in the window was a promise."
        let two = "She looked for the lamp in the window again. He carried the small brass key down to the frozen harbour alone."
        let three = "And so he carried the small brass key down to the frozen harbour, quite alone."
        let phrases = RepetitionCheck.phrases([(a, one), (b, two)])
        XCTAssertEqual(phrases.first?.phrase.lowercased(), "the lamp in the window")
        XCTAssertEqual(phrases.first?.places.count, 3)
        XCTAssertEqual(phrases.count, 1)
        let dup = RepetitionCheck.duplicates([(a, one), (b, two + " " + three)])
        XCTAssertEqual(dup.count, 1)
        XCTAssertFalse(RepetitionCheck.nearby("The harbour was cold. The harbour was still.").isEmpty)
    }

    func testStreak() {
        var log = WritingLog()
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let today = Date(timeIntervalSince1970: 1_767_225_600)
        for d in 1...3 { log.add(words: 500, seconds: 60, on: today.addingTimeInterval(-86400 * Double(d)), calendar: cal) }
        XCTAssertEqual(log.streak(goal: 500, today: today, calendar: cal), 3)
        log.add(words: 500, seconds: 60, on: today, calendar: cal)
        XCTAssertEqual(log.streak(goal: 500, today: today, calendar: cal), 4)
        XCTAssertEqual(log.streak(goal: 501, today: today, calendar: cal), 0)
    }

    func testGrammarFindsMistakesAndLeavesGoodProseAlone() {
        func fix(_ s: String) -> String { ChangeSet(original: s, findings: GrammarCheck.check(s)).revised }
        XCTAssertEqual(fix("i could of gone to the the shop , but its a long walk."), "I could have gone to the shop, but it’s a long walk.")
        XCTAssertEqual(fix("She found an university and a hour. he don't care."), "She found a university and an hour. He doesn’t care.")
        XCTAssertEqual(fix("They was late."), "They were late.")
        let good = """
        It was an honest mistake, a one-off, and I’d had had enough of it... or so I thought. “Is it a uniform?” he asked. She laughed. \
        The cat licked its paw. An uninvited guest, an umbrella, a European city; a useful thing. “No,” she said. “Not that that matters.”
        """
        XCTAssertEqual(GrammarCheck.check(good).map(\.message), [])
        XCTAssertEqual(GrammarCheck.check("Wait...what? See www.example.com, or the iPhone. i.e. nothing.").compactMap(\.replacement), [])
    }

    func testStiffPhrases() {
        func fix(_ s: String) -> String { ChangeSet(original: s, findings: StiffPhrases.check(s)).revised }
        XCTAssertEqual(fix("In order to sleep, he utilized a lamp."), "To sleep, he used a lamp.")
        XCTAssertEqual(fix("It is important to note that the door was open."), "The door was open.")
        XCTAssertFalse(StiffPhrases.check("I don't know. It's late. He isn't here. Yes, it is.").contains { $0.replacement == "it’s" })
    }

    func testContinuity() {
        let a = UUID(), b = UUID()
        let one = "Then Elena came home. We watched Elena’s green eyes. Later Elena slept. I heard Elena wake."
        let two = "In the morning, Elana left. By noon Elena’s eyes were blue again."
        let sections = [(id: a, title: "One", text: one), (id: b, title: "Two", text: two)]
        let free = ContinuityCheck.check(sections: sections, bible: [])
        XCTAssertTrue(free.contains { $0.quote == "Elana" && $0.certainty == .possible })
        XCTAssertTrue(free.contains { $0.quote.contains("blue") && $0.section == b })
        var e = BibleEntry(kind: .character, name: "Elena"); e.traits = [Trait(name: "Eyes", value: "green")]
        let noted = ContinuityCheck.check(sections: sections, bible: [e])
        XCTAssertEqual(noted.filter { $0.certainty == .likely }.count, 2)
    }

    func testLongDocumentIsFast() {
        let p = "The river ran low that summer, and Mara walked its bed looking for the things people lose. She found a key, two coins and a letter nobody had opened. "
        let text = (0..<420).map { "\($0). " + String(repeating: p, count: 6) }.joined(separator: "\n\n")
        let words = TextScan.words(text).count
        XCTAssertGreaterThan(words, 70_000)
        let t = Date()
        _ = TextScan.stats(text)
        _ = Search.ranges(of: "letter", in: text)
        let edited = text.replacing(200_000..<200_005, with: "other")
        XCTAssertEqual(ChangeSet(original: text, revised: edited).revised, edited)
        XCTAssertLessThan(Date().timeIntervalSince(t), 20)
    }
}
