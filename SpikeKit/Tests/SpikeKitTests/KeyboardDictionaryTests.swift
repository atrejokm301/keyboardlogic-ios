import CoreGraphics
import XCTest
@testable import SpikeKit

/// Beta 53: the keyboard's own dictionary, the words it only recognises, and what each level of autocorrect changes.
final class KeyboardDictionaryTests: XCTestCase {
    private let fingers = TestFingers()
    private func taps(_ word: String) -> [TypedLetter] { fingers.taps(word) }

    // MARK: Is it a word, and how common?

    func test_aWord_isOneAsItsSpelled() {
        let words = KeyboardDictionary(words: SwipeLexicon(words: [
            SwipeWord("Daniel", frequency: 120, languages: .english), SwipeWord("hola", frequency: 175, languages: .spanish),
            SwipeWord("está", frequency: 176, languages: .spanish), SwipeWord("esta", frequency: 173, languages: .spanish),
            SwipeWord("solo", frequency: 170, languages: [.english, .spanish]), SwipeWord("damn", frequency: 140, languages: [.english, .flagged]),
        ]))
        XCTAssertTrue(words.isWord("Hola") && words.isWord("hola", in: .spanish))
        XCTAssertFalse(words.isWord("hola", in: .english))
        XCTAssertFalse(words.isWord("daniel"), "only with its capital")
        XCTAssertEqual(words.withItsCapitals("daniel"), "Daniel")
        XCTAssertNil(words.withItsCapitals("Daniel"))
        XCTAssertNil(words.withItsCapitals("hola"))
        XCTAssertTrue(words.isWord("damn"), "a crude word that is typed is meant")
        XCTAssertEqual(words.commonness(of: "DANIEL"), 120)
        XCTAssertEqual(words.commonness(of: "damn"), 140)
        XCTAssertEqual(words.commonness(of: "nada"), 0)
        XCTAssertEqual(words.accentTwins(of: "esta"), ["está"])
        XCTAssertEqual(words.accentTwins(of: "hola"), [])
        for (word, language) in [("a", WordLanguage.english), ("I", .english), ("a", .spanish), ("y", .spanish), ("o", .spanish)] {
            XCTAssertTrue(words.isWord(word, in: language), "one letter has no path, so no list has it: \(word)")
        }
        XCTAssertFalse(words.isWord("k"))
    }

    func test_aFlaggedWord_isNeverOffered() {
        let words = RealWords.small(english: ["dawn": 120])
        let flagged = KeyboardDictionary(words: SwipeLexicon(words: [SwipeWord("dawn", frequency: 120, languages: .english),
                                                                     SwipeWord("damn", frequency: 200, languages: [.english, .flagged])]))
        for dictionary in [words, flagged] {
            XCTAssertEqual(dictionary.candidates(for: taps("dawm"), keys: fingers.keys).map(\.text), ["dawn"])
            XCTAssertEqual(dictionary.completions(of: "da", in: .english).map(\.text), ["dawn"])
        }
    }

    func test_theTree_mustBeTheLists() throws {
        let a = SwipeLexicon(words: [SwipeWord("hola", frequency: 100, languages: .spanish)])
        let b = SwipeLexicon(words: [SwipeWord("hola", frequency: 100, languages: .spanish), SwipeWord("casa", frequency: 100, languages: .spanish)])
        XCTAssertNil(KeyboardDictionary(words: a, tree: SwipeTrie(lexicon: b), known: nil))
        XCTAssertNotNil(KeyboardDictionary(words: a, tree: SwipeTrie(lexicon: a), known: nil))
    }

