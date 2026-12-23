import CoreGraphics
import XCTest
@testable import SpikeKit

/// Apple's answers for the fixed test words, recorded from UITextChecker on the simulator. Words not
/// in the recording are unknown (misspelled, no guesses), except the extras a test adds.
final class RecordedSource: SpellingSource {
    private var english: [String: (valid: Bool, guesses: [String])] = [:]
    private var spanish: [String: (valid: Bool, guesses: [String])] = [:]
    var extraWords: [WordLanguage: Set<String>] = [:]
    var extraGuesses: [WordLanguage: [String: [String]]] = [:]
    var extraCompletions: [WordLanguage: [String: [String]]] = [:]

    init() {
        for entry in RecordedSpelling.entries {
            english[entry.word] = (entry.englishValid, entry.englishGuesses)
            spanish[entry.word] = (entry.spanishValid, entry.spanishGuesses)
        }
    }

    func isWord(_ word: String, in language: WordLanguage) -> Bool {
        if extraWords[language]?.contains(word) == true { return true }
        return (language == .english ? english : spanish)[word]?.valid ?? false
    }

    func guesses(for word: String, in language: WordLanguage) -> [String] {
        extraGuesses[language]?[word] ?? (language == .english ? english : spanish)[word]?.guesses ?? []
    }

    func completions(for prefix: String, in language: WordLanguage) -> [String] {
        if let extra = extraCompletions[language]?[prefix] { return extra }
        return (language == .english ? RecordedSpelling.englishCompletions : RecordedSpelling.spanishCompletions)[prefix] ?? []
    }
}

