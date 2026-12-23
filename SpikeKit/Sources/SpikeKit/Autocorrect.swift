import CoreGraphics
import Foundation

// Build 5's autocorrect. Apple's spelling dictionaries (UITextChecker) supply the words; this file
// decides which word was meant, using where each finger actually came down. Everything here is in
// memory only: no word, guess or tap position is ever written anywhere.

/// The keyboard's two languages, often mixed in the same conversation.
public enum WordLanguage: String, CaseIterable, Sendable {
    case english, spanish
}

/// Apple's spelling dictionaries behind a protocol, so the rules run on the Mac against answers
/// recorded from the real UITextChecker. The keyboard's version wraps UITextChecker.
public protocol SpellingSource {
    func isWord(_ word: String, in language: WordLanguage) -> Bool
    /// Corrections for a misspelled word, best first.
    func guesses(for word: String, in language: WordLanguage) -> [String]
    /// Words that start with `prefix`, most likely first.
    func completions(for prefix: String, in language: WordLanguage) -> [String]
}

/// How common words are, for choosing among Apple's guesses (autocorrect step 2, 2026-12-14): 0–255 on the
/// Android word lists' scale (each step up is 1.15 times as common), whatever the word's capitals; nil for
/// a word the list doesn't have. The keyboard's swipe word list (`SwipeLexicon`) is one.
public protocol WordFrequencies {
    func frequency(of word: String) -> UInt8?
}

/// One character of the word being typed, and how it got there.
public struct TypedLetter: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        /// A finger typed it on the letters page; the point is where it came down (after tap
        /// correction), in the typing view's coordinates.
        case touch(CGPoint)
        /// Chosen exactly: an accent from a hold menu, or an apostrophe from the numbers page.
        case exact
        /// Found in the text field (the cursor came back to a word): treated as a tap on its key's centre.
        case unknown
    }

    public let text: String
    public let origin: Origin

    public init(_ text: String, origin: Origin) {
        self.text = text
        self.origin = origin
    }
}

/// Where each letter key's centre is, to judge how far a tap was from another letter.
public struct LetterKeys: Equatable, Sendable {
    let centres: [Character: CGPoint]
    /// From one key centre to the next: sideways and between rows.
    let pitch: CGSize

    public init(metrics: KeyboardMetrics) {
        var centres: [Character: CGPoint] = [:]
        for key in KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false).keys {
            if case .character(let text) = key.kind, let letter = text.first {
                centres[letter] = CGPoint(x: key.frame.midX, y: key.frame.midY)
            }
        }
        self.centres = centres
        pitch = CGSize(width: metrics.pitch, height: metrics.keyHeight + metrics.rowGap)
    }

    func centre(of letter: Character) -> CGPoint? {
        centres[letter]
    }

    /// Where a tap that typed `letter` here would be on `other` keys: as far from that letter's centre,
    /// counted in keys. For a word half typed when the keyboard changes width (the iPhone Duo opened or
    /// closed, or the phone turned): its taps keep meaning what they meant. Nil for a character with no key.
    public func point(_ point: CGPoint, typed letter: Character, on other: LetterKeys) -> CGPoint? {
        let base = Letters.base(letter)
        guard let from = centre(of: base), let to = other.centre(of: base), pitch.width > 0, pitch.height > 0 else {
            return nil
        }
        return CGPoint(x: to.x + (point.x - from.x) / pitch.width * other.pitch.width,
                       y: to.y + (point.y - from.y) / pitch.height * other.pitch.height)
    }
}

/// Characters as the keys see them.
public enum Letters {
    private static let foldingLocale = Locale(identifier: "en_US_POSIX")

    /// The key a letter lives on: "á" → "a", "Ñ" → "n". Scoring one word calls this hundreds of times,
    /// so plain ASCII (most letters) skips Foundation's folding.
    public static func base(_ character: Character) -> Character {
        if let ascii = character.asciiValue {
            return (65...90).contains(ascii) ? Character(Unicode.Scalar(ascii + 32)) : character
        }
        return String(character).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: foldingLocale)
            .first ?? character
    }

    public static func hasAccent(_ character: Character) -> Bool {
        String(character).lowercased() != String(base(character))
    }

    public static func isApostrophe(_ character: Character) -> Bool {
        character == "'" || character == "’"
    }

    /// Letters and apostrophes make words ("don't"); anything else ends one.
    public static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || isApostrophe(character)
    }
}

