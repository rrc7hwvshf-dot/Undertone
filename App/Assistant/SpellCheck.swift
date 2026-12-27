import NaturalLanguage
import UIKit
import UndertoneCore

enum Language {
    /// The language a text is written in, which may not be the language the iPhone is set to.
    static func detect(_ text: String) -> String {
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(4000)))
        return r.dominantLanguage?.rawValue ?? "en"
    }

    /// Picks a regional variant the iPhone knows, preferring the person's own region.
    static func spelling(_ text: String) -> String {
        let code = detect(text), all = UITextChecker.availableLanguages
        let mine = Locale.preferredLanguages.map { $0.replacingOccurrences(of: "-", with: "_") }
        return mine.first { $0.hasPrefix(code) && all.contains($0) } ?? all.first { $0 == code } ?? all.first { $0.hasPrefix(code) } ?? "en_US"
    }
}

@MainActor
enum SpellCheck {
    /// Misspelled words with the iPhone's best guess. Yields now and then so long chapters don't freeze the screen.
    static func check(_ text: String, dictionary: [String]) async -> [Finding] {
        let checker = UITextChecker(), language = Language.spelling(text), ns = text as NSString
        let known = Set(dictionary.flatMap { $0.split(separator: " ").map { WordToken.normalize(String($0)) } })
        var out: [Finding] = [], at = 0, steps = 0, names = Set<String>()
        while at < ns.length {
            let r = checker.rangeOfMisspelledWord(in: text, range: NSRange(location: 0, length: ns.length), startingAt: at, wrap: false, language: language)
            if r.location == NSNotFound { break }
            at = r.location + max(1, r.length)
            steps += 1
            if steps % 20 == 0 { await Task.yield(); if Task.isCancelled { break } }
            let word = ns.substring(with: r)
            if known.contains(WordToken.normalize(word)) || known.contains(WordToken.normalize(word.replacingOccurrences(of: "’s", with: ""))) { continue }
            let guess = checker.guesses(forWordRange: r, in: text, language: language)?.first
            // A capitalised unknown word is more likely a name than a mistake.
            let isName = word.first?.isUppercase == true && r.location > 0
            if isName, !names.insert(word).inserted { continue }
            out.append(Finding(r.textRange, .spelling, .correction, isName ? "Unknown name or word" : "Not in the dictionary", replacement: isName ? nil : guess))
        }
        return out
    }
}
