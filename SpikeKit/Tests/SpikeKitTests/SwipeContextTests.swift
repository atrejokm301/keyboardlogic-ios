import XCTest
@testable import SpikeKit

/// Beta 20: the words before a swipe help say which word it means, and a swiped word deleted at once isn't
/// given first again at that spot. How much this helps was measured on public recordings; here, what each
/// part promises.
final class SwipeContextTests: XCTestCase {
    private let table = NextWordsTests.sampleTable()

    // MARK: The bar reads only the commonest followers

    func testALimit_keepsTheCommonestFollowers_inTheirOrder() {
        XCTAssertEqual(table.followers(of: "to", in: .english, limit: 2).map(\.key), ["the", "be"])
        XCTAssertEqual(table.followers(of: "to", in: .english, limit: 99).map(\.key), ["the", "be", "go"])
        XCTAssertEqual(table.followers(of: "to", in: .english, limit: 0), [])
        XCTAssertEqual(table.followers(of: "going", "to", in: .english, limit: 1).map(\.key), ["be"])
        XCTAssertEqual(table.followers(of: "going", "to", in: .english).map(\.key), ["be", "go"])
    }

    // MARK: What each word gains

    private func bonuses(_ text: String?, _ language: WordLanguage? = .english, learned: LearnedWords? = nil,
                         settings: SwipeContextSettings = SwipeContextSettings()) -> [String: Float] {
        SwipeContextBonus.bonuses(after: NextWordContext.before(text), language: language, table: table,
                                  learned: learned, day: 100, settings: settings)
    }

    func testAWordLikelierHere_gains_theLikelierTheMore_neverMoreThanTheCap() {
        let after = bonuses("I am going to ")
        let be = try? XCTUnwrap(after["be"]), go = try? XCTUnwrap(after["go"])
        XCTAssertNotNil(be)
        XCTAssertNotNil(go)
        XCTAssertGreaterThan(be ?? 0, go ?? 0, "0.6 after 'going to' beats 0.2")
        let settings = SwipeContextSettings()
        for (word, gain) in after {
            XCTAssertGreaterThan(gain, 0, word)
            XCTAssertLessThanOrEqual(gain, settings.mostBonus + 1e-5, word)
        }
        var low = SwipeContextSettings()
        low.mostBits = 1
        for (word, gain) in bonuses("I am going to ", settings: low) {
            XCTAssertLessThanOrEqual(gain, low.weight * 1 + 1e-5, word)
        }
    }

    func testAWordOnlyAsLikelyHereAsAnywhere_gainsNothing_andNoWordLoses() {
        // After "going": "to" (0.8 here, 0.03 anywhere) gains; "badword" may follow but is never offered,
        // and words never seen after "going" aren't in the answer at all (they gain nothing and lose nothing).
        let after = bonuses("I am going ")
        XCTAssertNotNil(after["to"])
        XCTAssertNil(after["badword"])
        XCTAssertNil(after["the"])
        XCTAssertTrue(after.values.allSatisfy { $0 > 0 })
    }

    func testNothingIsGained_withoutWordsBefore_orWithTheWeightAtZero() {
        XCTAssertEqual(bonuses("voy a"), [:], "no space yet: the word isn't finished")
        XCTAssertEqual(bonuses("at 5 "), [:], "after a number there is no word to go on")
        var off = SwipeContextSettings()
        off.weight = 0
        XCTAssertEqual(bonuses("I am going to ", settings: off), [:])
        XCTAssertEqual(SwipeContextBonus.bonuses(after: NextWordContext.before("going to "), language: .english,
                                                 table: nil, learned: nil, day: 1), [:])
    }

    func testTheStartOfASentence_isAContextToo() {
        XCTAssertNotNil(bonuses("")["i"])
        XCTAssertNotNil(bonuses("Ya. ", .spanish)["dios"])
    }

