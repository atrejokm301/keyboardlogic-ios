import XCTest
@testable import SpikeKit

// Beta 31: the word hints for dictation on this iPhone.

final class HintWordsTests: XCTestCase {
    func test_holdsSingleWords_withoutRegardToCapitals_accentsCounted() {
        let words = HintWords([.init(["Asdod", "mirá", "Abed-nego", "puchica"], push: 6)])
        XCTAssertEqual(words.count, 4)
        for word in ["asdod", "ASDOD", "mirá", "Mirá", "abed-nego"] { XCTAssertTrue(words.contains(word), word) }
        for word in ["mira", "asdo", "asdods", "", "nego"] { XCTAssertFalse(words.contains(word), word) }
    }

    func test_leavesOutWhatCantBeFollowed() {
        let words = HintWords([.init(["va", "vos", "atol shuco", "1 Samuel", "chivo", "", "  "], push: 6)])
        XCTAssertEqual(words.count, 1, "short words, phrases, digits and blanks aren't listened for")
        XCTAssertTrue(words.contains("chivo"))
        XCTAssertTrue(HintWords([.init(["nah"], shortest: 3, push: 1)]).contains("nah"))
        XCTAssertTrue(HintWords.none.isEmpty)
        XCTAssertFalse(HintWords.none.contains("chivo"))
        XCTAssertEqual(HintWords.none.strongest, 0)
    }

    func test_anAccentInTwoPieces_isTheSameWord() {
        let words = HintWords([.init(["mira\u{301}"], push: 6)])
        XCTAssertTrue(words.contains("mirá"))
        XCTAssertTrue(HintWords([.init(["ain’t"], push: 1)]).contains("ain't"), "a curly apostrophe is the same one")
    }

    func test_onTwoLists_theHarderPushCounts() {
        let words = HintWords([.init(["gonna", "goliath"], push: 1), .init(["Goliath"], push: 4)])
        func push(_ word: String) -> Float? {
            var place = words.start
            for letter in HintWords.letters(word) { place = words.next(place, letter)! }
            return words.push(endingAt: place)
        }
        XCTAssertEqual(push("gonna"), 1)
        XCTAssertEqual(push("goliath"), 4)
        XCTAssertNil(push("gol"), "a word under way isn't finished")
        XCTAssertEqual(words.strongest, 4)
        XCTAssertEqual(words.lighter(1).strongest, 1)
        XCTAssertEqual(words.lighter(9).strongest, 4, "never harder")
        XCTAssertEqual(words.lighter(1).count, 2)
    }

    /// Every word of a big list can be followed letter by letter, and nothing else can.
    func test_followsABigList() {
        var made = Set<String>()
        var seed: UInt64 = 7
        while made.count < 3_000 {
            var word = ""
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            for step in 0..<(4 + Int(seed >> 60)) { word.append(Array("abcdeéiñou")[Int((seed >> (4 * UInt64(step % 14))) % 10)]) }
            made.insert(word)
        }
        let words = HintWords([.init(Array(made), push: 6)])
        XCTAssertEqual(words.count, made.count)
        for word in made {
            XCTAssertTrue(words.contains(word), word)
            XCTAssertEqual(words.contains(word + "a"), made.contains(word + "a"))
            XCTAssertEqual(words.contains(String(word.dropLast())), made.contains(String(word.dropLast())))
        }
    }

    func test_theEnginesLists() {
        let parakeet = DictationHints.parakeet(library: ["cipote", "Dios te bendiga", "va"], starred: ["Ana", "Ro"])
        XCTAssertTrue(parakeet.contains("cipote") && parakeet.contains("ana"), "★ words from three letters up")
        XCTAssertEqual(parakeet.count, 2)
        XCTAssertEqual(parakeet.strongest, 6)
        let kirinki = DictationHints.kirinki(casual: ["nah", "gonna"], names: ["Habakkuk"], starred: ["Laura"])
        XCTAssertEqual(kirinki.count, 4)
        XCTAssertEqual(kirinki.strongest, 4)
        XCTAssertEqual(DictationHints.casualPush, 1, "heavier turns people's formal words casual: measure before changing")
    }
}

// MARK: - The search, on a made-up model

/// Guesses written out by hand: at each step, what the model would write next, given the last piece it wrote.
private final class ScriptedModel: HintModel {
    struct Guess {
        let text: String
        let behind: Float
    }
    struct Failure: Error {}