final class AutocorrectTests: XCTestCase {
    private let metrics = KeyboardMetrics.forSize(.two, width: 440, compactHeight: false)
    private lazy var layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)
    private lazy var keys = LetterKeys(metrics: metrics)
    private let source = RecordedSource()
    private lazy var corrector = Autocorrector(source: source, keys: keys)

    /// Taps on the centre of each letter's key, like a careful typist.
    private func taps(_ word: String) -> [TypedLetter] {
        word.map { character in
            let base = Letters.base(character)
            guard let key = layout.key(id: String(base)) else { return TypedLetter(String(character), origin: .exact) }
            return TypedLetter(String(character), origin: .touch(CGPoint(x: key.frame.midX, y: key.frame.midY)))
        }
    }

    private func strip(_ word: String, before: String? = "", autocorrect: Bool = true,
                       rejected: Set<String> = []) -> SuggestionStrip {
        corrector.strip(for: taps(word), textBefore: before, autocorrect: autocorrect, rejected: rejected)
    }

    // MARK: Typing slips Apple's dictionaries can fix

    func test_slipsAreCorrected_inBothLanguages() {
        let expected = ["teh": "the", "jola": "hola", "hpla": "hola", "cancion": "canción", "tambien": "también",
                        "graciad": "gracias", "graciaa": "gracias", "qiero": "quiero", "porqie": "porque",
                        "nesesito": "necesito", "aqui": "aquí", "despues": "después", "telefono": "teléfono",
                        "musica": "música", "cuandp": "cuando", "becuase": "because", "sbaer": "saber"]
        for (typed, fixed) in expected {
            XCTAssertEqual(strip(typed).correction, fixed, typed)
        }
    }

    func test_contractions_getTheirApostrophe() {
        XCTAssertEqual(strip("dont").correction, "don't")
        XCTAssertEqual(strip("im").correction, "I'm", "Apple's Spanish dictionary accepts \"im\"; the table still wins")
        XCTAssertEqual(strip("wont").correction, "won't")
        XCTAssertEqual(strip("i").correction, "I")
        XCTAssertEqual(strip("Dont").correction, "Don't")
        XCTAssertNil(strip("DONT").correction, "all capitals are never touched")
    }

    // MARK: Words that must stay as typed

    func test_slangNamesAndShortWords_stayAsTyped() {
        for word in ["ahorita", "asaber", "cabal", "chivo", "porfa", "jaja", "jajaja", "ok", "okay", "bro", "lol",
                     "omw", "pues", "vos", "sos", "chamba", "cipote", "bicho", "pupusa", "simon", "ke", "xq", "cn",
                     "daniel", "laura", "esta", "está", "mas", "más", "si", "sí", "tu", "tú", "el", "él", "the",
                     "hola", "como", "que", "a", "y", "o", "de", "la", "en", "is", "lunes", "ma", "aun", "llego"] {
            XCTAssertNil(strip(word).correction, word)
        }
    }

    func test_voseo_staysAsTyped_withOrWithoutTheAccent() {
        for word in ["tenes", "tenés", "queres", "querés", "veni", "vení", "podes", "podés", "decis", "decís",
                     "tene", "vivis"] {
            XCTAssertNil(strip(word).correction, word)
        }
    }

    func test_looksLikeVoseo_needsARealVerb() {
        let spanish: (String) -> Bool = { ["tener", "querer", "venir", "decir", "vivir", "hablar"].contains($0) }
        XCTAssertTrue(WordRules.looksLikeVoseo("tenés", isSpanishWord: spanish))
        XCTAssertTrue(WordRules.looksLikeVoseo("VENI", isSpanishWord: spanish))
        XCTAssertTrue(WordRules.looksLikeVoseo("hablá", isSpanishWord: spanish))
        XCTAssertFalse(WordRules.looksLikeVoseo("graciad", isSpanishWord: spanish))
        XCTAssertFalse(WordRules.looksLikeVoseo("sos", isSpanishWord: spanish), "too short to judge")
        XCTAssertFalse(WordRules.looksLikeVoseo("ten3s", isSpanishWord: spanish))
    }

    func test_aCapitalInMidSentence_isTakenForAName() {
        XCTAssertEqual(strip("Jola", before: "").correction, "Hola", "a sentence start is capitalised anyway")
        XCTAssertEqual(strip("Jola", before: "Bueno. ").correction, "Hola")
        XCTAssertNil(strip("Jola", before: "le dije a ").correction, "mid-sentence: probably a name")
    }

    func test_onlyCapitalsChanging_isOfferedNotApplied() {
        let daniel = strip("daniel")
        XCTAssertNil(daniel.correction)
        XCTAssertEqual(daniel.others.first, "Daniel")
    }

    func test_vosCommandsWithPronouns_stayAsTyped() {
        source.extraWords[.spanish] = ["dejar", "esperar", "andar", "fijar", "callar", "decir"]
        source.extraGuesses[.spanish] = ["dejame": ["déjame"], "esperame": ["espérame"], "andate": ["andaré"],
                                         "fijate": ["fijaste"], "callate": ["callaste"], "decimelo": ["decímelo"]]
        for word in ["dejame", "esperame", "andate", "fijate", "callate", "decimelo"] {
            XCTAssertNil(strip(word, before: "").correction, word)
            XCTAssertNil(strip(word.capitalized, before: "").correction, word.capitalized)
        }
        XCTAssertEqual(strip("becuase").correction, "because", "ends like \"se\", but \"becuar\" is no verb")
    }

    func test_pronounCommands_needAVerbOfThreeLettersOrMore_exceptOirAndDar() {
        source.extraWords[.spanish] = ["ser", "par", "mar"]
        source.extraGuesses[.spanish] = ["selos": ["celos"], "sete": ["siete"], "panos": ["paños"], "mase": [],
                                         "oime": ["oírme"], "oinos": ["oírnos"], "danoslo": ["dañoso"],
                                         "damelo": ["dámelo"]]
        source.extraGuesses[.english] = ["mase": ["made"]]
        XCTAssertEqual(strip("selos").correction, "celos", "c spelt as s, not \"se\" (ser) + \"los\"")
        XCTAssertEqual(strip("sete").correction, "siete")
        XCTAssertEqual(strip("panos").correction, "paños")
        XCTAssertEqual(strip("mase").correction, "made")
        XCTAssertNil(strip("oime").correction, "oíme (oír), Salvadoran for \"listen\"")
        XCTAssertNil(strip("oinos").correction)
        XCTAssertNil(strip("danoslo").correction, "da + nos + lo (dar): give it to us")
        XCTAssertNil(strip("damelo").correction, "dar commands are left as typed, like every vos command")
    }

    func test_nosCommands_stayAsTyped_andAnNOnTheEdgeNextToM_offersTheMosWordFirst() throws {
        source.extraWords[.spanish] = ["avisar", "avisamos", "estar", "estamos", "decir", "decimos"]
        source.extraGuesses[.spanish] = ["avisanos": ["avísanos", "avisamos"], "estanos": ["estamos"],
                                         "decinos": ["decimos", "dinos"]]
        let n = try XCTUnwrap(layout.key(id: "n")), m = try XCTUnwrap(layout.key(id: "m"))
        XCTAssertGreaterThan(m.frame.minX, n.frame.maxX)
        func typed(_ word: String, nAt x: CGFloat) -> [TypedLetter] {
            var letters = taps(word)
            letters[letters.count - 3] = TypedLetter("n", origin: .touch(CGPoint(x: x, y: n.frame.midY)))
            return letters
        }
        let edgeNextToM = n.frame.maxX - 1
        func strip(_ letters: [TypedLetter], before: String = "") -> SuggestionStrip {
            corrector.strip(for: letters, textBefore: before, autocorrect: true)
        }
        for word in ["avisanos", "decinos", "Estanos"] {
            let centred = strip(taps(word)), edge = strip(typed(word, nAt: edgeNextToM))
            XCTAssertNil(centred.correction, word)
            XCTAssertNil(edge.correction, "\(word): a vos command is never changed by itself")
        }
        XCTAssertEqual(strip(typed("avisanos", nAt: edgeNextToM)).others.first, "avisamos", "n's edge next to m: offered first")
        XCTAssertEqual(strip(typed("Estanos", nAt: edgeNextToM)).others.first, "Estamos")
        XCTAssertNotEqual(strip(typed("avisanos", nAt: n.frame.minX + 2)).others.first, "avisamos")
        let fifthOfTheWay = n.frame.midX + 0.2 * (m.frame.midX - n.frame.midX)
        XCTAssertNotEqual(strip(typed("avisanos", nAt: fifthOfTheWay)).others.first, "avisamos",
                          "a fifth of the way to m is still squarely on n")
        XCTAssertNotEqual(strip(typed("Avisanos", nAt: edgeNextToM), before: "hola ").others.first, "Avisamos",
                          "capitalised mid-sentence: a name, not a slip")
    }

    func test_aRealNosWord_withItsNOnTheEdgeNextToM_offersTheMosWord_withoutApplyingIt() throws {
        source.extraWords[.spanish] = ["estar", "estamos", "estanos", "avisar", "avisamos", "avísanos"]
        source.extraWords[.english] = ["came", "home", "now"]
        let n = try XCTUnwrap(layout.key(id: "n"))
        func edge(_ word: String) -> [TypedLetter] {
            var letters = taps(word)
            letters[letters.count - 3] = TypedLetter("n", origin: .touch(CGPoint(x: n.frame.maxX - 1, y: n.frame.midY)))
            return letters
        }
        XCTAssertFalse(corrector.strip(for: taps("estanos"), textBefore: "", autocorrect: true).others.contains("estamos"))
        let strip = corrector.strip(for: edge("estanos"), textBefore: "", autocorrect: true)
        XCTAssertNil(strip.correction, "a real word: offered, never applied")
        XCTAssertEqual(strip.others.first, "estamos")
        XCTAssertEqual(corrector.strip(for: edge("Avísanos"), textBefore: "", autocorrect: true).others.first, "Avisamos",
                       "the -mos word as spelt by the dictionary, in the typed word's capitals")
        XCTAssertFalse(corrector.strip(for: edge("estanos"), textBefore: "came home now ", autocorrect: true)
                        .others.contains("estamos"), "not after English words")
    }

    func test_vosCommands_stayAsTyped_evenAfterEnglishWords() {
        source.extraWords[.spanish] = ["becar", "dejar", "fijar"]
        source.extraWords[.english] = ["wait", "came", "home", "now"]
        source.extraGuesses[.english] = ["becase": ["because"]]
        source.extraGuesses[.spanish] = ["becase": [], "dejame": ["déjame"], "fijate": ["fíjate"]]
        XCTAssertNil(strip("dejame", before: "wait, ").correction, "people mix languages")
        XCTAssertNil(strip("fijate", before: "came home now ").correction)
        let becase = strip("becase", before: "came home now ")
        XCTAssertNil(becase.correction, "shaped like becá + se: left alone (iOS's Spanish dictionary knows it anyway)")
        XCTAssertEqual(becase.others.first, "because", "but offered")
    }

    func test_letterBase_matchesFolding_forPlainAndAccentedLetters() {
        let pairs: [(Character, Character)] = [("A", "a"), ("z", "z"), ("'", "'"), ("1", "1"), (" ", " "),
                                               ("é", "e"), ("Ñ", "n"), ("ü", "u"), ("Ç", "c"), ("Á", "a"),
                                               ("@", "@"), ("_", "_"), ("[", "[")]
        for (character, base) in pairs {
            XCTAssertEqual(Letters.base(character), base, String(character))
        }
    }

    func test_aGuessThatAddsACapital_isOfferedNotApplied() {
        source.extraGuesses[.english] = ["daniek": ["Daniel"]]
        source.extraGuesses[.spanish] = ["daniek": ["Daniel"]]
        let daniek = strip("daniek")
        XCTAssertNil(daniek.correction, "a name is never forced onto a lowercase word, even one key off")
        XCTAssertEqual(daniek.others.first, "Daniel")
    }

    func test_anExtraLetter_isOfferedNotApplied() {
        let asaber = strip("asaber")
        XCTAssertNil(asaber.correction)
        XCTAssertTrue(asaber.others.contains("saber"), "\(asaber.others)")
        XCTAssertFalse(asaber.others.contains("a saber"), "guesses with spaces are left out")
    }

    func test_aGuessThatOnlyAddsLettersAtTheEnd_isACompletion_notACorrection() {
        source.extraGuesses[.english] = ["hol": ["hold", "hole"]]
        let hol = strip("hol")
        XCTAssertNil(hol.correction)
        XCTAssertTrue(hol.others.contains("hold") || hol.others.contains("hola"), "\(hol.others)")
    }

    /// Found on the simulator with Apple's real dictionaries: "grac" got "frac" (g is next to f) as
    /// its fix, so a space would have typed "frac" in the middle of "gracias".
    func test_aWordStillBeingTyped_getsTheLongerWordsFirst_andNoLetterChanges() {
        source.extraCompletions[.spanish] = ["gr": ["grande", "gracias", "gran"]]
        source.extraGuesses[.spanish] = ["grac": ["frac"]]
        source.extraGuesses[.english] = ["grac": ["Grace", "frac"]]
        let grac = strip("grac")
        XCTAssertNil(grac.correction)
        XCTAssertEqual(grac.others.first, "gracias")
        XCTAssertEqual(grac.slots.middle, "gracias")
    }

    func test_aWordStillBeingTyped_stillGetsItsAccent() {
        source.extraCompletions[.spanish] = ["cancion": ["cancionero"]]
        XCTAssertEqual(strip("cancion").correction, "canción")
    }

    func test_namesStartingWithTheWord_dontCountAsLongerWords() {
        source.extraCompletions[.english] = ["teh": ["Tehran", "Teheran"], "te": ["Tehran", "ten"]]
        XCTAssertEqual(strip("teh").correction, "the")
        // A common ordinary word does: a swap is no longer a small enough fix.
        source.extraCompletions[.english] = ["teh": ["tehee"], "te": ["ten", "tehee"]]
        XCTAssertNil(strip("teh").correction)
    }

    func test_aRareLongerWord_doesntStopAFix() {
        // "thw" starts "thwart", which isn't among Apple's likeliest "th" words: still a slip for "the".
        source.extraCompletions[.english] = ["thw": ["thwart", "thwack"]]
        source.extraCompletions[.spanish] = ["thw": []]
        XCTAssertEqual(strip("thw", before: "I said ").correction, "the")
    }

    func test_withNoLongerWords_guessesComeFirst() {
        let asaber = strip("asaber")
        XCTAssertEqual(asaber.others.first, "saber")
    }

    // MARK: Where the finger landed

    func test_theFingerDecidesBetweenGuesses() throws {
        source.extraGuesses[.spanish] = ["gola": ["hola", "fola"]]
        source.extraGuesses[.english] = ["gola": []]
        let g = try XCTUnwrap(layout.key(id: "g")), h = try XCTUnwrap(layout.key(id: "h"))
        let f = try XCTUnwrap(layout.key(id: "f"))
        func typed(gAt x: CGFloat) -> [TypedLetter] {
            [TypedLetter("g", origin: .touch(CGPoint(x: x, y: g.frame.midY)))] + taps("ola").map { $0 }
        }
        // A "g" typed on g's right edge, toward h, meant "hola"; on its left edge, toward f, "fola".
        let towardH = corrector.strip(for: typed(gAt: g.frame.maxX - 1), textBefore: "", autocorrect: true)
        XCTAssertEqual(towardH.correction, "hola")
        let towardF = corrector.strip(for: typed(gAt: g.frame.minX + 1), textBefore: "", autocorrect: true)
        XCTAssertEqual(towardF.correction, "fola")
        XCTAssertGreaterThan(h.frame.minX, f.frame.maxX)
    }

    func test_aFarAwayLetter_isNotCorrected() {
        // "q" for "p" is the whole keyboard away: not a slip.
        source.extraGuesses[.english] = ["qark": ["park"]]
        XCTAssertNil(strip("qark").correction)
    }

    func test_spellingByEar_costsLikeANearMiss() {
        XCTAssertEqual(TouchAlignment.cost(of: "necesito", typed: taps("nesesito"), keys: keys),
                       TouchAlignment.soundAlike, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "vamos", typed: taps("bamos"), keys: keys),
                       TouchAlignment.soundAlike, accuracy: 0.01, "b and v aren't neighbours, but sound alike")
        XCTAssertTrue(TouchAlignment.soundsAlike("z", "s"))
        XCTAssertFalse(TouchAlignment.soundsAlike("s", "t"))
        // Next-door keys keep their (cheaper) distance cost: v and b are neighbours.
        XCTAssertLessThan(TouchAlignment.cost(of: "vaca", typed: taps("baca"), keys: keys), TouchAlignment.soundAlike + 0.01)
    }

    func test_alignmentCosts() {
        let the = TouchAlignment.cost(of: "the", typed: taps("teh"), keys: keys)
        XCTAssertEqual(the, TouchAlignment.swappedLetters, accuracy: 0.01, "teh → the is one swap of centred taps")
        XCTAssertEqual(TouchAlignment.cost(of: "canción", typed: taps("cancion"), keys: keys),
                       TouchAlignment.addedAccent, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "quiero", typed: taps("qiero"), keys: keys),
                       TouchAlignment.missingLetter, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "saber", typed: taps("asaber"), keys: keys),
                       TouchAlignment.extraLetter, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "don't", typed: taps("dont"), keys: keys),
                       TouchAlignment.missingApostrophe, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "hello", typed: taps("helo"), keys: keys),
                       TouchAlignment.missingDoubledLetter, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "help", typed: taps("hellp"), keys: keys),
                       TouchAlignment.doubledExtraLetter, accuracy: 0.01)
        // A centred tap on the key next door costs about 2.
        XCTAssertEqual(TouchAlignment.cost(of: "hola", typed: taps("jola"), keys: keys), 2, accuracy: 0.05)
        XCTAssertEqual(TouchAlignment.literalCost(taps("jola"), keys: keys), 0, accuracy: 0.001)
    }

    func test_anAccentChosenOnPurpose_isExpensiveToChange() {
        let chosen = [TypedLetter("é", origin: .exact)]
        XCTAssertEqual(TouchAlignment.cost(of: "e", typed: chosen, keys: keys), TouchAlignment.changedAccent, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "é", typed: chosen, keys: keys), 0, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "a", typed: chosen, keys: keys), TouchAlignment.notTheChosenLetter
                       + 0, accuracy: 0.01)
    }

    func test_lettersFromTheTextField_countAsCentredTaps() {
        let unknown = "jola".map { TypedLetter(String($0), origin: .unknown) }
        XCTAssertEqual(TouchAlignment.cost(of: "hola", typed: unknown, keys: keys), 2, accuracy: 0.05)
        XCTAssertEqual(corrector.strip(for: unknown, textBefore: "", autocorrect: true).correction, "hola")
    }

    // MARK: Language of the last few words

    func test_theLastWordsLanguage_breaksTies() {
        source.extraWords[.english] = ["think", "said"]
        XCTAssertEqual(LanguageGuess.language(of: "quiero que me ", source: source), .spanish)
        XCTAssertEqual(LanguageGuess.language(of: "the hold is ", source: source), nil, "\"is\" is valid in both")
        XCTAssertEqual(LanguageGuess.language(of: "I think the ", source: source), .english)
        XCTAssertNil(LanguageGuess.language(of: nil, source: source))
        XCTAssertNil(LanguageGuess.language(of: "", source: source))
        // "yoi" could be "you" or "yo": the conversation decides.
        XCTAssertEqual(strip("yoi", before: "I think ").correction, "you")
        XCTAssertEqual(strip("yoi", before: "pues mira que ").correction, "you", "u is next to i, o is not: still you")
    }

    func test_otherLanguagesGuesses_costMore() {
        source.extraGuesses[.english] = ["mesa": []]
        source.extraWords[.spanish] = ["quiero", "que"]
        // "thw" in Spanish: Apple's Spanish guess is also "the"; the English one wins with no penalty in English.
        XCTAssertEqual(strip("thw", before: "I said ").correction, "the")
    }

    // MARK: The bar

    func test_bar_showsTheTypedWord_theCorrection_andAnother() {
        let teh = strip("teh")
        XCTAssertEqual(teh.slots.typed, "teh")
        XCTAssertEqual(teh.slots.middle, "the")
        XCTAssertNotNil(teh.slots.right)
        XCTAssertNotEqual(teh.slots.right, "the", "no word twice")
        XCTAssertEqual(SuggestionStrip.empty.slots.typed, nil)
    }

    func test_bar_offersCompletions_SpanishFirstWhenUnsure() {
        source.extraWords[.english] = ["said"]
        let grac = strip("grac")
        XCTAssertNil(grac.correction)
        XCTAssertEqual(grac.others.first, "gracias")
        let english = strip("grac", before: "I said the ")
        XCTAssertEqual(english.others.first, "grace")
    }

    func test_bar_keepsTheTypedCapital_onCompletions() {
        XCTAssertEqual(strip("Grac").others.first, "Gracias")
    }

    func test_bar_offersTheAccentedTwin_ofASpanishWord() {
        source.extraWords[.english] = ["think"]
        XCTAssertTrue(strip("como").others.contains("cómo"), "\(strip("como").others)")
        XCTAssertTrue(strip("esta").others.contains("está"), "\(strip("esta").others)")
        XCTAssertFalse(strip("the").others.contains { $0.contains("é") })
        XCTAssertFalse(strip("como", before: "I think the ").others.contains("cómo"), "not after English words")
    }

    func test_bar_neverListsTheSameWordTwice() {
        for word in ["teh", "graciad", "dont", "como", "grac", "Gra", "hol", "daniel"] {
            let strip = strip(word)
            let all = [strip.typed] + (strip.correction.map { [$0] } ?? []) + strip.others
            XCTAssertEqual(Set(all).count, all.count, "\(word): \(all)")
            XCTAssertLessThanOrEqual(strip.others.count, 2)
        }
    }

    // MARK: Off switches

    func test_autocorrectOff_orRejected_correctsNothing_butStillSuggests() {
        let off = strip("teh", autocorrect: false)
        XCTAssertNil(off.correction)
        XCTAssertTrue(off.others.contains("the"))
        XCTAssertNil(strip("teh", rejected: ["teh"]).correction)
        XCTAssertNil(strip("dont", rejected: ["dont"]).correction)
    }

    func test_wordsWithDigitsOrSymbols_areNotCorrected() {
        source.extraGuesses[.english] = ["teh2": ["the"]]
        XCTAssertNil(strip("teh2").correction)
    }

    func test_emptyWord_givesAnEmptyBar() {
        XCTAssertEqual(corrector.strip(for: [], textBefore: "hola ", autocorrect: true), .empty)
    }

    // MARK: Apple's lexicon

    func test_lexicon_namesAreKept_andTextReplacementsApply() {
        var withLexicon = corrector
        withLexicon.lexicon = UserLexicon(entries: [("Dulcinea", "Dulcinea"), ("omw", "On my way!"),
                                                    ("two words", "x")])
        source.extraGuesses[.spanish] = ["dulcinea": ["Dulsinea"]]
        XCTAssertNil(withLexicon.strip(for: taps("dulcinea"), textBefore: "", autocorrect: true).correction)
        XCTAssertEqual(withLexicon.strip(for: taps("omw"), textBefore: "", autocorrect: true).correction, "On my way!")
        XCTAssertEqual(withLexicon.lexicon.replacements.count, 1, "a shortcut with a space can't be typed as one word")
    }

    // MARK: Small rules

    func test_transferCase() {
        XCTAssertEqual(WordRules.transferCase(from: "Teh", to: "the"), "The")
        XCTAssertEqual(WordRules.transferCase(from: "TEH", to: "the"), "THE")
        XCTAssertEqual(WordRules.transferCase(from: "im", to: "I'm"), "I'm")
        XCTAssertEqual(WordRules.transferCase(from: "ñ", to: "ñu"), "ñu")
        XCTAssertEqual(WordRules.transferCase(from: "Ñ", to: "ñu"), "Ñu")
        XCTAssertEqual(WordRules.transferCase(from: "", to: "x"), "x")
    }

    func test_trailingWord() {
        XCTAssertEqual(WordRules.trailingWord(in: "hola qué tal"), "tal")
        XCTAssertEqual(WordRules.trailingWord(in: "I don't"), "don't")
        XCTAssertEqual(WordRules.trailingWord(in: "hola "), "")
        XCTAssertEqual(WordRules.trailingWord(in: "¿qué"), "qué")
        XCTAssertEqual(WordRules.trailingWord(in: nil), "")
    }
}
