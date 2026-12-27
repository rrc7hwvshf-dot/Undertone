import Foundation

/// Every range in the core is a UTF-16 offset range, because that is what UIKit's text system uses.
public typealias TextRange = Range<Int>

public struct WordToken: Equatable, Sendable {
    public let text: String
    public let range: TextRange
    /// Lowercased, apostrophes unified, punctuation removed. Used for matching.
    public var normalized: String { WordToken.normalize(text) }

    public static func normalize(_ s: String) -> String {
        var out = ""
        for scalar in s.lowercased().unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}

public struct TextStats: Equatable, Codable, Sendable {
    public var words = 0
    public var characters = 0
    public var charactersNoSpaces = 0
    public var paragraphs = 0
    public var sentences = 0

    public init() {}

    public static func + (a: TextStats, b: TextStats) -> TextStats {
        var r = a
        r.words += b.words; r.characters += b.characters
        r.charactersNoSpaces += b.charactersNoSpaces
        r.paragraphs += b.paragraphs; r.sentences += b.sentences
        return r
    }

    public func readingMinutes(wordsPerMinute: Double) -> Double {
        wordsPerMinute > 0 ? Double(words) / wordsPerMinute : 0
    }
}

public extension String {
    var utf16Count: Int { utf16.count }

    /// Substring by UTF-16 offsets. Out-of-bounds offsets are clamped, never trapped.
    func slice(_ range: TextRange) -> String {
        let ns = self as NSString
        let lower = min(max(0, range.lowerBound), ns.length)
        let upper = min(max(lower, range.upperBound), ns.length)
        return ns.substring(with: NSRange(location: lower, length: upper - lower))
    }