    func test_formsOfAListedWord() {
        let words = RealWords.small(english: ["much": 160, "texting": 120, "dog": 150, "the": 222, "box": 140],
                                    spanish: ["chumpa": 150, "chele": 150, "papel": 140, "orar": 120, "buscando": 130, "cierra": 120, "para": 150, "dar": 160])
        for word in ["chumpas", "Cheles", "papeles", "orarle", "buscándolas", "cierrala", "textin", "dogs", "boxes", "orarmelo"] {
            XCTAssertGreaterThan(words.commonnessAsForm(word), 60, word)
            XCTAssertLessThanOrEqual(words.commonnessAsForm(word), 110, word)
        }
        for word in ["muchs", "thes", "boxs", "papels1", "chumpaz", "orar", "paralas", "as", "", "le", "ññññ"] { XCTAssertEqual(words.commonnessAsForm(word), 0, word) }
    }

    /// A finger that lands far from the keys it types gets the same words, no slower (the walk stops as early).
    func test_theWalk_isTheSameForASloppyFinger() throws {
        let real = try XCTUnwrap(RealWords.dictionary)
        let typed = taps("comletamente").map { letter -> TypedLetter in
            guard case .touch(let point) = letter.origin else { return letter }
            return TypedLetter(letter.text, origin: .touch(CGPoint(x: point.x + 14, y: point.y + 12)))
        }
        let found = real.candidates(for: typed, keys: fingers.keys)
        XCTAssertEqual(found.first?.text, "completamente")
        let literal = TouchAlignment.literalCost(typed, keys: fingers.keys)
        for word in found { XCTAssertEqual(word.cost, TouchAlignment.cost(of: word.text, typed: typed, keys: fingers.keys) - literal, accuracy: 0.0001) }
    }

    // MARK: What could the taps mean?

    /// The walk over the tree finds exactly what counting every word would: the same words, the same costs.
    func test_theWalk_findsWhatCountingEveryWordFinds() throws {
        let real = try XCTUnwrap(RealWords.dictionary)
        // Every 40th word of the real list, and the everyday ones: enough shapes, few enough to count one by one.
        let some = real.words.allWords.enumerated().filter { $0.offset % 40 == 0 || $0.element.frequency >= 165 }.map(\.element)
        let dictionary = KeyboardDictionary(words: SwipeLexicon(words: some))
        let all = dictionary.words.allWords.filter { !$0.languages.contains(.flagged) }
        XCTAssertGreaterThan(all.count, 5_000)
        for typed in ["qiero", "graciad", "helo", "carrro", "teh", "hgola", "dont", "necestio", "aver", "tha", "comletamente", "wjat", "perp", "llluvia"] {
            let letters = taps(typed), literal = TouchAlignment.literalCost(letters, keys: fingers.keys)
            let counted = all.map { ($0, TouchAlignment.cost(of: $0.text, typed: letters, keys: fingers.keys) - literal) }.filter { $0.1 <= 4 }
                .sorted { a, b in
                    let x = a.1 - Autocorrector.commonnessWorth * Double(a.0.frequency), y = b.1 - Autocorrector.commonnessWorth * Double(b.0.frequency)
                    return x != y ? x < y : a.0.text < b.0.text
                }.prefix(12)
            let found = dictionary.candidates(for: letters, keys: fingers.keys, most: 4)
            XCTAssertEqual(found.map(\.text), counted.map(\.0.text), typed)
            for (a, b) in zip(found, counted) { XCTAssertEqual(a.cost, b.1, accuracy: 0.001, "\(typed) → \(a.text)") }
        }
    }

    func test_endings_areTheCommonest_thatStartSo() {
        let words = RealWords.small(english: ["the": 220, "then": 180, "theme": 120, "to": 210],
                                    spanish: ["perro": 150, "pero": 190, "persona": 160, "peráltez": 20])
        XCTAssertEqual(words.completions(of: "th", in: .english).map(\.text), ["the", "then", "theme"])
        XCTAssertEqual(words.completions(of: "the", in: .english, limit: 1).map(\.text), ["then"], "longer ones only")
        XCTAssertEqual(words.completions(of: "per", in: .spanish).map(\.text), ["pero", "persona", "perro", "peráltez"])
        XCTAssertEqual(words.completions(of: "perr", in: .spanish).map(\.text), ["perro"], "a doubled letter counts, though a path has it once")
        XCTAssertEqual(words.completions(of: "Pera", in: .spanish).map(\.text), ["peráltez"], "accents and capitals aside")
        XCTAssertEqual(words.completions(of: "th", in: .spanish), [])
        XCTAssertEqual(words.completions(of: "x1", in: .english), [])
        XCTAssertEqual(words.completions(of: "", in: .english), [])
    }

