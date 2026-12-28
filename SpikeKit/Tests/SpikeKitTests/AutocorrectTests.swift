import CoreGraphics
import XCTest
@testable import SpikeKit

/// The bar and autocorrect, at the default level, on the keyboard's own dictionary (beta 53; on Apple's recorded answers before).
final class AutocorrectTests: XCTestCase {
    private let fingers = TestFingers()
    private var layout: KeyboardLayout { fingers.layout }
    private var keys: LetterKeys { fingers.keys }
    private lazy var corrector = RealWords.corrector(keys)

    private func taps(_ word: String) -> [TypedLetter] { fingers.taps(word) }

    private func strip(_ word: String, before: String? = "", autocorrect: Bool = true, rejected: Set<String> = []) -> SuggestionStrip {
        corrector.strip(for: taps(word), textBefore: before, autocorrect: autocorrect, rejected: rejected)
    }

    override func setUpWithError() throws {
        XCTAssertNotNil(RealWords.dictionary, "a word file in Keyboard/ is missing or damaged, or the tree isn't the list's")
        XCTAssertNotNil(RealWords.known, "Keyboard/known-words.txt is missing or not sorted")
        XCTAssertNotNil(RealWords.nextWords)
    }

    // MARK: Typing slips

    func test_slipsAreCorrected_inBothLanguages() {
        let expected = ["teh": "the", "jola": "hola", "hpla": "hola", "cancion": "canción", "tambien": "también",
                        "graciad": "gracias", "graciaa": "gracias", "qiero": "quiero", "porqie": "porque",
                        "nesesito": "necesito", "aqui": "aquí", "despues": "después", "telefono": "teléfono",
                        "cuandp": "cuando", "becuase": "because", "sbaer": "saber", "manejamdo": "manejando", "iglesa": "iglesia",
                        "trabjo": "trabajo", "tomorow": "tomorrow", "graciws": "gracias", "peopke": "people"]
        for (typed, fixed) in expected {
            XCTAssertEqual(strip(typed).correction, fixed, typed)
        }
    }

    func test_contractions_getTheirApostrophe() {
        XCTAssertEqual(strip("dont").correction, "don't")
        XCTAssertEqual(strip("im").correction, "I'm")
        XCTAssertEqual(strip("wont").correction, "won't", "a rare word, but the table wins")
        XCTAssertEqual(strip("shouldve").correction, "should've")
        XCTAssertEqual(strip("i").correction, "I")
        XCTAssertEqual(strip("Dont").correction, "Don't")
        XCTAssertNil(strip("DONT").correction, "all capitals are never touched")
        XCTAssertEqual(strip("dkdn't", before: "I ").correction, "didn't", "a slip in a word with its apostrophe")
    }

    func test_commonMisspellings_areFixed_evenWhereAnotherWordIsNearer() {
        let expected = ["wierd": "weird", "definately": "definitely", "tommorow": "tomorrow", "Recieve": "Receive", "seperate": "separate",
                        "alot": "a lot", "nesecito": "necesito", "porfavor": "por favor"]
        for (typed, fixed) in expected { XCTAssertEqual(strip(typed).correction, fixed, typed) }
    }

    /// None of the "wrong" spellings may be a word of its own, and what they're changed into must be words.
    func test_theMisspellingsTable_holdsNoRealWords() throws {
        let dictionary = try XCTUnwrap(RealWords.dictionary)
        XCTAssertGreaterThan(CommonMisspellings.fixes.count, 400)
        for (wrong, right) in CommonMisspellings.fixes {
            XCTAssertFalse(dictionary.isWord(wrong), "\(wrong) is a word")
            XCTAssertNil(WordRules.contraction(for: wrong), wrong)
            for word in right.split(separator: " ") { XCTAssertGreaterThan(dictionary.commonness(of: String(word)), 40, "\(wrong): \(word)") }
        }
    }

    // MARK: Words that must stay as typed

