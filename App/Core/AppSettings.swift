import Foundation
import UndertoneCore

enum ThemeChoice: String, Codable, CaseIterable, Identifiable {
    case system, ink, daylight, paper
    var id: String { rawValue }
    var label: String {
        switch self { case .system: "Match iPhone"; case .ink: "Ink"; case .daylight: "Daylight"; case .paper: "Paper" }
    }
}

enum WritingFont: String, Codable, CaseIterable, Identifiable {
    case serif, sans, rounded, mono
    var id: String { rawValue }
    var label: String {
        switch self { case .serif: "New York"; case .sans: "San Francisco"; case .rounded: "Rounded"; case .mono: "Typewriter" }
    }
}

struct EditorSettings: Codable, Equatable {
    var font: WritingFont = .serif
    var size: Double = 19
    var lineSpacing: Double = 1.45
    var paragraphSpacing: Double = 0.6
    var margin: Double = 24
    /// Widest line, in points. Matters in landscape.
    var maxWidth: Double = 640
    var spellCheck = true
    var autocorrect = true
}

enum RevealMode: String, Codable, CaseIterable, Identifiable {
    case scroll, word, line, paragraph
    var id: String { rawValue }
    var label: String {
        switch self { case .scroll: "Scroll"; case .word: "Words"; case .line: "Lines"; case .paragraph: "Paragraphs" }
    }
    var detail: String {
        switch self {
        case .scroll: "The whole script glides past at your pace."
        case .word: "Each word appears just before you need it."
        case .line: "One line fades in at a time."
        case .paragraph: "A full paragraph appears, then the next."
        }
    }
}

struct PrompterSettings: Codable, Equatable {
    var mode: RevealMode = .scroll
    var font: WritingFont = .sans
    var size: Double = 38
    var lineSpacing: Double = 1.4
    /// Lines that stay on screen behind you. Zero keeps the whole paragraph.
    var linesKept: Int = 3
    /// How long before you need it text appears, in seconds.
    var lead: Double = 0.8
    /// Where the reading line sits, as a share of screen height.
    var anchor: Double = 0.36
    var countdownOn = true
    var countdown: Double = 3
    var speed: Double = 1
    var showMarkers = true
    var highlightWord = false
    var keepSpeedButtons = true
    var mirrored = false
    var useNarration = true
    var voice = false
    var sensitivity: Double = 0.5
    /// Silence before voice tracking counts as a pause.
    var pauseAfter: Double = 1.5
    var background: PrompterBackground = .black
}

enum PrompterBackground: String, Codable, CaseIterable, Identifiable {
    case black, theme
    var id: String { rawValue }
    var label: String { self == .black ? "Black" : "App theme" }
}

struct AppSettings: Codable, Equatable {
    var theme: ThemeChoice = .system
    var editor = EditorSettings()
    var prompter = PrompterSettings()
    var narration = NarrationOptions()
    var markers: [Marker] = Marker.defaults
    /// Words per minute, used for every time estimate.
    var pace: Double = 145
    var dailyGoal: Int = 500
    var sessionMinutes: Int = 25
    var dictionary: [String] = []
    var style = StyleProfile()
    var haptics = true
    var onboarded = false
    var preferLocalModel = false
    var backupBookmark: Data?
    var backupFolderName: String?
}
