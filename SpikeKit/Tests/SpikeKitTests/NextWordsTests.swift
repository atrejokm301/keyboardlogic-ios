import XCTest
@testable import SpikeKit

/// Build 34: next-word guesses (the starter file and the guesser) and learning from typing.
final class NextWordsTests: XCTestCase {
    // MARK: Cutting text into words

    func testWordsKeepCapitalsAndApostrophesAndSentencesEndAtMarksAndLineBreaks() {
        XCTAssertEqual(NextWordText.tokens(in: "Hola, ¿cómo estás? Bien.\nI don’t know"),
                       [.word("Hola"), .word("cómo"), .word("estás"), .sentenceEnd, .word("Bien"), .sentenceEnd,
                        .word("I"), .word("don't"), .word("know")])
    }

    func testNumbersLinksAddressesAndEmojiAreGapsNotWords() {
        XCTAssertEqual(NextWordText.tokens(in: "call me at 5pm or 555-1234 ok"),
                       [.word("call"), .word("me"), .word("at"), .gap, .word("or"), .gap, .word("ok")])
        XCTAssertEqual(NextWordText.tokens(in: "write a@b.com now 😂 jaja"),
                       [.word("write"), .gap, .word("now"), .gap, .word("jaja")])
        XCTAssertEqual(NextWordText.tokens(in: "see https://x.org/a"), [.word("see"), .gap])
    }

    func testHyphensSplitWordsAndQuotesAroundAWordGo() {
        XCTAssertEqual(NextWordText.tokens(in: "a well-known \"word\" ('quoted')"),
                       [.word("a"), .word("well"), .word("known"), .word("word"), .word("quoted")])
    }

    // MARK: The context before the cursor

    func testAnEmptyFieldOrASentenceEndIsTheStartOfASentence() {
        XCTAssertEqual(NextWordContext.before(nil)?.previous, NextWordContext.sentenceStart)
        XCTAssertEqual(NextWordContext.before("")?.previous, NextWordContext.sentenceStart)
        XCTAssertEqual(NextWordContext.before("Ya llegué. ")?.previous, NextWordContext.sentenceStart)
        XCTAssertEqual(NextWordContext.before("Hola\n")?.previous, NextWordContext.sentenceStart)
    }

    func testNoContextUntilASpaceFollowsTheWord() {
        XCTAssertNil(NextWordContext.before("voy a"))
        XCTAssertNil(NextWordContext.before("hola,"))
    }

    func testTheTwoWordsBeforeTheCursorAreTheContext() {
        XCTAssertEqual(NextWordContext.before("Mañana voy a "),
                       NextWordContext(previous: "a", beforePrevious: "voy", previousHasCapital: false))
        XCTAssertEqual(NextWordContext.before("Bien. Te "),
                       NextWordContext(previous: "te", beforePrevious: NextWordContext.sentenceStart))
        XCTAssertEqual(NextWordContext.before("sí, claro "),
                       NextWordContext(previous: "claro", beforePrevious: "sí"))
    }

    func testAfterANumberThereIsNoWordToGoOn() {
        XCTAssertEqual(NextWordContext.before("at 5 "), NextWordContext(previous: nil))
    }

    func testACapitalMidSentenceIsNotedButNotAtTheStart() {
        XCTAssertEqual(NextWordContext.before("dinner with Laura ")?.previousHasCapital, true)
        XCTAssertEqual(NextWordContext.before("Laura ")?.previousHasCapital, false)
        XCTAssertEqual(NextWordContext.before("Ok. Laura ")?.previousHasCapital, false)
    }

    // MARK: The starter file

    static func sampleTable() -> NextWordTable {
        NextWordTable(sections: sampleSections())
    }

