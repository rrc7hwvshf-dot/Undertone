import XCTest
@testable import UndertoneCore

let story = """
Hey, stranger. You found the library again. The door was heavier than you remember, and the lamps were already lit.

There is a chair by the fire. Somebody has left a blanket on it, folded badly, the way people fold things when they are thinking of something else.

Outside the snow keeps falling on the empty square. Nobody is coming tonight. You can stay as long as you like, and when the candles burn down I will find new ones.

I used to believe that quiet places were lonely places. Then one winter I missed the last train and slept between the shelves, and the building breathed around me like an old dog.
"""

final class ReadingTests: XCTestCase {
    func testMarkersNeverReachCleanText() {
        let marked = "One ⟦pause⟧ two, ⟦emphasis⟧three⟦/emphasis⟧ four ⟦breath⟧.\nFive⟦long pause⟧ six ⟦my deleted marker⟧ seven ⟦"
        XCTAssertEqual(Markers.strip(marked), "One two, three four.\nFive six seven ")
        XCTAssertEqual(Markers.strip("plain [[text]]  stays"), "plain [[text]]  stays")
    }

    func testAutomaticMarkersRoundTrip() {
        let long = "She walked along the river until the lights of the town were only a thin line behind her and the road had turned to mud and then to grass. Then she stopped.\n\nIt was late."
        let marked = NarrationCheck.addMarkers(long, pace: 150)
        XCTAssertNotEqual(marked, long)
        XCTAssertEqual(Markers.strip(marked), long)
        XCTAssertEqual(NarrationCheck.addMarkers(marked, pace: 150), marked)
    }

    func testInsertMarker() {
        XCTAssertEqual(Markers.insert(Marker.defaults[0], in: "one two", at: 3..<3).text, "one ⟦pause⟧ two")
        XCTAssertEqual(Markers.insert(Marker.defaults[3], in: "one two", at: 4..<7).text, "one ⟦emphasis⟧two⟦/emphasis⟧")
        XCTAssertEqual(Markers.insert(Marker.defaults[3], in: "one two", at: 4..<4).text, "one two")
    }

    func testScriptWordsAndRanges() {
        let s = ReadingScript(parts: [.init(title: "Title", text: "One — two ⟦pause⟧, ⟦emphasis⟧big⟦/emphasis⟧. “Go!”\n\n* * *\n\nLast")], pace: 150)
        XCTAssertEqual(s.keys, ["title", "one", "two", "big", "go", "last"])
        XCTAssertTrue(s.paragraphs[0].isTitle)
        XCTAssertTrue(s.word(3).emphasized)
        XCTAssertFalse(s.word(4).emphasized)
        for p in s.paragraphs {
            for w in p.words { XCTAssertTrue(WordToken.normalize(p.text.slice(w.range)).hasPrefix(w.key), "\(p.text.slice(w.range)) / \(w.key)") }
        }
        XCTAssertFalse(s.paragraphs.contains { $0.text.contains("⟦") })
    }

    func testDurationMatchesPace() {
        let words = TextScan.words(story).count
        XCTAssertEqual(ReadingScript.estimate(story, pace: 150), Double(words) / 150 * 60, accuracy: 0.5)
        XCTAssertEqual(ReadingScript.estimate(story + " ⟦long pause⟧", pace: 150), Double(words) / 150 * 60 + 1.6, accuracy: 0.5)
        XCTAssertEqual(ReadingScript(parts: [], pace: 150).duration, 0)
    }

    func testBookmarkFindsItsPlace() {
        let s = ReadingScript(parts: [.init(text: story)], pace: 150)
        let r = s.passage(at: 40, in: story, expected: 40)
        XCTAssertEqual(story.slice(r.range), r.quote)
        XCTAssertEqual(TextScan.words(story)[40].range.lowerBound, r.range.lowerBound)
        XCTAssertEqual(s.passage(at: 40, in: "Two words", expected: 40).range, 4..<4)
        XCTAssertEqual(s.passage(at: s.wordCount - 1, in: "", expected: 0).range, 0..<0)
    }

