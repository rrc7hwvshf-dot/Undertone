import Foundation

/// One reviewable difference between an original and a revised text.
public struct Change: Identifiable, Equatable, Sendable {
    public enum Nature: String, Codable, Sendable { case correction, creative }
    public let id: Int
    /// Range in the original text.
    public let range: TextRange
    public let old: String
    public let new: String
    public var nature: Nature
    public var reason: String

    public init(id: Int, range: TextRange, old: String, new: String, nature: Nature, reason: String) {
        self.id = id; self.range = range; self.old = old; self.new = new
        self.nature = nature; self.reason = reason
    }
}

/// An original, a revision, and the individual changes between them.
/// Nothing here mutates the original: `applying` returns a new string.
public struct ChangeSet: Equatable, Sendable {
    public let original: String
    public var changes: [Change]

    public init(original: String, changes: [Change]) {
        self.original = original
        self.changes = changes.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    public init(original: String, revised: String, defaultNature: Change.Nature = .creative, reason: String = "") {
        self.original = original
        self.changes = Diff.hunks(from: original, to: revised).enumerated().map { i, h in
            let nature = Diff.looksLikeCorrection(h.old, h.new) ? .correction : defaultNature
            return Change(id: i, range: h.range, old: h.old, new: h.new, nature: nature,
                          reason: Diff.describe(h.old, h.new, nature: nature, fallback: reason))
        }
    }

    public var revised: String { applying(Set(changes.map(\.id))) }

    public func applying(_ accepted: Set<Int>) -> String {
        var out = original
        for c in changes.reversed() where accepted.contains(c.id) {
            out = out.replacing(c.range, with: c.new)
        }
        return out
    }
}

public enum Diff {
    public struct Hunk: Equatable, Sendable {
        public let range: TextRange
        public let old: String
        public let new: String
    }

    struct Token: Hashable {
        let text: String
        let isSpace: Bool
        let isWord: Bool
    }

    static func tokenize(_ s: String) -> [Token] {
        var out: [Token] = []
        var buffer = ""
        var mode = 0 // 0 none, 1 word, 2 space
        func flush() {
            if !buffer.isEmpty { out.append(Token(text: buffer, isSpace: mode == 2, isWord: mode == 1)); buffer = "" }
        }
        for c in s {
            let m = (c.isLetter || c.isNumber || c == "'" || c == "\u{2019}") ? 1 : (c.isWhitespace && !c.isNewline ? 2 : 0)
            if m == 0 {
                flush(); mode = 0
                out.append(Token(text: String(c), isSpace: c.isNewline, isWord: false))
            } else {
                if m != mode { flush(); mode = m }
                buffer.append(c)
            }
        }
        flush()
        return out
    }

    /// Readable hunks: word-level differences, joined when only a word or two separates them.
    public static func hunks(from old: String, to new: String) -> [Hunk] {
        if old == new { return [] }
        let a = tokenize(old), b = tokenize(new)
        // Trim the common prefix and suffix so long texts with small edits stay fast.
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let ma = Array(a[prefix..<(a.count - suffix)]), mb = Array(b[prefix..<(b.count - suffix)])

        var removed = [Bool](repeating: false, count: ma.count)
        var inserted = [Bool](repeating: false, count: mb.count)
        for change in mb.difference(from: ma) {
            switch change {
            case .remove(let o, _, _): removed[o] = true
            case .insert(let o, _, _): inserted[o] = true
            }
        }

        // Walk both sides, collecting raw hunks as token index ranges.
        var raw: [(a: Range<Int>, b: Range<Int>)] = []
        var i = 0, j = 0
        while i < ma.count || j < mb.count {
            if (i < ma.count && removed[i]) || (j < mb.count && inserted[j]) {
                let si = i, sj = j
                while i < ma.count, removed[i] { i += 1 }
                while j < mb.count, inserted[j] { j += 1 }
                raw.append((si..<i, sj..<j))
            } else { i += 1; j += 1 }
        }
        // Join hunks separated by at most two words, but never across a paragraph break.
        var joined: [(a: Range<Int>, b: Range<Int>)] = []
        for h in raw {
            if let last = joined.last {
                let gap = ma[last.a.upperBound..<h.a.lowerBound]
                let wordGap = gap.filter(\.isWord).count
                let breaks = gap.contains { $0.text == "\n" || $0.text == "." || $0.text == "!" || $0.text == "?" }
                if wordGap <= 2, !breaks {
                    joined[joined.count - 1] = (last.a.lowerBound..<h.a.upperBound, last.b.lowerBound..<h.b.upperBound)
                    continue
                }
            }
            joined.append(h)
        }

        var offsets = [0]
        offsets.reserveCapacity(a.count + 1)
        for t in a { offsets.append(offsets.last! + t.text.utf16Count) }
        return joined.map { h in
            let lower = offsets[prefix + h.a.lowerBound], upper = offsets[prefix + h.a.upperBound]
            return Hunk(range: lower..<upper,
                        old: ma[h.a].map(\.text).joined(),
                        new: mb[h.b].map(\.text).joined())
        }
    }

    /// True when the change only touches spelling, case, spacing or punctuation.
    public static func looksLikeCorrection(_ old: String, _ new: String) -> Bool {
        let a = TextScan.words(old).map(\.normalized), b = TextScan.words(new).map(\.normalized)
        if a == b { return true }
        guard a.count == b.count, !a.isEmpty else { return false }
        // Same number of words and every changed word is a near miss: a typo, not a rewrite.
        return zip(a, b).allSatisfy { x, y in
            x == y || (min(x.count, y.count) >= 3 && editDistance(x, y) <= (max(x.count, y.count) > 6 ? 2 : 1))
        }
    }

    static func describe(_ old: String, _ new: String, nature: Change.Nature, fallback: String) -> String {
        let a = TextScan.words(old), b = TextScan.words(new)
        if a.map(\.normalized) == b.map(\.normalized) {
            if a.map(\.text) != b.map(\.text) { return "Capitalisation or apostrophe" }
            return "Punctuation or spacing"
        }
        if nature == .correction { return "Spelling or word form" }
        let what: String
        if b.isEmpty { what = "Cut" }
        else if a.isEmpty { what = "Added wording" }
        else if b.count * 3 < a.count * 2 { what = "Tightened from \(a.count) to \(b.count) words" }
        else if a.count * 3 < b.count * 2 { what = "Expanded from \(a.count) to \(b.count) words" }
        else { what = "Reworded" }
        return fallback.isEmpty ? what : "\(what). \(fallback)"
    }

    public static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var prev = row[0]
            row[0] = i
            for j in 1...y.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (x[i - 1] == y[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[y.count]
    }
}
