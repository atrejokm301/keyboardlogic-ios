import Foundation

// Build 34: what the keyboard learns from typing: how often each word is typed, which word comes after
// which, the corrections that were undone, and the guesses it was asked to forget. It is kept on this
// iPhone only, beside the personal dictionary (`<App Group>/Dictionary/`, never in the Library folder
// with the logs), and never written to a log: logs get counts only.

/// Everything learned, as one value: the keyboard reads it when it opens and writes it when it closes.
public struct LearnedWords: Codable, Equatable, Sendable {
    /// A count that fades: it halves every `halfLife` days without use, so old habits give way.
    public struct Count: Codable, Equatable, Sendable {
        public var score: Float
        public var day: Int32

        public func value(on today: Int) -> Float {
            let days = max(0, today - Int(day))
            return days == 0 ? score : score * Float(pow(0.5, Double(days) / LearnedWords.halfLife))
        }

        mutating func add(on today: Int) {
            score = value(on: today) + 1
            day = Int32(clamping: today)
        }
    }

    /// One word that was typed.
    public struct Word: Codable, Equatable, Sendable {
        public var uses: Count
        /// Mid-sentence uses with a capital, and the spelling used ("Daniel", "iPhone").
        public var capitalUses: Int32 = 0
        public var lowercaseUses: Int32 = 0
        public var capitalSpelling: String?
    }

    static let halfLife = 90.0
    /// Kept small enough to read in a moment and to stay a few MB in memory at most.
    public static let maxPairs = 15_000
    public static let maxWords = 8_000
    /// A word typed after `previous` counts as a guess only once it has been typed there about twice.
    static let pairQualifies: Float = 1.5
    /// After this many undone corrections (or taps on the word in quotes), a word is never corrected.
    public static let keepAfter = 2

    public var version = 1
    /// After a word (lowercased, or `NextWordContext.sentenceStart`), the words typed next.
    public private(set) var pairs: [String: [String: Count]] = [:]
    public private(set) var words: [String: Word] = [:]
    /// Words (lowercased) whose correction was undone, or that were kept by tapping them in quotes, and how
    /// often.
    public private(set) var kept: [String: Int32] = [:]
    /// Words the bar was asked to stop guessing.
    public private(set) var forgotten: Set<String> = []

    public init() {}

    /// The day number `Count` uses: whole days since 2001.
    public static func day(_ date: Date = Date()) -> Int {
        Int(date.timeIntervalSinceReferenceDate / 86_400)
    }

    public var pairCount: Int { pairs.values.reduce(0) { $0 + $1.count } }
    public var wordCount: Int { words.count }
    public var isEmpty: Bool { pairs.isEmpty && words.isEmpty && kept.isEmpty && forgotten.isEmpty }

    /// Only plain words are learned: letters (and apostrophes), 1 to 24 of them. Numbers, links, email
    /// addresses and codes never reach here (NextWordText makes them gaps).
    public static func isLearnable(_ word: String) -> Bool {
        (1...24).contains(word.count) && word.contains(where: \.isLetter)
            && word.allSatisfy { $0.isLetter || Letters.isApostrophe($0) }
    }

    /// `word` (as written) was typed after `previous` (lowercased; `sentenceStart`; nil: nothing
    /// usable before it). `midSentence`: not the first word of a sentence, so a capital means
    /// something.
    public mutating func learn(_ word: String, after previous: String?, midSentence: Bool, day: Int) {
        guard Self.isLearnable(word) else { return }
        let key = word.lowercased()
        var entry = words[key] ?? Word(uses: Count(score: 0, day: Int32(clamping: day)))
        entry.uses.add(on: day)
        if midSentence, word != "I" {
            if word != key {
                entry.capitalUses += 1
                entry.capitalSpelling = word
            } else {
                entry.lowercaseUses += 1
            }
        }
        words[key] = entry
        if let previous, previous != key || previous == NextWordContext.sentenceStart {
            var followers = pairs[previous] ?? [:]
            var count = followers[key] ?? Count(score: 0, day: Int32(clamping: day))
            count.add(on: day)
            followers[key] = count
            pairs[previous] = followers
        }
        // Typing a forgotten word again (three times after the same word) is reason enough to guess it again.
        if forgotten.contains(key), let previous, (pairs[previous]?[key]?.score ?? 0) >= Self.pairQualifies + 1 {
            forgotten.remove(key)
        }
    }