    final class Remembered {
        let last: String
        private let gone: () -> Void
        init(last: String, gone: @escaping () -> Void) {
            self.last = last
            self.gone = gone
        }
        deinit { gone() }
    }

    static let nothing = ""
    private let script: [[String: [Guess]]]
    private let advances: [Int]
    private var pieces: [String] = [ScriptedModel.nothing]
    private(set) var alive = 0
    private(set) var mostAlive = 0
    private(set) var remembered = 0
    var failsAt: Int?

    /// `script[step][last piece]`, "*" for any other.
    init(_ script: [[String: [Guess]]], advances: [Int]? = nil) {
        self.script = script
        self.advances = advances ?? Array(repeating: 1, count: script.count)
        for step in script { for guesses in step.values { for guess in guesses where !pieces.contains(guess.text) { pieces.append(guess.text) } } }
    }

    var frames: Int { script.count }
    var blank: Int { 0 }
    func text(of piece: Int) -> String { pieces[piece] }

    private func memory(_ last: String) -> Remembered {
        alive += 1
        mostAlive = max(mostAlive, alive)
        return Remembered(last: last) { [weak self] in self?.alive -= 1 }
    }

    func start() throws -> Remembered { memory("^") }
    func remember(_ piece: Int, after: Remembered) throws -> Remembered {
        remembered += 1
        return memory(pieces[piece])
    }

    func guesses(at frame: Int, _ memory: Remembered) throws -> HintGuesses {
        if failsAt == frame { throw Failure() }
        let options = script[frame][memory.last] ?? script[frame]["*"] ?? [Guess(text: Self.nothing, behind: 0)]
        let scores = options.map { 10 - $0.behind }
        let total = scores.map { exp($0 - scores[0]) }.reduce(0, +)
        return HintGuesses(pieces: options.map { Int32(pieces.firstIndex(of: $0.text)!) }, scores: scores,
                           bestProbability: 1 / total, advance: advances[frame])
    }
}

final class HintSearchTests: XCTestCase {
    private typealias Guess = ScriptedModel.Guess
    private func g(_ text: String, _ behind: Float = 0) -> Guess { Guess(text: text, behind: behind) }

    /// "los hipotes" with "cipotes" 6.4 behind, as Parakeet heard it.
    private var cipotes: ScriptedModel {
        ScriptedModel([
            ["*": [g(" los"), g(" las", 11)]],
            ["*": [g(" h"), g(" si", 4.3), g(" ci", 6.4), g("", 9)]],
            [" h": [g("ip")], " ci": [g(""), g("p", 3.3)], "*": [g("")]],
            ["ip": [g("ot")], " ci": [g("pot"), g("p", 0.1)], "*": [g("")]],
            ["*": [g("es")]],
            ["*": [g("."), g("", 4)]],
        ])
    }

    func test_withoutWords_itReadsTheModelsOwnBestGuesses() throws {
        XCTAssertEqual(try HintSearch(cipotes, words: .none).read(), "los hipotes.")
        XCTAssertEqual(try HintSearch(cipotes, words: .none, width: 1).read(), "los hipotes.")
    }

    func test_aListedWord_winsWhenItsPushCoversTheDifference() throws {
        func read(_ push: Float) throws -> String {
            try HintSearch(cipotes, words: HintWords([.init(["cipotes"], push: push)])).read()
        }
        XCTAssertEqual(try read(8), "los cipotes.")
        XCTAssertEqual(try read(5), "los hipotes.", "not enough push: the model's own word stays")
    }

    func test_aWordTheModelDidntHear_neverComesUp() throws {
        for push in [Float(4), 6, 8] {
            let words = HintWords([.init(["pupusas", "cipotillo", "losa"], push: push)])
            let text = try HintSearch(cipotes, words: words).read()
            XCTAssertFalse(["pupusas", "cipotillo", "losa"].contains { text.contains($0 + " ") || text.contains($0 + ".") }, text)
        }
    }

    func test_aListedWordAtTheVeryEnd_counts() throws {
        let model = ScriptedModel([["*": [g(" a")]], ["*": [g(" Akav"), g(" Acab", 5)]]])
        XCTAssertEqual(try HintSearch(model, words: HintWords([.init(["Acab"], push: 6)])).read(), "a Acab")
    }

