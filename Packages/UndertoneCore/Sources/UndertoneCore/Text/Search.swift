import Foundation

public struct SearchOptions: Equatable, Codable, Sendable {
    public var matchCase = false
    public var wholeWords = false
    public init(matchCase: Bool = false, wholeWords: Bool = false) {
        self.matchCase = matchCase; self.wholeWords = wholeWords
    }
}

public struct SearchHit: Identifiable, Equatable, Sendable {
    public var id: String { "\(sectionID.uuidString)-\(range.lowerBound)" }
    public let sectionID: UUID
    public let range: TextRange
    public let before: String
    public let match: String
    public let after: String
}

public enum Search {
    public static func ranges(of query: String, in text: String, options: SearchOptions = .init()) -> [TextRange] {
        guard !query.isEmpty else { return [] }
        let ns = text as NSString
        var compare: NSString.CompareOptions = [.literal]
        if !options.matchCase { compare = [.caseInsensitive] }
        var out: [TextRange] = []
        var from = 0
        while from < ns.length {
            let r = ns.range(of: query, options: compare, range: NSRange(location: from, length: ns.length - from))
            if r.location == NSNotFound || r.length == 0 { break }
            if !options.wholeWords || isWhole(r, in: ns) { out.append(r.textRange) }
            from = r.location + r.length
        }
        return out
    }

    private static func isWhole(_ r: NSRange, in ns: NSString) -> Bool {
        func wordy(_ i: Int) -> Bool {
            guard i >= 0, i < ns.length, let s = Unicode.Scalar(ns.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(s)
        }
        return !wordy(r.location - 1) && !wordy(r.location + r.length)
    }

    public static func hits(_ query: String, in text: String, sectionID: UUID, options: SearchOptions = .init(), context: Int = 36) -> [SearchHit] {
        ranges(of: query, in: text, options: options).map { r in
            SearchHit(sectionID: sectionID, range: r,
                      before: text.slice(max(0, r.lowerBound - context)..<r.lowerBound).replacingOccurrences(of: "\n", with: " "),
                      match: text.slice(r),
                      after: text.slice(r.upperBound..<(r.upperBound + context)).replacingOccurrences(of: "\n", with: " "))
        }
    }

    public static func replaceAll(_ query: String, with replacement: String, in text: String, options: SearchOptions = .init()) -> (text: String, count: Int) {
        replace(ranges(of: query, in: text, options: options), with: replacement, in: text)
    }

    /// Replaces only the given ranges, so a person can untick individual matches.
    public static func replace(_ ranges: [TextRange], with replacement: String, in text: String) -> (text: String, count: Int) {
        guard !ranges.isEmpty else { return (text, 0) }
        let ns = text as NSString
        var out = "", last = 0
        for r in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where r.lowerBound >= last && r.upperBound <= ns.length {
            out += ns.substring(with: NSRange(location: last, length: r.lowerBound - last)) + replacement
            last = r.upperBound
        }
        out += ns.substring(from: last)
        return (out, ranges.count)
    }
}