    static func sampleSections() -> [NextWordSection] {
        typealias W = NextWordSection.Word
        typealias F = NextWordSection.Follower
        let english = NextWordSection(
            language: .english,
            words: [W(key: "going", predictable: true, probability: 0.01), W(key: "to", predictable: true, probability: 0.03),
                    W(key: "be", predictable: true, probability: 0.02), W(key: "the", predictable: true, probability: 0.05),
                    W(key: "go", predictable: true, probability: 0.01), W(key: "i", predictable: true, capitalized: true, probability: 0.04),
                    W(key: "am", predictable: true, probability: 0.01), W(key: "is", predictable: true, probability: 0.03),
                    W(key: "tom", predictable: false, probability: 0.02), W(key: "badword", predictable: false, probability: 0.001)],
            pairs: ["going": [F("to", 0.8), F("badword", 0.1)], "to": [F("the", 0.3), F("be", 0.2), F("go", 0.1)],
                    NextWordContext.sentenceStart: [F("i", 0.2), F("the", 0.1)],
                    NextWordContext.name: [F("is", 0.4)]],
            triples: [.init("going", "to"): [F("be", 0.6), F("go", 0.2)]],
            fallback: [F("the", 0.05), F("i", 0.04), F("to", 0.03)])
        let spanish = NextWordSection(
            language: .spanish,
            words: [W(key: "voy", predictable: true, probability: 0.01), W(key: "a", predictable: true, probability: 0.04),
                    W(key: "ir", predictable: true, probability: 0.01), W(key: "la", predictable: true, probability: 0.05),
                    W(key: "hacer", predictable: true, probability: 0.01), W(key: "to", predictable: false, probability: 0.0001),
                    W(key: "dios", predictable: true, capitalized: true, probability: 0.002)],
            pairs: ["a": [F("la", 0.3), F("ir", 0.1)], "voy": [F("a", 0.7)], NextWordContext.sentenceStart: [F("dios", 0.05)]],
            triples: [.init("voy", "a"): [F("ir", 0.4), F("hacer", 0.3)]],
            fallback: [F("la", 0.05)])
        return [english, spanish]
    }

    func testTheFileGivesFollowersBestFirstAndOnlyWordsThatMayBeShown() {
        let table = Self.sampleTable()
        let after = table.followers(of: "going", in: .english)
        XCTAssertEqual(after.map(\.key), ["to"])   // "badword" is context only
        XCTAssertEqual(after[0].probability, 0.8, accuracy: 0.02)
        XCTAssertEqual(table.followers(of: "to", in: .english).map(\.key), ["the", "be", "go"])
        XCTAssertEqual(table.followers(of: "going", "to", in: .english).map(\.key), ["be", "go"])
        XCTAssertEqual(table.followers(of: NextWordContext.sentenceStart, in: .english).map(\.display), ["I", "the"])
        XCTAssertEqual(table.followers(of: "nothing", in: .english), [])
        XCTAssertEqual(table.followers(of: "voy", "a", in: .english), [])
        XCTAssertEqual(table.fallback(in: .spanish).map(\.key), ["la"])
        XCTAssertEqual(table.known("tom", in: .english)?.predictable, false)
        XCTAssertNil(table.known("tom", in: .spanish))
    }

    func testADamagedFileIsRefused() {
        let data = NextWordTable.serialize([NextWordSection(language: .english,
                                                            words: [.init(key: "a", predictable: true, probability: 0.1)],
                                                            pairs: ["a": [.init("a", 0.5)]])])
        XCTAssertNotNil(NextWordTable(data: data))
        XCTAssertNil(NextWordTable(data: data.prefix(data.count - 8)))
        var wrongMagic = data
        wrongMagic[0] = 0
        XCTAssertNil(NextWordTable(data: wrongMagic))
        XCTAssertNil(NextWordTable(data: Data()))
    }