    /// The start of a listed word brings nothing by itself.
    func test_aWordLeftUnfinished_isNotPreferred() throws {
        let model = ScriptedModel([
            ["*": [g(" chi"), g(" che", 2)]],
            [" chi": [g("co")], " che": [g("que")]],
            ["*": [g(".")]],
        ])
        XCTAssertEqual(try HintSearch(model, words: HintWords([.init(["chero"], push: 6)])).read(), "chico.")
    }

    func test_unknownPieces_areNeverTyped() throws {
        let model = ScriptedModel([["*": [g(" hola")]], ["*": [g("<unk>"), g("", 1)]], ["*": [g(" vos")]]])
        let text = try HintSearch(model, words: HintWords([.init(["holanda"], push: 6)])).read()
        XCTAssertFalse(text.contains("<"), text)
    }

    func test_anUnknownPieceAsTheBestGuess_doesntEndTheReading() throws {
        let model = ScriptedModel([["*": [g(" hola")]], ["*": [g("<unk>")]], ["*": [g(" vos")]], ["*": [g(".")]]])
        XCTAssertEqual(try HintSearch(model, words: .none).read(), "hola vos.")
    }

    func test_theModelsFailure_reachesTheCaller() {
        let model = cipotes
        model.failsAt = 3
        XCTAssertThrowsError(try HintSearch(model, words: HintWords([.init(["cipotes"], push: 8)])).read())
    }

    func test_noAudio_noText() throws {
        XCTAssertEqual(try HintSearch(ScriptedModel([]), words: .none).read(), "")
    }

    /// The first version kept every memory until the end and leaked them all: after ~150 dictations Core ML ended the
    /// process (Mac, 2026-12-19).
    func test_memoriesAreLetGo_asItGoes_andAllOfThemAtTheEnd() throws {
        var script: [[String: [Guess]]] = []
        for step in 0..<150 { script.append(["*": [g(step % 2 == 0 ? " ca" : "sa"), g(step % 2 == 0 ? " ci" : "po", 1), g("", 2)]]) }
        let model = ScriptedModel(script)
        let words = HintWords([.init(["cipo", "casa", "capo", "cisa"], push: 3)])
        _ = try HintSearch(model, words: words).read()
        XCTAssertEqual(model.alive, 0, "nothing left behind")
        XCTAssertLessThan(model.mostAlive, 40, "of \(model.remembered) made")
        XCTAssertGreaterThan(model.remembered, 150)
    }

    func test_piecesThatTakeNoTime_dontLoopForever() throws {
        let model = ScriptedModel(Array(repeating: ["*": [g(" ja")]], count: 10), advances: Array(repeating: 0, count: 10))
        let text = try HintSearch(model, words: .none).read()
        XCTAssertEqual(text.split(separator: " ").count, 40, "at most four at each step")
    }
}

// MARK: - Putting the words in

final class HintSpliceTests: XCTestCase {
    private let words = HintWords([.init(["cipotes", "mirá", "andá", "fijate", "avisame", "Asdod", "Nabot", "Acab", "Abimelec", "efod", "Suchitoto",
                                          "Melquisedec", "Adán", "pupusería", "Sadrac", "Mesac", "Abed-nego", "wanna", "gonna", "gotta", "dunno"],
                                         push: 6)])

    /// The words the engine wrote count as made up unless `real`; `light` is the reading with the light push.
    private func typed(_ own: String, _ hinted: String, light: String = "", real: Set<String> = []) -> String {
        HintSplice.apply([HintReading(hinted, light: light)], to: own, words: words, isReal: { real.contains($0.lowercased()) }).text
    }

    private func result(_ own: String, _ hinted: String) -> HintSplice.Result {
        HintSplice.apply([HintReading(hinted)], to: own, words: words, isReal: { _ in false })
    }

    func test_swapsOnlyTheListedWords_andKeepsTheEnginesMarksAndCapitals() {
        XCTAssertEqual(typed("No seas bayunca, mira, anda a traer a los hipotes y nos vemos en el parque.",
                             "No seas bayunca. Mirá, andá a traer a los cipotes y nos vemos en el parque."),
                       "No seas bayunca, mirá, andá a traer a los cipotes y nos vemos en el parque.")
        XCTAssertEqual(typed("Los filisteos llevaron el arca a Azdot, y Nabod no quiso vender su viña a Akav.",
                             "Los filisteos llevaron el arca a Asdod, y Nabot no quiso vender su viña a Acab."),
                       "Los filisteos llevaron el arca a Asdod, y Nabot no quiso vender su viña a Acab.")
        XCTAssertEqual(typed("Fíjate que ahorita voy. ¿Querés algo?", "Fijate que ahorita voy ¿querés algo"),
                       "Fijate que ahorita voy. ¿Querés algo?")
    }

