import Foundation

/// A performance marker for narration. Markers are written as ⟦name⟧, a pair of characters nobody types
/// by accident, so they can always be told apart from the story and removed from clean text.
public struct Marker: Codable, Identifiable, Equatable, Sendable {
    public enum Effect: String, Codable, CaseIterable, Sendable {
        case pause, emphasis, slow, tone
    }
    public var id: String
    public var name: String
    public var symbol: String
    public var effect: Effect
    /// Silence added, for pauses.
    public var seconds: Double

    public init(id: String, name: String, symbol: String, effect: Effect, seconds: Double = 0) {
        self.id = id; self.name = name; self.symbol = symbol; self.effect = effect; self.seconds = seconds
    }

    public static let defaults: [Marker] = [
        .init(id: "pause", name: "Short pause", symbol: "·", effect: .pause, seconds: 0.6),
        .init(id: "long pause", name: "Long pause", symbol: "· · ·", effect: .pause, seconds: 1.6),
        .init(id: "breath", name: "Take a breath", symbol: "\u{2193}", effect: .pause, seconds: 0.9),
        .init(id: "emphasis", name: "Emphasise phrase", symbol: "", effect: .emphasis),
        .init(id: "slow", name: "Slow down", symbol: "", effect: .slow),
        .init(id: "tone", name: "Change tone", symbol: "\u{21BB}", effect: .tone, seconds: 0.3),
    ]

    public var opening: String { "\u{27E6}\(id)\u{27E7}" }
    public var closing: String { "\u{27E6}/\(id)\u{27E7}" }
    /// Emphasis and slow markers wrap a phrase; the others are a single point.
    public var wraps: Bool { effect == .emphasis || effect == .slow }
}

public enum Markers {
    private static let pattern = try! NSRegularExpression(pattern: "\u{27E6}([^\u{27E7}\n]*)\u{27E7}")

    public static func ranges(in text: String) -> [(range: TextRange, name: String)] {
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ($0.range.textRange, ns.substring(with: $0.range(at: 1)))
        }
    }

    /// Clean text: every marker removed, including ones whose definition was since deleted, with spacing tidied.
    public static func strip(_ text: String) -> String {
        guard text.contains("\u{27E6}") || text.contains("\u{27E7}") else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for (r, _) in ranges(in: text) {
            out += ns.substring(with: NSRange(location: last, length: r.lowerBound - last))
            last = r.upperBound
            // "word ⟦pause⟧ word" must not become two spaces.
            let next = last < ns.length ? ns.substring(with: NSRange(location: last, length: 1)) : "\n"
            if (out.isEmpty || out.last == " " || out.last == "\n"), next == " " { last += 1 }
            else if out.last == " ", ".,;:!?\n".contains(next) { out.removeLast() }
        }
        out += ns.substring(from: last)
        return out.replacingOccurrences(of: "\u{27E6}", with: "").replacingOccurrences(of: "\u{27E7}", with: "")
    }

    /// Inserts a marker at a selection. A wrapping marker needs a selection; a point marker goes after it.
    public static func insert(_ m: Marker, in text: String, at selection: TextRange) -> (text: String, cursor: Int) {
        if m.wraps {
            guard !selection.isEmpty else { return (text, selection.lowerBound) }
            let new = m.opening + text.slice(selection) + m.closing
            return (text.replacing(selection, with: new), selection.lowerBound + new.utf16Count)
        }
        let at = selection.upperBound
        let before = at > 0 ? text.slice((at - 1)..<at) : ""
        let lead = before.isEmpty || before == " " || before == "\n" ? "" : " "
        let new = lead + m.opening
        return (text.replacing(at..<at, with: new), at + new.utf16Count)
    }
}