    func test_slangNamesAndShortWords_stayAsTyped() {
        for word in ["ahorita", "asaber", "cabal", "chivo", "porfa", "jaja", "jajaja", "ok", "okay", "bro", "lol",
                     "omw", "pues", "vos", "sos", "chamba", "cipote", "bicho", "pupusa", "simon", "ke", "xq", "cn",
                     "daniel", "laura", "esta", "está", "más", "si", "sí", "tu", "tú", "el", "él", "the",
                     "hola", "como", "que", "a", "y", "o", "de", "la", "en", "is", "lunes", "ma", "llego",
                     // Beta 53: each of these came out as another word in the first trial.
                     "idk", "pls", "Ken", "Sami", "Layla", "omg", "tqm", "ntp", "whatsapp", "kiubo", "jein", "nel", "chero", "Cheros",
                     "chunche", "jocote", "shuco", "pacaya", "tbh", "lmk", "wyd"] {
            XCTAssertNil(strip(word).correction, word)
        }
    }

    func test_stretchedWordsAndLaughs_stayAsTyped() {
        for word in ["siii", "Siiii", "holaaa", "nooo", "yesss", "graciasss", "muchooo", "jajajaja", "jejeje", "hahaha", "jajajsja", "Jajaja"] {
            XCTAssertNil(strip(word).correction, word)
        }
        for word in ["siii", "holaaa", "nooo"] { XCTAssertTrue(Informal.isStretched(word), word) }
        for word in ["leer", "carro", "book", "sii", "111"] { XCTAssertFalse(Informal.isStretched(word), word) }
        for word in ["jaja", "jeje", "jajaja", "hahaha", "ajajaja", "jajajsja"] { XCTAssertTrue(Informal.isLaugh(word), word) }
        for word in ["ja", "hoja", "caja", "hijo", "jajo", "bajaba", "hehs", "aja"] { XCTAssertFalse(Informal.isLaugh(word), word) }
    }

    func test_voseo_isNoOtherWord_andGetsItsAccent() {
        for word in ["tenés", "querés", "vení", "podés", "decís", "digás", "vayás", "llegués", "hagás"] {
            XCTAssertNil(strip(word).correction, word)
        }
        // Beta 54: accents put back where the plain spelling is a word too.
        for (word, right) in [("tenes", "tenés"), ("queres", "querés"), ("veni", "vení"), ("decis", "decís"), ("vivis", "vivís")] {
            XCTAssertEqual(strip(word).correction, right, word)
        }
        XCTAssertNil(strip("podes").correction, "as common without it (podar), and nothing before says which")
    }

    // MARK: Accents left out of a word that is one without them too (beta 54)

    private func fixed(_ word: String, _ before: String, _ level: CorrectionLevel, lexicon: UserLexicon = UserLexicon(), rejected: Set<String> = [],
                       writing: WritingContext = WritingContext()) -> String? {
        RealWords.corrector(keys, level: level, lexicon: lexicon)
            .strip(for: taps(word), textBefore: before, autocorrect: true, rejected: rejected, writing: writing).correction
    }

    func test_theAccentIsPutIn_whereTheAccentedWordIsMeant() {
        for (word, before, right) in [("musica", "me gusta la ", "música"), ("mas", "te quiero ", "más"), ("mama", "mi ", "mamá"), ("papa", "mi ", "papá"),
                                      ("esta", "ella ", "está"), ("estas", "como ", "estás"), ("Musica", "", "Música"), ("que", "¿", "qué"), ("quien", "¿con ", "quién")] {
            for level in [CorrectionLevel.standard, .aggressive] { XCTAssertEqual(fixed(word, before, level), right, "\(level): \(before)\(word)") }
            XCTAssertNil(fixed(word, before, .light), "Light puts in no accents: \(word)")
        }
        XCTAssertEqual(fixed("mas", "te quiero ", .standard, writing: WritingContext(uses: 40)), "más", "however often it was written without")
    }