/// How likely it is that a run of taps meant a given word. The cost is small when every tap landed
/// near the word's letters, and grows with each tap that was far from its letter, each extra or
/// missing letter, and each changed accent. Taps spread around a key's centre like a bell curve half
/// a key wide, so the letter next door costs about 2 and one two keys away about 8.
public enum TouchAlignment {
    public static let extraLetter = 3.5
    public static let doubledExtraLetter = 2.0
    public static let missingLetter = 2.5
    public static let missingDoubledLetter = 1.5
    public static let missingApostrophe = 0.3
    public static let swappedLetters = 1.5
    public static let addedAccent = 0.3
    public static let changedAccent = 3.0
    public static let notTheChosenLetter = 6.0
    /// Letters that sound the same in Latin American Spanish (and often in English): spelling by ear, not
    /// a slip of the finger, so a fixed cost like a tap on the next key instead of the distance between
    /// keys.
    public static let soundAlike = 2.0
    static let soundAlikePairs: Set<String> = ["sc", "sz", "cz", "bv", "gj", "ck"]
    /// How far taps stray from a key's centre, in keys.
    public static let spread = 0.5

    /// What it costs to read the taps as `word`, letter case ignored.
    public static func cost(of word: String, typed: [TypedLetter], keys: LetterKeys) -> Double {
        let taps = typed.map { (letter: $0.text.first ?? " ", origin: $0.origin) }
        let target = Array(word)
        let n = taps.count, m = target.count
        var table = [[Double]](repeating: [Double](repeating: .infinity, count: m + 1), count: n + 1)
        table[0][0] = 0
        for i in 0...n {
            for j in 0...m where i > 0 || j > 0 {
                var best = Double.infinity
                if i > 0, j > 0 {
                    best = table[i - 1][j - 1] + match(taps[i - 1], target[j - 1], keys)
                }
                if i > 0 {
                    let doubled = i > 1 && Letters.base(taps[i - 1].letter) == Letters.base(taps[i - 2].letter)
                    best = min(best, table[i - 1][j] + (doubled ? doubledExtraLetter : extraLetter))
                }
                if j > 0 {
                    best = min(best, table[i][j - 1] + missing(target, at: j - 1))
                }
                if i > 1, j > 1,
                   Letters.base(taps[i - 1].letter) == Letters.base(target[j - 2]),
                   Letters.base(taps[i - 2].letter) == Letters.base(target[j - 1]) {
                    best = min(best, table[i - 2][j - 2] + swappedLetters
                               + match(taps[i - 2], target[j - 1], keys) + match(taps[i - 1], target[j - 2], keys))
                }
                table[i][j] = best
            }
        }
        return table[n][m]
    }

    /// The cost of reading the taps as exactly what was typed.
    public static func literalCost(_ typed: [TypedLetter], keys: LetterKeys) -> Double {
        typed.reduce(0) { total, letter in
            total + match((letter.text.first ?? " ", letter.origin), letter.text.first ?? " ", keys)
        }
    }

    private static func missing(_ target: [Character], at index: Int) -> Double {
        if Letters.isApostrophe(target[index]) { return missingApostrophe }
        if index > 0, Letters.base(target[index]) == Letters.base(target[index - 1]) { return missingDoubledLetter }
        return missingLetter
    }

    private static func match(_ tap: (letter: Character, origin: TypedLetter.Origin), _ wanted: Character,
                              _ keys: LetterKeys) -> Double {
        let typedBase = Letters.base(tap.letter), wantedBase = Letters.base(wanted)
        var cost: Double
        switch tap.origin {
        case .touch(let point):
            cost = distanceCost(point, wantedBase, keys)
        case .unknown:
            cost = keys.centre(of: typedBase).map { distanceCost($0, wantedBase, keys) }
                ?? (typedBase == wantedBase ? 0 : notTheChosenLetter)
        case .exact:
            cost = typedBase == wantedBase ? 0 : notTheChosenLetter
        }
        if typedBase != wantedBase, soundsAlike(typedBase, wantedBase) {
            cost = min(cost, soundAlike)
        }
        if typedBase == wantedBase {
            if String(tap.letter).lowercased() != String(wanted).lowercased() {
                // Same key: either the word adds an accent that was skipped (common, cheap), or an
                // accent was typed that the word doesn't have (deliberate, expensive).
                cost += !Letters.hasAccent(tap.letter) && Letters.hasAccent(wanted) ? addedAccent : changedAccent
            }
        } else if Letters.hasAccent(wanted) {
            cost += addedAccent
        }
        return cost
    }

    static func soundsAlike(_ a: Character, _ b: Character) -> Bool {
        soundAlikePairs.contains(String([a, b])) || soundAlikePairs.contains(String([b, a]))
    }

    private static func distanceCost(_ point: CGPoint, _ letter: Character, _ keys: LetterKeys) -> Double {
        guard let centre = keys.centre(of: letter) else { return notTheChosenLetter }
        let dx = Double((point.x - centre.x) / keys.pitch.width)
        let dy = Double((point.y - centre.y) / keys.pitch.height)
        return (dx * dx + dy * dy) / (2 * spread * spread)
    }
}

