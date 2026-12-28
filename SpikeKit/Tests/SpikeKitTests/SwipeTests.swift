import CoreGraphics
import XCTest
@testable import SpikeKit

/// Swipe typing (build 14). The swipes here are made up: a finger drawn through the middle of each
/// letter's key, pushed off a little. How well real swipes are read was measured on public recordings,
/// not here.
final class SwipeTests: XCTestCase {
    private let keys = SwipeKeys.qwerty

    private func lexicon(_ words: [(String, UInt8)], _ languages: SwipeLanguages = .spanish) -> SwipeLexicon {
        SwipeLexicon(words: words.map { SwipeWord($0.0, frequency: $0.1, languages: languages) })
    }

    /// A finger through the keys of `word`, each stop pushed off by `wobble` keys in a direction that
    /// depends on the stop (so it's the same every run), with points every tenth of a key.
    private func swipe(_ word: String, wobble: Float = 0.12) -> [KeyPoint] {
        guard let path = keys.path(for: word) else { return [] }
        var stops: [KeyPoint] = []
        for (index, code) in path.enumerated() {
            let centre = keys.centres[Int(code)]
            let angle = Float(index) * 2.4 + Float(code)
            stops.append(KeyPoint(x: centre.x + wobble * cosf(angle), y: centre.y + wobble * sinf(angle)))
        }
        var points = [stops[0]]
        for index in 1..<stops.count {
            let a = stops[index - 1], b = stops[index]
            let steps = max(1, Int(hypotf(b.x - a.x, b.y - a.y) / 0.1))
            for step in 1...steps {
                let part = Float(step) / Float(steps)
                points.append(KeyPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
            }
        }
        return points
    }

    private let everyday: [(String, UInt8)] = [
        ("pero", 170), ("perro", 120), ("caro", 110), ("carro", 105), ("si", 190), ("sí", 150),
        ("sabes", 125), ("hola", 140), ("gracias", 150), ("casa", 150), ("cosa", 150), ("que", 220),
        ("para", 190), ("por", 195), ("pur", 20), ("como", 185), ("cono", 60), ("esta", 180), ("está", 185),
        ("ésta", 90), ("bueno", 150), ("mañana", 140), ("niño", 130), ("the", 222), ("they", 180),
        ("there", 170), ("three", 150), ("hello", 120), ("world", 150), ("word", 140), ("words", 135),
    ]

    // MARK: The words and their paths

    func testAWordsPath_skipsDoubledLetters_accents_andApostrophes() {
        XCTAssertEqual(keys.path(for: "llama")?.count, 4, "l, a, m, a: the doubled l is one stop")
        XCTAssertEqual(keys.path(for: "está"), keys.path(for: "esta"))
        XCTAssertEqual(keys.path(for: "niño"), keys.path(for: "nino"), "this keyboard has no ñ key: ñ is on n")
        XCTAssertEqual(keys.path(for: "don't"), keys.path(for: "dont"))
        XCTAssertEqual(keys.path(for: "Monday"), keys.path(for: "monday"))
        XCTAssertEqual(keys.path(for: "perro"), keys.path(for: "pero"))
        XCTAssertNil(keys.path(for: "a"), "one key is a tap")
        XCTAssertNil(keys.path(for: "aa"))
        XCTAssertNil(keys.path(for: "buenos días"), "a phrase can't be one swipe")
        XCTAssertNil(keys.path(for: "x2"))
    }

    func testTheWordFile_readsBackWhatWentIn_andRefusesADamagedOne() throws {
        let data = SwipeLexicon.serialize(everyday.map { SwipeWord($0.0, frequency: $0.1, languages: .spanish) })
        let read = try XCTUnwrap(SwipeLexicon(data: data))
        XCTAssertEqual(Set(read.allWords.map(\.text)), Set(everyday.map(\.0)))
        XCTAssertEqual(read.allWords.first { $0.text == "perro" }?.frequency, 120)
        XCTAssertEqual(read.keys, keys)
        XCTAssertEqual(SwipeLexicon.serialize(read.allWords), data, "the same words give the same bytes")

        XCTAssertNil(SwipeLexicon(data: Data()))
        XCTAssertNil(SwipeLexicon(data: data.prefix(data.count - 4)), "cut short")
        XCTAssertNil(SwipeLexicon(data: data + Data([0, 0, 0, 0])), "longer than it says")
        var wrongKind = data
        wrongKind[0] ^= 0xFF
        XCTAssertNil(SwipeLexicon(data: wrongKind))
        // Any one byte of the tables damaged: either refused, or still safe to match against.
        for offset in stride(from: 32, to: data.count, by: 7) {
            var damaged = data
            damaged[offset] ^= 0x5A
            guard let odd = SwipeLexicon(data: damaged) else { continue }
            _ = SwipeDecoder(lexicons: [odd]).decode(swipe("gracias"))
            _ = odd.allWords
        }
    }

    func testAWordGivenTwice_isKeptOnce_withTheHigherFrequency() {
        let both = SwipeLexicon(words: [SwipeWord("solo", frequency: 90, languages: .spanish),
                                        SwipeWord("solo", frequency: 120, languages: .english)])
        XCTAssertEqual(both.wordCount, 1)
        XCTAssertEqual(both.allWords.first?.frequency, 120)
        XCTAssertEqual(both.allWords.first?.languages, [.spanish, .english])
    }

    // MARK: Reading a swipe

    func testEveryWord_swipedThroughItsKeys_isAmongTheFirstThree_andFirstUnlessAFarCommonerWordIsBeside() {
        let decoder = SwipeDecoder(lexicons: [lexicon(everyday)])
        // These lose to a much commoner word a key away or along the same line, as on any swipe
        // keyboard without a model of the sentence: they are offered in the bar instead.
        let behind = ["pur": "por", "cono": "como", "there": "the", "three": "the"]
        for (word, _) in everyday {
            let found = decoder.decode(swipe(word), limit: 6)
            guard let first = found.first else {
                XCTFail("nothing for \(word)")
                continue
            }
            XCTAssertTrue(found.prefix(3).contains { $0.word == word }, "\(word) isn't among \(found.map(\.word))")
            if let winner = behind[word] {
                XCTAssertEqual(first.word, winner, "\(word)")
            } else {
                XCTAssertEqual(keys.path(for: first.word), keys.path(for: word), "\(word) read as \(first.word)")
            }
        }
    }

    func testTheLanguageBeingWritten_decidesBetweenWordsOnOnePath() {
        let both = SwipeLexicon(words: [
            SwipeWord("al", frequency: 190, languages: .spanish), SwipeWord("all", frequency: 180, languages: .english),
            SwipeWord("se", frequency: 200, languages: .spanish), SwipeWord("see", frequency: 160, languages: .english),
            SwipeWord("no", frequency: 200, languages: [.spanish, .english]),
            SwipeWord("son", frequency: 150, languages: [.spanish, .english]),
        ])
        let decoder = SwipeDecoder(lexicons: [both, SwipeLexicon.own(["sen"])])
        XCTAssertEqual(decoder.decode(swipe("all")).first?.word, "al", "nothing said: the commoner one")
        XCTAssertEqual(decoder.decode(swipe("all"), prefer: .english).map(\.word).prefix(2), ["all", "al"])
        XCTAssertEqual(decoder.decode(swipe("all"), prefer: .spanish).first?.word, "al")
        XCTAssertEqual(decoder.decode(swipe("see"), prefer: .english).first?.word, "see")
        XCTAssertEqual(decoder.decode(swipe("see"), prefer: .spanish).first?.word, "se")
        // A word of both languages, and a personal one, lose nothing either way.
        for language in [SwipeLanguages.english, .spanish] {
            XCTAssertEqual(decoder.decode(swipe("son"), prefer: language).first?.cost, decoder.decode(swipe("son")).first?.cost)
            XCTAssertEqual(decoder.decode(swipe("sen"), prefer: language).first?.cost, decoder.decode(swipe("sen")).first?.cost)
        }
    }

    func testOnePathInTwoLists_isStillOnePath() {
        // A personal "carro" and the list's "caro" trace one path: the bar offers the personal one
        // beside the commoner one.
        let list = SwipeLexicon(words: [SwipeWord("caro", frequency: 150, languages: .spanish),
                                        SwipeWord("cara", frequency: 150, languages: .spanish)])
        let found = SwipeDecoder(lexicons: [list, SwipeLexicon.own(["carro"])]).decode(swipe("caro"), limit: 4)
        XCTAssertEqual(found.first?.word, "caro")
        XCTAssertEqual(found.first { $0.word == "carro" }?.path, found.first?.path)
        XCTAssertNotEqual(found.first { $0.word == "cara" }?.path, found.first?.path)
    }

    func testAFirstKeyThatIsNoKey_findsNothing() {
        let decoder = SwipeDecoder(lexicons: [SwipeLexicon(words: [SwipeWord("hola", frequency: 150, languages: .spanish)])])
        XCTAssertTrue(decoder.decode(swipe("hola"), firstKey: 200).isEmpty)
        XCTAssertTrue(decoder.decode(swipe("hola"), firstKey: UInt8(SwipeKeys.qwerty.centres.count)).isEmpty)
    }

    func testAFileWhoseCommonestWordIsWrong_isRefused() {
        let good = SwipeLexicon.serialize([SwipeWord("hola", frequency: 150, languages: .spanish),
                                           SwipeWord("hoja", frequency: 90, languages: .spanish)])
        XCTAssertNotNil(SwipeLexicon(data: good))
        // The two frequency bytes that are 150: the group's "commonest" and the word's own. Either
        // one changed alone makes the file untrue.
        let at = good.indices.filter { good[$0] == 150 }
        XCTAssertGreaterThanOrEqual(at.count, 2)
        var refused = 0
        for index in at {
            var bad = good
            bad[index] = 20
            if SwipeLexicon(data: bad) == nil { refused += 1 }
        }
        XCTAssertGreaterThanOrEqual(refused, 2)
    }

    func testAnOwnWordWithALooseAccent_countsAsItLooks() {
        let loose = "pu\u{0301}chica"   // u + a combining accent
        let own = SwipeLexicon.own([loose])
        XCTAssertEqual(own.allWords.map(\.text), ["púchica"])
        XCTAssertEqual(own.allWords.first?.text.unicodeScalars.count, 7)
    }

    func testTextAfterEdits_isWorkedOut() {
        XCTAssertEqual(SwipeText.text("casah", after: [.deleteBackward(1), .insert(" ")]), "casa ")
        XCTAssertEqual(SwipeText.text("a", after: [.deleteBackward(5)]), "")
        XCTAssertEqual(SwipeText.text("x", after: []), "x")
    }

    func testAFlaggedWord_isHeldBack_unlessItIsAnOwnWord() {
        let list = SwipeLexicon(words: [
            SwipeWord("but", frequency: 190, languages: .english),
            SwipeWord("butt", frequency: 100, languages: [.english, .flagged]),
            SwipeWord("vista", frequency: 100, languages: .spanish),
            SwipeWord("visto", frequency: 100, languages: [.spanish, .flagged]),
        ])
        let decoder = SwipeDecoder(lexicons: [list])
        let found = decoder.decode(swipe("butt"), limit: 4)
        XCTAssertEqual(found.first?.word, "but")
        XCTAssertEqual(found.first { $0.word == "butt" }?.languages.contains(.flagged), true, "marked, so the bar can leave it out")
        // Where the path clearly says it, a flagged word is still typed…
        XCTAssertEqual(decoder.decode(swipe("visto")).first?.word, "visto")
        // …but it costs more than the same word unflagged would.
        let flagged = decoder.decode(swipe("visto")).first!, plain = decoder.decode(swipe("vista")).first!
        XCTAssertEqual(flagged.cost - flagged.fit, plain.cost - plain.fit + decoder.settings.flaggedCost, accuracy: 0.001)
        // In the personal dictionary it's a personal word: not held back, not marked.
        let mine = SwipeDecoder(lexicons: [list, SwipeLexicon.own(["visto"])]).decode(swipe("visto")).first
        XCTAssertEqual(mine?.word, "visto")
        XCTAssertEqual(mine?.languages.contains(.flagged), false)
        XCTAssertEqual(mine.map { $0.cost - $0.fit } ?? 0, plain.cost - plain.fit, accuracy: 0.001)
    }

    func testWhichLanguageIsBeingWritten_comesFromTheLastFewWords() {
        let list = SwipeLexicon(words: [
            SwipeWord("the", frequency: 222, languages: .english), SwipeWord("with", frequency: 190, languages: .english),
            SwipeWord("Monday", frequency: 120, languages: .english),
            SwipeWord("que", frequency: 220, languages: .spanish), SwipeWord("para", frequency: 190, languages: .spanish),
            SwipeWord("no", frequency: 200, languages: [.spanish, .english]),
        ])
        XCTAssertEqual(list.languages(of: "the"), .english)
        XCTAssertEqual(list.languages(of: "THE"), .english)
        XCTAssertEqual(list.languages(of: "monday"), .english, "whatever its capitals")
        XCTAssertEqual(list.languages(of: "no"), [.spanish, .english])
        XCTAssertNil(list.languages(of: "thw"))
        XCTAssertNil(list.languages(of: "a"), "one-letter words say nothing")
        XCTAssertNil(list.languages(of: ""))
        let own = SwipeLexicon.own(["with"])
        func language(_ text: String?) -> SwipeLanguages? {
            SwipeContext.language(before: text) { list.languages(of: $0) }
        }
        XCTAssertEqual(language("Come with the "), .english)
        XCTAssertEqual(language("Es para que "), .spanish)
        XCTAssertNil(language(nil))
        XCTAssertNil(language(""))
        XCTAssertNil(language("no no "), "words of both languages say nothing")
        XCTAssertNil(language("the para "), "one of each")
        XCTAssertEqual(language("xyz está "), .spanish, "an accent is Spanish, list or no list")
        XCTAssertEqual(language("¿no "), .spanish)
        XCTAssertEqual(language("niño "), .spanish)
        // Only the last five words count: a long English message that turned Spanish.
        XCTAssertEqual(language("the the the the the the the que para que para que "), .spanish)
        // Personal words belong to both.
        XCTAssertNil(SwipeContext.language(before: "with ") { own.languages(of: $0) })
    }

    func testWordsOnTheSamePath_areAllOffered_theCommonestFirst() {
        let decoder = SwipeDecoder(lexicons: [lexicon(everyday)])
        for (winner, other) in [("pero", "perro"), ("caro", "carro"), ("si", "sí"), ("está", "esta")] {
            let found = decoder.decode(swipe(other), limit: 4)
            XCTAssertEqual(found.first?.word, winner)
            let places = found.map(\.word)
            XCTAssertTrue(places.contains(other), "\(other) isn't offered beside \(winner): \(places)")
            let pair = found.filter { $0.word == winner || $0.word == other }
            XCTAssertEqual(Set(pair.map(\.path)).count, 1, "same path, same number")
            XCTAssertEqual(Set(pair.map(\.fit)).count, 1, "and the same fit: only how common they are differs")
        }
        // Three on one path: all three, in order.
        XCTAssertEqual(Array(decoder.decode(swipe("esta"), limit: 3).map(\.word)), ["está", "esta", "ésta"])
    }

    func testAnOwnWord_isOffered_butDoesNotBeatACommonerWordOnTheSamePath() {
        let own = SwipeLexicon.own(["sabés", "cipote", "Tiro", "buenos días"])
        XCTAssertEqual(Set(own.allWords.map(\.text)), ["sabés", "cipote", "Tiro"], "the phrase can't be swiped")
        let decoder = SwipeDecoder(lexicons: [lexicon(everyday), own])
        let found = decoder.decode(swipe("sabés"), limit: 4)
        XCTAssertEqual(found.first?.word, "sabes", "125 beats its 100")
        XCTAssertEqual(found.dropFirst().first?.word, "sabés")
        XCTAssertEqual(found.dropFirst().first?.languages, .own)
        // A word only the personal dictionary has is simply typed, with its capital.
        XCTAssertEqual(decoder.decode(swipe("cipote")).first?.word, "cipote")
        XCTAssertEqual(decoder.decode(swipe("tiro")).first?.word, "Tiro")
        // The same word in both lists is offered once.
        let twice = SwipeDecoder(lexicons: [lexicon(everyday), SwipeLexicon.own(["hola"])])
        XCTAssertEqual(twice.decode(swipe("hola"), limit: 5).filter { $0.word == "hola" }.count, 1)
    }

    func testOnlyWordsFromTheGivenFirstKey_whenOneIsGiven() throws {
        let decoder = SwipeDecoder(lexicons: [lexicon(everyday)])
        let c = try XCTUnwrap(keys.code(for: "c")), x = try XCTUnwrap(keys.code(for: "x"))
        XCTAssertEqual(decoder.decode(swipe("casa"), firstKey: c).first?.word, "casa")
        XCTAssertTrue(decoder.decode(swipe("casa"), firstKey: x).isEmpty, "no word here starts with x")
    }

    func testAScribble_orAShortSlide_isNoWord() {
        let decoder = SwipeDecoder(lexicons: [lexicon(everyday)])
        XCTAssertTrue(decoder.decode([]).isEmpty)
        XCTAssertTrue(decoder.decode([KeyPoint(x: 3, y: 1)]).isEmpty)
        XCTAssertTrue(decoder.decode([KeyPoint(x: 3, y: 1), KeyPoint(x: 3.3, y: 1.1)]).isEmpty, "a third of a key")
        // Back and forth along the top row, four times: starts on q and ends on p like no word here.
        var scribble: [KeyPoint] = []
        for lap in 0..<4 {
            for step in 0...90 {
                let x = Float(step) / 10
                scribble.append(KeyPoint(x: lap % 2 == 0 ? x : 9 - x, y: 0))
            }
        }
        XCTAssertTrue(decoder.decode(scribble).isEmpty)
        // A wide circle from h back to h.
        let circle = (0...60).map { KeyPoint(x: 5.5 + 3 * sinf(Float($0) / 60 * 2 * .pi), y: 1.75 - 1.7 * (1 - cosf(Float($0) / 60 * 2 * .pi))) }
        XCTAssertTrue(decoder.decode(circle).isEmpty)
        // Not a number at all.
        XCTAssertTrue(decoder.decode([KeyPoint(x: .nan, y: 0), KeyPoint(x: 4, y: 0)]).isEmpty)
        XCTAssertTrue(decoder.decode([KeyPoint(x: 0, y: 0), KeyPoint(x: .infinity, y: 0)]).isEmpty)
    }

    func testASloppySwipe_isStillRead() {
        let decoder = SwipeDecoder(lexicons: [lexicon(everyday)])
        for word in ["gracias", "mañana", "bueno", "hello", "world"] {
            XCTAssertEqual(decoder.decode(swipe(word, wobble: 0.3)).first?.word, word)
        }
    }

    func testWithNoWords_nothingIsRead() {
        XCTAssertTrue(SwipeDecoder(lexicons: []).decode(swipe("hola")).isEmpty)
        XCTAssertTrue(SwipeDecoder(lexicons: [SwipeLexicon(words: [])]).decode(swipe("hola")).isEmpty)
    }

    // MARK: The keyboard's side

    func testEveryLetterKey_atEveryWidthAndKeySize_isWhereTheWordPathsExpectIt() throws {
        for width: CGFloat in [320, 393, 402, 440, 452, 466, 655, 669, 801, 951] {
            for size in KeySize.allCases {
                for compact in [false, true] {
                    let metrics = KeyboardMetrics.forSize(size, width: width, compactHeight: compact)
                    let layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)
                    let frame = try XCTUnwrap(SwipeFrame(layout: layout))
                    for key in layout.keys where key.isCharacter {
                        guard case .character(let text) = key.kind, let letter = text.first,
                              let code = keys.code(for: letter) else { continue }
                        let point = frame.keyPoint(CGPoint(x: key.frame.midX, y: key.frame.midY))
                        let wanted = keys.centres[Int(code)]
                        XCTAssertEqual(point.x, wanted.x, accuracy: 0.02, "\(letter) at \(width)")
                        XCTAssertEqual(point.y, wanted.y, accuracy: 0.02, "\(letter) at \(width)")
                    }
                }
            }
        }
        let numbers = KeyboardLayout(page: .numbers, metrics: .forSize(.two, width: 440, compactHeight: false), showsGlobe: false)
        XCTAssertNil(SwipeFrame(layout: numbers), "only the letters are swiped")
    }