    func test_noAccent_whereThePlainWordIsMeant_orItIsntClear() {
        for (word, before) in [("esta", "en "), ("esta", ""), ("se", "no "), ("se", "ya "), ("si", ""), ("el", "en "), ("tu", "con "), ("mi", "es "), ("que", "el "), ("que", "creo "),
                               ("como", "es "), ("solo", "un "), ("de", "la "), ("te", "yo "), ("cuando", "y "), ("donde", "la casa "), ("quien", "la persona a "),
                               ("mama", "I love my "), ("papa", "my "), ("cafe", "at the "), ("resume", "my "), ("sabia", "una mujer muy ")] {
            for level in [CorrectionLevel.standard, .aggressive] { XCTAssertNil(fixed(word, before, level), "\(level): \(before)\(word)") }
        }
        // (Independent review, 2026-12-26.) Forms of one verb that differ only by the ending's accent stay as
        // they were typed.
        for phrase in ["ahorita te confirmo", "yo te confirmo", "confirmo", "yo lo compro", "mañana lo compro", "le explico", "yo participo", "yo te grabo", "ya casi termino",
                       "ahorita termino", "te busco", "yo le pregunto", "siempre gano", "te visito", "mañana te deposito", "yo practico", "ahorita lo publico", "si me animo",
                       "cuando llegue", "ojalá llegue", "que me levante", "que lo compre", "que no me canse", "que lo deje", "que lo busque", "que me saque",
                       "sopa de papa", "comer papa", "pelar la papa", "el Papa", "el que bebe", "se bebe", "quien bebe", "ella es seria", "esta seria", "Los Angeles",
                       "vivo en Los Angeles", "se rio", "hola Cristian"] {
            let word = WordRules.trailingWord(in: phrase)
            for level in [CorrectionLevel.standard, .aggressive] { XCTAssertNil(fixed(word, String(phrase.dropLast(word.count)), level), "\(level): \(phrase)") }
        }
        for (word, before, right) in [("bebe", "mi ", "bebé"), ("sera", "que ", "será"), ("seria", "eso ", "sería"), ("jesus", "gracias a ", "Jesús")] {
            XCTAssertEqual(fixed(word, before, .aggressive), right, before + word)
        }
        XCTAssertNil(fixed("mas", "te quiero ", .aggressive, rejected: ["mas"]), "put back once: never again")
        XCTAssertNil(fixed("mama", "mi ", .standard, lexicon: UserLexicon(entries: [("mama", "mama")])), "spelled so in the personal dictionary")
        XCTAssertEqual(fixed("dimero", "no tengo ", .standard), "dinero", "a slip, not the rare word with its letters")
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

    func test_aName_isOfferedWithItsCapital_notChanged() {
        let daniel = strip("daniel")
        XCTAssertNil(daniel.correction)
        XCTAssertEqual(daniel.others.first, "Daniel")
        let slip = strip("daniek")
        XCTAssertNil(slip.correction, "a name is never forced onto a lowercase word, even one key off")
        XCTAssertEqual(slip.others.first, "Daniel")
    }

    func test_vosCommandsWithPronouns_stayAsTyped() {
        for word in ["dejame", "esperame", "andate", "fijate", "callate", "decimelo", "avisame", "llamame", "contanos"] {
            XCTAssertNil(strip(word, before: "").correction, word)
            XCTAssertNil(strip(word.capitalized, before: "").correction, word.capitalized)
            XCTAssertNil(strip(word, before: "came home now ").correction, "\(word): people mix languages")
        }
        XCTAssertNil(strip("oime").correction, "oíme (oír), Salvadoran for \"listen\"")
        XCTAssertNil(strip("danoslo").correction, "da + nos + lo (dar): give it to us")
        XCTAssertEqual(strip("becuase").correction, "because", "ends like \"se\", but \"becuar\" is no verb")
    }

    func test_nosCommands_stayAsTyped_andAnNOnTheEdgeNextToM_offersTheMosWordFirst() throws {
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
            XCTAssertNil(strip(taps(word)).correction, word)
            XCTAssertNil(strip(typed(word, nAt: edgeNextToM)).correction, "\(word): a vos command is never changed by itself")
        }
        XCTAssertEqual(strip(typed("avisanos", nAt: edgeNextToM)).others.first, "avisamos", "n's edge next to m: offered first")
        XCTAssertEqual(strip(typed("Estanos", nAt: edgeNextToM)).others.first, "Estamos")
        XCTAssertNotEqual(strip(typed("avisanos", nAt: n.frame.minX + 2)).others.first, "avisamos")
        XCTAssertNotEqual(strip(typed("Avisanos", nAt: edgeNextToM), before: "hola ").others.first, "Avisamos",
                          "capitalised mid-sentence: a name, not a slip")
    }