    /// A crash in the keyboard puts Apple's keyboard back: every byte of a file changed three ways, the file
    /// is either refused or every question about it is answered without reading outside it (a read outside
    /// it stops the tests in a debug build).
    func testEveryDamagedByteIsRefusedOrStillSafeToRead() {
        let data = NextWordTable.serialize(Self.sampleSections())
        let keys = ["going", "to", "be", "the", "go", "i", "am", "is", "tom", "badword", "voy", "a", "ir", "la", "hacer",
                    "dios", NextWordContext.sentenceStart, NextWordContext.name, "zzz"]
        var accepted = 0, refused = 0
        for index in 0..<data.count {
            for flip: UInt8 in [0x01, 0x80, 0xFF] {
                var damaged = data
                damaged[index] ^= flip
                guard let table = NextWordTable(data: damaged) else { refused += 1; continue }
                accepted += 1
                for language in [WordLanguage.english, .spanish] {
                    _ = table.fallback(in: language)
                    _ = table.wordCount(in: language)
                    for key in keys {
                        _ = table.known(key, in: language)
                        _ = table.followers(of: key, in: language)
                        for earlier in keys.prefix(6) { _ = table.followers(of: earlier, key, in: language) }
                    }
                }
                for previous in keys {
                    _ = NextWordGuesser.guesses(for: NextWordContext(previous: previous, beforePrevious: "going", previousHasCapital: false),
                                                language: nil, table: table, learned: nil, day: 0)
                }
            }
        }
        XCTAssertGreaterThan(refused, 0)
        XCTAssertGreaterThan(accepted, 0)   // a changed chance or spelling is still a readable file
    }

    func testAFollowerPointingPastTheWordsIsRefused() {
        var data = NextWordTable.serialize([NextWordSection(language: .english,
                                                            words: [.init(key: "a", predictable: true, probability: 0.1)],
                                                            pairs: ["a": [.init("a", 0.5)]])])
        // The one pair entry sits after the header (24), the key offsets (8), flags (4), frequency (4) and
        // pair starts (8) of the first section, which starts right after the file header (12 + 12).
        let entry = 24 + 24 + 8 + 4 + 4 + 8
        data.replaceSubrange(entry..<entry + 4, with: [0x10, 0x00, 0x00, 0x7F])
        XCTAssertNil(NextWordTable(data: data))
    }

    // MARK: Guessing