    /// A correction of `word` was undone, or it was tapped in quotes to keep it.
    public mutating func keep(_ word: String) {
        let key = word.lowercased()
        guard Self.isLearnable(key) else { return }
        kept[key, default: 0] += 1
    }

    /// Words never to correct again (lowercased).
    public var keptWords: Set<String> {
        Set(kept.filter { $0.value >= Self.keepAfter }.keys)
    }

    /// The bar stops guessing this word, and what was learned about it goes.
    public mutating func forget(_ word: String) {
        let key = word.lowercased()
        forgotten.insert(key)
        words[key] = nil
        pairs[key] = nil
        for previous in Array(pairs.keys) {
            pairs[previous]?[key] = nil
            if pairs[previous]?.isEmpty == true { pairs[previous] = nil }
        }
    }

    public mutating func forgetAll() {
        self = LearnedWords()
    }

    /// The learned words after `previous` that count as guesses, with the total for that word (all
    /// of them, to turn counts into shares).
    public func followers(of previous: String, day: Int) -> (total: Float, followers: [(String, Float)]) {
        guard let followers = pairs[previous] else { return (0, []) }
        var total: Float = 0
        var qualified: [(String, Float)] = []
        for (key, count) in followers {
            let value = count.value(on: day)
            total += value
            if value >= Self.pairQualifies, !forgotten.contains(key) { qualified.append((key, value)) }
        }
        return (total, qualified)
    }

    /// How the word is written when it isn't plain lowercase ("Daniel"), if that's the usual way.
    public func display(of key: String) -> String? {
        guard let word = words[key], word.capitalUses > word.lowercaseUses else { return nil }
        return word.capitalSpelling
    }

    /// Keeps the store small: the faintest pairs and words go first.
    public mutating func prune(day: Int) {
        if pairCount > Self.maxPairs {
            var all: [(String, String, Float)] = []
            for (previous, followers) in pairs {
                for (key, count) in followers { all.append((previous, key, count.value(on: day))) }
            }
            all.sort { $0.2 < $1.2 }
            for (previous, key, _) in all.prefix(all.count - Self.maxPairs * 4 / 5) {
                pairs[previous]?[key] = nil
                if pairs[previous]?.isEmpty == true { pairs[previous] = nil }
            }
        }
        if words.count > Self.maxWords {
            let faint = words.sorted { $0.value.uses.value(on: day) < $1.value.uses.value(on: day) }
                .prefix(words.count - Self.maxWords * 4 / 5)
            for (key, _) in faint { words[key] = nil }
        }
    }

    /// A short line for the log and the settings: counts only.
    public var summary: String {
        "\(wordCount) words, \(pairCount) word pairs, \(keptWords.count) kept, \(forgotten.count) forgotten"
    }
}

/// Decides when a typed word is learned. A word waits until the next one is finished: if the field
/// still shows it then, it's learned; if it was deleted or changed, it isn't. Dictated words are never
/// learned, and the first word typed after a dictation gets no word before it.
public struct LearningSession: Sendable {
    /// One word to learn.
    public struct Learned: Equatable, Sendable {
        public var word: String
        public var previous: String?
        public var midSentence: Bool
    }

    private var pending: Learned?
    private var wordTyped = false
    private var deletedSincePending = false
    private var afterDictation = false

    public init() {}

    /// Letters were typed, or a whole word went in (a swipe, a word from the bar).
    public mutating func typedWord() {
        wordTyped = true
    }

    /// The delete key changed the text.
    public mutating func deleted() {
        deletedSincePending = true
    }