    func test_letterBase_matchesFolding_forPlainAndAccentedLetters() {
        let pairs: [(Character, Character)] = [("A", "a"), ("z", "z"), ("'", "'"), ("1", "1"), (" ", " "),
                                               ("é", "e"), ("Ñ", "n"), ("ü", "u"), ("Ç", "c"), ("Á", "a"),
                                               ("@", "@"), ("_", "_"), ("[", "[")]
        for (character, base) in pairs {
            XCTAssertEqual(Letters.base(character), base, String(character))
        }
    }

    func test_aGuessThatOnlyAddsLettersAtTheEnd_isACompletion_notACorrection() {
        for word in ["hol", "grac", "Grac", "necesi", "comis"] { XCTAssertNil(strip(word).correction, word) }
        XCTAssertEqual(strip("airpor", before: "at the ").correction, "airport", "one last letter, of a word of five or more")
        XCTAssertNil(strip("wel", before: "as ").correction, "too short: mostly half of a word split by the space bar")
    }

    func test_typedAccents_areKept() {
        for word in ["digás", "vayás", "Digás"] {
            XCTAssertNil(strip(word).correction, word)
        }
        XCTAssertTrue(Autocorrector.onlyRemovesAccents("digas", from: "digás"))
        XCTAssertTrue(Autocorrector.onlyRemovesAccents("Digas", from: "Digás"))
        XCTAssertTrue(Autocorrector.onlyRemovesAccents("ano", from: "año"), "a tilde too")
        XCTAssertFalse(Autocorrector.onlyRemovesAccents("también", from: "tambíen"))
        XCTAssertFalse(Autocorrector.onlyRemovesAccents("digás", from: "digás"))
        XCTAssertFalse(Autocorrector.onlyRemovesAccents("dijas", from: "digás"))
    }

    func test_theRightLettersWithoutTheirAccent_areNeverAnotherWord() {
        // "oís" and "is" are as near: the user typed every letter of one of them.
        XCTAssertEqual(strip("ois", before: "vos ").correction, "oís")
    }

    // MARK: What the independent review found (2026-12-26): each came out as another word

    func test_pluralsAndVerbsWithPronouns_ofListedWords_stay() {
        for (word, before) in [("chumpas", "las "), ("cheles", "los "), ("jocotes", "los "), ("tanates", "los "), ("izotes", ""), ("chompipes", ""), ("manejabas", "vos "),
                               ("orarle", "voy a "), ("esperarlas", "no puedo "), ("cierrala", ""), ("buscandolas", "ando "), ("tocaras", "si "),
                               ("textin", "im "), ("prayin", ""), ("workin", "im ")] {
            XCTAssertNil(strip(word, before: before).correction, word)
        }
        XCTAssertEqual(strip("thes", before: "at ").correction, "the", "nothing is more than one \"the\"")
    }

    func test_partOfAHashtagANameOrANumber_isNeverTouched() {
        for (word, before) in [("nofilter", "#"), ("familytime", "mirá @"), ("teh", "#"), ("jola", "a/"), ("teh", "3")] {
            XCTAssertNil(strip(word, before: before).correction, before + word)
        }
        XCTAssertEqual(strip("teh", before: "ok,").correction, "the", "a comma without its space is only a comma")
        XCTAssertNil(strip("holacomo", before: "ok,").correction, "but no space is put in there")
        XCTAssertEqual(strip("holacomo", before: "¿").correction, "hola como")
    }