/// Small fixed rules about words.
public enum WordRules {
    /// English contractions typed without the apostrophe. Applied like Apple's keyboard does, even
    /// when the plain form is a rare word ("wont", "cant") or a Spanish-dictionary oddity ("im").
    /// Common words that only look like contractions ("ill", "id", "its", "lets", "were", "well",
    /// "hell", "shell") are left alone.
    static let contractions: [String: String] = [
        "i": "I", "im": "I'm", "ive": "I've",
        "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "cant": "can't", "wont": "won't",
        "isnt": "isn't", "arent": "aren't", "wasnt": "wasn't", "werent": "weren't",
        "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't",
        "wouldnt": "wouldn't", "couldnt": "couldn't", "shouldnt": "shouldn't", "mustnt": "mustn't",
        "youre": "you're", "youve": "you've", "youll": "you'll", "youd": "you'd",
        "theyre": "they're", "theyve": "they've", "theyll": "they'll", "theyd": "they'd",
        "weve": "we've", "hes": "he's", "shes": "she's",
        "thats": "that's", "whats": "what's", "wheres": "where's", "whos": "who's",
        "theres": "there's", "heres": "here's", "aint": "ain't", "yall": "y'all",
    ]

    public static func contraction(for lowercased: String) -> String? {
        contractions[lowercased]
    }

    /// The typed word's capitals carried over to a suggestion: "Teh" → "The", "TEH" → "THE". A
    /// lowercase word keeps the dictionary's capitals ("im" → "I'm").
    public static func transferCase(from typed: String, to word: String) -> String {
        if isAllCaps(typed) { return word.uppercased() }
        if let first = typed.first, first.isUppercase, let wordFirst = word.first {
            return String(wordFirst).uppercased() + word.dropFirst()
        }
        return word
    }

    /// Two or more letters, all capitals: an acronym or shouting, never corrected.
    public static func isAllCaps(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter)
        return letters.count >= 2 && letters.allSatisfy(\.isUppercase)
    }

    /// Salvadoran (and Argentine) "vos" verb forms, which Apple's Spanish dictionary doesn't know:
    /// "tenés"/"tenes" (tener), "querés" (querer), "decís" (decir), and the commands "vení" (venir),
    /// "tené" (tener). A word counts if taking off -as/-es/-is and adding -ar/-er/-ir, or adding an
    /// -r, gives a real Spanish verb. Accents are ignored, since they're often skipped.
    public static func looksLikeVoseo(_ word: String, isSpanishWord: (String) -> Bool) -> Bool {
        let plain = word.lowercased().folding(options: .diacriticInsensitive, locale: spanishLocale)
        guard plain.count >= 4, plain.allSatisfy(\.isLetter) else { return false }
        if ["as", "es", "is"].contains(where: plain.hasSuffix) {
            let stem = String(plain.dropLast(2))
            if ["ar", "er", "ir"].contains(where: { isSpanishWord(stem + $0) }) { return true }
        }
        if isCommand(plain, isSpanishWord) { return true }
        // A command with pronouns on the end: "dejame" (dejar), "fijate" (fijar), "decimelo" (decir). The
        // verb keeps at least three letters ("selos" is "celos" spelt by ear, not "se" + "los"), except
        // oír and dar: "oime", "oinos", "danoslo".
        var stem = plain
        for _ in 0..<2 {
            guard let pronoun = enclitics.first(where: {
                stem.hasSuffix($0) && (stem.count - $0.count >= 3 || shortCommands.contains(String(stem.dropLast($0.count))))
            }) else { break }
            stem = String(stem.dropLast(pronoun.count))
            if shortCommands.contains(stem) || isCommand(stem, isSpanishWord) { return true }
        }
        return false
    }

    /// A vos command with "nos" on the end reads like the "we" form with an m: "avisanos" (let us know)
    /// and "avisamos" (we let know) differ only in n and m, which are neighbours. The "-mos" word, if
    /// it's a real Spanish word, for the finger to decide between them.
    public static func nosTwin(of word: String, isSpanishWord: (String) -> Bool) -> String? {
        let plain = word.lowercased().folding(options: .diacriticInsensitive, locale: spanishLocale)
        guard plain.count == word.count, plain.hasSuffix("nos"), plain.allSatisfy(\.isLetter) else { return nil }
        let stem = String(plain.dropLast(3))
        guard stem.count >= 3, isCommand(stem, isSpanishWord), isSpanishWord(stem + "mos") else { return nil }
        return transferCase(from: word, to: stem + "mos")
    }

    private static let spanishLocale = Locale(identifier: "es")
    /// Two-letter vos commands that take pronouns: oí (oír; "oir" isn't a word without its accent) and
    /// da (dar).
    private static let shortCommands: Set<String> = ["oi", "da"]
    /// Pronouns that attach to the end of a command, longest first.
    private static let enclitics = ["nos", "los", "las", "les", "me", "te", "se", "lo", "la", "le"]

    /// A vos command is the verb without its final r: vení (venir), tené (tener), dejá (dejar).
    private static func isCommand(_ plain: String, _ isSpanishWord: (String) -> Bool) -> Bool {
        guard let last = plain.last, "aei".contains(last) else { return false }
        return isSpanishWord(plain + "r")
    }

    /// The word right before the cursor ("" after a space or punctuation).
    public static func trailingWord(in text: String?) -> String {
        guard let text else { return "" }
        return String(text.reversed().prefix(while: Letters.isWordCharacter).reversed())
    }
}