    func testANameMidSentence_isReadAsAName() {
        XCTAssertNotNil(bonuses("dinner with Laura ")["is"], "after a name, 'is' (0.4)")
        XCTAssertNil(bonuses("dinner with laura ")["is"], "without the capital, an unknown word says nothing")
    }

    func testTheLanguageBeingWritten_weighsItsOwnPairsMore() {
        // "a" is a Spanish word with followers; written in Spanish its followers gain more than in English.
        let spanish = bonuses("voy a ", .spanish), english = bonuses("voy a ", .english)
        XCTAssertNotNil(spanish["ir"])
        XCTAssertGreaterThanOrEqual(spanish["ir"] ?? 0, english["ir"] ?? 0)
    }

    func testLearnedPairs_countButNeverForMoreThanHalf() {
        var learned = LearnedWords()
        for _ in 0..<12 { learned.learn("hacer", after: "voy", midSentence: true, day: 100) }
        let mine = bonuses("Mañana voy ", .spanish, learned: learned)
        XCTAssertNotNil(mine["hacer"], "typed often as 'voy hacer': it gains after 'voy'")
        // Held to half of what's known here: never more than log2(0.5 / anywhere) bits.
        let settings = SwipeContextSettings()
        let anywhere = table.known("hacer", in: .spanish)?.probability ?? 1
        let most = settings.weight * min(settings.mostBits, log2f(settings.learnedShare / anywhere))
        XCTAssertLessThanOrEqual(mine["hacer"] ?? 0, most + 1e-4)
        XCTAssertNil(bonuses("Mañana voy ", .spanish)["hacer"], "without the learned pairs, nothing")
    }

    // MARK: The decoder

    private let words: [(String, UInt8)] = [
        ("pero", 170), ("perro", 120), ("caro", 110), ("carro", 105), ("si", 190), ("sí", 150),
        ("casa", 150), ("cosa", 150), ("que", 220), ("como", 185), ("esta", 180), ("está", 185), ("ésta", 90),
        ("hola", 140), ("hoja", 100), ("te", 150), ("tree", 160), ("amo", 120), ("año", 140),
    ]

    private func decoder() -> SwipeDecoder {
        SwipeDecoder(lexicons: [SwipeLexicon(words: words.map { SwipeWord($0.0, frequency: $0.1, languages: .spanish) })])
    }

    private func swipe(_ word: String) -> [KeyPoint] {
        let keys = SwipeKeys.qwerty
        guard let path = keys.path(for: word) else { return [] }
        var points: [KeyPoint] = []
        for (index, code) in path.enumerated() {
            let centre = keys.centres[Int(code)]
            let angle = Float(index) * 2.4 + Float(code)
            let stop = KeyPoint(x: centre.x + 0.12 * cosf(angle), y: centre.y + 0.12 * sinf(angle))
            if let last = points.last {
                let steps = max(1, Int(hypotf(stop.x - last.x, stop.y - last.y) / 0.1))
                for step in 1...steps {
                    let part = Float(step) / Float(steps)
                    points.append(KeyPoint(x: last.x + (stop.x - last.x) * part, y: last.y + (stop.y - last.y) * part))
                }
            } else {
                points.append(stop)
            }
        }
        if points.count == 1 { points.append(KeyPoint(x: points[0].x + 0.3, y: points[0].y)) }
        return points
    }

    func testAGain_putsTheWordFirst_andWithoutOneNothingChanges() {
        let decoder = decoder()
        XCTAssertEqual(decoder.decode(swipe("perro"), limit: 3).first?.word, "pero", "the commoner one on the path")
        // pero is 50 steps commoner (50 × 0.035 = 1.75): a gain of 2 puts perro first, one of 1.5 doesn't.
        XCTAssertEqual(decoder.decode(swipe("perro"), limit: 3, bonus: ["perro": 2]).first?.word, "perro")
        XCTAssertEqual(decoder.decode(swipe("perro"), limit: 3, bonus: ["perro": 1.5]).first?.word, "pero")
        XCTAssertEqual(decoder.decode(swipe("perro"), limit: 3, bonus: [:]), decoder.decode(swipe("perro"), limit: 3))
    }

