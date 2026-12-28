import Foundation

// Beta 50: what the user's own typing says about single words, for swiping. The keyboard has learned the words the user
// types since build 34, but a swipe only used which word follows which: a word the user had typed fifty times still
// couldn't be swiped if the word lists didn't have it, and one the user writes every day counted no more than in anyone's
// writing. Worked out from `LearnedWords` each time the keyboard opens; it stays in memory and is never written down or
// logged.

public struct SwipeHabits: Sendable {
    /// How much likelier each of the user's words (lowercased) is from the user than in the lists: natural log, above 0, at
    /// most `most`. A word the user doesn't use loses nothing.
    public let gains: [String: Float]
    /// Words the user writes that no list has, as the user writes them.
    public let words: [SwipeWord]

    public static let none = SwipeHabits(gains: [:], words: [])

    /// A word counts once the user has written it about this often: a wrong word left in once or twice
    /// doesn't.
    static let least: Float = 3
    /// The same for a word no list has (it may be a slip the user left in).
    static let leastUnlisted: Float = 4
    /// The user's counts weigh as if this many other words had been read too: little at first, more as the
    /// user writes.
    static let pull: Float = 2000
    static let most: Float = 3

    init(gains: [String: Float], words: [SwipeWord]) {
        self.gains = gains
        self.words = words
    }

    public init(_ learned: LearnedWords, day: Int, lexicon: SwipeLexicon) {
        var total: Float = 0
        for word in learned.words.values { total += word.uses.value(on: day) }
        var gains: [String: Float] = [:], words: [SwipeWord] = []
        for (key, word) in learned.words where !learned.forgotten.contains(key) {
            let uses = word.uses.value(on: day)
            guard uses >= Self.least else { continue }
            let share = uses / (total + Self.pull)
            if let languages = lexicon.languages(of: key) {
                guard !languages.contains(.flagged), let frequency = lexicon.frequency(of: key) else { continue }
                // Half the user's own share, half the lists': rising with use, never a word on the
                // user's count alone.
                let gain = min(Self.most, logf(0.5 + 0.5 * share / WordScale.share(frequency)))
                if gain > 0 { gains[key] = gain }
            } else if uses >= Self.leastUnlisted, lexicon.keys.path(for: key) != nil, !lexicon.hasSpelling(of: key) {
                // At most as common as the words in the personal dictionary; and "telefono" doesn't come out for
                // "teléfono", however often the slip was left in.
                let text = (learned.display(of: key) ?? key).precomposedStringWithCanonicalMapping
                words.append(SwipeWord(text, frequency: max(60, min(SwipeLexicon.ownFrequency, WordScale.frequency(share))), languages: .own))
            }
        }
        self.init(gains: gains, words: words.sorted { $0.text < $1.text })
    }
}

/// The word lists' 0–255 scale: how often a word is written, as a share of all words, and back. Each step is 1.09
/// times as common.
enum WordScale {
    static let top: Float = 245
    static let stepsPerTenfold: Float = 27.5

    static func share(_ frequency: UInt8) -> Float {
        powf(10, (Float(frequency) - top) / stepsPerTenfold)
    }

    static func frequency(_ share: Float) -> UInt8 {
        guard share > 0 else { return 0 }
        return UInt8(max(0, min(255, (top + stepsPerTenfold * log10f(share)).rounded())))
    }
}
