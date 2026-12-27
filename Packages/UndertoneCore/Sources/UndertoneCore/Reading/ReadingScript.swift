import Foundation

public struct ScriptWord: Equatable, Sendable {
    /// Range inside the paragraph's display text.
    public let range: TextRange
    public let key: String
    /// Speaking time at 1x.
    public var seconds: Double
    /// Silence after the word at 1x.
    public var pause: Double
    public let emphasized: Bool
    public let slow: Bool
}

public struct ScriptParagraph: Identifiable, Equatable, Sendable {
    public let id: Int
    /// What is shown, with markers turned into their symbols.
    public let text: String
    public let words: [ScriptWord]
    /// Marker symbols, drawn in the accent colour.
    public let symbols: [TextRange]
    /// Index of this paragraph's first word in the whole script.
    public let firstWord: Int
    public let sectionID: UUID?
    public let isTitle: Bool
}

/// Builds a paragraph's display text while keeping its UTF-16 length.
private final class DisplayLine {
    private(set) var text = ""
    private(set) var length = 0
    func append(_ s: String) { text += s; length += s.utf16Count }
    func space() { if length > 0, text.last != " " { append(" ") } }
}

/// Text prepared for the teleprompter: words with timings, grouped in paragraphs.
public struct ReadingScript: Sendable {
    public private(set) var paragraphs: [ScriptParagraph] = []
    public private(set) var wordCount = 0
    /// Start time of each word at 1x, plus the total as the last element.
    public private(set) var startTimes: [Double] = [0]
    private var paragraphOfWord: [Int] = []

    public struct Part: Sendable {
        public let sectionID: UUID?
        public let title: String?
        public let text: String
        public init(sectionID: UUID? = nil, title: String? = nil, text: String) {
            self.sectionID = sectionID; self.title = title; self.text = text
        }
    }

