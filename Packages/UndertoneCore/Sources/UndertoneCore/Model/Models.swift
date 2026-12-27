import Foundation

public enum ProjectKind: String, Codable, CaseIterable, Sendable {
    /// One continuous document.
    case single
    /// A structured project with chapters.
    case book
}

public enum ChapterStatus: String, Codable, CaseIterable, Sendable {
    case draft, revising, finished
}

public struct Chapter: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var summary: String
    public var status: ChapterStatus
    public var annotations: [Annotation]
    public var hasNarration: Bool
    /// Hash of the manuscript the narration version was made from, so the app can say when it is out of date.
    public var narrationSourceHash: String?
    public var modified: Date
    /// Cached so the home screen never needs to open every file.
    public var wordCount: Int

    public init(id: UUID = UUID(), title: String, summary: String = "", status: ChapterStatus = .draft) {
        self.id = id; self.title = title; self.summary = summary; self.status = status
        annotations = []; hasNarration = false; narrationSourceHash = nil
        modified = Date(); wordCount = 0
    }
}

/// A bookmark, or a note, attached to a passage. It follows its passage as the text around it changes.
public struct Annotation: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case bookmark, note }
    public var id: UUID
    public var kind: Kind
    public var location: Int
    public var length: Int
    public var quote: String
    public var note: String
    public var created: Date

    public init(kind: Kind, range: TextRange, quote: String, note: String = "") {
        id = UUID(); self.kind = kind
        location = range.lowerBound; length = range.count
        self.quote = quote; self.note = note; created = Date()
    }
    public var range: TextRange { location..<(location + length) }
}

public enum BibleKind: String, Codable, CaseIterable, Sendable {
    case character, place, event, fact, research, theme, thread
}

/// One entry in the planning workspace.
public struct BibleEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: BibleKind
    public var name: String
    public var detail: String
    /// Other names a character or place goes by.
    public var aliases: [String]
    /// Structured traits such as "eyes: green". Used by the local continuity check.
    public var traits: [Trait]
    /// When an event happens, in the story's own terms.
    public var when: String
    /// For threads: has this question been answered?
    public var resolved: Bool

    public init(kind: BibleKind, name: String = "", detail: String = "") {
        id = UUID(); self.kind = kind; self.name = name; self.detail = detail
        aliases = []; traits = []; when = ""; resolved = false
    }
}

public struct Trait: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public init(name: String = "", value: String = "") { id = UUID(); self.name = name; self.value = value }
}

public struct ChecklistItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var done: Bool
    public init(_ text: String, done: Bool = false) { id = UUID(); self.text = text; self.done = done }

    public static let consistency: [ChecklistItem] = [
        "Names are spelled the same way throughout", "Ages, dates and seasons add up",
        "Point of view stays consistent within each chapter", "Tense stays consistent",
        "Every object that matters later is introduced earlier", "Every open question is answered or left open on purpose",
        "The ending answers the opening",
    ].map { ChecklistItem($0) }
}

public struct ProjectSettings: Codable, Equatable, Sendable {
    public var wordGoal: Int = 0
    /// Speaking pace for this project. Zero means "use the app setting".
    public var speakingPace: Double = 0
    /// The person's own words about how this story should sound.
    public var voiceNotes: String = ""
    public var narrator: String = ""
    /// Send planning notes along with AI requests.
    public var usePlanningContext: Bool = true
    public var dictionary: [String] = []
    public init() {}
}

public struct Project: Codable, Identifiable, Equatable, Sendable {
    public static let currentSchema = 1
    public var schema: Int
    public var id: UUID
    public var title: String
    public var kind: ProjectKind
    public var synopsis: String
    public var sections: [Chapter]
    public var bible: [BibleEntry]
    public var checklist: [ChecklistItem]
    public var settings: ProjectSettings
    public var created: Date
    public var modified: Date
    public var lastSectionID: UUID?
    public var finished: Bool

    public init(title: String, kind: ProjectKind) {
        schema = Self.currentSchema
        id = UUID(); self.title = title; self.kind = kind; synopsis = ""
        sections = [Chapter(title: kind == .book ? "Chapter 1" : title)]
        bible = []; checklist = ChecklistItem.consistency; settings = ProjectSettings()
        created = Date(); modified = Date(); lastSectionID = nil; finished = false
    }

    public var wordCount: Int { sections.reduce(0) { $0 + $1.wordCount } }
    public func section(_ id: UUID) -> Chapter? { sections.first { $0.id == id } }
    public func index(of id: UUID) -> Int? { sections.firstIndex { $0.id == id } }
}

public struct Idea: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var created: Date
    public init(_ text: String) { id = UUID(); self.text = text; created = Date() }
}