    func test_nothingElseIsTaken_fromTheSecondReading() {
        XCTAssertEqual(typed("Three eggs, one can of milk.", "3 eggs, 1 can of milk."), "Three eggs, one can of milk.")
        XCTAssertEqual(typed("Tienen 3 hijos y 2 perros.", "Tienen tres hijos y dos perros"), "Tienen 3 hijos y 2 perros.")
        XCTAssertEqual(typed("anda traer la guatusa", "andá trae la guatusa"), "andá traer la guatusa", "only the listed one of the two")
        XCTAssertEqual(result("Hola.", ""), .init(text: "Hola.", changes: 0))
        XCTAssertEqual(HintSplice.apply([], to: "Hola.", words: words, isReal: { _ in false }), .init(text: "Hola.", changes: 0))
        XCTAssertEqual(HintSplice.apply([HintReading("Acab")], to: "Akav", words: .none, isReal: { _ in false }).changes, 0)
        XCTAssertEqual(typed("", "Acab"), "")
    }

    func test_oneWordHeardAsTwo_orTwoAsOne() {
        XCTAssertEqual(typed("pero mejor andavos, porque yo estoy cansado", "pero mejor andá vos, porque yo estoy cansado"),
                       "pero mejor andá vos, porque yo estoy cansado")
        XCTAssertEqual(typed("Melquise ve que era sacerdote", "Melquisedec era sacerdote"), "Melquisedec era sacerdote")
        // Casual words are only ever pushed lightly, so they're in both readings.
        XCTAssertEqual(typed("You want to grab some food?", "You wanna grab some food?", light: "You wanna grab some food?"), "You wanna grab some food?")
        XCTAssertEqual(typed("I don't know, I'm going to call.", "I dunno, I'm gonna call.", light: "I dunno, I'm gonna call."), "I dunno, I'm gonna call.")
    }

    /// The review's finds (2026-12-19): the engine had these right, and a listed word sounds like them.
    func test_aRealWord_needsTheLightPushToo() {
        let words = HintWords([.init(["Elisha", "gaza", "Adán", "decile"], push: 6)])
        func typed(_ own: String, _ hinted: String, light: String, real: Set<String>) -> String {
            HintSplice.apply([HintReading(hinted, light: light)], to: own, words: words, isReal: { real.contains($0.lowercased()) }).text
        }
        XCTAssertEqual(typed("I'm going with Alicia tonight.", "I'm going with Elisha tonight.", light: "I'm going with Alicia tonight.", real: ["alicia"]),
                       "I'm going with Alicia tonight.")
        XCTAssertEqual(typed("una gasa limpia", "una gaza limpia", light: "una gasa limpia", real: ["una", "gasa", "limpia"]), "una gasa limpia")
        XCTAssertEqual(typed("Adam Smith", "Adán Smith", light: "Adam Smith", real: ["adam", "smith"]), "Adam Smith")
        XCTAssertEqual(typed("Decirle a mi mamá", "Decile a mi mamá", light: "Decile a mi mamá", real: ["decirle"]), "Decile a mi mamá",
                       "nearly as likely by itself: the listed word")
    }

    /// "Alicia asked me who Elisha was": one of the two in the full reading isn't there with the light push.
    func test_sure_meansAsOftenWithTheLightPush() {
        let words = HintWords([.init(["Elisha"], push: 4)])
        let text = HintSplice.apply([HintReading("Elisha asked me who Elisha was.", light: "Alicia asked me who Elisha was.")],
                                    to: "Alicia asked me who Elisha was.", words: words, isReal: { $0.lowercased() == "alicia" }).text
        XCTAssertEqual(text, "Alicia asked me who Elisha was.")
    }