    func testAFingerBecomesASwipe_onlyOnceItHasLeftItsKey() {
        var tap = SwipeTrack(start: KeyPoint(x: 4, y: 0))
        for step in 0..<40 {
            let angle = Float(step) * 0.7
            XCTAssertFalse(tap.add(KeyPoint(x: 4 + 0.35 * cosf(angle), y: 0.35 * sinf(angle))), "a wobble isn't a swipe")
        }
        XCTAssertFalse(tap.isSwipe)

        var across = SwipeTrack(start: KeyPoint(x: 4, y: 0))
        var became = 0
        for step in 1...30 where across.add(KeyPoint(x: 4 + Float(step) * 0.05, y: 0)) { became += 1 }
        XCTAssertEqual(became, 1, "said once")
        XCTAssertTrue(across.isSwipe)
        XCTAssertGreaterThan(across.points.count, 10)

        // A row down is as far as a key across.
        var down = SwipeTrack(start: KeyPoint(x: 4, y: 0))
        XCTAssertFalse(down.add(KeyPoint(x: 4, y: 0.8 * SwipeKeys.rowPitch)))
        XCTAssertTrue(down.add(KeyPoint(x: 4, y: 0.95 * SwipeKeys.rowPitch)))

        // Out and back still counts: it left its key.
        var back = SwipeTrack(start: KeyPoint(x: 4, y: 0))
        _ = back.add(KeyPoint(x: 5.2, y: 0))
        XCTAssertFalse(back.add(KeyPoint(x: 4, y: 0)))
        XCTAssertTrue(back.isSwipe)

        // Ended (another finger landed): never a swipe after that.
        var ended = SwipeTrack(start: KeyPoint(x: 4, y: 0))
        ended.end()
        XCTAssertFalse(ended.add(KeyPoint(x: 8, y: 0)))
        XCTAssertFalse(ended.isSwipe)
        var midway = SwipeTrack(start: KeyPoint(x: 4, y: 0))
        _ = midway.add(KeyPoint(x: 6, y: 0))
        midway.end()
        XCTAssertFalse(midway.isSwipe)
        XCTAssertTrue(midway.isOver)
    }