/// Which language the last few words were in, if they lean one way.
public enum LanguageGuess {
    public static func language(of textBefore: String?, source: SpellingSource, lookBack: Int = 6) -> WordLanguage? {
        guard let textBefore else { return nil }
        let pieces: [Substring] = textBefore.split(whereSeparator: { (character: Character) in
            !Letters.isWordCharacter(character)
        })
        let words: [String] = pieces.suffix(lookBack).filter { $0.count >= 2 }.map { String($0) }
        var english = 0, spanish = 0
        for word in words {
            let isEnglish = source.isWord(word, in: .english), isSpanish = source.isWord(word, in: .spanish)
            if isEnglish && !isSpanish { english += 1 } else if isSpanish && !isEnglish { spanish += 1 }
        }
        if english == spanish { return nil }
        return english > spanish ? .english : .spanish
    }
}

/// Apple's lexicon for keyboards: names from Contacts and text replacements (Settings › General ›
/// Keyboard › Text Replacement), plus the personal dictionary (build 13). Kept in memory only.
public struct UserLexicon: Equatable, Sendable {
    /// Lowercased words that are never corrected (contact names, the personal dictionary's words).
    public var knownWords: Set<String>
    /// Shortcut (lowercased) → what replaces it when a space follows.
    public var replacements: [String: String]
    /// The personal dictionary's words: offered while typing, and as fixes for near-misses.
    public private(set) var own = OwnWords.none

    public init(knownWords: Set<String> = [], replacements: [String: String] = [:]) {
        self.knownWords = knownWords
        self.replacements = replacements
    }

    /// This lexicon with the personal dictionary added. Call it on iOS's lexicon each time the
    /// dictionary changes (calling it on a result would keep the old dictionary's protected words).
    public func adding(_ dictionary: PersonalDictionary) -> UserLexicon {
        adding(OwnWords(dictionary))
    }

    /// The same with the dictionary already worked out (the keyboard does that off the main thread).
    public func adding(_ own: OwnWords) -> UserLexicon {
        var lexicon = self
        lexicon.knownWords.formUnion(own.protected)
        lexicon.own = own
        return lexicon
    }

    /// From UILexicon's entries: an entry whose input is its own text is a name; any other is a text
    /// replacement. Shortcuts with spaces can't be typed as one word and are skipped.
    public init(entries: [(userInput: String, documentText: String)]) {
        self.init()
        for entry in entries where !entry.userInput.isEmpty {
            if entry.userInput == entry.documentText {
                knownWords.insert(entry.userInput.lowercased())
            } else if !entry.userInput.contains(" ") {
                replacements[entry.userInput.lowercased()] = entry.documentText
            }
        }
    }
}

/// What the suggestion bar shows for the word being typed.
public struct SuggestionStrip: Equatable, Sendable {
    /// The word as typed; empty when no word is being typed.
    public var typed: String
    /// What a space (or return or punctuation) will put in place of the typed word, if anything.
    public var correction: String?
    /// More words to offer, best first.
    public var others: [String]

    public static let empty = SuggestionStrip(typed: "", correction: nil, others: [])

    public init(typed: String, correction: String?, others: [String]) {
        self.typed = typed
        self.correction = correction
        self.others = others
    }

    /// The bar's three slots: the typed word, then the correction (or the best other word), then the next.
    public var slots: (typed: String?, middle: String?, right: String?) {
        guard !typed.isEmpty else { return (nil, nil, nil) }
        let rest = (correction.map { [$0] } ?? []) + others
        return (typed, rest.first, rest.dropFirst().first)
    }
}