    func testClock() {
        var c = ReadingClock(script: ReadingScript(parts: [.init(text: story)], pace: 150))
        c.start(countdown: 3)
        c.tick(1); XCTAssertEqual(c.phase, .countdown(2)); XCTAssertEqual(c.word, 0)
        c.tick(2.5); XCTAssertEqual(c.phase, .running)
        c.tick(5); XCTAssertGreaterThan(c.word, 5)
        c.pause(); let w = c.word; c.tick(9); XCTAssertEqual(c.word, w)
        c.nextParagraph(); XCTAssertEqual(c.script.paragraph(ofWord: c.word), 1)
        c.previousParagraph(); XCTAssertEqual(c.word, 0)
        c.speed = 2; c.resume()
        let left = c.remaining
        XCTAssertEqual(left, c.script.duration / 2, accuracy: 0.01)
        c.tick(left + 0.1); XCTAssertEqual(c.phase, .finished)
        XCTAssertEqual(c.progress, 1, accuracy: 0.001)
        c.start(countdown: 0); XCTAssertEqual(c.word, 0)
        var empty = ReadingClock(script: ReadingScript(parts: [], pace: 150))
        empty.start(countdown: 3); empty.nextParagraph(); empty.previousParagraph(); empty.tick(1)
        XCTAssertEqual(empty.phase, .ready)
    }

    /// Speaks a script word by word and returns the largest distance between where the speaker is and where the follower thinks they are.
    private func simulate(_ spoken: [(word: String, at: Int)], script: ReadingScript, settle: Int = 6) -> (worst: Int, final: Int) {
        var f = VoiceFollower(script: script), said: [String] = [], worst = 0
        for (i, s) in spoken.enumerated() {
            said.append(s.word)
            f.hear(said.joined(separator: " "))
            if i > settle, ProcessInfo.processInfo.environment["TRACE"] != nil { print("TRACE", s.word, s.at, f.position) }
            if i > settle { worst = max(worst, abs(f.position - s.at)) }
        }
        return (worst, f.position)
    }

    func testFollowsCleanReading() {
        let s = ReadingScript(parts: [.init(text: story)], pace: 150)
        let r = simulate(s.keys.enumerated().map { ($1, $0) }, script: s)
        XCTAssertLessThanOrEqual(r.worst, 3)
        XCTAssertEqual(r.final, s.wordCount - 1)
    }

    func testFollowsMisheardWordsFillersAndRepeats() {
        let s = ReadingScript(parts: [.init(text: story)], pace: 150)
        var spoken: [(String, Int)] = []
        for (i, k) in s.keys.enumerated() {
            if i % 9 == 4 { spoken.append(("banana", i)) }          // wrong word
            else if i % 13 == 7 { continue }                        // missed word
            else { spoken.append((k, i)) }
            if i % 17 == 3 { spoken.append(("um", i)) }             // filler
            if i == 30 { for j in 24...30 { spoken.append((s.keys[j], j)) } } // starts the phrase again
        }
        let r = simulate(spoken, script: s)
        XCTAssertLessThanOrEqual(r.worst, 9)
        XCTAssertGreaterThanOrEqual(r.final, s.wordCount - 3)
    }

    func testRecoversAfterSkippingASentence() {
        let s = ReadingScript(parts: [.init(text: story)], pace: 150)
        var spoken: [(String, Int)] = (0..<20).map { (s.keys[$0], $0) }
        let jump = s.paragraphs[3].firstWord
        spoken += (jump..<s.wordCount).map { (s.keys[$0], $0) }
        XCTAssertEqual(simulate(spoken, script: s).final, s.wordCount - 1)
    }

    func testIgnoresUnrelatedTalk() {
        let s = ReadingScript(parts: [.init(text: story)], pace: 150)
        var f = VoiceFollower(script: s, start: 40)
        var said = ""
        for w in "sorry could you please close that door my sister is calling me about dinner tomorrow evening okay thanks very much".split(separator: " ") {
            said += " " + w; f.hear(said)
        }
        XCTAssertLessThanOrEqual(abs(f.position - 40), 6)
    }

    func testNarrationFindings() {
        let long = "When the lights went out across the valley she counted every window in the village and tried to remember which of them had belonged to someone she loved before the war came and emptied the houses"
        let f = NarrationCheck.check(long, pace: 150)
        XCTAssertTrue(f.contains { $0.category == .breath })
        XCTAssertTrue(f.contains { $0.category == .punctuation && $0.replacement == "." })
        XCTAssertTrue(NarrationCheck.check("Six slick swans swam past.", pace: 150).contains { $0.category == .pronunciation })
        let split = NarrationCheck.splitParagraphs(String(repeating: "The night was long and the road was longer still. ", count: 20))
        XCTAssertGreaterThan(TextScan.paragraphs(split).count, 1)
        XCTAssertEqual(TextScan.words(split).count, 200)
    }
}
