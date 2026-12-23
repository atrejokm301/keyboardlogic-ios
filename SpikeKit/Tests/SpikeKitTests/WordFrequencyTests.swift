import CoreGraphics
import XCTest
@testable import SpikeKit

/// Autocorrect step 2: how common a guess is, guesses that only add a last letter, and typed accents.
/// All three are off unless turned on; how much they help was measured on a typing test bench, not here.
final class WordFrequencyTests: XCTestCase {
    /// A stand-in for the keyboard's word list: the words in `table`, and `otherwise` for every other word.
    private struct Frequencies: WordFrequencies {
        var table: [String: UInt8] = [:]
        var otherwise: UInt8?
        func frequency(of word: String) -> UInt8? { table[word.lowercased()] ?? otherwise }
    }

    private let metrics = KeyboardMetrics.forSize(.two, width: 440, compactHeight: false)
    private lazy var layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)
    private lazy var keys = LetterKeys(metrics: metrics)
    private let source = RecordedSource()

    private func corrector(_ frequencies: WordFrequencies?, lastLetter: Bool = false, typedAccents: Bool = false,
                           lexicon: UserLexicon = UserLexicon()) -> Autocorrector {
        var corrector = Autocorrector(source: source, keys: keys, lexicon: lexicon)
        corrector.frequencies = frequencies
        corrector.fixesLastLetter = lastLetter
        corrector.keepsTypedAccents = typedAccents
        return corrector
    }

    /// Taps on the centre of each letter's key, like a careful typist.
    private func taps(_ word: String) -> [TypedLetter] {
        word.map { character in
            let base = Letters.base(character)
            guard let key = layout.key(id: String(base)) else { return TypedLetter(String(character), origin: .exact) }
            return TypedLetter(String(character), origin: .touch(CGPoint(x: key.frame.midX, y: key.frame.midY)))
        }
    }

    private func strip(_ word: String, _ corrector: Autocorrector, before: String? = "") -> SuggestionStrip {
        corrector.strip(for: taps(word), textBefore: before, autocorrect: true, rejected: [])
    }

    // MARK: How common a guess is

    func test_theCommonerGuessIsChosen() {
        source.extraGuesses[.english] = ["abot": ["abbot", "about"]]
        let words = Frequencies(table: ["about": 168, "abbot": 105])
        XCTAssertEqual(strip("abot", corrector(nil)).correction, "abbot", "without: Apple's first guess")
        XCTAssertEqual(strip("abot", corrector(words)).correction, "about")
        XCTAssertEqual(strip("abot", corrector(words)).others.first, "abbot", "still offered")
    }

    func test_aRareGuessNeedsACloserMatch() {
        XCTAssertEqual(strip("qiero", corrector(nil)).correction, "quiero")
        XCTAssertEqual(strip("qiero", corrector(Frequencies(table: ["quiero": 180]))).correction, "quiero")
        let rare = strip("qiero", corrector(Frequencies()))
        XCTAssertNil(rare.correction, "a word the list doesn't have needs a closer match than this")
        XCTAssertEqual(rare.others.first, "quiero", "but it's still offered first")
    }

    func test_ownWordsAndContactNames_countAsCommon() {
        let own = UserLexicon(knownWords: ["quiero"])
        XCTAssertEqual(strip("qiero", corrector(Frequencies(), lexicon: own)).correction, "quiero")
    }

    func test_aGuessThatOnlyAddsApostrophes_isNeverMadeRarer() {
        source.extraGuesses[.english] = ["hed": ["head", "her", "he'd"]]
        let words = Frequencies(table: ["head": 150, "her": 150])   // "he'd" isn't in it
        XCTAssertEqual(strip("hed", corrector(nil)).correction, "he'd")
        XCTAssertEqual(strip("hed", corrector(words)).correction, "he'd")
        XCTAssertTrue(Autocorrector.differsOnlyByApostrophes("he'd", from: "hed"))
        XCTAssertTrue(Autocorrector.differsOnlyByApostrophes("I'm", from: "im"))
        XCTAssertFalse(Autocorrector.differsOnlyByApostrophes("Daniel", from: "daniel"), "capitals only")
        XCTAssertFalse(Autocorrector.differsOnlyByApostrophes("head", from: "hed"))
        XCTAssertFalse(Autocorrector.differsOnlyByApostrophes("hed", from: "hed"))
    }

    func test_flaggedWordsAndCapitals_inTheWordList() {
        let list = SwipeLexicon(words: [SwipeWord("Abba", frequency: 90, languages: .english),
                                        SwipeWord("abba", frequency: 120, languages: .english),
                                        SwipeWord("bad", frequency: 200, languages: [.english, .flagged]),
                                        SwipeWord("casa", frequency: 180, languages: .spanish)])
        XCTAssertEqual(list.frequency(of: "ABBA"), 120, "its commonest entry, whatever its capitals")
        XCTAssertEqual(list.frequency(of: "casa"), 180)
        XCTAssertNil(list.frequency(of: "bad"), "a flagged word is never favoured")
        XCTAssertNil(list.frequency(of: "cosa"))
        XCTAssertNil(list.frequency(of: "a"), "one letter has no path")
    }

    // MARK: A last letter

    func test_aGuessThatOnlyAddsALastLetter_isAppliedOnlyWhenTurnedOn() {
        source.extraGuesses[.english] = ["airpor": ["airport"], "wel": ["well", "weld", "eel"], "tha": ["that", "than"],
                                         "grac": []]
        source.extraGuesses[.spanish] = ["airpor": [], "wel": [], "tha": [], "grac": ["gracias"]]
        let words = Frequencies(table: ["airport": 160, "well": 200, "weld": 60, "eel": 80, "that": 230, "than": 190,
                                        "gracias": 200])
        let without = strip("airpor", corrector(words))
        XCTAssertNil(without.correction, "off: the word may not be finished")
        XCTAssertEqual(without.others.first, "airport")
        XCTAssertEqual(strip("airpor", corrector(words, lastLetter: true)).correction, "airport")
        for short in ["wel", "tha"] {
            let kept = strip(short, corrector(words, lastLetter: true))
            XCTAssertNil(kept.correction, "\(short): under 5 letters, mostly half of a word split by the space bar")
            XCTAssertFalse(kept.others.isEmpty, short)
        }
        XCTAssertNil(strip("grac", corrector(words, lastLetter: true)).correction, "more than one letter: only offered")
    }

    // MARK: Typed accents

    func test_typedAccents_areKept_whenTurnedOn() {
        source.extraGuesses[.spanish] = ["digás": ["digas"], "vayás": ["vayas"]]
        XCTAssertEqual(strip("digás", corrector(nil)).correction, "digas", "off: as before")
        for word in ["digás", "vayás", "Digás"] {
            let kept = strip(word, corrector(nil, typedAccents: true))
            XCTAssertNil(kept.correction, word)
            XCTAssertEqual(kept.others.first?.lowercased(), String(word.lowercased().dropLast(2)) + "as", word)
        }
        XCTAssertEqual(strip("tambien", corrector(nil, typedAccents: true)).correction, "también", "a left-out accent is still put in")
        XCTAssertTrue(Autocorrector.onlyRemovesAccents("digas", from: "digás"))
        XCTAssertTrue(Autocorrector.onlyRemovesAccents("Digas", from: "Digás"))
        XCTAssertTrue(Autocorrector.onlyRemovesAccents("ano", from: "año"), "a tilde too")
        XCTAssertFalse(Autocorrector.onlyRemovesAccents("también", from: "tambíen"))
        XCTAssertFalse(Autocorrector.onlyRemovesAccents("digás", from: "digás"))
        XCTAssertFalse(Autocorrector.onlyRemovesAccents("dijas", from: "digás"))
    }

    // MARK: Nothing new gets changed

    /// A guess today's rules hold back (here one that only changes capitals: "Mabe", a rare name) blocks
    /// the word only while it is the first guess. A common word can now come first and be applied. The
    /// reviewer saw it can go wrong ("tere" → "there" when "tree" was meant); on the bench, keeping today's
    /// block undid 9 right fixes (toth → tooth, mabe → maybe, sadi → said, dias → días) to save 3 wrong
    /// ones, so it isn't kept.
    func test_aGuessTodaysRulesHoldBack_canGiveWayToACommonerOne() {
        source.extraGuesses[.english] = ["mabe": ["Mabe", "maybe"]]
        source.extraGuesses[.spanish] = ["mabe": []]
        XCTAssertNil(strip("mabe", corrector(nil)).correction, "today: the first guess only changes capitals")
        XCTAssertEqual(strip("mabe", corrector(Frequencies(table: ["maybe": 200]))).correction, "maybe")
    }

    /// Every recorded word the corrector leaves alone today stays alone with step 2 on (bar a last letter,
    /// tested above) while the word list doesn't change the order of its guesses: one guess's pass is never
    /// easier. A list that does change the order can pass a word on to another guess (test above).
    func test_wordsLeftAloneToday_stayAlone() {
        let today = corrector(nil)
        let lists: [(String, Frequencies)] = [("none listed", Frequencies()), ("all very common", Frequencies(otherwise: 255)),
                                              ("all middling", Frequencies(otherwise: 100))]
        for entry in RecordedSpelling.entries where strip(entry.word, today).correction == nil {
            for (name, words) in lists {
                XCTAssertNil(strip(entry.word, corrector(words, typedAccents: true)).correction, "\(entry.word), \(name)")
            }
        }
        for word in ["tenes", "tenés", "queres", "querés", "podes", "podés", "chamba", "cipote", "pupusa", "ahorita"] {
            for (name, words) in lists {
                XCTAssertNil(strip(word, corrector(words, lastLetter: true, typedAccents: true)).correction, "\(word), \(name)")
            }
        }
    }
}