/// Decides the suggestion bar and the autocorrection for the word being typed.
public struct Autocorrector {
    /// A guess is applied automatically only if its cost (beyond the typed word's own) is at most this:
    /// one tap on a neighbouring key, one missing letter, two swapped letters, or skipped accents and
    /// apostrophes. An extra letter or two mistakes is offered in the bar instead.
    public static let applyThreshold = 3.0
    /// Each step down Apple's list of guesses costs this much.
    public static let rankCost = 0.25
    /// A guess in the other language than the last few words costs this much.
    public static let otherLanguageCost = 1.5
    /// For a typed word that starts a common word ("grac" → "gracias"), more of it may still be coming,
    /// so only small fixes are applied by themselves: accents and apostrophes, not other letters. A rare
    /// word doesn't count: "thw" starts "thwart", but it's still fixed to "the".
    public static let partialWordApplyThreshold = 1.0
    /// Words longer than this don't get accent variants offered (they're rarely ambiguous).
    static let accentVariantMaxLength = 8

    // Step 2, only with `frequencies`. Tuned on a typing test bench, with Spanish not allowed to get
    // worse.
    /// Each step of how common a guess is (1.15 times as common) is worth this much cost when choosing
    /// among the guesses: "abot" becomes "about" (frequency 168), not "abbot" (105).
    public static let frequencyStepCost = 0.2 * log(1.15)
    /// A guess as common as this costs nothing extra; personal words and contact names count as
    /// this common at least (as common as "sure" or "gracias").
    public static let ownWordFrequency = 150.0
    /// A guess the list doesn't have, or flags as possibly offensive, counts as this common.
    public static let unlistedFrequency = 20.0
    /// Deciding whether to apply the best guess: each step rarer than this costs `frequencyStepCost` more,
    /// so a rare guess needs a closer match. A common one never gets an easier pass than before.
    public static let rareFrequency = 80.0

    public let source: SpellingSource
    public var keys: LetterKeys
    public var lexicon: UserLexicon
    /// Which language's completions come first when the last few words don't say.
    public var defaultLanguage: WordLanguage = .spanish
    /// Step 2: how common words are (the keyboard's word list). Nil keeps the scoring exactly as before.
    public var frequencies: WordFrequencies?
    /// Step 2: a guess that only adds a last letter to a word of 5 letters or more ("airpor" → "airport") is
    /// a slip like any other, and may be applied. Shorter words keep the old rule: on the bench they were
    /// mostly the first half of a word split by the space bar ("tha k" for "thank" became "that k"), and a
    /// short word has several one-letter endings. Off, a guess that adds letters at the end is only offered
    /// (more may be coming).
    public var fixesLastLetter = false
    /// The shortest word `fixesLastLetter` adds a letter to. On the bench, all lengths: 19 slips fixed and
    /// 15 words wrongly changed (13 of them halves of a split word, 3 or 4 letters); 5 letters or more:
    /// 9 fixed, 1 wrongly changed.
    static let lastLetterMinimumLength = 5
    /// Step 2: a guess that only takes away typed accents ("digás" → "digas") is offered, never applied.
    /// Typing an accent takes a long press, so it was meant: on the bench every such change was wrong,
    /// most of them vos forms (digás, hagás, vayás, llegués, seás).
    public var keepsTypedAccents = false

    public init(source: SpellingSource, keys: LetterKeys, lexicon: UserLexicon = UserLexicon()) {
        self.source = source
        self.keys = keys
        self.lexicon = lexicon
    }