    func test_typedApostrophes_stay() {
        for (word, before) in [("kids'", "the "), ("brothers'", "his "), ("pa'", "voy "), ("ken's", "is that "), ("voy'", "me dijo 'ya "), ("mom's", "my ")] {
            XCTAssertNil(strip(word, before: before).correction, word)
        }
    }

    func test_anEverydayWordWithoutItsAccent_isntTheRareNameSpelledSo() {
        for (word, before, fixed) in [("dias", "buenos ", "días"), ("tia", "mi ", "tía"), ("rio", "el ", "río"), ("mia", "esa es ", "mía")] {
            XCTAssertEqual(strip(word, before: before).correction, fixed, word)
            XCTAssertFalse(strip(word, before: before).others.contains(fixed.folding(options: .diacriticInsensitive, locale: nil).capitalized), word)
            XCTAssertEqual(RealWords.corrector(keys, level: .aggressive).strip(for: taps(word), textBefore: before, autocorrect: true).correction, fixed, word)
            XCTAssertNil(RealWords.corrector(keys, level: .light).strip(for: taps(word), textBefore: before, autocorrect: true).correction, word)
        }
        // Slang that is also a name keeps its small letter, at every level.
        for level in CorrectionLevel.allCases {
            for word in ["mara", "cora", "simon"] {
                XCTAssertNil(RealWords.corrector(keys, level: level).strip(for: taps(word), textBefore: "la ", autocorrect: true).correction, "\(level): \(word)")
            }
        }
    }

    func test_misspellings_goByTheLanguageAndLeaveNames() {
        XCTAssertNil(strip("Grammer", before: "his name is Kelsey ").correction, "a name in mid-sentence")
        XCTAssertEqual(strip("grammer", before: "check the ").correction, "grammar")
        XCTAssertNotEqual(strip("recive", before: "ella no lo ").correction, "receive", "in Spanish that's \"recibe\"")
        XCTAssertEqual(strip("analisis", before: "me hicieron un ").correction, "análisis")
        let contact = RealWords.corrector(keys, lexicon: UserLexicon(entries: [("Wierd", "Wierd")]))
        XCTAssertNil(contact.strip(for: taps("wierd"), textBefore: "", autocorrect: true).correction, "a contact's name")
    }

    func test_informalWords_dontGetAnAccentTheyDontHave() {
        for (word, before) in [("compas", "mis "), ("uni", "la "), ("chale", ""), ("zafo", ""), ("chuca", "anda "), ("chambrear", "le gusta "), ("zipote", "ese "),
                               ("cachada", "una "), ("pupusera", "la "), ("tusas", ""), ("canche", ""), ("salpor", "un "), ("cabron", "que ")] {
            XCTAssertNil(strip(word, before: before).correction, word)
        }
    }

    func test_aLastLetterHeld_stays_whereThatsHowPeopleWriteIt() {
        for word in ["byee", "okayy", "dalee", "noo", "holaa", "sii"] {
            for level in [CorrectionLevel.light, .standard] {
                XCTAssertNil(RealWords.corrector(keys, level: level).strip(for: taps(word), textBefore: "", autocorrect: true).correction, "\(level): \(word)")
            }
        }
        for (word, fixed) in [("andd", "and"), ("cuandoo", "cuando"), ("withh", "with"), ("graciaa", "gracias")] {
            XCTAssertEqual(strip(word).correction, fixed, "a finger that tapped twice")
        }
    }

    func test_shorthandAndMissingApostrophes_becomeNoOtherWord_atAnyLevel() {
        for level in CorrectionLevel.allCases {
            for word in ["np", "dw", "ty", "rn", "idk", "tqm"] {
                XCTAssertNil(RealWords.corrector(keys, level: level).strip(for: taps(word), textBefore: "", autocorrect: true).correction, "\(level): \(word)")
            }
        }
        XCTAssertNil(RealWords.corrector(keys, level: .light).strip(for: taps("maam"), textBefore: "yes ", autocorrect: true).correction, "Light puts no apostrophe in, nor another word")
    }