    func testTwoWordsBeforeBeatOneAndTheLanguageBeingWrittenWins() {
        let table = Self.sampleTable()
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: "to", beforePrevious: "going"),
                                               language: .english, table: table, learned: nil, day: 0),
                       ["be", "go", "the"])
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: "a", beforePrevious: "voy"),
                                               language: .spanish, table: table, learned: nil, day: 0),
                       ["ir", "hacer", "la"])
    }

    func testAWordOnlyOneLanguageKnowsPullsTowardThatLanguage() {
        let table = Self.sampleTable()
        // "voy" is Spanish only: even with English guessed from earlier words, its followers win.
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: "voy"), language: .english,
                                               table: table, learned: nil, day: 0).first, "a")
    }

    func testANameMidSentenceUsesTheNamePairs() {
        let table = Self.sampleTable()
        let context = NextWordContext.before("dinner with Tom ")!
        XCTAssertEqual(NextWordGuesser.guesses(for: context, language: .english, table: table, learned: nil, day: 0),
                       ["is"])
    }

    func testTheStartOfASentenceKeepsCapitalsTheFileGives() {
        let table = Self.sampleTable()
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: NextWordContext.sentenceStart),
                                               language: .english, table: table, learned: nil, day: 0),
                       ["I", "the", "Dios"])
    }

    func testAfterAGapNothingIsGuessed() {
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: nil), language: .english,
                                               table: Self.sampleTable(), learned: nil, day: 0), [])
    }

    func testAnUnknownWordFallsBackToTheCommonestWords() {
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: "zzz"), language: .english,
                                               table: Self.sampleTable(), learned: nil, day: 0).first, "the")
    }

    func testLearnedPairsWinOnceTypedTwiceAndOnceIsNotEnough() {
        let table = Self.sampleTable()
        var learned = LearnedWords()
        learned.learn("pupusas", after: "to", midSentence: true, day: 100)
        let context = NextWordContext(previous: "to")
        XCTAssertFalse(NextWordGuesser.guesses(for: context, language: .english, table: table, learned: learned, day: 100)
            .contains("pupusas"))
        learned.learn("pupusas", after: "to", midSentence: true, day: 101)
        learned.learn("pupusas", after: "to", midSentence: true, day: 101)
        XCTAssertEqual(NextWordGuesser.guesses(for: context, language: .english, table: table, learned: learned, day: 101).first,
                       "pupusas")
    }

    func testAForgottenWordIsNeverGuessedAndThePreviousWordIsNeverRepeated() {
        let table = Self.sampleTable()
        var learned = LearnedWords()
        learned.forget("the")
        let guesses = NextWordGuesser.guesses(for: NextWordContext(previous: "to"), language: .english, table: table,
                                              learned: learned, day: 0)
        XCTAssertFalse(guesses.contains("the"))
        learned.learn("to", after: "to", midSentence: true, day: 0)
        XCTAssertFalse(NextWordGuesser.guesses(for: NextWordContext(previous: "to"), language: .english, table: table,
                                               learned: learned, day: 0).contains("to"))
    }

    func testTheLanguageIsTheOneMoreOfTheLastWordsBelongTo() {
        let table = Self.sampleTable()
        XCTAssertEqual(NextWordGuesser.language(of: "voy ", table: table), .spanish)
        XCTAssertEqual(NextWordGuesser.language(of: "going to ", table: table), .english)
        XCTAssertNil(NextWordGuesser.language(of: "a ", table: table))           // both have it (and it's one letter)
        XCTAssertNil(NextWordGuesser.language(of: "voy going ", table: table))   // one each
        XCTAssertNil(NextWordGuesser.language(of: "voy ", table: nil))
    }

    func testNoTableAndNothingLearnedGivesNoGuesses() {
        XCTAssertEqual(NextWordGuesser.guesses(for: NextWordContext(previous: "to"), language: nil, table: nil,
                                               learned: nil, day: 0), [])
    }

    // MARK: What is learned

    func testCountsFadeByHalfEveryNinetyDays() {
        var learned = LearnedWords()
        learned.learn("hola", after: NextWordContext.sentenceStart, midSentence: false, day: 1000)
        learned.learn("hola", after: NextWordContext.sentenceStart, midSentence: false, day: 1000)
        let now = learned.followers(of: NextWordContext.sentenceStart, day: 1000)
        XCTAssertEqual(now.total, 2, accuracy: 0.001)
        XCTAssertEqual(learned.followers(of: NextWordContext.sentenceStart, day: 1090).total, 1, accuracy: 0.001)
        // Faded below about two uses: no longer a guess.
        XCTAssertTrue(learned.followers(of: NextWordContext.sentenceStart, day: 1090).followers.isEmpty)
    }

    func testANameTypedWithACapitalIsShownThatWayButIIsNot() {
        var learned = LearnedWords()
        learned.learn("Laura", after: "with", midSentence: true, day: 0)
        learned.learn("Laura", after: "and", midSentence: true, day: 0)
        XCTAssertEqual(learned.display(of: "laura"), "Laura")
        learned.learn("Hola", after: NextWordContext.sentenceStart, midSentence: false, day: 0)
        XCTAssertNil(learned.display(of: "hola"))
    }

    func testOnlyPlainWordsAreLearned() {
        XCTAssertTrue(LearnedWords.isLearnable("don't"))
        XCTAssertTrue(LearnedWords.isLearnable("ñ"))
        XCTAssertFalse(LearnedWords.isLearnable("abc123"))
        XCTAssertFalse(LearnedWords.isLearnable("a@b"))
        XCTAssertFalse(LearnedWords.isLearnable("'"))
        XCTAssertFalse(LearnedWords.isLearnable(String(repeating: "a", count: 25)))
        var learned = LearnedWords()
        learned.learn("abc123", after: nil, midSentence: true, day: 0)
        XCTAssertTrue(learned.isEmpty)
    }

    func testTwoUndoneCorrectionsKeepAWord() {
        var learned = LearnedWords()
        learned.keep("Cipote")
        XCTAssertFalse(learned.keptWords.contains("cipote"))
        learned.keep("cipote")
        XCTAssertTrue(learned.keptWords.contains("cipote"))
    }

    func testForgettingAWordTakesItsPairsAndForgetAllEmptiesEverything() {
        var learned = LearnedWords()
        for _ in 0..<3 { learned.learn("chivo", after: "que", midSentence: true, day: 0) }
        learned.learn("que", after: NextWordContext.sentenceStart, midSentence: false, day: 0)
        learned.forget("chivo")
        XCTAssertTrue(learned.followers(of: "que", day: 0).followers.isEmpty)
        XCTAssertTrue(learned.forgotten.contains("chivo"))
        learned.keep("x")
        learned.forgetAll()
        XCTAssertTrue(learned.isEmpty)
    }

    func testAForgottenWordComesBackOnlyAfterBeingTypedAgainSeveralTimes() {
        var learned = LearnedWords()
        learned.forget("chivo")
        learned.learn("chivo", after: "que", midSentence: true, day: 0)
        learned.learn("chivo", after: "que", midSentence: true, day: 0)
        XCTAssertTrue(learned.forgotten.contains("chivo"))
        learned.learn("chivo", after: "que", midSentence: true, day: 0)
        XCTAssertFalse(learned.forgotten.contains("chivo"))
    }

    func testTheStoreStaysUnderItsLimits() {
        var learned = LearnedWords()
        for index in 0..<(LearnedWords.maxPairs + 50) {
            learned.learn("w\(String(UnicodeScalar(UInt8(97 + index % 26))))x", after: "p\(index)", midSentence: true, day: 0)
        }
        learned.prune(day: 0)
        XCTAssertLessThanOrEqual(learned.pairCount, LearnedWords.maxPairs)
    }

    func testTheStoreSurvivesBeingWrittenAndRead() throws {
        var learned = LearnedWords()
        learned.learn("Laura", after: "with", midSentence: true, day: 7)
        learned.keep("cipote")
        learned.forget("tom")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let back = try PropertyListDecoder().decode(LearnedWords.self, from: encoder.encode(learned))
        XCTAssertEqual(back, learned)
    }

    // MARK: When a word is learned

    func testAWordIsLearnedWhenTheNextOneEndsWithItStillThere() {
        var session = LearningSession()
        session.typedWord()
        XCTAssertNil(session.wordEnded(textBefore: "Hola "))
        session.typedWord()
        XCTAssertEqual(session.wordEnded(textBefore: "Hola amigo "),
                       LearningSession.Learned(word: "Hola", previous: NextWordContext.sentenceStart, midSentence: false))
        session.typedWord()
        XCTAssertEqual(session.wordEnded(textBefore: "Hola amigo, qué "),
                       LearningSession.Learned(word: "amigo", previous: "hola", midSentence: true))
    }

    func testAWordDeletedRightAfterIsNotLearned() {
        var session = LearningSession()
        session.typedWord()
        _ = session.wordEnded(textBefore: "Holx ")
        session.deleted()
        session.typedWord()
        XCTAssertNil(session.wordEnded(textBefore: "Hola "))   // "Holx" isn't there any more
    }

    func testASecondSpaceLearnsNothingNew() {
        var session = LearningSession()
        session.typedWord()
        _ = session.wordEnded(textBefore: "hola ")
        XCTAssertNil(session.wordEnded(textBefore: "hola  "))
        session.typedWord()
        XCTAssertEqual(session.wordEnded(textBefore: "hola  amigo ")?.word, "hola")
    }

    func testASentenceEndOrANumberBetweenStillConfirmsTheWordButGivesNoPair() {
        var session = LearningSession()
        session.typedWord()
        _ = session.wordEnded(textBefore: "Ya. ")
        session.typedWord()
        XCTAssertEqual(session.wordEnded(textBefore: "Ya. Vamos ")?.word, "Ya")
        session.typedWord()
        _ = session.wordEnded(textBefore: "Ya. Vamos a las 5 en ")   // "a", "las" typed too; "5" isn't a word
        session.typedWord()
        let learned = session.wordEnded(textBefore: "Ya. Vamos a las 5 en punto ")
        XCTAssertEqual(learned, LearningSession.Learned(word: "en", previous: nil, midSentence: true))
    }

    func testClosingLearnsTheLastWordIfStillThereOrIfTheMessageWasSent() {
        var session = LearningSession()
        session.typedWord()
        _ = session.wordEnded(textBefore: "gracias ")
        XCTAssertEqual(session.closing(textBefore: "gracias ")?.word, "gracias")
        session.typedWord()
        _ = session.wordEnded(textBefore: "gracias ")
        XCTAssertEqual(session.closing(textBefore: "")?.word, "gracias")       // sent: the field emptied
        session.typedWord()
        _ = session.wordEnded(textBefore: "gracias ")
        XCTAssertEqual(session.closing(textBefore: "gracias ami")?.word, "gracias")   // a word in progress after it
        session.typedWord()
        _ = session.wordEnded(textBefore: "gracias ")
        session.deleted()
        XCTAssertNil(session.closing(textBefore: ""))                           // deleted, not sent
    }

    func testDictationLearnsTheWordWaitingButNothingDictatedAndNoPairAfterIt() {
        var session = LearningSession()
        session.typedWord()
        _ = session.wordEnded(textBefore: "hola ")
        XCTAssertEqual(session.dictating(textBefore: "hola ")?.word, "hola")
        // Dictation typed "cómo estás"; then "vos " is typed by hand.
        session.typedWord()
        XCTAssertNil(session.wordEnded(textBefore: "hola cómo estás vos "))
        session.typedWord()
        XCTAssertEqual(session.wordEnded(textBefore: "hola cómo estás vos pues "),
                       LearningSession.Learned(word: "vos", previous: nil, midSentence: true))
    }

    func testAnotherFieldLearnsTheWordWaitingUnlessDeleteWasUsed() {
        var session = LearningSession()
        session.typedWord()
        _ = session.wordEnded(textBefore: "listo ")
        XCTAssertEqual(session.fieldChanged()?.word, "listo")
        session.typedWord()
        _ = session.wordEnded(textBefore: "listo ")
        session.deleted()
        XCTAssertNil(session.fieldChanged())
    }

    // MARK: Beta 20: words only the swipe's longer lists mention

    /// "cobra" is a Spanish word whose pairs the bar reads; English text mentions it only past the bar's
    /// lists (marked): the bar keeps its Spanish lean after it, the swipe side still knows it.
    private func cobraTable(marked: Bool) -> NextWordTable {
        typealias W = NextWordSection.Word
        typealias F = NextWordSection.Follower
        let english = NextWordSection(
            language: .english,
            words: [W(key: "the", predictable: true, probability: 0.05), W(key: "to", predictable: true, probability: 0.03),
                    W(key: "big", predictable: true, probability: 0.001),
                    W(key: "cobra", predictable: true, probability: 0.00001, pastBar: marked)],
            pairs: ["big": [F("the", 0.5), F("to", 0.2), F("cobra", 0.01)]],
            triples: [:],
            fallback: [F("the", 0.05), F("to", 0.03)])
        let spanish = NextWordSection(
            language: .spanish,
            words: [W(key: "cobra", predictable: true, probability: 0.001), W(key: "un", predictable: true, probability: 0.02),
                    W(key: "la", predictable: true, probability: 0.05)],
            pairs: ["cobra": [F("un", 0.4)]],
            triples: [:],
            fallback: [F("la", 0.05)])
        return NextWordTable(sections: [english, spanish])
    }

    func testAWordOnlyThePastTheBarListsMention_isUnknownToTheBar_butKnownToSwipes() {
        let table = cobraTable(marked: true)
        XCTAssertEqual(table.known("cobra", in: .english)?.pastBar, true, "kept in the file, marked")
        XCTAssertNil(table.knownToBar("cobra", in: .english))
        XCTAssertNotNil(table.knownToBar("cobra", in: .spanish))
        XCTAssertEqual(table.known("big", in: .english)?.pastBar, false)
        XCTAssertEqual(NextWordGuesser.language(of: "cobra ", table: table), .spanish)
        let context = NextWordContext.before("tengo cobra ")!
        let bar = NextWordGuesser.guesses(for: context, language: NextWordGuesser.language(of: "tengo cobra ", table: table),
                                          table: table, learned: nil, day: 0)
        XCTAssertEqual(bar, ["un"], "no English filler after a Spanish word")
        // Unmarked (as the bigger file was before the mark), English's commonest words filled the bar.
        let unmarked = cobraTable(marked: false)
        XCTAssertNil(NextWordGuesser.language(of: "cobra ", table: unmarked))
        XCTAssertEqual(NextWordGuesser.guesses(for: context, language: nil, table: unmarked, learned: nil, day: 0).count, 3)
    }
}
