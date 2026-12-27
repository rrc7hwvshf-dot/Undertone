import Foundation

/// Something worth looking at in a passage, found on the phone without any AI model.
public struct Finding: Identifiable, Equatable, Sendable {
    public enum Category: String, CaseIterable, Sendable {
        case spelling, grammar, punctuation, stiff, repetition, pacing, flow, breath, pronunciation, continuity
    }
    public let id: String
    public let range: TextRange
    public let category: Category
    public let nature: Change.Nature
    public let message: String
    public let replacement: String?

    public init(_ range: TextRange, _ category: Category, _ nature: Change.Nature, _ message: String, replacement: String? = nil) {
        id = "\(category.rawValue)-\(range.lowerBound)-\(range.upperBound)-\(StableHash.of(message))"
        self.range = range; self.category = category; self.nature = nature
        self.message = message; self.replacement = replacement
    }
}

public extension ChangeSet {
    /// Findings that come with a replacement, as reviewable changes. Overlaps keep the first.
    init(original: String, findings: [Finding]) {
        var out: [Change] = [], last = -1
        for f in findings.sorted(by: { ($0.range.lowerBound, $1.range.upperBound) < ($1.range.lowerBound, $0.range.upperBound) }) {
            guard let new = f.replacement, f.range.lowerBound >= last else { continue }
            out.append(Change(id: out.count, range: f.range, old: original.slice(f.range), new: new, nature: f.nature, reason: f.message))
            last = max(f.range.upperBound, f.range.lowerBound + 1)
        }
        self.init(original: original, changes: out)
    }
}

private struct Rule {
    let regex: NSRegularExpression
    let template: String?
    let message: String
    let category: Finding.Category
    let nature: Change.Nature
    init(_ pattern: String, _ template: String?, _ message: String, _ category: Finding.Category = .grammar, _ nature: Change.Nature = .correction, caseSensitive: Bool = false) {
        regex = try! NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
        self.template = template; self.message = message; self.category = category; self.nature = nature
    }
    func run(_ text: String) -> [Finding] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            var new: String?
            if let template {
                new = regex.replacementString(for: m, in: text, offset: 0, template: template)
                let old = ns.substring(with: m.range)
                if let a = old.first, a.isUppercase, let r = new, let b = r.first { new = b.uppercased() + r.dropFirst() }
                if new == old { return nil }
            }
            return Finding(m.range.textRange, category, nature, message, replacement: new)
        }
    }
}

/// Rules that hold in ordinary English prose. Deliberately short: a false alarm costs more trust than a miss.
public enum GrammarCheck {
    private static let rules: [Rule] = [
        Rule("\\b(the|a|an|and|of|to|in|is|it|was|for|on|with|he|she|they|we|you|my|his|her|at|but|as|be|this|or|from) \\1\\b", "$1", "The same word twice in a row"),
        Rule("\\b(could|should|would|might|must) of\\b", "$1 have", "“Of” should be “have” here"),
        Rule("\\balot\\b", "a lot", "“A lot” is two words"),
        Rule("\\byour (welcome|right that|going to|not going)\\b", "you’re $1", "“You’re” means “you are”"),
        Rule("\\bits (a|the|not|been|going|because|just|like) ", "it’s $1 ", "“It’s” means “it is” or “it has”"),
        Rule("\\b(there|their) (is|are|was|were) ", nil, "", .grammar),
        Rule("\\btheir (is|are|was|were)\\b", "there $1", "“There” is the word for existence"),
        Rule("\\b(he|she|it) don[’']t\\b", "$1 doesn’t", "Verb doesn’t match its subject"),
        Rule("\\b(they|we|you) was\\b", "$1 were", "Verb doesn’t match its subject"),
        Rule("\\bmore (better|easier|faster|bigger|smaller|older|younger|louder|quieter|darker|brighter)\\b", "$1", "“More” isn’t needed here"),
        Rule("\\b(than|then) (ever|before|usual)\\b", nil, "", .grammar),
        Rule("(?<=[\\p{L}\\d,;]) {2,}(?=\\S)", " ", "Extra space", .punctuation),
        Rule(" +([,;:!?])(?=\\s|$)", "$1", "Space before punctuation", .punctuation),
        Rule("(?<=\\p{Ll}{2})([,;!?])(?=\\p{L})", "$1 ", "Missing space after punctuation", .punctuation),
        Rule("(?<=\\p{L}),,+", ",", "Repeated comma", .punctuation),
        Rule("(?<!\\.)\\.\\.(?!\\.)", ".", "Two full stops", .punctuation),
    ].filter { !$0.message.isEmpty }
    private static let loneI = Rule("(?<![\\p{L}\\d.’'-])i(?=[ ’',])", "I", "“I” is always a capital", .grammar, .correction, caseSensitive: true)