    /// - Parameters:
    ///   - textBefore: the text before the word (the word itself not included).
    ///   - autocorrect: the setting, and off when the field asks for no corrections.
    ///   - rejected: words (lowercased) put back after a correction; never corrected again.
    public func strip(for typed: [TypedLetter], textBefore: String?, autocorrect: Bool,
                      rejected: Set<String> = []) -> SuggestionStrip {
        let word = typed.map(\.text).joined()
        guard !word.isEmpty else { return .empty }
        let lower = word.lowercased()
        let language = LanguageGuess.language(of: textBefore, source: source)
        let isKnown = lexicon.knownWords.contains(lower)
            || WordLanguage.allCases.contains { source.isWord(word, in: $0) || source.isWord(lower, in: $0) }
        let mayCorrect = autocorrect && !rejected.contains(lower) && !WordRules.isAllCaps(word)
        var correction: String?
        var others: [String] = []

        if mayCorrect, let replacement = lexicon.replacements[lower] {
            correction = replacement
        } else if mayCorrect, !lexicon.own.protected.contains(lower), let contraction = WordRules.contraction(for: lower) {
            // Not for a personal word: "yall" in the dictionary stays "yall".
            correction = WordRules.transferCase(from: word, to: contraction)
        }

        let longer = completions(of: word, language: language)
        // Personal words starting with what was typed (build 13).
        let own = ownCompletions(of: word)
        var twins: [String] = []
        // A vos command with "nos" whose n was tapped on the edge next to m: the "-mos" word is offered
        // first, never applied (the command stays as typed). Not after English words.
        let twin = language == .english ? nil : nosSlipTwin(for: typed, word: word, textBefore: textBefore)
        if isKnown {
            if language != .english, source.isWord(word, in: .spanish) || source.isWord(lower, in: .spanish) {
                twins = accentVariants(of: word)
            }
            others = longer.words
        } else {
            let guesses = scoredGuesses(for: typed, word: word, language: language)
            let threshold = longer.startsCommonWord ? Self.partialWordApplyThreshold : Self.applyThreshold
            if correction == nil, mayCorrect, isEligible(word, textBefore: textBefore),
               let best = guesses.first, !best.changesCapitals, !best.onlyAccents, best.applyCost <= threshold,
               !onlyAddsLetters(best.word, to: word),
               !(keepsTypedAccents && Self.onlyRemovesAccents(best.word, from: word)) {
                correction = best.word
            }
            // Mid-word, the longer words are the likely ones, so they come first in the bar.
            others = correction == nil && longer.startsCommonWord
                ? longer.words + guesses.map(\.word)
                : guesses.map(\.word) + longer.words
        }
        // One of the bar's two places is for a personal word, never both: with the starter lists loaded (550
        // words) those words took "sí" off the bar after "si" and "que" after "q". Half-typed, the personal
        // word comes first. After a whole everyday word the accent twin does, or else the likeliest longer
        // word, and the personal word follows.
        if isKnown {
            let everyday = twins.isEmpty ? Array(others.prefix(1)) : []
            others = twins + everyday + own.prefix(1) + others.dropFirst(everyday.count) + own.dropFirst()
        } else {
            others = own.prefix(1) + others + own.dropFirst()
        }
        if let twin { others.insert(twin, at: 0) }
        // Each word once, and never the typed word itself. "Daniel" for "daniel" is a different
        // word.
        var seen: Set<String> = [word]
        if let correction { seen.insert(correction) }
        others = others.filter { seen.insert($0).inserted }
        // …and a near-miss of another personal word (a guess) waits behind the everyday words too.
        if !own.isEmpty {
            var ownShown = false
            var behind: [String] = []
            others = others.filter { other in
                guard lexicon.own.single.contains(other.lowercased()) else { return true }
                if ownShown { behind.append(other) }
                defer { ownShown = true }
                return !ownShown
            } + behind
        }
        return SuggestionStrip(typed: word, correction: correction, others: Array(others.prefix(2)))
    }

    /// Guesses-based corrections are applied only to words that look like typing slips (see
    /// `looksLikeASlip`) and aren't a "vos" verb form, whatever language came before: the two get
    /// mixed ("wait, dejame ver").
    private func isEligible(_ word: String, textBefore: String?) -> Bool {
        guard looksLikeASlip(word, textBefore: textBefore) else { return false }
        return !WordRules.looksLikeVoseo(word) { source.isWord($0, in: .spanish) }
    }

    /// Three or more letters, nothing but letters, and not capitalised in mid-sentence (probably a name).
    private func looksLikeASlip(_ word: String, textBefore: String?) -> Bool {
        guard word.count >= 3, word.allSatisfy(\.isLetter) else { return false }
        if let first = word.first, first.isUppercase,
           !AutoCapitalization.shouldCapitalize(before: textBefore, mode: .sentences) {
            return false
        }
        return true
    }

    /// How far toward m an n must land to count as a slip off m: this share of the way from n's centre
    /// to m's (0.5 is the line between the keys), so only n's edge next to m.
    static let nosSlipEdge: CGFloat = 0.35

    /// "avisanos" or "avisamos"? Only the finger can hint (`WordRules.nosTwin`): an n tapped on its edge
    /// next to m may have been a slip, so the "-mos" word is offered; anywhere else on n, it isn't.
    private func nosSlipTwin(for typed: [TypedLetter], word: String, textBefore: String?) -> String? {
        guard typed.count == word.count, typed.count >= 3, looksLikeASlip(word, textBefore: textBefore),
              let twin = WordRules.nosTwin(of: word, isSpanishWord: { source.isWord($0, in: .spanish) }),
              case .touch(let point) = typed[typed.count - 3].origin,
              let n = keys.centre(of: "n"), let m = keys.centre(of: "m") else { return nil }
        let dx = m.x - n.x, dy = m.y - n.y
        let along = ((point.x - n.x) * dx + (point.y - n.y) * dy) / (dx * dx + dy * dy)
        return along >= Self.nosSlipEdge ? twin : nil
    }