    /// The pace is honoured overall: a 150-word script at 150 words a minute takes one minute,
    /// natural pauses included. Marked pauses are added on top.
    public init(parts: [Part], pace: Double, markers: [Marker] = Marker.defaults, showMarkers: Bool = true) {
        let lookup = Dictionary(markers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        struct Raw { var range: TextRange; var key: String; var weight: Double; var natural: Double; var marked: Double; var emphasized: Bool; var slow: Bool }
        var raws: [(text: String, words: [Raw], symbols: [TextRange], section: UUID?, isTitle: Bool)] = []

        for part in parts {
            var blocks: [(String, Bool)] = []
            if let t = part.title, !t.trimmed.isEmpty { blocks.append((t.trimmed, true)) }
            for r in TextScan.paragraphs(part.text) { blocks.append((part.text.slice(r).trimmed, false)) }
            var emphasized = false, slow = false
            for (block, isTitle) in blocks {
                let line = DisplayLine()
                var spacePending = false
                var words: [Raw] = [], symbols: [TextRange] = []

                func addText(_ s: String) {
                    for piece in s.split(whereSeparator: { $0.isWhitespace }) {
                        let token = String(piece), key = WordToken.normalize(token)
                        let symbolIsLast = symbols.last?.upperBound == line.length && line.length > 0
                        // Text touching the previous word, as in "⟦/emphasis⟧." or a dash on its own.
                        let glued = piece.startIndex == s.startIndex && !words.isEmpty && !symbolIsLast && !spacePending
                        if !glued { line.space() }
                        let start = line.length
                        line.append(token)
                        if (glued || key.isEmpty), let w = words.last {
                            if !symbolIsLast { words[words.count - 1].range = w.range.lowerBound..<line.length }
                            words[words.count - 1].natural = max(w.natural, Self.naturalPause(token))
                            words[words.count - 1].key += key
                        } else if !key.isEmpty {
                            words.append(Raw(range: start..<line.length, key: key,
                                             weight: 0.45 + 0.4 * Double(TextScan.syllables(token)),
                                             natural: Self.naturalPause(token), marked: 0, emphasized: emphasized, slow: slow))
                        }
                    }
                    if !s.isEmpty { spacePending = s.last!.isWhitespace }
                }

                var last = 0
                for (r, name) in Markers.ranges(in: block) {
                    addText(block.slice(last..<r.lowerBound))
                    last = r.upperBound
                    let closing = name.hasPrefix("/")
                    guard let m = lookup[closing ? String(name.dropFirst()) : name] else { continue }
                    switch m.effect {
                    case .emphasis: emphasized = !closing
                    case .slow: slow = !closing
                    case .pause, .tone:
                        if !words.isEmpty { words[words.count - 1].marked += m.seconds }
                        if showMarkers, !m.symbol.isEmpty {
                            line.space()
                            let s = line.length
                            line.append(m.symbol)
                            symbols.append(s..<line.length)
                        }
                    }
                }
                addText(block.slice(last..<block.utf16Count))
                emphasized = false; slow = false
                guard !words.isEmpty else { continue }
                words[words.count - 1].natural = max(words[words.count - 1].natural, isTitle ? 2.2 : 1.5)
                raws.append((line.text, words, symbols, part.sectionID, isTitle))
            }
        }

        let total = raws.reduce(0) { $0 + $1.words.count }
        let units = raws.reduce(0.0) { $0 + $1.words.reduce(0) { $0 + $1.weight + $1.natural } }
        let scale = units > 0 ? Double(total) * 60 / max(40, pace) / units : 1
        var clock = 0.0
        startTimes = []
        for (i, raw) in raws.enumerated() {
            let words = raw.words.map { w -> ScriptWord in
                ScriptWord(range: w.range, key: w.key, seconds: w.weight * scale * (w.slow ? 1.45 : w.emphasized ? 1.15 : 1),
                           pause: w.natural * scale + w.marked, emphasized: w.emphasized, slow: w.slow)
            }
            paragraphs.append(ScriptParagraph(id: i, text: raw.text, words: words, symbols: raw.symbols, firstWord: wordCount, sectionID: raw.section, isTitle: raw.isTitle))
            for w in words {
                startTimes.append(clock)
                clock += w.seconds + w.pause
                paragraphOfWord.append(i)
            }
            wordCount += words.count
        }
        startTimes.append(clock)
    }

    private static func naturalPause(_ token: String) -> Double {
        let t = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'\u{201D}\u{2019})]"))
        guard let c = t.last else { return 0 }
        switch c {
        case ".", "!", "?", "\u{2026}": return 1.0
        case ",", ";", ":": return 0.45
        case "\u{2014}", "\u{2013}": return 0.4
        default: return 0
        }
    }

    public var duration: Double { startTimes.last ?? 0 }
    public func word(_ i: Int) -> ScriptWord { let p = paragraphs[paragraphOfWord[i]]; return p.words[i - p.firstWord] }
    public func paragraph(ofWord i: Int) -> Int { paragraphOfWord.isEmpty ? 0 : paragraphOfWord[min(max(0, i), wordCount - 1)] }
    public var keys: [String] { paragraphs.flatMap { $0.words.map(\.key) } }

    public func wordIndex(at time: Double) -> Int {
        guard wordCount > 0 else { return 0 }
        var lo = 0, hi = wordCount - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if startTimes[mid] <= time { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The first word of a section, for resuming at a chapter.
    public func firstWord(ofSection id: UUID) -> Int? { paragraphs.first { $0.sectionID == id }?.firstWord }

    /// Finds the words being read in the manuscript, for a bookmark. Narration text can differ from
    /// the story; then the place is kept as closely as word positions allow.
    public func passage(at word: Int, in text: String, expected: Int) -> (range: TextRange, quote: String) {
        let p = paragraphs[paragraph(ofWord: word)]
        let spoken = Array(p.words[(word - p.firstWord)...].prefix(6))
        let keys = spoken.map(\.key)
        let all = TextScan.words(text)
        guard !all.isEmpty else { return (0..<0, "") }
        var best: Int?
        for i in stride(from: 0, through: all.count - keys.count, by: 1) {
            var same = true
            for (k, key) in keys.enumerated() where all[i + k].normalized != key { same = false; break }
            if same, best == nil || abs(i - expected) < abs(best! - expected) { best = i }
        }
        if let i = best {
            let r = all[i].range.lowerBound..<all[i + keys.count - 1].range.upperBound
            return (r, text.slice(r))
        }
        let at = all[min(all.count - 1, max(0, expected))].range.lowerBound
        return (at..<at, p.text.slice(spoken[0].range.lowerBound..<spoken[spoken.count - 1].range.upperBound))
    }

    public static func estimate(_ text: String, pace: Double, markers: [Marker] = Marker.defaults) -> Double {
        ReadingScript(parts: [.init(text: text)], pace: pace, markers: markers).duration
    }
}

/// Keeps time for the teleprompter. It knows nothing about the screen.
public struct ReadingClock: Sendable {
    public enum Phase: Equatable, Sendable { case ready, countdown(Double), running, paused, finished }
    public private(set) var phase: Phase = .ready
    /// Position in script seconds at 1x.
    public private(set) var time: Double = 0
    public var speed: Double = 1 { didSet { speed = min(3, max(0.25, speed)) } }
    public let script: ReadingScript

    public init(script: ReadingScript, startWord: Int = 0) {
        self.script = script
        seek(word: startWord)
    }

    public var word: Int { script.wordIndex(at: time) }
    /// How far through the current word's slot, 0...1.
    public var fraction: Double {
        guard script.wordCount > 0 else { return 0 }
        let w = word, a = script.startTimes[w], b = script.startTimes[w + 1]
        return b > a ? min(1, max(0, (time - a) / (b - a))) : 0
    }
    public var progress: Double { script.duration > 0 ? time / script.duration : 0 }
    public var remaining: Double { max(0, script.duration - time) / speed }

    public mutating func start(countdown: Double) {
        guard script.wordCount > 0 else { return }
        if phase == .finished { time = 0 }
        phase = countdown > 0 ? .countdown(countdown) : .running
    }
    public mutating func pause() {
        switch phase { case .running: phase = .paused; case .countdown: phase = .ready; default: break }
    }
    public mutating func resume() { if phase == .paused || phase == .ready { phase = .running } }
    public mutating func restart() { time = 0; phase = .ready }

    public mutating func tick(_ dt: Double) {
        guard dt > 0 else { return }
        switch phase {
        case .countdown(let left):
            phase = left - dt <= 0 ? .running : .countdown(left - dt)
        case .running:
            time = min(script.duration, time + dt * speed)
            if time >= script.duration { phase = .finished }
        default: break
        }
    }

    public mutating func seek(word: Int) {
        guard script.wordCount > 0 else { return }
        time = script.startTimes[min(max(0, word), script.wordCount - 1)]
        if phase == .finished { phase = .paused }
    }

    public mutating func nextParagraph() {
        let p = script.paragraph(ofWord: word)
        if p + 1 < script.paragraphs.count { seek(word: script.paragraphs[p + 1].firstWord) }
    }

    /// Goes back to the start of this paragraph, or to the previous one when already near the start.
    public mutating func previousParagraph() {
        guard script.wordCount > 0 else { return }
        let p = script.paragraph(ofWord: word)
        let into = time - script.startTimes[script.paragraphs[p].firstWord]
        seek(word: script.paragraphs[into > 1.5 ? p : max(0, p - 1)].firstWord)
    }

    /// Moves smoothly toward a spoken position instead of jumping, unless it's far away.
    public mutating func follow(word target: Int, dt: Double) {
        guard script.wordCount > 0 else { return }
        let goal = script.startTimes[min(max(0, target), script.wordCount - 1)]
        let gap = goal - time
        if abs(gap) > 12 { time = goal } else { time += gap * min(1, dt * 5) }
        if target >= script.wordCount - 1, script.duration - time < 1.5 { phase = .finished }
    }
}