    func testAVeryLongSwipe_keepsABoundedNumberOfPoints_andItsEnds() {
        var track = SwipeTrack(start: KeyPoint(x: 0, y: 0))
        for step in 1...20_000 {
            _ = track.add(KeyPoint(x: 4.5 + 4.5 * sinf(Float(step) / 50), y: Float(step % 7) * 0.1))
        }
        XCTAssertLessThanOrEqual(track.points.count, SwipeTrack.mostPoints)
        XCTAssertEqual(track.points.first, KeyPoint(x: 0, y: 0))
        // Odd values are left out.
        let before = track.points.count
        XCTAssertFalse(track.add(KeyPoint(x: .nan, y: 0)))
        XCTAssertEqual(track.points.count, before)
    }

    func testCapitalsFollowTheKeyboard_andAWordKeepsItsOwn() {
        XCTAssertEqual(SwipeText.cased("hola", capital: false, allCapitals: false), "hola")
        XCTAssertEqual(SwipeText.cased("hola", capital: true, allCapitals: false), "Hola")
        XCTAssertEqual(SwipeText.cased("hola", capital: true, allCapitals: true), "HOLA")
        XCTAssertEqual(SwipeText.cased("él", capital: true, allCapitals: false), "Él")
        XCTAssertEqual(SwipeText.cased("Monday", capital: false, allCapitals: false), "Monday")
        XCTAssertEqual(SwipeText.cased("iPhone", capital: true, allCapitals: false), "IPhone")
        XCTAssertEqual(SwipeText.cased("", capital: true, allCapitals: false), "")
    }