    public static func check(_ text: String) -> [Finding] {
        var out = rules.flatMap { $0.run(text) } + loneI.run(text)
        out += articles(text)
        func capitalise(_ at: Int, _ letter: String) {
            // Another correction may already start on this word: capitalise that one instead.
            if let i = out.firstIndex(where: { $0.range.lowerBound == at && !$0.range.isEmpty && $0.replacement != nil }) {
                let f = out[i]
                out[i] = Finding(f.range, f.category, f.nature, f.message, replacement: f.replacement!.prefix(1).uppercased() + f.replacement!.dropFirst())
            } else {
                out.append(Finding(at..<(at + letter.utf16Count), .grammar, .correction, "A sentence starts with a capital", replacement: letter.uppercased()))
            }
        }
        for m in lowercaseStart.matches(in: text, range: NSRange(location: 0, length: text.utf16Count)) {
            capitalise(m.range.location, text.slice(m.range.textRange))
        }
        for r in TextScan.sentences(text) {
            let s = text.slice(r)
            let lead = s.prefix { "\"'“‘(".contains($0) }.utf16.count
            guard let first = s.dropFirst(s.prefix { "\"'“‘(".contains($0) }.count).first else { continue }
            if first.isLowercase, r.lowerBound == 0 || startsParagraph(text, r.lowerBound), !(first == "i" && s.dropFirst().first == " ") {
                let at = r.lowerBound + lead
                capitalise(at, String(first))
            }
        }
        out += unbalancedQuotes(text)
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// "It ended. then": after a full stop only, since "Why? he wondered" is fine.
    private static let lowercaseStart = try! NSRegularExpression(pattern: "(?<=\\p{Ll}{3}\\. )(?<!etc\\. )(?<!approx\\. )\\p{Ll}(?![\\p{L}]?\\.)")

    private static func startsParagraph(_ t: String, _ i: Int) -> Bool { t.slice((i - 1)..<i) == "\n" }

    private static let vowelSoundExceptions = ["hour", "honest", "honour", "honor", "heir"]
    private static let consonantSoundPrefixes = ["uni", "use", "usu", "eu", "one", "once", "ut", "ubiq", "ura"]

    private static func articles(_ text: String) -> [Finding] {
        let words = TextScan.words(text)
        var out: [Finding] = []
        for i in words.indices.dropLast() {
            let a = words[i].text.lowercased()
            guard a == "a" || a == "an", words[i + 1].range.lowerBound == words[i].range.upperBound + 1 else { continue }
            let next = words[i + 1].text
            guard let c = next.lowercased().first, c.isLetter, next.count > 2, next != next.uppercased() else { continue }
            let l = next.lowercased()
            let plainUn = l.hasPrefix("unin") || l.hasPrefix("unim") || l.hasPrefix("unid")
            var vowel = "aeiou".contains(c)
            if vowelSoundExceptions.contains(where: l.hasPrefix) { vowel = true }
            if !plainUn, consonantSoundPrefixes.contains(where: l.hasPrefix), !l.hasPrefix("utter") { vowel = false }
            let right = vowel ? "an" : "a"
            if right != a {
                let new = words[i].text.first!.isUppercase ? right.capitalized : right
                out.append(Finding(words[i].range, .grammar, .correction, "“\(right)” before “\(next)”", replacement: new))
            }
        }
        return out
    }

    private static func unbalancedQuotes(_ text: String) -> [Finding] {
        let paragraphs = TextScan.paragraphs(text)
        return paragraphs.enumerated().compactMap { i, r in
            let s = text.slice(r)
            let open = s.filter { $0 == "“" }.count, close = s.filter { $0 == "”" }.count, straight = s.filter { $0 == "\"" }.count
            // Speech that runs on into the next paragraph is left open on purpose.
            let continues = i + 1 < paragraphs.count && "“\"".contains(text.slice(paragraphs[i + 1]).first ?? " ")
            guard (open != close || straight % 2 == 1), !continues else { return nil }
            return Finding(r, .punctuation, .correction, "A quotation mark is missing in this paragraph")
        }
    }
}

/// Written-sounding phrases and their spoken equivalents.
public enum StiffPhrases {
    private static let table: [(String, String)] = [
        ("in order to", "to"), ("due to the fact that", "because"), ("despite the fact that", "although"),
        ("at this point in time", "now"), ("in the event that", "if"), ("for the purpose of", "for"),
        ("with regard to", "about"), ("with regards to", "about"), ("in regards to", "about"), ("prior to", "before"),
        ("subsequent to", "after"), ("a large number of", "many"), ("the majority of", "most"), ("is able to", "can"),
        ("was able to", "could"), ("were able to", "could"), ("has the ability to", "can"), ("in close proximity to", "near"),
        ("on a daily basis", "every day"), ("at all times", "always"), ("each and every", "every"),
        ("it is important to note that", ""), ("it should be noted that", ""), ("needless to say,", ""),
        ("utilize", "use"), ("utilized", "used"), ("commence", "begin"), ("commenced", "began"), ("purchase", "buy"),
        ("purchased", "bought"), ("endeavour to", "try to"), ("endeavor to", "try to"), ("furthermore,", "And"),
        ("moreover,", "And"), ("additionally,", "And"), ("in conclusion,", ""), ("nevertheless,", "Still,"),
        ("consequently,", "So"), ("approximately", "about"), ("sufficient", "enough"), ("numerous", "many"),
        ("a sense of", ""), ("began to", ""), ("started to", ""), ("couldn't help but", ""), ("a testament to", ""),
    ]
    private static let hints: [String: String] = [
        "a sense of": "“A sense of” often blurs the feeling. Name it, or show it.",
        "began to": "“Began to” often slows the action. Try the plain verb.",
        "started to": "“Started to” often slows the action. Try the plain verb.",
        "couldn't help but": "A familiar phrase. The action alone may be stronger.",
        "a testament to": "This phrase reads as written, not spoken.",
    ]
    private static let contractions: [(String, String)] = [
        ("do not", "don’t"), ("does not", "doesn’t"), ("did not", "didn’t"), ("cannot", "can’t"), ("could not", "couldn’t"),
        ("would not", "wouldn’t"), ("was not", "wasn’t"), ("were not", "weren’t"), ("it is", "it’s"), ("i am", "I’m"),
        ("i have been", "I’ve been"), ("i will", "I’ll"), ("they are", "they’re"), ("we are", "we’re"), ("you are", "you’re"), ("that is", "that’s"),
    ]