    /// The endings the levels skip through are the same as looking at every word.
    func test_endings_onTheRealList_matchLookingAtEveryWord() throws {
        let real = try XCTUnwrap(RealWords.dictionary), all = real.words.allWords
        for (start, language, flag) in [("gra", WordLanguage.spanish, SwipeLanguages.spanish), ("qu", .spanish, .spanish), ("th", .english, .english),
                                        ("s", .spanish, .spanish), ("comp", .english, .english), ("perr", .spanish, .spanish)] {
            let letters = KeyboardDictionary.plain(start)
            let numbers = all.filter { $0.languages.contains(flag) && !$0.languages.contains(.flagged) && $0.text.first != "'"
                && KeyboardDictionary.plain($0.text).count > letters.count && KeyboardDictionary.plain($0.text).starts(with: letters) }
                .map { Double($0.frequency) }.sorted(by: >).prefix(8)
            XCTAssertEqual(real.completions(of: start, in: language).map(\.commonness), Array(numbers), start)
        }
    }

    // MARK: Words it only recognises

    func test_knownWords_areLookedUpByHalving() throws {
        let text = "bro\t130\nidk\t118\nken\t113\nlayla\t78\nzoom\t9\nñoño\t60\n"
        let known = try XCTUnwrap(KnownWords(data: Data(text.utf8)))
        XCTAssertEqual(known.count, 6)
        for (word, number) in [("bro", 130), ("IDK", 118), ("Ken", 113), ("layla", 78), ("ñoño", 60), ("zoom", 9)] {
            XCTAssertEqual(known.commonness(of: word), UInt8(number), word)
        }
        for word in ["", "a", "br", "bros", "kena", "zzz", "id", "ñ", "layl"] { XCTAssertNil(known.commonness(of: word), word) }
    }

    func test_knownWords_refuseAFileThatIsntSorted_orIsDamaged() {
        for text in ["", "b\t1\na\t2\n", "a\t1\na\t2\n", "a\t1", "a\n", "a\t\n", "a\t999\n", "a\tx\n", "\t5\n", "a\t1\n\n"] {
            XCTAssertNil(KnownWords(data: Data(text.utf8)), text)
        }
    }

    func test_theRealKnownWords_areNoneOfTheLists_andTooCommonToChange() throws {
        let known = try XCTUnwrap(RealWords.known), dictionary = try XCTUnwrap(RealWords.dictionary)
        XCTAssertGreaterThan(known.count, 10_000)
        for word in ["idk", "pls", "omg", "whatsapp", "layla", "sami", "ken", "tqm", "xq", "kiubo", "lmk"] {
            XCTAssertNotNil(known.commonness(of: word), word)
            XCTAssertFalse(dictionary.isWord(word), "\(word) is on the word list: it doesn't need to be here")
            XCTAssertEqual(dictionary.completions(of: String(word.dropLast()), in: .english).filter { $0.text == word }, [], "recognised, never offered")
        }
        for word in ["teh", "wierd", "tommorow", "recieve", "tambien", "dont", "becuase"] { XCTAssertNil(known.commonness(of: word), word) }
    }

    // MARK: The levels

    private func fixes(_ level: CorrectionLevel, _ word: String, before: String = "") -> String? {
        RealWords.corrector(fingers.keys, level: level).strip(for: taps(word), textBefore: before, autocorrect: true).correction
    }

