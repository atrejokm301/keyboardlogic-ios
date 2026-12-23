import UIKit
import SpikeKit

/// Apple's spelling dictionaries (UITextChecker), as the autocorrect's word source. Build 4 showed it
/// works inside the keyboard with English and Spanish.
///
/// It never calls `learnWord` or `ignoreWord`, so nothing that's typed is stored by it. The small cache
/// of recent answers lives in memory and is emptied when the keyboard closes.
final class TextCheckerSpelling: SpellingSource {
    private let checker = UITextChecker()
    private let codes: [WordLanguage: String]
    private var validCache: [String: Bool] = [:]
    /// Completions for one- and two-letter starts, asked on most keys to tell common words from rare
    /// ones. Fixed dictionary data, not the user's words; only answers that came back are kept.
    private var shortCompletions: [String: [String]] = [:]
    private static let cacheLimit = 2000

    init() {
        let available = UITextChecker.availableLanguages
        func pick(_ preferred: [String], prefix: String) -> String? {
            preferred.first(where: available.contains) ?? available.first { $0.hasPrefix(prefix) }
        }
        var codes: [WordLanguage: String] = [:]
        codes[.english] = pick(["en_US", "en_GB"], prefix: "en")
        codes[.spanish] = pick(["es_MX", "es_ES"], prefix: "es")
        self.codes = codes
    }

    /// Which dictionaries were found, e.g. "en_US es_MX".
    var languagesText: String {
        WordLanguage.allCases.map { codes[$0] ?? "no \($0.rawValue)" }.joined(separator: " ")
    }

    func isWord(_ word: String, in language: WordLanguage) -> Bool {
        guard let code = codes[language], !word.isEmpty else { return false }
        let key = code + "|" + word
        if let cached = validCache[key] { return cached }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let valid = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false,
                                                  language: code).location == NSNotFound
        if validCache.count >= Self.cacheLimit { validCache.removeAll() }
        validCache[key] = valid
        return valid
    }

    func guesses(for word: String, in language: WordLanguage) -> [String] {
        guard let code = codes[language], !word.isEmpty else { return [] }
        let range = NSRange(location: 0, length: (word as NSString).length)
        return Array((checker.guesses(forWordRange: range, in: word, language: code) ?? []).prefix(8))
    }

    /// The first calls after the keyboard starts can come back empty while iOS loads the word lists;
    /// nothing is cached here, so the next keystroke simply asks again.
    func completions(for prefix: String, in language: WordLanguage) -> [String] {
        guard let code = codes[language], !prefix.isEmpty else { return [] }
        let short = prefix.count <= 2
        let key = code + "|" + prefix
        if short, let cached = shortCompletions[key] { return cached }
        let range = NSRange(location: 0, length: (prefix as NSString).length)
        let found = Array((checker.completions(forPartialWordRange: range, in: prefix, language: code) ?? []).prefix(8))
        if short, !found.isEmpty { shortCompletions[key] = found }
        return found
    }

    /// Forget the cached answers (the keyboard is closing). The short-start completions go too: their
    /// keys are the first letters of words that were typed.
    func forget() {
        validCache.removeAll()
        shortCompletions.removeAll()
    }

    /// A fixed check, logged once per keyboard process: do Apple's dictionaries give the expected
    /// fixes and completions on this iPhone? Only fixed test words are used and only counts are
    /// logged, never a word.
    func probe() -> String {
        let started = CACurrentMediaTime()
        let fixes: [(String, WordLanguage, String)] = [
            ("teh", .english, "the"), ("becuase", .english, "because"), ("qiero", .spanish, "quiero"),
            ("graciad", .spanish, "gracias"), ("cancion", .spanish, "canción"), ("tambien", .spanish, "también"),
        ]
        let fixed = fixes.filter { guesses(for: $0.0, in: $0.1).prefix(3).contains($0.2) }.count
        let spanish = ["grac", "qui", "hol"].map { completions(for: $0, in: .spanish).count }
        let english = ["th", "wh", "qui"].map { completions(for: $0, in: .english).count }
        let survivors = ["ahorita", "chivo", "porfa"].filter { isWord($0, in: .spanish) }.count
        let milliseconds = (CACurrentMediaTime() - started) * 1000
        return "Spell checker probe (fixed test words): dictionaries \(languagesText); \(fixed)/\(fixes.count) typos fixed; "
            + "Spanish completions \(spanish.map(String.init).joined(separator: "/")), English "
            + "\(english.map(String.init).joined(separator: "/")); \(survivors)/3 slang words known; "
            + String(format: "%.0f ms", milliseconds)
    }
}

/// Plays key taps with the haptic settings: one iOS generator per feel, made when first needed.
final class HapticPlayer {
    var settings: HapticSettings
    private weak var view: UIView?
    private var generators: [HapticSettings.Feel: UIImpactFeedbackGenerator] = [:]

    init(settings: HapticSettings, view: UIView) {
        self.settings = settings
        self.view = view
    }

    /// Called when a finger comes down, so the tap that follows has no delay.
    func prepare() {
        guard settings.enabled else { return }
        generator().prepare()
    }

    func play(specialKey: Bool) {
        guard settings.enabled else { return }
        generator().impactOccurred(intensity: CGFloat(settings.intensity(specialKey: specialKey)))
    }

    private func generator() -> UIImpactFeedbackGenerator {
        if let existing = generators[settings.feel] { return existing }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch settings.feel {
        case .soft: style = .soft
        case .light: style = .light
        case .medium: style = .medium
        case .firm: style = .heavy
        case .crisp: style = .rigid
        }
        let made: UIImpactFeedbackGenerator
        if let view {
            made = UIImpactFeedbackGenerator(style: style, view: view)
        } else {
            made = UIImpactFeedbackGenerator(style: style)
        }
        generators[settings.feel] = made
        return made
    }
}