    func testStoppingEarly_neverLosesAWordThatGained() {
        // The best word with gains must be the same whether 1 or every word is asked for.
        let decoder = decoder()
        let gains: [String: Float] = ["hoja": 2.4, "amo": 2.4, "carro": 1.2, "cosa": 0.8, "te": 0.5]
        for (word, _) in words {
            let one = decoder.decode(swipe(word), limit: 1, bonus: gains)
            let all = decoder.decode(swipe(word), limit: 50, bonus: gains)
            XCTAssertEqual(one.first?.word, all.first?.word, "swiping \(word)")
        }
    }

    func testADeletedWord_isNotGivenFirstAgain_butIsStillOffered() {
        let decoder = decoder()
        let before = decoder.decode(swipe("perro"), limit: 4)
        XCTAssertEqual(before.first?.word, "pero")
        let again = decoder.decode(swipe("perro"), limit: 4, demoted: ["pero"])
        XCTAssertEqual(again.first?.word, "perro")
        XCTAssertTrue(again.map(\.word).contains("pero"), "still in the bar")
        // Twice deleted: the next one on the path comes.
        XCTAssertEqual(decoder.decode(swipe("esta"), limit: 4).map(\.word), ["está", "esta", "ésta"])
        XCTAssertEqual(decoder.decode(swipe("esta"), limit: 4, demoted: ["está"]).first?.word, "esta")
        XCTAssertEqual(decoder.decode(swipe("esta"), limit: 4, demoted: ["está", "esta"]).first?.word, "ésta")
        // With nothing else near the path, a deleted word is still given (better than nothing).
        XCTAssertEqual(decoder.decode(swipe("perro"), limit: 4, demoted: ["pero", "perro"]).first?.word, "pero")
    }

    func testTheCounts_tellWhenTheWordsBeforeChangedTheFirstWord() {
        let decoder = decoder()
        let gains: [String: Float] = ["perro": 2]
        XCTAssertTrue(SwipeContextBonus.changedFirst(decoder.decode(swipe("perro"), limit: 6, bonus: gains), bonus: gains))
        let small: [String: Float] = ["perro": 0.01]
        XCTAssertFalse(SwipeContextBonus.changedFirst(decoder.decode(swipe("perro"), limit: 6, bonus: small), bonus: small))
        XCTAssertFalse(SwipeContextBonus.changedFirst(decoder.decode(swipe("perro"), limit: 6), bonus: [:]))
    }

    // MARK: Deleted swipes

    private let field = UUID()

    private func swiped(_ word: String, after before: String?, alternatives: [String] = [], heldBack: Set<String> = [],
                        secondTry: Bool = false, field: UUID? = nil) -> SwipedWord {
        SwipedWord(word: word, alternatives: alternatives, before: before, editCount: 5, field: field ?? self.field,
                   heldBack: heldBack, secondTry: secondTry)
    }

    func testADeletedSwipe_isHeldBack_forTheNextSwipe_atItsOwnSpot_inItsOwnField() {
        var session = ComposingSession()
        XCTAssertFalse(session.swipeDeleted(swiped("Tree", after: "Yo te amo, te ", alternatives: ["te", "tee"]), editCount: 9))
        // The next swipe: the letter its finger typed on landing is the only edit since (9 → 10).
        XCTAssertEqual(session.deletedSwipes.demoted(before: "Yo te amo, te ", field: field, editCount: 10), ["tree"])
        XCTAssertEqual(session.deletedSwipes.demoted(before: "Yo te amo, te ", field: field, editCount: 9), ["tree"])
        XCTAssertEqual(session.deletedSwipes.offered, ["te", "tee"])
        XCTAssertEqual(session.deletedSwipes.demoted(before: "Yo te amo, te", field: field, editCount: 10), [], "another spot")
        XCTAssertEqual(session.deletedSwipes.demoted(before: "Yo te amo, te ", field: UUID(), editCount: 10), [], "another field")
        XCTAssertEqual(session.deletedSwipes.demoted(before: nil, field: field, editCount: 10), [])
        XCTAssertEqual(session.deletedSwipes.demoted(before: "Yo te amo, te ", field: field, editCount: 12), [],
                       "something else was typed since (a later message that starts the same way)")
        // Only the last 40 characters say where: what's before them doesn't matter.
        let text = String(repeating: "x", count: 50) + " Yo te amo, te "
        session.swipeDeleted(swiped("tree", after: text), editCount: 20)
        XCTAssertEqual(session.deletedSwipes.demoted(before: "otro texto " + text, field: field, editCount: 21), ["tree"])
    }

