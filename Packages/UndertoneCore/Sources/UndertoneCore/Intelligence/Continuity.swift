import Foundation

public struct ContinuityIssue: Identifiable, Equatable, Sendable {
    public enum Certainty: String, Sendable { case likely, possible }
    public var id: String { "\(section?.uuidString ?? "")-\(range?.lowerBound ?? 0)-\(StableHash.of(message))" }
    public let section: UUID?
    public let range: TextRange?
    public let quote: String
    public let message: String
    public let certainty: Certainty
    public init(section: UUID?, range: TextRange?, quote: String, message: String, certainty: Certainty) {
        self.section = section; self.range = range; self.quote = quote; self.message = message; self.certainty = certainty
    }
}

/// Continuity checks that need no AI: spelling of names, and descriptions that disagree with each other
/// or with the planning notes. It only reports what it can quote.
public enum ContinuityCheck {
    private static let colours = ["blue", "green", "brown", "grey", "gray", "hazel", "black", "amber", "red", "blond", "blonde", "auburn", "silver", "white", "golden", "dark", "violet"]
    private static let commonCapitals: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december", "god", "christmas", "english"]

    public static func check(sections: [(id: UUID, title: String, text: String)], bible: [BibleEntry]) -> [ContinuityIssue] {
        names(sections, bible) + traits(sections, bible)
    }

    /// Capitalised words that appear mid-sentence, with where they first occur.
    public static func properNames(_ sections: [(id: UUID, title: String, text: String)]) -> [String: [(section: UUID, range: TextRange)]] {
        var out: [String: [(UUID, TextRange)]] = [:]
        for s in sections {
            let starts = Set(TextScan.sentences(s.text).compactMap { r in TextScan.words(s.text.slice(r)).first.map { $0.range.lowerBound + r.lowerBound } })
            let ns = s.text as NSString
            for w in TextScan.words(s.text) where !starts.contains(w.range.lowerBound) {
                var t = w.text
                for suffix in ["'s", "’s"] where t.hasSuffix(suffix) { t = String(t.dropLast(2)) }
                guard t.count >= 3, t.first!.isUppercase, t.dropFirst().allSatisfy({ $0.isLowercase }), !commonCapitals.contains(t.lowercased()), !TextScan.stopWords.contains(t.lowercased()) else { continue }
                // Words that open quoted speech are capitalised for that reason alone.
                if w.range.lowerBound > 0, let c = Unicode.Scalar(ns.character(at: w.range.lowerBound - 1)), "“\"‘'".unicodeScalars.contains(c) { continue }
                out[t, default: []].append((s.id, w.range.lowerBound..<(w.range.lowerBound + t.utf16Count)))
            }
        }
        return out
    }

    private static func names(_ sections: [(id: UUID, title: String, text: String)], _ bible: [BibleEntry]) -> [ContinuityIssue] {
        let found = properNames(sections)
        let known = Set(bible.filter { $0.kind == .character || $0.kind == .place }.flatMap { [$0.name] + $0.aliases }.flatMap { (n: String) -> [String] in n.split(separator: " ").map { String($0) } })
        var out: [ContinuityIssue] = []
        for (name, places) in found.sorted(by: { $0.key < $1.key }) where !known.contains(name) && name.count >= 4 {
            let rivals = Set(found.keys).union(known).filter { other in
                other != name && other.count >= 4 && other.first == name.first && Diff.editDistance(other.lowercased(), name.lowercased()) == 1
                    && other.lowercased() + "s" != name.lowercased() && name.lowercased() + "s" != other.lowercased()
            }
            guard let rival = rivals.max(by: { (found[$0]?.count ?? 0) < (found[$1]?.count ?? 0) }) else { continue }
            let official = known.contains(rival)
            guard official || (found[rival]?.count ?? 0) >= max(3, places.count * 3) else { continue }
            for p in places {
                out.append(.init(section: p.section, range: p.range, quote: name,
                                 message: official ? "“\(name)” here, but your notes say “\(rival)”." : "“\(name)” here, but “\(rival)” \(found[rival]!.count) times elsewhere. Same person?",
                                 certainty: official ? .likely : .possible))
            }
        }
        return out
    }

