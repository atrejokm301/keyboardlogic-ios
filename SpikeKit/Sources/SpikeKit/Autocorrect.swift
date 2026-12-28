import CoreGraphics
import Foundation

// Build 5's autocorrect, on the keyboard's own dictionary since beta 53 (`KeyboardDictionary`; Apple's UITextChecker supplied the
// words until then). This file decides which word the user meant, using where each finger actually came down. Everything here is
// in memory only: no word, guess or tap position is ever written anywhere.

/// The keyboard's two languages, often mixed in the same conversation.
public enum WordLanguage: String, CaseIterable, Sendable {
    case english, spanish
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
    /// Beta 53: one finger on two keys at once ("hgola"): an extra letter whose key is next to the one before or after it.
    public static let rolledExtraLetter = 2.2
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
    /// Beta 53: two words with no space between them.
    public static let missedSpace = 1.5
    /// How far taps stray from a key's centre, in keys.
    public static let spread = 0.5

    /// What it costs to read the taps as `word`, letter case ignored.
    public static func cost(of word: String, typed: [TypedLetter], keys: LetterKeys) -> Double {
        let taps = typed.map { (letter: $0.text.first ?? " ", origin: $0.origin) }
        let target = Array(word)
        let n = taps.count, m = target.count
        let extra = extraCosts(taps, keys: keys)
        var table = [[Double]](repeating: [Double](repeating: .infinity, count: m + 1), count: n + 1)
        table[0][0] = 0
        for i in 0...n {
            for j in 0...m where i > 0 || j > 0 {
                var best = Double.infinity
                if i > 0, j > 0 {
                    best = table[i - 1][j - 1] + match(taps[i - 1], target[j - 1], keys)
                }
                if i > 0 { best = min(best, table[i - 1][j] + extra[i - 1]) }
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

    /// What it costs to take each tap for one too many.
    static func extraCosts(_ taps: [(letter: Character, origin: TypedLetter.Origin)], keys: LetterKeys) -> [Double] {
        let letters = taps.map { Letters.base($0.letter) }, centres = letters.map(keys.centre(of:))
        func touching(_ a: Int, _ b: Int) -> Bool {
            guard letters.indices.contains(b), letters[a] != letters[b], let from = centres[a], let to = centres[b] else { return false }
            let dx = (from.x - to.x) / keys.pitch.width, dy = (from.y - to.y) / keys.pitch.height
            return dx * dx + dy * dy < 1.6   // the key beside it, or half over it in the next row
        }
        return taps.indices.map { tap in
            if tap > 0, letters[tap] == letters[tap - 1] { return doubledExtraLetter }
            if case .exact = taps[tap].origin { return extraLetter }   // picked from a hold menu: no slip
            return touching(tap, tap - 1) || touching(tap, tap + 1) ? rolledExtraLetter : extraLetter
        }
    }

    /// Beta 53: what it costs to read a letter as the space bar, which lies right under the bottom row: by how far down the finger
    /// came, beyond the letter's own cost. Nil for a letter that isn't just above it.
    static func spaceCost(of tap: TypedLetter, keys: LetterKeys) -> Double? {
        guard let letter = tap.text.first.map(Letters.base), "xcvbnm".contains(letter), let centre = keys.centre(of: letter) else { return nil }
        guard case .touch(let point) = tap.origin else { return tap.origin == .unknown ? 1 / (2 * spread * spread) : nil }
        let down = Double((centre.y + keys.pitch.height - point.y) / keys.pitch.height)
        return down * down / (2 * spread * spread) - match((letter, tap.origin), letter, keys)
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

    static func match(_ tap: (letter: Character, origin: TypedLetter.Origin), _ wanted: Character,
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
        // Beta 53
        "hed": "he'd", "itll": "it'll", "thatll": "that'll", "itd": "it'd", "whatll": "what'll", "wholl": "who'll", "whod": "who'd",
        "shouldve": "should've", "couldve": "could've", "wouldve": "would've", "mightve": "might've", "mustve": "must've",
        "oclock": "o'clock", "maam": "ma'am",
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

    /// Salvadoran (and Argentine) "vos" verb forms, many of which no list has without their accent:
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

    /// What stands right before the word makes it part of something else: "#nofilter", "@familytime", "a/b", "file_name", "3pm".
    public static func isPartOfAName(after textBefore: String?) -> Bool {
        guard let last = textBefore?.last else { return false }
        return "#@/\\_&=+~%$".contains(last) || last.isNumber
    }

    /// The word right before the cursor ("" after a space or punctuation).
    public static func trailingWord(in text: String?) -> String {
        guard let text else { return "" }
        return String(text.reversed().prefix(while: Letters.isWordCharacter).reversed())
    }
}

/// What iOS hands a keyboard of the user's own: names from Contacts and the user's text replacements (Settings › General ›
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

/// What the keyboard knows about the moment, beyond the letters.
public struct WritingContext: Equatable, Sendable {
    /// Which language is being written (`SwipeLean`: above 0 Spanish, below 0 English). Nil: from the text before the word.
    public var lean: Float?
    /// What the words before make likelier (`SwipeContextBonus`, with `Autocorrector.contextSettings`). Nil: from the starter
    /// file alone, without the user's own pairs.
    public var bonus: [String: Float]?
    /// How often the user has written the typed word themselves (`LearnedWords`, fading).
    public var uses: Float
    /// The words the user writes oftener than people do, and by how much (`SwipeHabits.gains`, natural log): where two words are
    /// about as likely, the user's is the one ("ahorta": "ahorita").
    public var habits: [String: Float]

    public init(lean: Float? = nil, bonus: [String: Float]? = nil, uses: Float = 0, habits: [String: Float] = [:]) {
        self.lean = lean
        self.bonus = bonus
        self.uses = uses
        self.habits = habits
    }
}

/// Decides the suggestion bar and the autocorrection for the word being typed.
///
/// Beta 53: every word is weighed two ways. The user meant exactly what the user typed, which is likelier the commoner that
/// is ("idk", "Ken"); or the user's finger slipped on the way to another word, which is likelier the commoner that word is,
/// the nearer the taps are to it, and the better it fits the language and the words before. `level` says how much better the
/// second must be.
public struct Autocorrector {
    /// Each step of how common a word is (1.15 times as common) is worth this much touch cost.
    public static let commonnessWorth = 0.2 * log(1.15)
    /// The user's own words and contact names count as this common at least (as common as "sure" or
    /// "gracias").
    public static let ownWordCommonness = 150.0
    /// What the user's writing a word more than people do is worth, for each step of
    /// `WritingContext.habits`.
    public static let habitWorth = 0.5
    /// A word the user has written about this often lately is one the user means (it fades, see
    /// `LearnedWords`).
    public static let usesThatCount: Float = 2
    /// A word of the other language than the one being written costs this much for each step of the leaning, at most `mostLanguageCost`.
    public static let languageCost = 0.5, mostLanguageCost = 1.5
    /// What the words before count for: per bit, in touch cost.
    public static let contextSettings: SwipeContextSettings = {
        var settings = SwipeContextSettings()
        settings.weight = 0.3
        settings.mostBits = 6
        return settings
    }()
    static let loneLetterCost = 0.6
    /// Between two spellings of the same letters, as natural logs: a step of how common a word is, and what a point of the words
    /// before's bonus counts (`contextSettings` keeps 0.3 of each bit: this gives the bit back).
    static let commonnessStep = log(1.15), contextOdds = log(2) / 0.3
    private static let twoLetters: Set<String> = ["a", "y", "o", "e", "i", "u", "de", "la", "el", "en", "me", "te", "se", "lo", "le", "no", "si", "ya", "yo", "tu", "mi", "su",
                                                  "un", "va", "ir", "es", "al", "ni", "to", "in", "of", "is", "it", "on", "at", "my", "we", "he", "so", "do", "go",
                                                  "be", "if", "or", "an", "am", "up", "us", "by"]
    /// How common a word must be to be the one meant when only its accent is missing.
    static let sameLetters = 60.0
    /// A word with an accent the user picked is this much likelier to be meant as it stands.
    static let careful = 1.5
    /// An everyday word: typed, it's what the user meant, and a stretched word is taken for one only if it's this
    /// common.
    static let everyday = 110.0
    /// The bar offers no near miss rarer than this.
    static let offered = 60.0
    /// A longer word is what's being typed at some cost, and each letter still to come adds a little: weighed so against near
    /// misses.
    static let unfinished = 0.6, eachLetterToCome = 0.1
    /// The personal dictionary's spelling wins over the list's own of the same letters ("púchica" over
    /// "puchica").
    static let ownSpelling = 0.4

    /// The keyboard's words; nil until their files are read (a moment after it opens): then nothing is changed but the
    /// user's text replacements, and only the user's own words are offered.
    public var dictionary: KeyboardDictionary?
    /// The starter file of word pairs, for the language and the words before.
    public var nextWords: NextWordTable?
    public var keys: LetterKeys
    public var lexicon: UserLexicon
    /// How much is changed by itself.
    public var rules: CorrectionRules

    /// The shortest word that gets a last letter by itself ("airpor" → "airport"). Shorter ones were mostly the first half of a
    /// word split by the space bar ("tha k" for "thank"), and have several one-letter endings (typing bench, 2026-12-14).
    static let lastLetterMinimumLength = 5
    /// Words longer than this don't get accent variants offered (they're rarely ambiguous).
    static let accentVariantMaxLength = 8

    public init(dictionary: KeyboardDictionary?, keys: LetterKeys, lexicon: UserLexicon = UserLexicon(),
                level: CorrectionLevel = .standard, nextWords: NextWordTable? = nil) {
        self.dictionary = dictionary
        self.keys = keys
        self.lexicon = lexicon
        self.nextWords = nextWords
        rules = level.rules
    }

    /// One word the taps could mean, weighed.
    private struct Reading {
        var word: WordCandidate
        /// Higher is likelier, on the scale the typed word is weighed on too.
        var score: Double
        /// As it would be typed, with the typed word's capitals.
        var shown: String
        /// One of the user's own words that differs from the typed one only by accents: `accented` decides about it, not
        /// `fix`.
        var onlyAccents = false
        /// From the personal dictionary.
        var isOwn = false
    }

    /// - Parameters:
    ///   - textBefore: the text before the word (the word itself not included).
    ///   - autocorrect: the setting, and off when the field asks for no corrections.
    ///   - rejected: words (lowercased) put back after a correction; never corrected again.
    public func strip(for typed: [TypedLetter], textBefore: String?, autocorrect: Bool, rejected: Set<String> = [],
                      writing: WritingContext = WritingContext()) -> SuggestionStrip {
        let word = typed.map(\.text).joined()
        guard !word.isEmpty else { return .empty }
        let lower = word.lowercased()
        // Part of a hashtag, a name on some app, a link or a number is never touched.
        let mayCorrect = autocorrect && !rejected.contains(lower) && !WordRules.isAllCaps(word) && !WordRules.isPartOfAName(after: textBefore)
        var correction: String?
        /// "dont", "maam": right but for its apostrophe. Whether that's put in or not, it's no other word.
        let contraction = WordRules.contraction(for: lower)
        if mayCorrect, let replacement = lexicon.replacements[lower] {
            correction = replacement
        } else if mayCorrect, rules.addsMarks, let contraction, !lexicon.own.protected.contains(lower) {
            // Not for a personal word: "yall" in the dictionary stays "yall".
            correction = WordRules.transferCase(from: word, to: contraction)
        }
        // Personal words starting with what was typed (build 13).
        let own = ownCompletions(of: word)
        guard let dictionary else {
            return SuggestionStrip(typed: word, correction: correction,
                                   others: Array(own.filter { $0 != word && $0 != correction }.prefix(2)))
        }

        let lean = writing.lean ?? SwipeLean.lean(before: textBefore, table: nextWords) { dictionary.words.languages(of: $0) }
        let language: WordLanguage? = abs(lean) < SwipeLean.clear ? nil : lean > 0 ? .spanish : .english
        let bonus = writing.bonus ?? SwipeContextBonus.bonuses(after: NextWordContext.before(textBefore ?? ""), language: language,
                                                               table: nextWords, learned: nil, day: 0, settings: Self.contextSettings)
        func score(_ candidate: WordCandidate) -> Double {
            var common = candidate.commonness
            if lexicon.knownWords.contains(candidate.text.lowercased()) { common = max(common, Self.ownWordCommonness) }
            let key = candidate.text.lowercased()
            var score = common * Self.commonnessWorth - candidate.cost + Double(bonus[key] ?? 0) + Self.habitWorth * Double(writing.habits[key] ?? 0)
            if !candidate.languages.contains(lean > 0 ? .spanish : .english), lean != 0 {
                score -= min(Self.mostLanguageCost, Self.languageCost * Double(abs(lean)))
            }
            return score
        }

        let isListed = dictionary.isWord(word)
        let isOwn = lexicon.knownWords.contains(lower) || writing.uses >= Self.usesThatCount
        let isLoose = Informal.isStretched(word) || Informal.isLaugh(word)
        let common = max(dictionary.commonness(of: word), isListed ? 0 : dictionary.commonnessAsForm(word))
        let proper = isListed ? nil : dictionary.withItsCapitals(word)
        // A common word is what the user meant: what else it could be isn't worked out.
        if correction == nil, mayCorrect, contraction == nil, !lexicon.knownWords.contains(lower) {
            correction = accented(word, common: common, lean: lean, bonus: bonus, textBefore: textBefore, dictionary: dictionary)
        }
        let readings = isListed && (common >= Self.everyday && rules.realWords == nil || isOwn) || isLoose
            ? [] : readings(of: typed, word: word, dictionary: dictionary, score: score)
        if correction == nil, mayCorrect, !isOwn, contraction == nil {
            if isLoose {
                correction = rules.unstretches && !Informal.isLaugh(word) ? unstretched(word, dictionary: dictionary) : nil
            } else if let right = misspelling(lower, language: language, dictionary: dictionary), looksLikeASlip(word, textBefore: textBefore) {
                correction = WordRules.transferCase(from: word, to: right)
            } else if let proper {
                // A name in small letters is that name: its capital is put in only at the level that puts in all it can.
                correction = rules.capitalizes && word == lower ? proper : nil
            } else if isEligible(word, textBefore: textBefore, dictionary: dictionary), !isListed || rules.realWords != nil {
                let meant = common * Self.commonnessWorth + Double(bonus[lower] ?? 0) + (isListed ? rules.realWords ?? 0 : 0)
                correction = fix(readings, for: typed, word: word, common: common, meant: meant, lean: lean, isListed: isListed, textBefore: textBefore, dictionary: dictionary)
            }
        }

        // The bar. A whole word (the list's, or the user's) is followed by its accent twin, then by longer words; near misses only
        // if one is likelier by far. Anything else may be a slip or half a word: near misses and longer words are weighed
        // together.
        let isWhole = isListed || isOwn || isLoose
        let meant = common * Self.commonnessWorth
        let longer = completions(of: word, dictionary: dictionary, bonus: bonus, score: score)
        let least = max(meant + (isWhole ? 1 : -1.5), (readings.first?.score ?? 0) - 3.5)
        let near = readings.filter { $0.word.commonness >= Self.offered && $0.score > least }.map { (shown: $0.shown, score: $0.score) }
        var twins: [String] = []
        var others: [String]
        // One of the bar's two places is for a personal word, never both: with the starter lists loaded (550
        // words) those words took "sí" off the bar after "si" and "que" after "q". Half-typed, the personal
        // word comes first. After a whole everyday word the accent twin does, or else the likeliest longer
        // word, and the personal word follows.
        if isWhole {
            if language != .english, word.count <= Self.accentVariantMaxLength, word.allSatisfy(\.isLetter), dictionary.isWord(word, in: .spanish) {
                twins = dictionary.accentTwins(of: word).map { WordRules.transferCase(from: word, to: $0) }
            }
            others = longer.map(\.shown) + near.map(\.shown)
            let everyday = twins.isEmpty ? Array(others.prefix(1)) : []
            others = twins + everyday + own.prefix(1) + others.dropFirst(everyday.count) + own.dropFirst()
        } else {
            others = (near + longer).sorted { $0.score != $1.score ? $0.score > $1.score : $0.shown < $1.shown }.map(\.shown)
            // "daniel": the name with its capital.
            if let proper, proper != correction { others.insert(proper, at: 0) }
            others = own.prefix(1) + others + own.dropFirst()
        }
        // A vos command with "nos" whose n was tapped on the edge next to m: the "-mos" word is offered
        // first, never applied (the command stays as typed). Not after English words.
        if language != .english, let twin = nosSlipTwin(for: typed, word: word, textBefore: textBefore, dictionary: dictionary) {
            others.insert(twin, at: 0)
        }
        return SuggestionStrip(typed: word, correction: correction, others: Array(tidied(others, word: word, correction: correction, twins: twins, own: own).prefix(2)))
    }

    /// Each word once, and never the typed word itself. Beta 53: words that differ only by an accent ("quedo", "quedó") take one
    /// place, not two; and a near-miss of another word of the user's waits behind the everyday words.
    private func tidied(_ others: [String], word: String, correction: String?, twins: [String], own: [String]) -> [String] {
        var seen: Set<String> = [word]
        var letters: Set<String> = []
        if let correction {
            seen.insert(correction)
            letters.insert(Self.fold(correction))
        }
        var kept = others.filter { other in
            guard seen.insert(other).inserted else { return false }
            // The twin of the word itself and the user's own words are there for what they are.
            return twins.contains(other) || own.contains(other) ? { letters.insert(Self.fold(other)); return true }() : letters.insert(Self.fold(other)).inserted
        }
        if !own.isEmpty {
            var ownShown = false
            var behind: [String] = []
            kept = kept.filter { other in
                guard lexicon.own.single.contains(other.lowercased()) else { return true }
                if ownShown { behind.append(other) }
                defer { ownShown = true }
                return !ownShown
            } + behind
        }
        return kept
    }

    // MARK: Accents left out

    /// Beta 54: a word on the list whose accented twin is meant ("me gusta la musica", "te quiero mas", "no se"), or nil. Both
    /// are words, so it's how common each is and how well each follows the words before that decide, and the twin must be
    /// likelier by `rules.accentOdds`. (Accents that make a word of no word: `fix`.)
    private func accented(_ word: String, common: Double, lean: Float, bonus: [String: Float], textBefore: String?, dictionary: KeyboardDictionary) -> String? {
        guard let least = rules.accentOdds, word.count > 1, word.allSatisfy({ $0.isLetter && !Letters.hasAccent($0) }) else { return nil }
        let lower = word.lowercased()
        // English, or a word English has too while it isn't clear which is being written ("mama", "solo"): as typed.
        if lean <= -SwipeLean.clear || lean <= 0 && dictionary.isWord(word, in: .english) { return nil }
        // "como estas": what follows "cómo" counts too, as the user may have left that accent out as
        // well.
        var asked: [String: Float] = [:]
        if let before = textBefore?.trimmingCharacters(in: .whitespaces) {
            let previous = WordRules.trailingWord(in: before)
            if let asks = Self.questionWords[previous.lowercased()] {
                asked = SwipeContextBonus.bonuses(after: NextWordContext.before(before.dropLast(previous.count) + asks + " "), language: .spanish,
                                                  table: nextWords, learned: nil, day: 0, settings: Self.contextSettings)
            }
        }
        func odds(_ text: String, _ commonness: Double) -> Double {
            let key = text.lowercased()
            return commonness * Self.commonnessStep + Self.contextOdds * Double(max(bonus[key] ?? 0, asked[key] ?? 0))
        }
        let isListed = dictionary.isWord(word)
        let previous = textBefore.map { WordRules.trailingWord(in: $0.trimmingCharacters(in: .whitespaces)).lowercased() } ?? ""
        // A name written with its capital in mid-sentence is spelled as the user spells it ("Los Angeles",
        // "Cristian").
        if common > 0, lower != "jesus", !looksLikeASlip(word, textBefore: textBefore) { return nil }
        if let only = Self.accentOnlyAfter[lower], !only.contains(previous) { return nil }
        if Self.noAccentAfter[lower]?.contains(previous) == true { return nil }
        // "te deposito", "yo practico", "me rio": a verb, not the noun with its letters.
        if isListed, word.count >= 3, lower.last == "o" || word.count >= 4 && lower.last == "e", Self.beforeAVerb.contains(previous) { return nil }
        // "¿que", "¿con quien": a question's word.
        if let asks = Self.questionWords[lower], Self.startsAQuestion(textBefore) { return WordRules.transferCase(from: word, to: asks) }
        let asTyped = odds(lower, common)
        // Not a rare one ("dimero" is a slip of "dinero", not "dímero").
        var twins = dictionary.accentTwins(of: word).map { (text: $0, common: dictionary.commonness(of: $0)) }.filter { $0.common >= Self.sameLetters }
            .map { (text: $0.text, odds: odds($0.text, $0.common)) }
        // "confirmo" and "confirmó", "llegue" and "llegué", "llegaran" and "llegarán": both everyday verbs, and the words before seldom
        // tell. Only where the accented one is far commoner by itself ("sera": "será").
        if isListed {
            twins.removeAll { twin in
                Self.isAnotherFormOfTheVerb(twin.text, than: lower) && (dictionary.commonness(of: twin.text) - common) * Self.commonnessStep < Self.farCommoner
            }
        }
        var shownAs: [String: String] = [:]
        // The personal dictionary's spelling, of letters that are no word without the accent. ("mama anda" stays, whatever vos
        // forms the user has.)
        if !isListed {
            let folded = Self.fold(word)
            for own in lexicon.own.words where own.folded == folded && own.lower != lower && own.text.contains(where: Letters.hasAccent) {
                let shown = self.shown(own, for: word)
                // "simon" is slang too, whoever is called Simón.
                if common > 0, shown.first?.isUppercase == true, word.first?.isLowercase == true { continue }
                twins.append((text: own.text, odds: odds(own.text, Self.ownWordCommonness)))
                shownAs[own.text] = shown
            }
        }
        guard let best = twins.max(by: { $0.odds < $1.odds }), best.odds - asTyped >= least else { return nil }
        if let own = shownAs[best.text] { return own }
        let shown = WordRules.transferCase(from: word, to: best.text)
        // A name in small letters gets its capital only at the level that puts capitals in ("jose"), and never in place of a word ("tomas").
        let addsCapital = shown.first?.isUppercase == true && word.first?.isLowercase == true
        return addsCapital && (!rules.capitalizes || isListed) ? nil : shown
    }

    private static let questionWords: [String: String] = ["que": "qué", "cual": "cuál", "cuales": "cuáles", "quien": "quién", "quienes": "quiénes", "como": "cómo",
                                                          "cuando": "cuándo", "donde": "dónde", "adonde": "adónde", "cuanto": "cuánto", "cuanta": "cuánta",
                                                          "cuantos": "cuántos", "cuantas": "cuántas"]
    /// Words before a verb: what follows is what someone does.
    private static let beforeAVerb: Set<String> = ["yo", "me", "te", "lo", "le", "les", "nos", "se"]
    /// "papa" is a potato or the Pope, "bebe" is "drinks": with the accent only after these.
    private static let accentOnlyAfter: [String: Set<String>] = ["papa": ["mi", "tu", "su", "hola", "gracias"],
                                                                 "bebe": ["mi", "tu", "su", "un", "el", "al", "del", "ese", "este", "hola"],
                                                                 "bebes": ["mis", "tus", "sus", "los", "unos", "dos"],
                                                                 "cristian": []]   // the name, as most write it
    /// "es seria", "muy sabia": how someone is.
    private static let noAccentAfter: [String: Set<String>] = {
        let how: Set<String> = ["es", "era", "eres", "sos", "soy", "esta", "está", "muy", "tan", "más", "mas", "una", "la", "y", "bien", "persona", "mujer", "cosa", "poco"]
        return ["seria": how, "sabia": how, "rio": ["se", "me", "te"]]
    }()
    /// How much commoner (natural log: some 150 times) an accented form must be to be taken for the plain one of the same verb.
    static let farCommoner = 5.0
    /// The accent is on the ending: "confirmo", "confirmó"; "compre", "compré"; "notara", "notará"; "llegaras", "llegarás"; "llegaran", "llegarán".
    private static func isAnotherFormOfTheVerb(_ twin: String, than plain: String) -> Bool {
        guard plain.count >= 4, accentOnlyAfter[plain] == nil else { return false }
        let ending = twin.lowercased()
        return ["ó", "é", "rá", "rás", "rán"].contains { ending.hasSuffix($0) }
    }
    /// The text ends with "¿", or "¿" and one short word ("¿con", "¿y de").
    private static func startsAQuestion(_ textBefore: String?) -> Bool {
        guard let text = textBefore, let mark = text.lastIndex(of: "¿") else { return false }
        let words = text[text.index(after: mark)...].lowercased().split(separator: " ")
        return words.count <= 2 && words.allSatisfy { ["a", "de", "con", "por", "para", "en", "y", "desde", "hasta", "pero"].contains($0) }
    }

    // MARK: What a word is changed into

    /// The word to put in by itself, or nil: the likeliest reading if it beats what was typed by enough, or two words whose space
    /// was missed. `meant`: how likely it is that the user meant exactly what the user typed.
    private func fix(_ readings: [Reading], for typed: [TypedLetter], word: String, common: Double, meant: Double, lean: Float, isListed: Bool,
                     textBefore: String?, dictionary: KeyboardDictionary) -> String? {
        // An apostrophe the user typed: only a contraction with a slip in it is changed ("dkdn't"), never whose something is
        // ("Ken's", "the kids'").
        if word.contains(where: Letters.isApostrophe) {
            guard word.last?.isLetter == true, let best = readings.first, WordRules.contractions.values.contains(best.word.text), best.word.cost <= rules.mostCost,
                  best.score >= meant + rules.gain else { return nil }
            return best.shown
        }
        // The right letters without their accent or apostrophe: that word, whatever else is near ("ois" is "oís", not "is"), or
        // nothing at the level that leaves accents to the user. ("compas", "uni": as the user writes them oftener than
        // "compás", "uní" are written, they stay.)
        let letters = KeyboardDictionary.plain(word)
        if !isListed, let same = readings.first(where: { KeyboardDictionary.plain($0.shown) == letters && $0.word.commonness >= Self.sameLetters }) {
            return rules.addsMarks && same.word.commonness > common && !same.onlyAccents && !addsCapitals(same, to: word)
                && !Self.onlyRemovesAccents(same.shown, from: word) ? same.shown : nil
        }
        // A crude word without its accent is that word too: not changed, and not finished for the
        // user.
        if !isListed, dictionary.isCrudeButForItsAccent(word) { return nil }
        var needed = meant + rules.gain - min(rules.mostEase, rules.ease * Double(max(0, word.count - 4))) + (word.count < 4 ? rules.shortGain : 0)
        // An accent takes a long press: a word with one was typed with care ("llegués" isn't "llegué").
        if typed.contains(where: { $0.origin == .exact && $0.text.contains(where: Letters.hasAccent) }) { needed += Self.careful }
        var fix: (text: String, score: Double)?
        if let best = readings.first, best.score >= needed, best.word.cost <= rules.mostCost,
           best.word.commonness >= rules.least || lexicon.knownWords.contains(best.word.text.lowercased()),
           !best.onlyAccents, !addsCapitals(best, to: word), !onlyAddsLetters(best.shown, to: word),
           !Self.onlyRemovesAccents(best.shown, from: word) {
            let rival = readings.dropFirst().first { Self.fold($0.shown) != Self.fold(best.shown) }
            if rival.map({ best.score - $0.score >= rules.margin }) ?? true { fix = (best.shown, best.score) }
        }
        if !isListed, let from = rules.splitsFrom, word.count >= from, textBefore?.last.map({ $0.isWhitespace || "¿¡\"“‘'([".contains($0) }) ?? true,
           let split = split(typed, word: word, lean: lean, dictionary: dictionary), split.score >= needed + rules.splitGain, split.score > (fix?.score ?? -.infinity) {
            return split.text
        }
        return fix?.text
    }

    /// It would put in a capital that wasn't typed: a name is offered, never forced on the user. One the user has in the personal
    /// dictionary with its capital is put in ("jehovs" → "Jehová").
    private func addsCapitals(_ reading: Reading, to word: String) -> Bool {
        reading.shown != WordRules.transferCase(from: word, to: reading.word.text.lowercased()) && !reading.isOwn
    }

    /// The table's right word for a common misspelling, if it's of the language being written (in Spanish "recive" is "recibe").
    private func misspelling(_ lower: String, language: WordLanguage?, dictionary: KeyboardDictionary) -> String? {
        guard let right = CommonMisspellings.fixes[lower] else { return nil }
        guard let language, let first = right.split(separator: " ").first else { return right }
        return dictionary.plainWord(String(first))?.languages.contains(KeyboardDictionary.flag(language)) == true ? right : nil
    }

    /// A guess that only adds letters at the end is a completion: the user may still be typing, so it's offered, never applied.
    /// One letter added to a long enough word is a slip.
    private func onlyAddsLetters(_ guess: String, to word: String) -> Bool {
        guard guess.lowercased().hasPrefix(word.lowercased()) else { return false }
        return !(guess.count == word.count + 1 && word.count >= Self.lastLetterMinimumLength)
    }

    /// The guess only takes away accents (or a tilde) that were typed: "digás" → "digas". Typing an accent takes a long press,
    /// so it was meant.
    static func onlyRemovesAccents(_ guess: String, from word: String) -> Bool {
        let typed = Array(word.lowercased()), fixed = Array(guess.lowercased())
        guard typed.count == fixed.count, typed != fixed else { return false }
        return zip(typed, fixed).allSatisfy { t, g in t == g || (Letters.base(t) == Letters.base(g) && !Letters.hasAccent(g)) }
    }

    /// "holaaa" → "hola": the commonest word it is with each stretched letter once or twice.
    private func unstretched(_ word: String, dictionary: KeyboardDictionary) -> String? {
        Informal.unstretched(word).compactMap { dictionary.plainWord($0) }.filter { $0.commonness >= Self.everyday }
            .max { $0.commonness < $1.commonness }.map { WordRules.transferCase(from: word, to: $0.text) }
    }

    /// Two everyday words whose space was missed ("holacomo") or hit a letter just above the space bar ("holabcomo"), the
    /// likeliest pair, weighed as one reading: both must be as common as a pair of words has to be to beat one.
    private func split(_ typed: [TypedLetter], word: String, lean: Float, dictionary: KeyboardDictionary) -> (text: String, score: Double)? {
        let n = typed.count, characters = Array(word)
        guard characters.count == n, word.allSatisfy(\.isLetter) else { return nil }
        var best: (text: String, score: Double)?
        func consider(_ left: String, _ right: String, cost: Double) {
            // Two letters are a word of their own only if everyone writes it ("tocaras" isn't "tocar as").
            guard left.count > 2 || Self.twoLetters.contains(left.lowercased()), right.count > 2 || Self.twoLetters.contains(right.lowercased()) else { return }
            if right.lowercased() == "in", dictionary.plainWord(left + "ing") != nil { return }   // "textin", "prayin"
            guard let a = dictionary.plainWord(left, everyday: true), let b = dictionary.plainWord(right, everyday: true),
                  min(a.commonness, b.commonness) >= rules.splitLeast,
                  !a.languages.intersection(b.languages).isDisjoint(with: [.english, .spanish]) else { return }
            var score = (a.commonness + b.commonness - 245) * Self.commonnessWorth - cost
            let together = a.languages.intersection(b.languages)
            if lean != 0, !together.contains(lean > 0 ? .spanish : .english) { score -= min(Self.mostLanguageCost, Self.languageCost * Double(abs(lean))) }
            score += follows(b.text, after: a.text, in: together)
            // A lone letter at either end is oftener one tap too many.
            if left.count == 1 || right.count == 1 { score -= Self.loneLetterCost }
            guard score > best?.score ?? -.infinity else { return }
            best = (WordRules.transferCase(from: left, to: a.text) + " " + b.text, score)
        }
        for place in 1..<n {
            let left = String(characters[..<place])
            consider(left, String(characters[place...]), cost: TouchAlignment.missedSpace)
            // The letter may have been the space: not when it ends a word itself ("Tomwants" is "Tom wants", not "To wants").
            if place < n - 1, let cost = TouchAlignment.spaceCost(of: typed[place], keys: keys),
               dictionary.plainWord(left + String(characters[place])).map({ $0.commonness < rules.splitLeast }) ?? true {
                consider(left, String(characters[(place + 1)...]), cost: cost)
            }
        }
        return best
    }

    /// How much likelier `word` is right after `previous` than anywhere, in touch cost (0: the starter file doesn't say).
    private func follows(_ word: String, after previous: String, in languages: SwipeLanguages) -> Double {
        guard let nextWords else { return 0 }
        let key = word.lowercased()
        return WordLanguage.allCases.filter { languages.contains(KeyboardDictionary.flag($0)) }.compactMap { language -> Double? in
            guard let there = nextWords.followers(of: previous.lowercased(), in: language).first(where: { $0.key == key }),
                  let anywhere = nextWords.known(key, in: language)?.probability, anywhere > 0, there.probability > anywhere else { return nil }
            return min(Double(Self.contextSettings.mostBonus), Double(Self.contextSettings.weight * log2(there.probability / anywhere)))
        }.max() ?? 0
    }

    /// Guesses are put in only for words that look like typing slips (see `looksLikeASlip`) and aren't a "vos" verb form,
    /// whatever language came before: the user mixes them ("wait, dejame ver").
    private func isEligible(_ word: String, textBefore: String?, dictionary: KeyboardDictionary) -> Bool {
        guard word.count >= rules.shortest, looksLikeASlip(word, textBefore: textBefore) else { return false }
        return !WordRules.looksLikeVoseo(word) { dictionary.isWord($0, in: .spanish) }
    }

    /// Nothing but letters (and an apostrophe: "dkdn't"), and not capitalised in mid-sentence (probably a name).
    private func looksLikeASlip(_ word: String, textBefore: String?) -> Bool {
        guard word.count >= 2, word.allSatisfy(Letters.isWordCharacter), word.first?.isLetter == true else { return false }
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
    private func nosSlipTwin(for typed: [TypedLetter], word: String, textBefore: String?, dictionary: KeyboardDictionary) -> String? {
        guard typed.count == word.count, typed.count >= 3, looksLikeASlip(word, textBefore: textBefore),
              let twin = WordRules.nosTwin(of: word, isSpanishWord: { dictionary.isWord($0, in: .spanish) }),
              case .touch(let point) = typed[typed.count - 3].origin,
              let n = keys.centre(of: "n"), let m = keys.centre(of: "m") else { return nil }
        let dx = m.x - n.x, dy = m.y - n.y
        let along = ((point.x - n.x) * dx + (point.y - n.y) * dy) / (dx * dx + dy * dy)
        return along >= Self.nosSlipEdge ? twin : nil
    }

    // MARK: What else it could be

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
        if own.onlyFirstCapital, word.first?.isLowercase == true, dictionary?.isWord(own.lower) == true {
            return own.lower
        }
        return WordRules.transferCase(from: word, to: own.text)
    }

    /// For comparing typed letters with a word: no capitals, no accents.
    static func fold(_ word: String) -> String {
        String(word.map(Letters.base))
    }

    /// The words these taps could mean, weighed and sorted, likeliest first: the dictionary's and the
    /// user's own.
    private func readings(of typed: [TypedLetter], word: String, dictionary: KeyboardDictionary, score: (WordCandidate) -> Double) -> [Reading] {
        let lower = word.lowercased()
        var best: [String: Reading] = [:]
        for candidate in dictionary.candidates(for: typed, keys: keys)
        where candidate.text.lowercased() != lower && (word.contains("-") || !candidate.text.contains("-")) {
            let shown = WordRules.transferCase(from: word, to: candidate.text)
            let reading = Reading(word: candidate, score: score(candidate), shown: shown)
            if let other = best[shown.lowercased()], other.score >= reading.score { continue }
            best[shown.lowercased()] = reading
        }
        // The user's own words, weighed the same way by the taps (whatever the language: they're the
        // user's). Only the ones within two slips of what was typed, judged by length and letters first:
        // scoring every word of a 5,000-word dictionary took 15 ms a keystroke on average and up to 84
        // (review, 2026-12-07).
        let literal = TouchAlignment.literalCost(typed, keys: keys)
        let folded = Self.fold(word)
        let letters = OwnWords.letterBits(folded)
        let count = word.count
        for own in lexicon.own.words
        where abs(own.count - count) <= Self.ownGuessLengthSlack
            && (letters & ~own.letters).nonzeroBitCount <= Self.ownGuessLetterSlack
            && (own.letters & ~letters).nonzeroBitCount <= Self.ownGuessLetterSlack
            && own.lower != lower && !own.hasHyphen {
            let candidate = WordCandidate(text: own.text, languages: [.english, .spanish], commonness: Self.ownWordCommonness,
                                          cost: TouchAlignment.cost(of: own.text, typed: typed, keys: keys) - literal)
            let reading = Reading(word: candidate, score: score(candidate) + Self.ownSpelling, shown: shown(own, for: word), onlyAccents: own.folded == folded, isOwn: true)
            if let other = best[own.lower], other.score >= reading.score { continue }
            best[own.lower] = reading
        }
        return best.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.shown < $1.shown }
    }

    /// Longer words starting with what was typed, weighed for the language and the words before, with the typed word's capitals.
    private func completions(of word: String, dictionary: KeyboardDictionary, bonus: [String: Float],
                             score: (WordCandidate) -> Double) -> [(shown: String, score: Double)] {
        guard word.allSatisfy(Letters.isWordCharacter) else { return [] }
        var found = WordLanguage.allCases.flatMap { dictionary.completions(of: word, in: $0, limit: 5) }
        // What usually follows the words before, if it starts so ("buenas n": "noches").
        let start = KeyboardDictionary.plain(word)
        for key in bonus.keys where key.count > word.count && KeyboardDictionary.plain(key).starts(with: start) {
            let common = dictionary.commonness(of: key)
            if common > 0, !found.contains(where: { $0.text.lowercased() == key }) {
                found.append(WordCandidate(text: key, languages: dictionary.words.languages(of: key) ?? [], commonness: common, cost: 0))
            }
        }
        var seen: Set<String> = []
        return found.map { candidate in
            (shown: WordRules.transferCase(from: word, to: candidate.text),
             score: score(candidate) - Self.unfinished - Self.eachLetterToCome * Double(max(0, candidate.text.count - word.count)))
        }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.shown < $1.shown }.filter { seen.insert($0.shown).inserted }
    }
}