    func test_crudeWords_areNeverOffered_andNeverChanged() {
        for word in ["put", "Put", "pend", "mier", "cul", "marico", "fuc", "shi", "bitc"] {
            let crude = strip(word).others.filter { offered in ["put", "pendej", "mierd", "cul", "maric", "fuck", "shit", "bitch"].contains { offered.lowercased().hasPrefix($0) }
                && !["puts", "putting", "cult", "culture", "culpa", "cultura", "culto", "maricopa"].contains(offered.lowercased()) }
            XCTAssertEqual(crude, [], word)
        }
        for word in ["puto", "pendejo", "mierda", "cabron", "cabrón"] { XCTAssertNil(strip(word, before: "que ").correction, word) }
    }

    func test_aSlipInANameFromTheDictionary_isPutInWithItsCapital() {
        var dictionary = PersonalDictionary()
        _ = dictionary.addMany(["Kirinki", "Jehová"])
        let own = RealWords.corrector(keys, lexicon: UserLexicon().adding(dictionary))
        XCTAssertEqual(own.strip(for: taps("kirinko"), textBefore: "con ", autocorrect: true).correction, "Kirinki")
        XCTAssertEqual(own.strip(for: taps("jehovs"), textBefore: "a ", autocorrect: true).correction, "Jehová")
        XCTAssertNil(own.strip(for: taps("daniek"), textBefore: "con ", autocorrect: true).correction, "a name that isn't in it is only offered")
    }

    // MARK: Missed spaces

    func test_aMissedSpace_isPutIn_betweenTwoEverydayWords() {
        let expected = ["holacomo": "hola como", "megusta": "me gusta", "Holacomo": "Hola como", "buenosdias": "buenos días",
                        "tothe": "to the", "graciaspor": "gracias por"]
        for (typed, fixed) in expected { XCTAssertEqual(strip(typed).correction, fixed, typed) }
        for word in ["conmigo", "porque", "nose", "osea", "aver", "parabrisas", "cumpleaños", "someone", "anyway", "cipotada"] {
            XCTAssertNil(strip(word).correction, word)
        }
    }

    func test_aLetterJustAboveTheSpaceBar_mayBeTheSpace() throws {
        let b = try XCTUnwrap(layout.key(id: "b"))
        var typed = taps("holabcomo")
        typed[4] = TypedLetter("b", origin: .touch(CGPoint(x: b.frame.midX, y: b.frame.maxY - 1)))
        XCTAssertEqual(corrector.strip(for: typed, textBefore: "", autocorrect: true).correction, "hola como")
        XCTAssertNil(TouchAlignment.spaceCost(of: TypedLetter("g", origin: .touch(.zero)), keys: keys), "g isn't above the space bar")
        // "Tom wants", not "To wants".
        XCTAssertNotEqual(strip("Tomwants").correction, "To wants")
    }

    // MARK: Where the finger landed

    func test_theFingerDecidesBetweenGuesses() throws {
        let words = RealWords.small(spanish: ["hola": 170, "fola": 170, "ola": 60])
        let corrector = Autocorrector(dictionary: words, keys: keys)
        let g = try XCTUnwrap(layout.key(id: "g"))
        func typed(gAt x: CGFloat) -> [TypedLetter] { [TypedLetter("g", origin: .touch(CGPoint(x: x, y: g.frame.midY)))] + taps("ola") }
        // A "g" typed on g's right edge, toward h, meant "hola"; on its left edge, toward f, "fola".
        XCTAssertEqual(corrector.strip(for: typed(gAt: g.frame.maxX - 1), textBefore: "", autocorrect: true).correction, "hola")
        XCTAssertEqual(corrector.strip(for: typed(gAt: g.frame.minX + 1), textBefore: "", autocorrect: true).correction, "fola")
    }