    func test_accents_followWhatWasHeard() {
        let real: Set<String> = ["mira", "anda", "traer", "fíjate", "hace", "tamales", "tía", "pero", "mejor", "vos"]
        let words = HintWords([.init(["mirá", "andá", "hacé", "fijate"], push: 6)])
        func typed(_ own: String, _ hinted: String) -> String {
            HintSplice.apply([HintReading(hinted)], to: own, words: words, isReal: { real.contains($0.lowercased()) || $0.count < 4 }).text
        }
        XCTAssertEqual(typed("mira, anda a traer", "mirá, andá a traer"), "mirá, andá a traer", "where a clause starts")
        XCTAssertEqual(typed("pero mejor anda vos", "pero mejor andá vos"), "pero mejor andá vos", "with vos after it")
        XCTAssertEqual(typed("pero Fíjate que no", "pero fijate que no"), "pero fijate que no")
        XCTAssertEqual(typed("Mi tía hace tamales.", "Mi tía hacé tamales."), "Mi tía hace tamales.", "not a command there")
    }

    func test_shortUnknownWords_mayBeNames() {
        let words = HintWords([.init(["Deborah", "Abigail"], push: 4)])
        func typed(_ own: String, _ hinted: String) -> String {
            HintSplice.apply([HintReading(hinted)], to: own, words: words, isReal: { ["or", "big", "friend"].contains($0.lowercased()) }).text
        }
        XCTAssertEqual(typed("Ask Deb or a friend.", "Ask Deborah a friend."), "Ask Deb or a friend.")
        XCTAssertEqual(typed("It's not a big deal.", "It's not Abigail deal."), "It's not a big deal.")
    }

    func test_wordsAreNeverLost_toAListedOne() {
        let words = HintWords([.init(["cipotes"], push: 6)])
        XCTAssertEqual(HintSplice.apply([HintReading("vienen cipotes hoy")], to: "vienen y los hipotes hoy", words: words, isReal: { _ in false }).text,
                       "vienen y los hipotes hoy")
    }

    func test_realWordsTogether_needTheLightPushToo() {
        let real: Set<String> = ["want", "to", "you", "go"]
        XCTAssertEqual(typed("You want to go?", "You wanna go?", real: real), "You want to go?")
        XCTAssertEqual(typed("You want to go?", "You wanna go?", light: "You wanna go?", real: real), "You wanna go?")
    }

    /// Half a block that doesn't sound alike: the two readings went different ways there.
    func test_aBlockSwapsWhole_orNotAtAll() {
        XCTAssertEqual(typed("I want to getting it", "I wanna xyz it"), "I want to getting it")
        XCTAssertEqual(typed("kind of a mess", "gotta be mess"), "kind of a mess")
    }

    func test_anExtraWordBesideIt_staysOut() {
        XCTAssertEqual(typed("vio Akav", "vio a Acab"), "vio Acab")
    }

    /// Long dictations are read in windows: a listed word beside the cut may be half of another.
    func test_besideACut_noWordIsTaken() {
        let words = HintWords([.init(["mirá", "Acab"], push: 6)])
        func typed(_ own: String, _ readings: [String]) -> String {
            HintSplice.apply(readings.map { HintReading($0) }, to: own, words: words, isReal: { _ in false }).text
        }
        XCTAssertEqual(typed("ella está mirando la tele", ["ella está mirá", "ando la tele"]), "ella está mirando la tele")
        XCTAssertEqual(typed("y vino Akav ayer. Akav murió", ["y vino Acab ayer.", "Acab murió"]), "y vino Acab ayer. Akav murió")
        XCTAssertEqual(typed("y vino Akav", ["y vino Acab"]), "y vino Acab", "the end of the dictation isn't a cut")
        XCTAssertEqual(HintSplice.apply([HintReading("estaba mirá")], isWhole: false, to: "estaba mirando eso", words: words, isReal: { _ in false }).text,
                       "estaba mirando eso", "unless there was more audio than was read")
    }

    func test_aWordAlreadyOnTheLists_stays() {
        XCTAssertEqual(typed("Nabot murió", "Acab murió"), "Nabot murió")
        XCTAssertEqual(typed("vi a Nabot ayer", "vi Acab ayer"), "vi a Nabot ayer")
    }

    /// Lining the two up wrongly must never put a word where it doesn't sound alike.
    func test_aListedWordThatLooksNothingLikeIt_isRefused() {
        XCTAssertEqual(typed("Vamos a la playa.", "Vamos a Melquisedec."), "Vamos a la playa.")
        XCTAssertEqual(typed("sí", "Suchitoto"), "sí")
        XCTAssertEqual(typed("uno dos tres cuatro cinco seis", "Sadrac"), "uno dos tres cuatro cinco seis")
    }

