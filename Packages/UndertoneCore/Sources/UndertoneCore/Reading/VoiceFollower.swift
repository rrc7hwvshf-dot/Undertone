import Foundation

/// Finds where a speaker is in a script, from recognised words that may be wrong, repeated or missing.
///
/// Each update aligns the last few heard words against a window of the script around the current position.
/// Common words count less than rare ones. When nothing near fits for a while, it looks further afield,
/// asking for stronger evidence, which is how it recovers after a skipped passage.
public struct VoiceFollower: Sendable {
    public private(set) var position: Int
    /// 0 is cautious, 1 is eager.
    public var sensitivity: Double
    private let keys: [String]
    private var missed = 0
    private var lastTail: [String] = []

    public init(script: ReadingScript, start: Int = 0, sensitivity: Double = 0.5) {
        keys = script.keys
        position = start
        self.sensitivity = sensitivity
    }

    public mutating func jump(to word: Int) {
        position = min(max(0, word), max(0, keys.count - 1))
        missed = 0
        lastTail = []
    }

    /// Call with everything recognised so far; only the tail is used. Returns the new position if it moved.
    @discardableResult
    public mutating func hear(_ transcript: String) -> Int? {
        let tail = transcript.split(whereSeparator: { $0.isWhitespace }).suffix(12)
            .map { WordToken.normalize(String($0)) }.filter { !$0.isEmpty }.suffix(8)
        return hear(Array(tail))
    }

    @discardableResult
    public mutating func hear(_ tail: [String]) -> Int? {
        guard !tail.isEmpty, !keys.isEmpty, tail != lastTail else { return nil }
        lastTail = tail
        let need = 2.1 - 1.2 * min(1, max(0, sensitivity)) // evidence needed nearby
        if let hit = align(tail, from: position - 10, to: position + 26, expecting: position + 1, distanceCost: 0.035),
           hit.score >= (hit.end < position ? need + 1.6 : need), plausible(hit, tail) {
            missed = 0
            guard hit.end != position else { return nil }
            position = hit.end
            return position
        }
        missed += 1
        if missed >= 5, tail.count >= 5,
           let hit = align(tail, from: position - 80, to: position + 500, expecting: position, distanceCost: 0.002),
           hit.matched >= 5, hit.score >= 4.0 {
            missed = 0
            position = hit.end
            return position
        }
        return nil
    }

    /// A leap forward must rest on a distinctive word. "By the" could be anywhere.
    private func plausible(_ hit: Hit, _ tail: [String]) -> Bool {
        if hit.end <= position + 3 { return true }
        let last = keys[hit.end]
        return !TextScan.stopWords.contains(last) && last.count > 2 && (hit.end <= position + 6 || hit.matched >= 3)
    }

    private struct Hit { var end: Int; var score: Double; var matched: Int }

    private func align(_ heard: [String], from: Int, to: Int, expecting: Int, distanceCost: Double) -> Hit? {
        let lo = max(0, from), hi = min(keys.count, to)
        guard hi > lo else { return nil }
        let n = hi - lo
        var score = [Double](repeating: 0, count: n + 1), count = [Int](repeating: 0, count: n + 1)
        for h in heard {
            let weight = TextScan.stopWords.contains(h) || h.count <= 2 ? 0.45 : 1.0
            var diagScore = score[0], diagCount = count[0]
            score[0] = max(0, score[0] - 0.4); count[0] = 0
            for j in 1...n {
                let similarity = Self.similarity(h, keys[lo + j - 1])
                let up = score[j] - 0.45, left = score[j - 1] - 0.45
                let through = diagScore + (similarity > 0 ? similarity * weight : -0.6)
                let through2 = diagCount + (similarity > 0 ? 1 : 0)
                diagScore = score[j]; diagCount = count[j]
                if similarity > 0, through >= max(up, left, 0) { score[j] = through; count[j] = through2 }
                else if through > max(up, left, 0) { score[j] = through; count[j] = through2 }
                else if up >= left, up > 0 { /* heard a word that isn't in the script */ score[j] = up }
                else if left > 0 { score[j] = left; count[j] = count[j - 1] }
                else { score[j] = 0; count[j] = 0 }
            }
        }
        var best: Hit?
        for j in 1...n where count[j] > 0 {
            let end = lo + j - 1
            let s = score[j] - distanceCost * Double(abs(end - expecting))
            // A position only counts if its own word was heard, or nearly.
            guard heard.suffix(2).contains(where: { Self.similarity($0, keys[end]) > 0 }) else { continue }
            if s > (best?.score ?? 0) { best = Hit(end: end, score: s, matched: count[j]) }
        }
        return best
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let n = min(a.count, b.count), m = max(a.count, b.count)
        guard n >= 4, m - n <= 2 else { return 0 }
        let d = Diff.editDistance(a, b)
        return d == 1 ? 0.8 : (d == 2 && n >= 7 ? 0.6 : 0)
    }
}