    /// A guess that only adds letters at the end is a completion: more may be coming, so it's offered,
    /// never applied. With `fixesLastLetter`, one letter added to a long enough word is a slip.
    private func onlyAddsLetters(_ guess: String, to word: String) -> Bool {
        guard guess.lowercased().hasPrefix(word.lowercased()) else { return false }
        return !(fixesLastLetter && guess.count == word.count + 1 && word.count >= Self.lastLetterMinimumLength)
    }

    /// The guess only takes away accents (or a tilde) that were typed: "digás" → "digas".
    static func onlyRemovesAccents(_ guess: String, from word: String) -> Bool {
        let typed = Array(word.lowercased()), fixed = Array(guess.lowercased())
        guard typed.count == fixed.count, typed != fixed else { return false }
        return zip(typed, fixed).allSatisfy { t, g in t == g || (Letters.base(t) == Letters.base(g) && !Letters.hasAccent(g)) }
    }

    /// The guess differs from what was typed by apostrophes only ("hed" → "he'd", "im" → "I'm"): every
    /// letter of it was typed, so how common it is may help it but never counts against it.
    static func differsOnlyByApostrophes(_ guess: String, from word: String) -> Bool {
        let guess = guess.lowercased(), word = word.lowercased()
        return guess != word && guess.filter { !Letters.isApostrophe($0) } == word.filter { !Letters.isApostrophe($0) }
    }

    private struct ScoredGuess {
        let word: String
        /// What the guesses are sorted by.
        let cost: Double
        /// What deciding to apply it goes by: the same, except for a rare word with `frequencies`.
        var applyCost: Double
        let changesCapitals: Bool
        /// A personal word that differs from the typed one only by accents: offered, never applied
        /// (accents are often left out on purpose).
        var onlyAccents = false
    }

    /// Own words this much longer or shorter than the typed word are still scored as near-misses, and
    /// at most this many of the typed word's letters may be missing from one (and of its letters from the
    /// typed word): two slips. Anything further is not what a slip meant, and is never scored.
    static let ownGuessLengthSlack = 2
    static let ownGuessLetterSlack = 2

    /// Personal words that start with what was typed (ignoring capitals and accents), shortest
    /// first, with the typed word's capitals. The typed word itself isn't offered back.
    private func ownCompletions(of word: String) -> [String] {
        guard !lexicon.own.words.isEmpty, word.allSatisfy(Letters.isWordCharacter) else { return [] }
        let folded = Self.fold(word)
        let lower = word.lowercased()
        return lexicon.own.words
            .filter { $0.folded.hasPrefix(folded) && $0.lower != lower }
            .sorted { $0.count != $1.count ? $0.count < $1.count : $0.text < $1.text }
            .prefix(3)
            .map { shown($0, for: word) }
    }

    /// A personal word as it shows for what was typed: with the typed word's capitals, like any
    /// suggestion. But an entry with a capital that is also an everyday word in lowercase ("Hechos" the
    /// book, "hechos" the facts; or "Cipote" saved from a sentence start) follows a lowercase typed word:
    /// no capital was typed, so none is put in. A name that only exists capitalised ("Jehová") keeps it.
    private func shown(_ own: OwnWords.Word, for word: String) -> String {
        if own.onlyFirstCapital, word.first?.isLowercase == true, everyday.isWord(own.lower, source: source) {
            return own.lower
        }
        return WordRules.transferCase(from: word, to: own.text)
    }

    /// Whether a word is in Apple's dictionaries in lowercase, asked once per word (the answer is kept).
    private final class EverydayWords: @unchecked Sendable {
        private var answers: [String: Bool] = [:]
        private let lock = NSLock()

