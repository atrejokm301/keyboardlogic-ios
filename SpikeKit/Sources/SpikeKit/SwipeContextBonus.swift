import Foundation

// Beta 20: the words before a swipe help say which word it means. Until then the decoder knew only the
// finger's path and how common each word is, so after "yo" a swipe could still type "creó" (the same
// path as "creo").
//
// A word gains when it is likelier right after these words than it is anywhere: "amo" after "te", "creo"
// after "yo". How much likelier, in bits, is what counts, not how likely: "de" and "the" are likely
// everywhere, and the word lists' counts already say so. A word never seen after these words gains
// nothing and loses nothing. The learned pairs count too, but never for more than half: a wrong word
// left in is learned as well.
//
// Nothing here keeps anything: the words before the cursor are read, used and dropped.

public struct SwipeContextSettings: Equatable, Sendable {
    /// Cost taken off for each bit a word is likelier here than anywhere (the decoder's cost scale:
    /// one step of the word lists' 0–255 counts is 0.035). 0.4 was tuned on half of the public English
    /// swipes and held on the other half, the Spanish ones and everyday sentences (beta 20).
    public var weight: Float = 0.4
    /// At most this many bits count: a rare word that nearly always follows one word mustn't win on
    /// that alone.
    public var mostBits: Float = 6
    /// The learned pairs count n / (n + learnedPull) of what's known here, n being how often the word
    /// before was typed, and never more than `learnedShare`.
    public var learnedPull: Float = 4
    public var learnedShare: Float = 0.5
    /// How common a word counts as when the starter file doesn't know it (only the learned pairs can
    /// lift it).
    public var unknownProbability: Float = 1e-5

    public init() {}

    /// The most any word can gain.
    public var mostBonus: Float { weight * mostBits }
}

public enum SwipeContextBonus {
    /// What each word (lowercased) a swipe could mean gains after `context`: a cost to take off, more
    /// than 0 and at most `settings.mostBonus`. Empty when the words before say nothing.
    /// `language`: which language the last few words lean to (nil: both alike).
    public static func bonuses(after context: NextWordContext?, language: WordLanguage?, table: NextWordTable?,
                               learned: LearnedWords?, day: Int,
                               settings: SwipeContextSettings = SwipeContextSettings()) -> [String: Float] {
        guard let context, let previous = context.previous, settings.weight > 0 else { return [:] }
        var here: [String: Float] = [:]       // how likely each word is right after these words
        var anywhere: [String: Float] = [:]   // and how likely anywhere, the languages mixed alike

        if let table {
            // Both languages, weighted as the bar's next-word guesses weight them.
            var weights: [(WordLanguage, Float)] = []
            for candidate in WordLanguage.allCases {
                var weight: Float = language == nil ? 0.5
                    : (candidate == language ? NextWordGuesser.languageShare : 1 - NextWordGuesser.languageShare)
                if previous != NextWordContext.sentenceStart, table.known(previous, in: candidate) == nil { weight *= 0.1 }
                if let first = context.beforePrevious, first != NextWordContext.sentenceStart,
                   table.known(first, in: candidate) == nil { weight *= 0.3 }
                weights.append((candidate, weight))
            }
            let total = weights.reduce(0) { $0 + $1.1 }
            if total > 0 {
                for (candidate, weight) in weights where weight > 0 {
                    let share = weight / total
                    for (key, probability) in followers(context, previous: previous, in: candidate, table: table) {
                        here[key, default: 0] += share * probability
                    }
                }
                for key in here.keys {
                    var probability: Float = 0
                    for (candidate, weight) in weights where weight > 0 {
                        probability += weight / total * (table.known(key, in: candidate)?.probability ?? 0)
                    }
                    anywhere[key] = probability
                }
            }
        }

        // The learned pairs: what was typed after this word, as a share of everything typed after
        // it.
        if let learned, previous != NextWordContext.name {
            let mine = learned.followers(of: previous, day: day)
            if mine.total > 0 {
                let pull = min(settings.learnedShare, mine.total / (mine.total + settings.learnedPull))
                for (key, score) in mine.followers {
                    here[key] = max(here[key] ?? 0, pull * score / mine.total)
                    if anywhere[key] == nil {
                        var probability: Float = 0
                        if let table {
                            for candidate in WordLanguage.allCases {
                                probability = max(probability, table.known(key, in: candidate)?.probability ?? 0)
                            }
                        }
                        anywhere[key] = probability
                    }
                }
            }
        }

        var bonuses: [String: Float] = [:]
        for (key, probability) in here where probability > 0 {
            let usual = max(anywhere[key] ?? 0, settings.unknownProbability)
            let bits = min(settings.mostBits, log2f(probability / usual))
            if bits > 0 { bonuses[key] = settings.weight * bits }
        }
        return bonuses
    }

    /// For the counts: would the first of `found` (decoded with `bonus`) have been another word without
    /// the words before? Among the words found, with what each gained put back: a plain winner the gains
    /// pushed out of them altogether isn't seen, so the count may come out a little low, never high.
    public static func changedFirst(_ found: [SwipeCandidate], bonus: [String: Float]) -> Bool {
        guard !bonus.isEmpty, let first = found.first else { return false }
        func without(_ candidate: SwipeCandidate) -> Float { candidate.cost + (bonus[candidate.word.lowercased()] ?? 0) }
        let best = found.min { without($0) != without($1) ? without($0) < without($1) : $0.word < $1.word }
        return best?.word != first.word
    }

    /// One language's words after `context`, with how likely each is there. The file keeps only the
    /// commonest followers of each word (and of each pair of words), so a word missing from the pair
    /// list isn't taken as never following it: the likelier of the two lists counts.
    static func followers(_ context: NextWordContext, previous: String, in language: WordLanguage,
                          table: NextWordTable) -> [String: Float] {
        var key = previous
        if context.previousHasCapital, previous != NextWordContext.sentenceStart,
           table.known(previous, in: language)?.predictable != true {
            // A capital mid-sentence on a word the file doesn't know as one: a name.
            key = NextWordContext.name
        }
        var found: [String: Float] = [:]
        for guess in table.followers(of: key, in: language) { found[guess.key] = guess.probability }
        if let first = context.beforePrevious, key == previous {
            for guess in table.followers(of: first, previous, in: language) {
                found[guess.key] = max(found[guess.key] ?? 0, guess.probability)
            }
        }
        return found
    }
}