public struct StoryTemplate: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var blurb: String
    public var kind: ProjectKind
    public var sections: [Outline]
    public var builtIn: Bool

    public struct Outline: Codable, Equatable, Sendable {
        public var title: String
        public var prompt: String
        public init(_ title: String, _ prompt: String = "") { self.title = title; self.prompt = prompt }
    }

    public init(name: String, blurb: String, kind: ProjectKind, sections: [Outline], builtIn: Bool = false) {
        id = UUID(); self.name = name; self.blurb = blurb; self.kind = kind
        self.sections = sections; self.builtIn = builtIn
    }

    public static let builtIns: [StoryTemplate] = [
        .init(name: "Reflective narration", blurb: "A quiet story told to one listener", kind: .book, sections: [
            .init("Opening", "Greet the listener and set the place in two or three sentences."),
            .init("The moment", "The one small thing that happened."),
            .init("What it stirred up", "The memory or question underneath it."),
            .init("The turn", "Where the feeling changes."),
            .init("Closing", "Leave the listener with one image."),
        ], builtIn: true),
        .init(name: "Three-act story", blurb: "Setup, confrontation, resolution", kind: .book, sections: [
            .init("Act one", "Who is this about, and what breaks their ordinary day?"),
            .init("Act two", "What do they try, and why does it get worse?"),
            .init("Act three", "What do they finally choose, and what does it cost?"),
        ], builtIn: true),
        .init(name: "Long-form video script", blurb: "Hook, build, payoff", kind: .book, sections: [
            .init("Cold open", "Start inside the most interesting moment."),
            .init("Setup", "What the viewer needs to know, and nothing else."),
            .init("Build", "Raise the question. Raise it again."),
            .init("Payoff", "Answer it."),
            .init("Sign-off", "A last line in your own voice."),
        ], builtIn: true),
    ]
}

public struct WritingDay: Codable, Equatable, Sendable {
    public var words: Int
    public var seconds: Double
    public init(words: Int = 0, seconds: Double = 0) { self.words = words; self.seconds = seconds }
}

/// Words added and time spent, per calendar day.
public struct WritingLog: Codable, Equatable, Sendable {
    public var days: [String: WritingDay] = [:]
    public init() {}

    public static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public mutating func add(words: Int, seconds: Double, on date: Date = Date(), calendar: Calendar = .current) {
        var day = days[Self.key(date, calendar: calendar)] ?? WritingDay()
        day.words += max(0, words)
        day.seconds += max(0, seconds)
        days[Self.key(date, calendar: calendar)] = day
    }

    public func day(_ date: Date, calendar: Calendar = .current) -> WritingDay {
        days[Self.key(date, calendar: calendar)] ?? WritingDay()
    }

    /// Consecutive days that met the goal, ending today, or yesterday if today isn't there yet.
    public func streak(goal: Int, today: Date = Date(), calendar: Calendar = .current) -> Int {
        let target = max(1, goal)
        var date = today, count = 0
        if day(date, calendar: calendar).words < target {
            date = calendar.date(byAdding: .day, value: -1, to: date) ?? date
        }
        while day(date, calendar: calendar).words >= target {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { break }
            date = previous
        }
        return count
    }
}

public struct DraftVersion: Codable, Identifiable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case automatic, manual, beforeAI, beforeReplace, beforeRestore, beforeMerge }
    public var id: UUID
    public var date: Date
    public var reason: Reason
    public var label: String
    public var wordCount: Int
    public var text: String
    public init(reason: Reason, label: String, text: String, date: Date = Date()) {
        id = UUID(); self.date = date; self.reason = reason; self.label = label
        self.text = text; wordCount = TextScan.words(text).count
    }
}

/// Decodes JSON on top of a default value, so files written by an older version of the app
/// still open when new fields have been added.
public enum LenientJSON {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    public static func encode<T: Encodable>(_ value: T) throws -> Data { try encoder.encode(value) }

    public static func decode<T: Codable>(_ type: T.Type, from data: Data, defaults: T? = nil) throws -> T {
        do { return try decoder.decode(T.self, from: data) } catch {
            guard let defaults,
                  let base = try JSONSerialization.jsonObject(with: encoder.encode(defaults)) as? [String: Any],
                  let stored = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw error }
            let merged = try JSONSerialization.data(withJSONObject: merge(base, stored))
            return try decoder.decode(T.self, from: merged)
        }
    }

    private static func merge(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        base.merging(over) { b, o in
            if let b = b as? [String: Any], let o = o as? [String: Any] { return merge(b, o) }
            return o
        }
    }
}

public enum Annotations {
    /// Moves annotations after `edited` was replaced by `newLength` characters.
    public static func shift(_ items: [Annotation], edited: TextRange, newLength: Int) -> [Annotation] {
        let delta = newLength - edited.count
        return items.map { item in
            var a = item
            let end = a.location + a.length
            if edited.lowerBound >= end { return a }
            if edited.upperBound <= a.location { a.location += delta; return a }
            // The edit overlaps the passage: keep the union, never drop the note.
            let newStart = min(a.location, edited.lowerBound)
            let newEnd = max(end + delta, edited.lowerBound + newLength)
            a.location = newStart
            a.length = max(0, newEnd - newStart)
            return a
        }
    }

    /// Checks each annotation against the text and finds its quote again when it has drifted,
    /// for example after restoring an old draft.
    public static func reanchor(_ items: [Annotation], in text: String) -> [Annotation] {
        let length = text.utf16Count
        return items.map { item in
            var a = item
            if a.range.upperBound <= length, text.slice(a.range) == a.quote { return a }
            if !a.quote.isEmpty {
                let found = Search.ranges(of: a.quote, in: text, options: .init(matchCase: true))
                if let best = found.min(by: { abs($0.lowerBound - a.location) < abs($1.lowerBound - a.location) }) {
                    a.location = best.lowerBound; a.length = best.count
                    return a
                }
            }
            a.location = min(a.location, length)
            a.length = min(a.length, length - a.location)
            return a
        }
    }
}