    func testASpaceGoesBeforeASwipedWord_onlyWhereOneBelongs() {
        for before in ["hola", "Hola,", "ya.", "listo!", "(sí)", "son las 3", "él", "100%"] {
            XCTAssertTrue(SwipeText.needsSpace(before: before), before)
        }
        for before in ["", "hola ", "hola\n", "(", "¿", "¡", "dijo \"", "dijo “", "auto-", "y/", "@", "#", "l'"] {
            XCTAssertFalse(SwipeText.needsSpace(before: before), "after “\(before)”")
        }
        XCTAssertFalse(SwipeText.needsSpace(before: nil))
    }

    func testTheSwipedWord_countsOnlyWhileTheFieldStillShowsIt() {
        let field = UUID()
        var session = ComposingSession()
        session.typed(TypedLetter("h", origin: .unknown))
        session.swipeTyped(SwipedWord(word: "gracias", alternatives: ["gracia"], before: "Muchas ", editCount: 7, field: field))
        XCTAssertTrue(session.letters.isEmpty, "no word is being tapped any more")
        XCTAssertFalse(session.canUndoCorrection)
        XCTAssertEqual(session.swipeShowing(textBefore: "Muchas gracias", editCount: 7, field: field)?.alternatives, ["gracia"])
        XCTAssertNil(session.swipeShowing(textBefore: "Muchas gracias", editCount: 8, field: field), "something was typed since")
        XCTAssertNil(session.swipeShowing(textBefore: "Muchas gracias", editCount: 7, field: UUID()), "another field")
        XCTAssertNil(session.swipeShowing(textBefore: "Muchas gracias", editCount: 7, field: nil))
        XCTAssertNil(session.swipeShowing(textBefore: "Muchas ", editCount: 7, field: field), "the field refused it")
        XCTAssertNil(session.swipeShowing(textBefore: "Otras gracias", editCount: 7, field: field), "the cursor moved")
        XCTAssertNil(session.swipeShowing(textBefore: nil, editCount: 7, field: field), "a field that hides its text")
        session.swipeOver()
        XCTAssertNil(session.swipeShowing(textBefore: "Muchas gracias", editCount: 7, field: field))
        session.swipeTyped(SwipedWord(word: "ya", alternatives: [], before: nil, editCount: 1, field: nil))
        session.clear()
        XCTAssertNil(session.swiped)
        // Only the last 40 characters are compared, as for undoing a correction.
        let long = String(repeating: "palabra ", count: 20)
        let word = SwipedWord(word: "fin", alternatives: [], before: long, editCount: 3, field: field)
        XCTAssertTrue(word.stillShows(textBefore: long + "fin", editCount: 3, field: field))
        XCTAssertTrue(word.stillShows(textBefore: String((long + "fin").suffix(60)), editCount: 3, field: field))
    }