    func test_eachLevel_changesWhatItSays() {
        // typed, before, Light, Default, Aggressive
        let table: [(String, String, String?, String?, String?)] = [
            ("graciad", "", "gracias", "gracias", "gracias"),
            ("teh", "", "the", "the", "the"),
            ("tommorow", "", "tomorrow", "tomorrow", "tomorrow"),
            ("tambien", "", nil, "también", "también"),
            ("dont", "", nil, "don't", "don't"),
            ("i", "", nil, "I", "I"),
            ("holacomo", "", nil, "hola como", "hola como"),
            ("holaaa", "", nil, nil, "hola"),
            ("jajaja", "", nil, nil, nil),
            ("idk", "", nil, nil, nil),
            ("daniel", "", nil, nil, "Daniel"),
            ("ano", "feliz ", nil, "año", "año"),
            ("musica", "la ", nil, "música", "música"),
            ("papas", "las ", nil, nil, nil),
            ("dejame", "", nil, nil, nil),
            ("hola", "", nil, nil, nil),
        ]
        for (word, before, light, standard, aggressive) in table {
            XCTAssertEqual(fixes(.light, word, before: before), light, "light: \(word)")
            XCTAssertEqual(fixes(.standard, word, before: before), standard, "default: \(word)")
            XCTAssertEqual(fixes(.aggressive, word, before: before), aggressive, "aggressive: \(word)")
        }
    }

    /// Whatever the level: an everyday word stays, alone and after either language.
    func test_noLevel_changesAnEverydayWord() throws {
        let words = try XCTUnwrap(RealWords.dictionary).words.allWords.filter { $0.frequency >= 150 && $0.text == $0.text.lowercased() && !$0.text.contains("'") }
        XCTAssertGreaterThan(words.count, 400)
        for level in CorrectionLevel.allCases {
            let corrector = RealWords.corrector(fingers.keys, level: level)
            for word in words {
                for before in ["", "I told you ", "ya te dije que "] {
                    let fixed = corrector.strip(for: taps(word.text), textBefore: before, autocorrect: true).correction
                    XCTAssertTrue(fixed == nil || KeyboardDictionary.plain(fixed!) == KeyboardDictionary.plain(word.text), "\(level): \(before)\(word.text) → \(fixed!)")
                }
            }
        }
    }

    func test_levels_loadAndName() {
        XCTAssertEqual(CorrectionLevel.load(nil), .standard)
        XCTAssertEqual(CorrectionLevel.load("nonsense"), .standard)
        for level in CorrectionLevel.allCases { XCTAssertEqual(CorrectionLevel.load(level.rawValue), level) }
        XCTAssertEqual(CorrectionLevel.allCases.map(\.title), ["Light", "Default", "Aggressive"])
        XCTAssertTrue(SettingsStore.keys.contains(CorrectionLevel.key), "the app's choice reaches the keyboard")
    }

    // MARK: Counts for the log

    func test_kindsOfFixes_areCounted_neverTheWord() {
        let kinds: [(String, String, CorrectionCounts.Kind)] = [
            ("tambien", "también", .marks), ("dont", "don't", .marks), ("jola", "hola", .nearKey), ("trabjo", "trabajo", .missing), ("hgola", "hola", .extra),
            ("teh", "the", .misspelled), ("sbaer", "saber", .swapped), ("holacomo", "hola como", .space), ("holaaa", "hola", .more), ("cimsa", "comida", .more),
        ]
        for (typed, fixed, kind) in kinds { XCTAssertEqual(CorrectionCounts.Kind.of(typed, fixed), kind, "\(typed) → \(fixed)") }
        XCTAssertEqual(CorrectionCounts.Kind.of("omw", "On my way!", isShortcut: true), .shortcut)
        var counts = CorrectionCounts()
        XCTAssertNil(counts.line)
        counts.made(.nearKey); counts.made(.nearKey); counts.undoneLast(); counts.undoneLast(); counts.made(.space)
        XCTAssertEqual(counts.line, "a key beside 2 (1 put back), a missed space 1")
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
}