    public static func check(_ text: String) -> [Finding] {
        var out: [Finding] = []
        for (phrase, plain) in table {
            for r in Search.ranges(of: phrase, in: text.replacingOccurrences(of: "\u{2019}", with: "'"), options: .init(wholeWords: true)) {
                let capital = text.slice(r).first?.isUppercase ?? false
                if let hint = hints[phrase] { out.append(Finding(r, .stiff, .creative, hint)); continue }
                if plain.isEmpty {
                    // Removing an opener: take the space too, and capitalise what follows.
                    let next = text.slice(r.upperBound..<(r.upperBound + 2))
                    guard next.first == " ", let c = next.dropFirst().first else { continue }
                    out.append(Finding(r.lowerBound..<(r.upperBound + 1 + String(c).utf16.count), .stiff, .creative, "“\(phrase)” adds nothing the listener needs", replacement: capital ? c.uppercased() : String(c)))
                } else {
                    let new = capital ? plain.prefix(1).uppercased() + plain.dropFirst() : (phrase.hasSuffix(",") ? plain : plain)
                    out.append(Finding(r, .stiff, .creative, "Nobody says “\(phrase.trimmingCharacters(in: .punctuationCharacters))” aloud", replacement: new))
                }
            }
        }
        // Only suggest contractions when the writer already uses them; otherwise formality is the voice.
        let uses = TextScan.words(text).filter { ["n't", "n\u{2019}t", "'s", "\u{2019}s", "'re", "\u{2019}re"].contains(where: $0.text.lowercased().hasSuffix) }.count
        if uses >= 3 {
            for (long, short) in contractions {
                for r in Search.ranges(of: long, in: text, options: .init(wholeWords: true)) {
                    let after = text.slice(r.upperBound..<(r.upperBound + 1))
                    if after.isEmpty || !" ".contains(after) { continue } // "Yes, it is." never contracts
                    let capital = text.slice(r).first?.isUppercase ?? false
                    out.append(Finding(r, .stiff, .creative, "You usually contract this", replacement: capital ? short.prefix(1).uppercased() + short.dropFirst() : short))
                }
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

public enum PacingCheck {
    public static func check(_ text: String) -> [Finding] {
        var out: [Finding] = []
        let sentences = TextScan.sentences(text)
        let counts = sentences.map { TextScan.words(text.slice($0)).count }
        // Runs of similar length sound monotonous.
        var i = 0
        while i + 4 < counts.count {
            var j = i + 1
            while j < counts.count, abs(counts[j] - counts[i]) <= 2, counts[i] >= 6 { j += 1 }
            if j - i >= 5 {
                out.append(Finding(sentences[i].lowerBound..<sentences[j - 1].upperBound, .pacing, .creative, "\(j - i) sentences in a row of about \(counts[i]) words. Break the rhythm with a short one."))
                i = j
            } else { i += 1 }
        }
        i = 0
        while i + 3 < counts.count {
            var j = i
            while j < counts.count, counts[j] <= 5 { j += 1 }
            if j - i >= 5 {
                let r = sentences[i].lowerBound..<sentences[j - 1].upperBound
                if !text.slice(r).contains(where: { "“\"".contains($0) }) {
                    out.append(Finding(r, .pacing, .creative, "\(j - i) very short sentences in a row can feel rushed. Let one breathe."))
                }
            }
            i = max(j, i + 1)
        }
        for p in TextScan.paragraphs(text) {
            let n = TextScan.words(text.slice(p)).count
            if n > 170 { out.append(Finding(p, .pacing, .creative, "A dense paragraph of \(n) words. Consider splitting it.")) }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

public enum FlowCheck {
    private static let jumps = ["suddenly", "all of a sudden", "out of nowhere", "then suddenly"]
    private static let openers: Set<String> = ["then", "and", "so", "but", "suddenly", "after", "next"]

    public static func check(_ text: String) -> [Finding] {
        var out: [Finding] = []
        let paragraphs = TextScan.paragraphs(text)
        let firsts = paragraphs.map { TextScan.words(text.slice($0)).first?.normalized ?? "" }
        var i = 0
        while i < firsts.count {
            var j = i + 1
            while j < firsts.count, firsts[j] == firsts[i], !firsts[i].isEmpty { j += 1 }
            if j - i >= 3 {
                out.append(Finding(paragraphs[i].lowerBound..<paragraphs[j - 1].upperBound, .flow, .creative, "\(j - i) paragraphs in a row open with “\(firsts[i])”"))
            }
            i = j
        }
        let connective = firsts.filter(openers.contains).count
        if firsts.count >= 6, connective * 2 > firsts.count {
            out.append(Finding(paragraphs[0], .flow, .creative, "More than half the paragraphs open with a connecting word such as “then” or “so”. Some can start on the action itself."))
        }
        for j in jumps {
            for r in Search.ranges(of: j, in: text, options: .init(wholeWords: true)) {
                out.append(Finding(r, .flow, .creative, "“\(j.capitalized)” announces the surprise. The event may land harder without it."))
            }
        }
        if let first = paragraphs.first, paragraphs.count > 3 {
            let n = TextScan.words(text.slice(first)).count
            if n > 110 { out.append(Finding(first, .flow, .creative, "The opening paragraph is \(n) words long. A shorter first paragraph draws a listener in faster.")) }
        }
        var seen = Set<Int>()
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }.filter { seen.insert($0.range.lowerBound &* 31 &+ $0.range.count).inserted }
    }
}

// MARK: Repetition

public struct RepeatedPhrase: Identifiable, Equatable, Sendable {
    public var id: String { phrase }
    public let phrase: String
    public let places: [Place]
    public struct Place: Equatable, Hashable, Sendable {
        public let section: UUID
        public let range: TextRange
        public init(section: UUID, range: TextRange) { self.section = section; self.range = range }
    }
}

public struct DuplicatePassage: Identifiable, Equatable, Sendable {
    public var id: String { "\(first.section)-\(first.range.lowerBound)-\(second.section)-\(second.range.lowerBound)" }
    public let first: RepeatedPhrase.Place
    public let second: RepeatedPhrase.Place
    public let similarity: Double
}

public enum RepetitionCheck {
    /// The same uncommon word again within a short distance.
    public static func nearby(_ text: String, window: Int = 32, ignoring: Set<String> = []) -> [Finding] {
        let words = TextScan.words(text)
        var last: [String: Int] = [:], total: [String: Int] = [:]
        for w in words { total[w.normalized, default: 0] += 1 }
        var out: [Finding] = []
        for (i, w) in words.enumerated() {
            let k = w.normalized
            guard k.count > 3, !TextScan.stopWords.contains(k), !ignoring.contains(k) else { continue }
            let isName = w.text.first!.isUppercase && total[k]! > 2
            if let p = last[k], i - p <= window, !isName {
                out.append(Finding(w.range, .repetition, .creative, "“\(w.text)” again, \(i - p == 1 ? "one word" : "\(i - p) words") later"))
            }
            last[k] = i
        }
        for r in starts(text) { out.append(r) }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func starts(_ text: String) -> [Finding] {
        let s = TextScan.sentences(text)
        let f = s.map { TextScan.words(text.slice($0)).first?.normalized ?? "" }
        var out: [Finding] = [], i = 0
        while i < f.count {
            var j = i + 1
            while j < f.count, f[j] == f[i], !f[i].isEmpty { j += 1 }
            if j - i >= 4 {
                out.append(Finding(s[i].lowerBound..<s[j - 1].upperBound, .repetition, .creative, "\(j - i) sentences in a row start with “\(f[i])”"))
            }
            i = j
        }
        return out
    }

    /// Phrases of three to seven words used several times anywhere in the project, longest first.
    public static func phrases(_ sections: [(id: UUID, text: String)], minimum: Int = 3) -> [RepeatedPhrase] {
        let all = sections.map { ($0.id, TextScan.words($0.text), $0.text) }
        var found: [RepeatedPhrase] = []
        var covered: [UUID: IndexSet] = [:]
        for n in stride(from: 7, through: 3, by: -1) {
            var table: [String: [RepeatedPhrase.Place]] = [:]
            for (id, words, _) in all where words.count >= n {
                for i in 0...(words.count - n) {
                    let slice = words[i..<(i + n)]
                    let keys = slice.map(\.normalized)
                    // At least one meaningful word, or two for short phrases, so "out of the" isn't reported.
                    let meaning = keys.filter { !TextScan.stopWords.contains($0) }.count
                    guard meaning >= (n <= 4 ? 2 : 1) else { continue }
                    table[keys.joined(separator: " "), default: []].append(.init(section: id, range: slice.first!.range.lowerBound..<slice.last!.range.upperBound))
                }
            }
            for (_, places) in table.sorted(by: { $0.key < $1.key }) where places.count >= minimum {
                let fresh = places.filter { p in !(covered[p.section]?.contains(integersIn: p.range) ?? false) }
                guard fresh.count >= minimum else { continue }
                for p in places { covered[p.section, default: IndexSet()].insert(integersIn: p.range) }
                let source = sections.first { $0.id == places[0].section }!.text
                found.append(RepeatedPhrase(phrase: source.slice(places[0].range).replacingOccurrences(of: "\n", with: " "), places: places))
            }
        }
        return found.sorted { ($0.places.count, $0.phrase.count) > ($1.places.count, $1.phrase.count) }
    }

    /// Sentences told twice, even when lightly reworded.
    public static func duplicates(_ sections: [(id: UUID, text: String)], threshold: Double = 0.62) -> [DuplicatePassage] {
        struct Item { let place: RepeatedPhrase.Place; let set: Set<String> }
        var items: [Item] = []
        for s in sections {
            for r in TextScan.sentences(s.text) {
                let keys = TextScan.words(s.text.slice(r)).map(\.normalized)
                guard keys.count >= 8 else { continue }
                items.append(Item(place: .init(section: s.id, range: r), set: Set(keys.filter { !TextScan.stopWords.contains($0) })))
            }
        }
        var index: [String: [Int]] = [:]
        for (i, it) in items.enumerated() { for k in it.set { index[k, default: []].append(i) } }
        var out: [DuplicatePassage] = []
        for (i, it) in items.enumerated() where it.set.count >= 4 {
            var shared: [Int: Int] = [:]
            for k in it.set {
                let bucket = index[k]!
                if bucket.count > 400 { continue }
                for j in bucket where j > i { shared[j, default: 0] += 1 }
            }
            for (j, n) in shared where n >= 3 {
                let score = Double(n) / Double(it.set.union(items[j].set).count)
                if score >= threshold { out.append(DuplicatePassage(first: it.place, second: items[j].place, similarity: score)) }
            }
        }
        return out.sorted { $0.similarity > $1.similarity }
    }
}

// MARK: Narration

public struct NarrationOptions: Codable, Equatable, Sendable {
    /// Seconds one breath lasts.
    public var breathSeconds: Double = 9
    public var paragraphWords: Int = 90
    public init() {}
}

public enum NarrationCheck {
    public static func check(_ text: String, pace: Double, options: NarrationOptions = .init()) -> [Finding] {
        var out: [Finding] = []
        let limit = Int(pace / 60 * options.breathSeconds)
        for r in TextScan.sentences(text) {
            let s = text.slice(r)
            let words = TextScan.words(s)
            // The longest stretch without a comma or dash is what actually has to fit in a breath.
            if words.count > limit, longestStretch(s) > limit {
                let at = breakPoint(s, words: words)
                out.append(Finding(r, .breath, .creative, "\(words.count) words before a natural pause. That is about \(Int(Double(words.count) * 60 / pace)) seconds in one breath." + (at == nil ? "" : " A pause could go before “\(words[at!].text)”.")))
            }
            for i in words.indices.dropFirst() where i + 1 < words.count {
                let a = words[i - 1].normalized, b = words[i].normalized, c = words[i + 1].normalized
                if hardStart(a) != nil, hardStart(a) == hardStart(b), hardStart(b) == hardStart(c) {
                    out.append(Finding((r.lowerBound + words[i - 1].range.lowerBound)..<(r.lowerBound + words[i + 1].range.upperBound), .pronunciation, .creative, "Three “\(hardStart(a)!)” sounds in a row are easy to stumble on"))
                }
            }
            for w in words where TextScan.syllables(w.text) >= 6 {
                out.append(Finding((r.lowerBound + w.range.lowerBound)..<(r.lowerBound + w.range.upperBound), .pronunciation, .creative, "A long word to say. Practise it or pick a shorter one."))
            }
            if let f = introComma(s, words: words, base: r.lowerBound) { out.append(f) }
        }
        let paragraphs = TextScan.paragraphs(text)
        for p in paragraphs {
            let s = text.slice(p)
            let n = TextScan.words(s).count
            if n > options.paragraphWords { out.append(Finding(p, .breath, .creative, "\(n) words without a paragraph break. The eye loses its place while reading aloud.")) }
            if n >= 4, let c = s.trimmed.last, !".!?…”\"’':—⟧".contains(c) {
                out.append(Finding(p.upperBound..<p.upperBound, .punctuation, .correction, "No full stop, so the pause here is unclear", replacement: "."))
            }
        }
        out += RepetitionCheck.nearby(text, window: 14)
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    static func longestStretch(_ s: String) -> Int {
        s.split(whereSeparator: { ",;:—–\u{27E6}".contains($0) }).map { TextScan.words(String($0)).count }.max() ?? 0
    }

    /// The conjunction or preposition closest to the middle of a sentence.
    static func breakPoint(_ s: String, words: [WordToken]) -> Int? {
        let good: Set<String> = ["and", "but", "because", "while", "when", "where", "as", "that", "which", "who", "until", "before", "after", "though", "although", "with", "so", "or"]
        let mid = words.count / 2
        return words.indices.filter { $0 > 3 && $0 < words.count - 3 && good.contains(words[$0].normalized) }.min { abs($0 - mid) < abs($1 - mid) }
    }

    private static func hardStart(_ w: String) -> String? {
        for p in ["th", "sh", "br", "pr", "fr", "fl", "bl", "gr", "gl", "tr", "cr", "cl"] where w.hasPrefix(p) {
            if p == "th", TextScan.stopWords.contains(w) { return nil }
            return p
        }
        if w.hasPrefix("s"), !TextScan.stopWords.contains(w) { return "s" }
        return nil
    }

    /// "When the lights went out she laughed": a long opening clause needs a comma to be heard.
    private static func introComma(_ s: String, words: [WordToken], base: Int) -> Finding? {
        let starters: Set<String> = ["when", "while", "after", "before", "although", "because", "if", "since", "as", "once"]
        guard words.count >= 9, starters.contains(words[0].normalized), !s.contains(where: { ",;:—?".contains($0) }) else { return nil }
        let subjects: Set<String> = ["i", "he", "she", "they", "we", "it", "you", "the"]
        guard let j = words.indices.first(where: { $0 >= 4 && $0 < words.count - 2 && subjects.contains(words[$0].normalized) }),
              !["of", "in", "on", "at", "to", "for", "with", "from", "and", "by", "into", "that", "through", "over", "under", "about", "than", "up", "down", "was", "is", "were", "had"].contains(words[j - 1].normalized) else { return nil }
        let at = base + words[j - 1].range.upperBound
        return Finding(at..<at, .punctuation, .correction, "A comma here marks the pause after the opening clause", replacement: ",")
    }

    /// Adds breath and pause markers at suggested places. Works on the narration copy only.
    public static func addMarkers(_ text: String, pace: Double, options: NarrationOptions = .init()) -> String {
        let limit = Int(pace / 60 * options.breathSeconds)
        let breath = Marker.defaults[2], long = Marker.defaults[1]
        var inserts: [(Int, String)] = []
        for r in TextScan.sentences(text) {
            let s = text.slice(r), words = TextScan.words(s)
            if words.count > limit, longestStretch(s) > limit, let j = breakPoint(s, words: words) {
                inserts.append((r.lowerBound + words[j].range.lowerBound, breath.opening + " "))
            }
        }
        let paragraphs = TextScan.paragraphs(text)
        for p in paragraphs.dropLast() where !text.slice(p).trimmed.hasSuffix("\u{27E7}") {
            inserts.append((p.upperBound, " " + (TextScan.words(text.slice(p)).count > 40 ? breath : long).opening))
        }
        var out = text
        for (at, s) in inserts.sorted(by: { $0.0 > $1.0 }) { out = out.replacing(at..<at, with: s) }
        return out
    }

    /// Breaks long paragraphs near their middle, at a sentence boundary.
    public static func splitParagraphs(_ text: String, options: NarrationOptions = .init()) -> String {
        var out = text
        for p in TextScan.paragraphs(text).reversed() {
            let s = text.slice(p)
            guard TextScan.words(s).count > options.paragraphWords else { continue }
            let sentences = TextScan.sentences(s)
            var count = 0, cuts: [Int] = []
            for r in sentences {
                let n = TextScan.words(s.slice(r)).count
                if count > 0, count + n > options.paragraphWords * 2 / 3 { cuts.append(r.lowerBound); count = 0 }
                count += n
            }
            for c in cuts.reversed() {
                var from = p.lowerBound + c
                while from > p.lowerBound, out.slice((from - 1)..<from) == " " { from -= 1 }
                out = out.replacing(from..<(p.lowerBound + c), with: "\n\n")
            }
        }
        return out
    }
}