    func test_aFarAwayLetter_isNotCorrected() {
        // "q" for "p" is the whole keyboard away: not a slip.
        let words = RealWords.small(english: ["park": 170, "bark": 120])
        XCTAssertNil(Autocorrector(dictionary: words, keys: keys).strip(for: taps("qark"), textBefore: "", autocorrect: true).correction)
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

    /// Beta 53: one finger on two keys types both; a letter from across the keyboard is no such slip.
    func test_anExtraLetter_costsLessBesideTheOneMeant() {
        XCTAssertEqual(TouchAlignment.cost(of: "hola", typed: taps("hgola"), keys: keys), TouchAlignment.rolledExtraLetter, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "hola", typed: taps("ghola"), keys: keys), TouchAlignment.rolledExtraLetter, accuracy: 0.01)
        XCTAssertEqual(TouchAlignment.cost(of: "saber", typed: taps("psaber"), keys: keys), TouchAlignment.extraLetter, accuracy: 0.01)
        var picked = taps("hgola")
        picked[1] = TypedLetter("g", origin: .exact)
        XCTAssertEqual(TouchAlignment.cost(of: "hola", typed: picked, keys: keys), TouchAlignment.extraLetter, accuracy: 0.01, "picked, not hit")
        XCTAssertEqual(strip("hgola").correction, "hola")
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

    // MARK: The words before

    func test_theLanguageAndTheWordsBefore_decide() {
        // "yoi" could be "you" or "yo": the conversation decides.
        XCTAssertEqual(strip("yoi", before: "I think ").correction, "you")
        XCTAssertEqual(strip("yoi", before: "pues mira que ").correction, "yo")
        XCTAssertEqual(strip("thw", before: "I said ").correction, "the")
    }

    /// Said by the keyboard (beta 50's memory of the last message, and the user's own pairs), it counts instead of the
    /// text's.
    func test_whatTheKeyboardKnows_countsInsteadOfTheText() {
        let words = RealWords.small(english: ["tan": 150], spanish: ["tal": 150])
        let corrector = Autocorrector(dictionary: words, keys: keys)
        func fix(_ writing: WritingContext) -> String? {
            corrector.strip(for: taps("tab"), textBefore: "", autocorrect: false, writing: writing).others.first
        }
        // b is beside n and far from l.
        XCTAssertEqual(fix(WritingContext(lean: 0)), "tan")
        XCTAssertEqual(fix(WritingContext(lean: 5, bonus: ["tal": 4])), "tal")
        // The user's own word, where two are about as likely.
        XCTAssertEqual(strip("ahorta").correction, "ahora")
        XCTAssertEqual(self.corrector.strip(for: taps("ahorta"), textBefore: "", autocorrect: true, writing: WritingContext(habits: ["ahorita": 3])).others.first, "ahorita")
        XCTAssertEqual(strip("jola").correction, "hola")
        XCTAssertNil(self.corrector.strip(for: taps("jola"), textBefore: "", autocorrect: true, writing: WritingContext(uses: 3)).correction,
                     "a word written three times is an own word")
        XCTAssertEqual(self.corrector.strip(for: taps("jola"), textBefore: "", autocorrect: true, writing: WritingContext(uses: 1)).correction, "hola",
                       "once may have been the same slip")
    }

    // MARK: The bar

    func test_bar_showsTheTypedWord_theCorrection_andAnother() {
        let teh = strip("teh")
        XCTAssertEqual(teh.slots.typed, "teh")
        XCTAssertEqual(teh.slots.middle, "the")
        XCTAssertNotEqual(teh.slots.right, "the", "no word twice")
        XCTAssertEqual(SuggestionStrip.empty.slots.typed, nil)
    }

    func test_bar_finishesWords_forTheLanguageAndTheWordsBefore() {
        let grac = strip("grac")
        XCTAssertNil(grac.correction)
        XCTAssertEqual(grac.others.first, "gracias")
        XCTAssertEqual(grac.slots.middle, "gracias")
        XCTAssertEqual(strip("Grac").others.first, "Gracias", "with the typed capital")
        XCTAssertEqual(Set(strip("ahor").others), ["ahora", "ahorita"])
        XCTAssertEqual(strip("n", before: "buenas ").others.first, "noches")
        XCTAssertEqual(strip("tomor", before: "see you ").others.first, "tomorrow")
    }

    func test_bar_offersTheAccentedTwin_ofASpanishWord() {
        XCTAssertTrue(strip("como").others.contains("cómo"), "\(strip("como").others)")
        XCTAssertTrue(strip("esta").others.contains("está"), "\(strip("esta").others)")
        XCTAssertFalse(strip("the").others.contains { $0.contains("é") })
        XCTAssertFalse(strip("como", before: "I think the ").others.contains("cómo"), "not after English words")
    }

    func test_bar_neverListsTheSameWordTwice_norTwoThatDifferByAnAccent() {
        for word in ["teh", "graciad", "dont", "como", "grac", "Gra", "hol", "daniel", "qiero", "kasa", "ahor", "comi", "quer"] {
            let strip = strip(word)
            let all = [strip.typed] + (strip.correction.map { [$0] } ?? []) + strip.others
            XCTAssertEqual(Set(all).count, all.count, "\(word): \(all)")
            XCTAssertLessThanOrEqual(strip.others.count, 2)
            let offered = ((strip.correction.map { [$0] } ?? []) + strip.others).filter { Autocorrector.fold($0) != Autocorrector.fold(word) }
            XCTAssertEqual(Set(offered.map(Autocorrector.fold)).count, offered.count, "\(word): \(offered)")
        }
    }

    // MARK: Off switches

    func test_autocorrectOff_orRejected_correctsNothing_butStillSuggests() {
        let off = strip("teh", autocorrect: false)
        XCTAssertNil(off.correction)
        XCTAssertTrue(off.others.contains("the"))
        XCTAssertNil(strip("teh", rejected: ["teh"]).correction)
        XCTAssertNil(strip("dont", rejected: ["dont"]).correction)
        XCTAssertNil(strip("wierd", rejected: ["wierd"]).correction)
        XCTAssertNil(strip("holacomo", rejected: ["holacomo"]).correction)
    }

    func test_wordsWithDigitsOrSymbols_areNotCorrected() {
        for word in ["teh2", "te-h", "a@b"] { XCTAssertNil(strip(word).correction, word) }
    }

    func test_emptyWord_givesAnEmptyBar() {
        XCTAssertEqual(corrector.strip(for: [], textBefore: "hola ", autocorrect: true), .empty)
    }

    /// Before its files are read (a moment after the keyboard opens): the user's shortcuts and the small
    /// tables only.
    func test_withoutTheDictionary_nothingElseIsChanged() {
        let early = Autocorrector(dictionary: nil, keys: keys, lexicon: UserLexicon(entries: [("omw", "On my way!")]), nextWords: nil)
        func strip(_ word: String) -> SuggestionStrip { early.strip(for: taps(word), textBefore: "", autocorrect: true) }
        XCTAssertNil(strip("jola").correction)
        XCTAssertEqual(strip("jola").others, [])
        XCTAssertEqual(strip("omw").correction, "On my way!")
        XCTAssertEqual(strip("dont").correction, "don't")
    }

    // MARK: What iOS hands over

    func test_lexicon_namesAreKept_andTextReplacementsApply() {
        let lexicon = UserLexicon(entries: [("Yeseniaa", "Yeseniaa"), ("omw", "On my way!"), ("two words", "x")])
        let withLexicon = RealWords.corrector(keys, lexicon: lexicon)
        XCTAssertNil(withLexicon.strip(for: taps("yeseniaa"), textBefore: "", autocorrect: true).correction, "a contact's name, whatever it's near")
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