    /// A word just ended: space, punctuation, return, or a word picked in the bar (it brings its space).
    /// Returns the word before it, now confirmed, if the field still shows it.
    public mutating func wordEnded(textBefore: String?) -> Learned? {
        guard wordTyped else { return nil }
        wordTyped = false
        let tokens = NextWordText.tokens(in: (textBefore ?? "").suffix(200))
        // The word that just ended is the last word, with at most a sentence end after it.
        var index = tokens.count - 1
        if index >= 0, tokens[index] == .sentenceEnd { index -= 1 }
        guard index >= 0, case .word(let word) = tokens[index] else {
            pending = nil
            return nil
        }
        // The word before it (skipping sentence ends and gaps) must be the one waiting.
        var earlierWord: String?
        for token in tokens[..<index].reversed() {
            if case .word(let earlier) = token { earlierWord = earlier; break }
        }
        let confirmed = pending.flatMap { earlierWord?.lowercased() == $0.word.lowercased() ? $0 : nil }
        var previous: String?
        var midSentence = true
        let before: NextWordText.Token? = index > 0 ? tokens[index - 1] : nil
        switch before {
        case .word(let earlier)?: previous = earlier.lowercased()
        case .gap?: previous = nil
        case .sentenceEnd?, nil:
            previous = NextWordContext.sentenceStart
            midSentence = false
        }
        if afterDictation {
            previous = nil
            afterDictation = false
        }
        deletedSincePending = false
        pending = LearnedWords.isLearnable(word) ? Learned(word: word, previous: previous, midSentence: midSentence) : nil
        return confirmed
    }

    /// Dictation is about to type: the word waiting is learned if the field still ends with it.
    public mutating func dictating(textBefore: String?) -> Learned? {
        let confirmed = confirmIfShowing(textBefore)
        pending = nil
        wordTyped = false
        afterDictation = true
        return confirmed
    }

    /// The keyboard closes: the word waiting is learned if the field still ends with it, or if the field
    /// was emptied (a message sent) with no delete since.
    public mutating func closing(textBefore: String?) -> Learned? {
        defer { reset() }
        return confirmIfShowing(textBefore)
    }

    /// Another text field: nothing of the last one can be checked, so the word waiting is learned unless
    /// delete was used after it.
    public mutating func fieldChanged() -> Learned? {
        defer { reset() }
        return deletedSincePending ? nil : pending
    }

    private mutating func reset() {
        pending = nil
        wordTyped = false
        deletedSincePending = false
        afterDictation = false
    }

    private func confirmIfShowing(_ textBefore: String?) -> Learned? {
        guard let pending else { return nil }
        let text = textBefore ?? ""
        var tokens = NextWordText.tokens(in: text.suffix(200))
        // A word being typed right at the cursor isn't the one waiting.
        if let last = text.last, Letters.isWordCharacter(last), case .word? = tokens.last { tokens.removeLast() }
        let words = tokens.compactMap { token -> String? in
            if case .word(let word) = token { return word }
            return nil
        }
        if let last = words.last { return last.lowercased() == pending.word.lowercased() ? pending : nil }
        return deletedSincePending ? nil : pending
    }
}

/// What the bar's next-word guesses did in one keyboard session, for the log: counts only, never a word.
public struct NextWordCounts: Equatable, Sendable {
    /// Times the bar showed guesses.
    public var shown = 0
    /// Guesses tapped, by place in the bar: left, middle (the best), right.
    public var picked = [0, 0, 0]
    public var forgotten = 0
    /// Words learned from typing.
    public var learned = 0

    public init() {}

    /// The log line, with the store's counts (`LearnedWords.summary`) if they're known.
    public func line(store: String?) -> String? {
        let total = picked.reduce(0, +)
        guard shown + total + forgotten + learned > 0 else { return nil }
        return "Next words (counts only): guesses shown \(shown)×, picked \(total) (left \(picked[0]), middle \(picked[1]), "
            + "right \(picked[2])), forgotten \(forgotten), learned \(learned) words"
            + (store.map { "; learned so far: \($0)" } ?? "")
    }
}