    func testASecondTryDeletedToo_holdsBackBoth_andAFreshDeleteStartsAfresh() {
        var session = ComposingSession()
        session.swipeDeleted(swiped("tree", after: "te ", alternatives: ["te"]), editCount: 9)
        let held = session.deletedSwipes.demoted(before: "te ", field: field, editCount: 10)
        XCTAssertTrue(session.swipeDeleted(swiped("tee", after: "te ", alternatives: ["te", "tree"], heldBack: held,
                                                  secondTry: true), editCount: 14))
        XCTAssertEqual(session.deletedSwipes.demoted(before: "te ", field: field, editCount: 15), ["tree", "tee"])
        XCTAssertEqual(session.deletedSwipes.offered, ["te"], "a deleted word isn't counted as offered")
        XCTAssertFalse(session.swipeDeleted(swiped("hoja", after: "la "), editCount: 30))
        XCTAssertEqual(session.deletedSwipes.demoted(before: "te ", field: field, editCount: 31), [])
        XCTAssertEqual(session.deletedSwipes.demoted(before: "la ", field: field, editCount: 31), ["hoja"])
    }

    func testASwapThenADelete_holdsBackBoth_butIsNoSecondTry_andTakesNothingFromAnotherSpot() {
        var session = ComposingSession()
        // A word deleted somewhere else first: what its bar offered must not leak into the counts here.
        session.swipeDeleted(swiped("hoja", after: "la ", alternatives: ["hola", "hija"]), editCount: 3)
        // Here "pero" was swiped, "perro" taken from the bar instead (the swap turns "pero" down), and
        // "perro" deleted at once: neither is given first by the next swipe, and it's no second try.
        let swapped = swiped("perro", after: "mi ", alternatives: ["pero", "puerto"], heldBack: ["pero"])
        XCTAssertFalse(session.swipeDeleted(swapped, editCount: 9), "a swap and a delete isn't a second swipe")
        XCTAssertEqual(session.deletedSwipes.demoted(before: "mi ", field: field, editCount: 10), ["pero", "perro"])
        XCTAssertEqual(session.deletedSwipes.offered, ["puerto"])
    }

    func testAFieldIOSReportsAsNothing_countsAsEmpty() {
        var session = ComposingSession()
        session.swipeDeleted(swiped("Pero", after: nil), editCount: 2)
        XCTAssertEqual(session.deletedSwipes.demoted(before: nil, field: field, editCount: 3), ["pero"])
        XCTAssertEqual(session.deletedSwipes.demoted(before: "", field: field, editCount: 3), ["pero"])
        XCTAssertEqual(session.deletedSwipes.demoted(before: "y ", field: field, editCount: 3), [])
    }

    func testDeletingASwipe_endsIt_andClosingTheKeyboardForgetsEverything() {
        var session = ComposingSession()
        let word = swiped("tree", after: "te ")
        session.swipeTyped(word)
        XCTAssertNotNil(session.swiped)
        session.swipeDeleted(word, editCount: 9)
        XCTAssertNil(session.swiped)
        XCTAssertEqual(session.word, "")
        session.clear()
        XCTAssertEqual(session.deletedSwipes, DeletedSwipes())
        XCTAssertEqual(session.deletedSwipes.demoted(before: "te ", field: field, editCount: 10), [])
    }
}