    func testTheCountsLine_saysHowMany_andNothingElse() {
        var counts = SwipeCounts()
        XCTAssertNil(counts.line, "nothing to say when nothing was swiped")
        for wait in [0.02, 0.059, 0.06, 0.149, 0.4] { counts.start(after: wait) }
        counts.typed = 3
        counts.short = 1
        counts.unread = 1
        counts.interrupted = 1
        counts.slowestMilliseconds = 6.25
        counts.byNetwork = 2
        counts.networkNotReady = 1
        counts.networkFailed = 1
        XCTAssertEqual(counts.line, "5 swipes: 3 typed a word (1 of them two keys or shorter), 1 fitted no word, "
            + "1 ended by another finger, 0 deleted right after, 0 swapped from the bar, "
            + "0 left their first letter as typed; 0 changed by the words before; 0 swiped again where one was "
            + "just deleted (0 of them a word the bar had offered), 0 deleted again; "
            + "2 read by the neural reader, 1 by the classic reader while the neural one wasn't ready, 1 when its network "
            + "failed; traced: 0 all, 0 enough, 0 less; 0 of those the words before changed turned down (deleted or swapped), 0 kept to "
            + "the line (the words before wanted a word traced too little); slowest read 6.2 ms; "
            + "began under 60 ms after the finger landed: 2, under 100: 1, under 150: 1, later: 1"
            + "; turned down of typed: Spanish 0 of 0, English 0 of 0, in both 0 of 0; 0 learned words no list has"
            + "; with both thumbs: 0 words, 0 typed, 0 turned down, 0 strokes (0 of them taps)")
    }
}