    func replacing(_ range: TextRange, with replacement: String) -> String {
        let ns = self as NSString
        let lower = min(max(0, range.lowerBound), ns.length)
        let upper = min(max(lower, range.upperBound), ns.length)
        return ns.replacingCharacters(in: NSRange(location: lower, length: upper - lower), with: replacement)
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

public extension NSRange {
    var textRange: TextRange { location..<(location + length) }
}

public enum TextScan {
    private static let letters = CharacterSet.alphanumerics

    @inline(__always)
    private static func isWordScalar(_ s: Unicode.Scalar) -> Bool {
        if s.isASCII {
            return (s.value >= 97 && s.value <= 122) || (s.value >= 65 && s.value <= 90) || (s.value >= 48 && s.value <= 57)
        }
        return letters.contains(s)
    }

    @inline(__always)
    private static func isJoiner(_ s: Unicode.Scalar) -> Bool {
        s == "'" || s == "\u{2019}" || s == "-"
    }

    /// Words including inner apostrophes and hyphens ("don't", "well-worn").
    public static func words(_ text: String) -> [WordToken] {
        var out: [WordToken] = []
        var current = String.UnicodeScalarView()
        var start = 0, offset = 0
        var pending: Unicode.Scalar?
        var pendingLength = 0

        func flush(_ end: Int) {
            if !current.isEmpty {
                out.append(WordToken(text: String(current), range: start..<end))
                current = String.UnicodeScalarView()
            }
            pending = nil
        }

        for s in text.unicodeScalars {
            let len = s.value > 0xFFFF ? 2 : 1
            if isWordScalar(s) {
                if current.isEmpty { start = offset }
                if let p = pending { current.append(p); pending = nil }
                current.append(s)
            } else if isJoiner(s), !current.isEmpty, pending == nil {
                pending = s
                pendingLength = len
            } else {
                flush(offset - (pending == nil ? 0 : pendingLength))
            }
            offset += len
        }
        flush(offset - (pending == nil ? 0 : pendingLength))
        return out
    }

    /// Paragraph ranges, excluding the newline and skipping blank lines.
    public static func paragraphs(_ text: String) -> [TextRange] {
        var out: [TextRange] = []
        var start = 0, offset = 0, hasContent = false
        for u in text.utf16 {
            if u == 10 || u == 13 || u == 0x2029 {
                if hasContent { out.append(start..<offset) }
                start = offset + 1
                hasContent = false
            } else if u != 32 && u != 9 && u != 0xA0 {
                hasContent = true
            }
            offset += 1
        }
        if hasContent { out.append(start..<offset) }
        return out
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "sr", "jr", "prof", "vs", "etc", "e.g", "i.e", "no", "mt", "capt", "lt", "col", "gen", "sgt",
    ]
    private static let closers: Set<UInt16> = Set("\"')]\u{201D}\u{2019}".utf16)

    /// Sentence ranges. Handles abbreviations, initials, ellipses and closing quotes.
    public static func sentences(_ text: String) -> [TextRange] {
        let u = Array(text.utf16)
        var out: [TextRange] = []

        func space(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 0xA0 }

        for p in paragraphs(text) {
            var start = p.lowerBound
            while start < p.upperBound, space(u[start]) { start += 1 }
            var i = start
            while i < p.upperBound {
                let c = u[i]
                guard c == 46 || c == 33 || c == 63 || c == 0x2026 else { i += 1; continue }
                let markStart = i
                while i < p.upperBound, u[i] == 46 || u[i] == 33 || u[i] == 63 || u[i] == 0x2026 { i += 1 }
                let single = i - markStart == 1 && c == 46
                let ellipsis = c == 0x2026 || (c == 46 && i - markStart >= 2)
                while i < p.upperBound, closers.contains(u[i]) { i += 1 }
                guard i >= p.upperBound || space(u[i]) else { continue }

                var next = i
                while next < p.upperBound, space(u[next]) { next += 1 }
                var probe = next
                while probe < p.upperBound, closers.contains(u[probe]) || u[probe] == 0x201C || u[probe] == 0x2018 { probe += 1 }
                let nextIsLower: Bool = {
                    guard probe < p.upperBound, let s = Unicode.Scalar(u[probe]) else { return false }
                    return CharacterSet.lowercaseLetters.contains(s)
                }()

                if single {
                    var w = markStart
                    while w > start, !space(u[w - 1]), u[w - 1] != 0x201C, u[w - 1] != 34 { w -= 1 }
                    let word = String(decoding: u[w..<markStart], as: UTF16.self)
                    let isInitial = word.count == 1 && word != "I" && word.first!.isUppercase
                    if next < p.upperBound, abbreviations.contains(word.lowercased()) || isInitial { continue }
                }
                if nextIsLower, ellipsis || single || i - markStart > 1 { continue }
                out.append(start..<i)
                start = next
                i = next
            }
            var end = p.upperBound
            while end > start, space(u[end - 1]) { end -= 1 }
            if end > start { out.append(start..<end) }
        }
        return out
    }

    public static func stats(_ text: String) -> TextStats {
        var s = TextStats()
        s.words = words(text).count
        s.characters = text.count
        s.charactersNoSpaces = text.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 }
        s.paragraphs = paragraphs(text).count
        s.sentences = sentences(text).count
        return s
    }

    /// A rough English syllable count. Good enough to weight speaking time.
    public static func syllables(_ word: String) -> Int {
        let w = Array(WordToken.normalize(word))
        guard !w.isEmpty else { return 0 }
        if w.allSatisfy(\.isNumber) { return max(1, w.count) }
        let vowels: Set<Character> = ["a", "e", "i", "o", "u", "y"]
        var count = 0, previous = false
        for c in w {
            let v = vowels.contains(c)
            if v && !previous { count += 1 }
            previous = v
        }
        if count > 1, w.last == "e", !(w.count > 2 && w[w.count - 2] == "l" && !vowels.contains(w[w.count - 3])) { count -= 1 }
        if count > 1, w.count > 3, w.suffix(2) == ["e", "d"], w[w.count - 3] != "t", w[w.count - 3] != "d" { count -= 1 }
        return max(1, count)
    }

    public static let stopWords: Set<String> = Set("""
    a an the and or but nor so yet if then than that this these those there here is am are was were be been being have has had \
    do does did will would shall should can could may might must i me my mine we us our ours you your yours he him his she her \
    hers it its they them their theirs what which who whom whose when where why how not no yes to of in on at by for with from \
    into onto over under up down out off about as just like all any some one two very too also only even still back again now \
    im ive id ill youre youve youd youll hes shes its were theyre theyve dont didnt doesnt wasnt werent isnt arent cant couldnt \
    wouldnt shouldnt wont havent hasnt hadnt thats theres said
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
}