    func test_twoSentences_areNeverJoined() {
        XCTAssertEqual(typed("Ya vi. Van a ir.", "Ya vi Abimelec ir."), "Ya vi. Van a ir.")
    }

    func test_capitals() {
        XCTAssertEqual(typed("mira esto", "Mirá esto"), "mirá esto", "the capital only came from the second reading's start")
        XCTAssertEqual(typed("Mira esto", "Mirá esto"), "Mirá esto")
        XCTAssertEqual(typed("el efot de oro", "el efod de oro"), "el efod de oro")
        XCTAssertEqual(typed("vino Akav", "vino Acab"), "vino Acab", "a name keeps its own")
        XCTAssertEqual(typed("Want to go?", "wanna go?", light: "wanna go?"), "Wanna go?")
        XCTAssertEqual(typed("le dije Fijat eso", "le dije fijate eso"), "le dije fijate eso", "a capital in mid-sentence doesn't start one")
    }

    func test_countsTheChanges_andKeepsTheSpacesAround() {
        XCTAssertEqual(result(" Sadrak, Mesak y Abednego\n", "Sadrac, Mesac y Abed-nego"), .init(text: " Sadrac, Mesac y Abed-nego\n", changes: 3))
    }

    func test_aLongDictation_isQuick() {
        let line = "y entonces le dije que mira vos que no se puede así nomás porque ya es tarde "
        let own = String(repeating: line, count: 60), hinted = own.replacingOccurrences(of: "mira", with: "mirá")
        let start = Date()
        XCTAssertEqual(result(own, hinted).changes, 60)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func test_differences() {
        func ranges(_ a: String, _ b: String) -> [String] {
            HintSplice.differences(a.split(separator: " ").map(String.init), b.split(separator: " ").map(String.init)).map { "\($0.0)/\($0.1)" }
        }
        XCTAssertEqual(ranges("a b c", "a b c"), [])
        XCTAssertEqual(ranges("a b c", "a x c"), ["1..<2/1..<2"])
        XCTAssertEqual(ranges("a b c d", "a c d e"), ["1..<2/1..<1", "4..<4/3..<4"])
        XCTAssertEqual(ranges("", "a"), ["0..<0/0..<1"])
        XCTAssertEqual(ranges("x a y", "a"), ["0..<1/0..<0", "2..<3/1..<1"])
    }
}

// MARK: - Long dictations

final class HintWindowsTests: XCTestCase {
    private let rate = 16_000

    private func speech(_ seconds: Double, quietAt: [Double] = []) -> [Float] {
        var samples = (0..<Int(seconds * Double(rate))).map { Float(sin(Double($0) * 0.3)) * 0.4 }
        for second in quietAt {
            for index in Int((second - 0.15) * Double(rate))..<Int((second + 0.15) * Double(rate)) where samples.indices.contains(index) {
                samples[index] *= 0.01
            }
        }
        return samples
    }

    func test_upTo15Seconds_oneWindow() {
        XCTAssertEqual(HintWindows.cut([]), [])
        XCTAssertEqual(HintWindows.cut(speech(3)), [0..<48_000])
        XCTAssertEqual(HintWindows.cut(speech(15)), [0..<240_000])
    }

    func test_cutsAtThePause_nearTheEndOfEachWindow() {
        let windows = HintWindows.cut(speech(31, quietAt: [5, 12.5, 24]))
        XCTAssertEqual(windows.count, 3)
        XCTAssertEqual(Double(windows[0].upperBound) / 16_000, 12.5, accuracy: 0.15, "not the earlier pause, far from the end")
        XCTAssertEqual(Double(windows[1].upperBound) / 16_000, 24, accuracy: 0.15)
    }

    func test_coversEverySample_once_inWindowsTheModelTakes() {
        for samples in [speech(47), speech(90, quietAt: [13, 26, 39]), [Float](repeating: 0, count: 16_000 * 40), speech(15.001)] {
            let windows = HintWindows.cut(samples)
            XCTAssertEqual(windows.first?.lowerBound, 0)
            XCTAssertEqual(windows.last?.upperBound, samples.count)
            for (a, b) in zip(windows, windows.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound) }
            XCTAssertTrue(windows.allSatisfy { !$0.isEmpty && $0.count <= HintWindows.longest })
        }
    }
}