        func isWord(_ lower: String, source: SpellingSource) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if let known = answers[lower] { return known }
            let answer = WordLanguage.allCases.contains { source.isWord(lower, in: $0) }
            answers[lower] = answer
            return answer
        }
    }

    private let everyday = EverydayWords()

    /// For comparing typed letters with a word: no capitals, no accents.
    static func fold(_ word: String) -> String {
        String(word.map(Letters.base))
    }

    /// Apple's guesses in both languages, scored by the taps and sorted, best first. Words with spaces
    /// ("a saber") or added hyphens are left out: they're rarely what a slip meant.
    private func scoredGuesses(for typed: [TypedLetter], word: String, language: WordLanguage?) -> [ScoredGuess] {
        let lower = word.lowercased()
        let literal = TouchAlignment.literalCost(typed, keys: keys)
        var best: [String: ScoredGuess] = [:]
        for guessLanguage in WordLanguage.allCases {
            for (rank, guess) in source.guesses(for: lower, in: guessLanguage).enumerated() {
                guard !guess.contains(" "), word.contains("-") || !guess.contains("-") else { continue }
                var cost = TouchAlignment.cost(of: guess, typed: typed, keys: keys) - literal
                    + Double(rank) * Self.rankCost
                if let language, guessLanguage != language { cost += Self.otherLanguageCost }
                var applyCost = cost
                // Step 2: how common the guess is. Personal words and contact names count as common
                // ones.
                if let frequencies {
                    var frequency = frequencies.frequency(of: guess).map(Double.init) ?? Self.unlistedFrequency
                    if lexicon.knownWords.contains(guess.lowercased()) { frequency = max(frequency, Self.ownWordFrequency) }
                    let step = (Self.ownWordFrequency - frequency) * Self.frequencyStepCost
                    if Self.differsOnlyByApostrophes(guess, from: word) {
                        cost += min(0, step)
                    } else {
                        cost += step
                        applyCost += max(0, (Self.rareFrequency - frequency) * Self.frequencyStepCost)
                    }
                }
                let shown = WordRules.transferCase(from: word, to: guess)
                let scored = ScoredGuess(word: shown, cost: cost, applyCost: applyCost,
                                         changesCapitals: shown != WordRules.transferCase(from: word, to: guess.lowercased()))
                if let existing = best[shown.lowercased()], existing.cost <= cost { continue }
                best[shown.lowercased()] = scored
            }
        }
        // Personal words, scored the same way by the taps (no rank or language cost). Only the ones within
        // two slips of what was typed, judged by length and letters first: scoring every word of a
        // 5,000-word dictionary took 15 ms a keystroke on average and up to 84.
        let folded = Self.fold(word)
        let letters = OwnWords.letterBits(folded)
        let count = word.count
        for own in lexicon.own.words
        where abs(own.count - count) <= Self.ownGuessLengthSlack
            && (letters & ~own.letters).nonzeroBitCount <= Self.ownGuessLetterSlack
            && (own.letters & ~letters).nonzeroBitCount <= Self.ownGuessLetterSlack
            && own.lower != lower && !own.hasHyphen {
            // A word Apple guessed too keeps Apple's score and rules.
            if best[own.lower] != nil { continue }
            let cost = TouchAlignment.cost(of: own.text, typed: typed, keys: keys) - literal
            let shown = shown(own, for: word)
            var scored = ScoredGuess(word: shown, cost: cost, applyCost: cost,
                                     changesCapitals: shown != WordRules.transferCase(from: word, to: own.lower)
                                         && own.text.first?.isUppercase != true)
            scored.onlyAccents = own.folded == folded
            best[own.lower] = scored
        }
        return best.values.sorted { $0.cost != $1.cost ? $0.cost < $1.cost : $0.word < $1.word }
    }

    /// For a real Spanish word with an accented twin ("como"/"cómo", "esta"/"está"), the twin, to tap.
    /// Not offered when the last few words were English.
    private func accentVariants(of word: String) -> [String] {
        guard word.count <= Self.accentVariantMaxLength, word.allSatisfy(\.isLetter) else { return [] }
        let base = word.map(Letters.base)
        return source.guesses(for: word.lowercased(), in: .spanish)
            .filter { $0.count == word.count && $0.map(Letters.base) == base && $0.lowercased() != word.lowercased() }
            .map { WordRules.transferCase(from: word, to: $0) }
    }

    /// Longer words starting with what was typed, the last few words' language first, with the typed
    /// word's capitals; and whether the likeliest ordinary (lowercase) one is a common word, which means
    /// the typed word may be one still being typed. Names don't count: "teh" starting "Tehran" says
    /// nothing. Apple lists completions likeliest first, so a word among the first few for its own
    /// first two letters ("gracias" for "gr") is a common one; "thwart" for "th" isn't.
    private func completions(of word: String, language: WordLanguage?) -> (words: [String], startsCommonWord: Bool) {
        guard word.allSatisfy(Letters.isWordCharacter) else { return ([], false) }
        let first = language ?? defaultLanguage
        let order: [WordLanguage] = first == .spanish ? [.spanish, .english] : [.english, .spanish]
        let lists = order.map { language in
            source.completions(for: word.lowercased(), in: language).filter { $0.count > word.count }
        }
        var merged: [String] = []
        for index in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count { merged.append(list[index]) }
        }
        let startsCommonWord = zip(order, lists).contains { language, list in
            guard let likeliest = list.first(where: { $0.first?.isLowercase == true }) else { return false }
            return source.completions(for: String(likeliest.prefix(2)).lowercased(), in: language).contains(likeliest)
        }
        return (merged.map { WordRules.transferCase(from: word, to: $0) }, startsCommonWord)
    }
}