    private static func traits(_ sections: [(id: UUID, title: String, text: String)], _ bible: [BibleEntry]) -> [ContinuityIssue] {
        let colour = colours.joined(separator: "|")
        let people = bible.filter { $0.kind == .character && !$0.name.isEmpty }
        var names = Set(people.flatMap { [$0.name] + $0.aliases })
        for (n, p) in properNames(sections) where p.count >= 3 { names.insert(n) }
        var out: [ContinuityIssue] = []
        for name in names.sorted() where !name.isEmpty {
            let n = NSRegularExpression.escapedPattern(for: name)
            for feature in ["eyes", "hair"] {
                let forms = [
                    "\\b\(n)[’']s\\s+(?:\\w+\\s+){0,2}?(\(colour))\\s+(?:\\w+\\s+)?\(feature)\\b",
                    "\\b\(n)[’']s\\s+\(feature)\\s+(?:were|was|are|is)\\s+(?:\\w+\\s+)?(\(colour))\\b",
                    "\\b\(n)\\b[^.!?\n]{0,40}\\b(?:had|has|with)\\s+(?:\\w+\\s+){0,2}?(\(colour))\\s+(?:\\w+\\s+)?\(feature)\\b",
                ]
                var hits: [(section: UUID, title: String, range: TextRange, quote: String, value: String)] = []
                for s in sections {
                    let ns = s.text as NSString
                    var seen = Set<Int>()
                    for f in forms {
                        guard let re = try? NSRegularExpression(pattern: f, options: .caseInsensitive) else { continue }
                        for m in re.matches(in: s.text, range: NSRange(location: 0, length: ns.length)) where seen.insert(m.range.location).inserted {
                            hits.append((s.id, s.title, m.range.textRange, ns.substring(with: m.range), canonical(ns.substring(with: m.range(at: 1)))))
                        }
                    }
                }
                let noted = people.first { $0.name == name || $0.aliases.contains(name) }?.traits
                    .first { $0.name.lowercased().contains(feature.dropLast(feature == "eyes" ? 1 : 0)) }
                if let noted, let expected = colours.first(where: { noted.value.lowercased().contains($0) }).map(canonical) {
                    for h in hits where h.value != expected {
                        out.append(.init(section: h.section, range: h.range, quote: h.quote, message: "Your notes give \(name) \(noted.value) \(feature).", certainty: .likely))
                    }
                } else if let first = hits.first {
                    for h in hits.dropFirst() where h.value != first.value {
                        out.append(.init(section: h.section, range: h.range, quote: h.quote, message: "Earlier, in “\(first.title)”: “\(first.quote)”.", certainty: .possible))
                    }
                }
            }
        }
        return out
    }

    private static func canonical(_ c: String) -> String {
        switch c.lowercased() { case "gray": return "grey"; case "blonde", "golden": return "blond"; case let x: return x }
    }
}

/// What the person's own writing looks like, measured on the phone.
public struct StyleProfile: Codable, Equatable, Sendable {
    public var sampleWords = 0
    public var averageSentence: Double = 0
    public var shortSentenceShare: Double = 0
    public var contractionRate: Double = 0
    public var questionShare: Double = 0
    public var firstPerson: Bool = false
    public var presentTense: Bool = false
    public var favourites: [String] = []
    /// Free text the person can edit.
    public var notes: String = ""
    public init() {}

    public static func measure(_ texts: [String], notes: String = "") -> StyleProfile {
        var p = StyleProfile()
        p.notes = notes
        let text = texts.joined(separator: "\n\n")
        let words = TextScan.words(text), sentences = TextScan.sentences(text)
        guard words.count >= 50, !sentences.isEmpty else { return p }
        let counts = sentences.map { TextScan.words(text.slice($0)).count }
        p.sampleWords = words.count
        p.averageSentence = Double(words.count) / Double(sentences.count)
        p.shortSentenceShare = Double(counts.filter { $0 <= 6 }.count) / Double(counts.count)
        p.questionShare = Double(sentences.filter { text.slice($0).contains("?") }.count) / Double(counts.count)
        let keys = words.map(\.normalized)
        p.contractionRate = Double(words.filter { $0.text.contains("'") || $0.text.contains("’") }.count) / Double(words.count)
        p.firstPerson = keys.filter { ["i", "me", "my", "we"].contains($0) }.count * 40 > keys.count
        let past = keys.filter { ["was", "were", "had", "said", "went"].contains($0) }.count
        let present = keys.filter { ["is", "are", "has", "says", "am"].contains($0) }.count
        p.presentTense = present > past
        var tally: [String: Int] = [:]
        for k in keys where k.count > 4 && !TextScan.stopWords.contains(k) { tally[k, default: 0] += 1 }
        p.favourites = tally.filter { $0.value >= 3 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(8).map(\.key)
        return p
    }

    /// One compact line for a prompt.
    public var promptLine: String {
        var parts: [String] = []
        if sampleWords > 0 {
            parts.append("sentences average \(Int(averageSentence.rounded())) words")
            if shortSentenceShare > 0.3 { parts.append("often very short sentences") }
            parts.append(contractionRate > 0.015 ? "uses contractions" : "rarely uses contractions")
            parts.append(firstPerson ? "first person" : "third person")
            parts.append(presentTense ? "present tense" : "past tense")
        }
        if !notes.trimmed.isEmpty { parts.append(notes.trimmed) }
        return parts.joined(separator: "; ")
    }
}
