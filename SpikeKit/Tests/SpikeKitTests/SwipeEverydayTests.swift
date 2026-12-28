import XCTest
@testable import SpikeKit

/// Beta 50: the language as a leaning, the user's own words, the line beside the network, and the everyday Spanish the
/// word list lacked.
final class SwipeEverydayTests: XCTestCase {
    static let table: NextWordTable? = (try? Data(contentsOf: SwipeWordFileTests.root.appendingPathComponent("Keyboard/next-words.bin"),
                                                  options: .alwaysMapped)).flatMap { NextWordTable(data: $0) }

    func lean(_ text: String?, start: Float = 0) throws -> Float {
        let lexicon = try XCTUnwrap(SwipeWordFileTests.lexicon), table = try XCTUnwrap(Self.table)
        return SwipeLean.lean(before: text, start: start, table: table) { lexicon.languages(of: $0) }
    }

    // MARK: The leaning

    func testWordsBothListsHave_stillSayWhichLanguage() throws {
        // Until beta 50 none of these said anything: "no", "me" and "te" are in both lists.
        for text in ["yo ", "te ", "que ", "no me ", "me voy ", "Ya "] { XCTAssertGreaterThan(try lean(text), SwipeLean.clear, text) }
        for text in ["the ", "you ", "I will ", "can you "] { XCTAssertLessThan(try lean(text), -SwipeLean.clear, text) }
        XCTAssertGreaterThan(try lean("¿ok "), try lean("ok "))
        XCTAssertGreaterThan(try lean("¿"), SwipeLean.clear, "before any word")
        XCTAssertEqual(try lean("don’t "), try lean("don't "))
        XCTAssertLessThan(try lean("don’t "), -SwipeLean.clear)
        // Rare in their English sentences, missing from their Spanish ones, and in both lists: it says nothing.
        XCTAssertEqual(try lean("dime "), 0)
    }

    func testTheNearestWordsCountMost_soALanguageChangeIsFollowed() throws {
        XCTAssertLessThan(try lean("mañana te llamo but I think "), 0)
        XCTAssertGreaterThan(try lean("call me tomorrow porque hoy no puedo "), 0)
    }

    func testNothingWritten_isTheStart_andNoNumberIsTooBig() throws {
        XCTAssertEqual(try lean(nil, start: 1.2), 1.2)
        XCTAssertEqual(try lean("", start: -1.2), -1.2)
        XCTAssertEqual(try lean(nil, start: .nan), 0)
        XCTAssertLessThanOrEqual(try lean(String(repeating: "mañana qué está ", count: 40), start: 99), SwipeLean.most)
    }

    /// A memory told what the keyboard tells it: each change of the field as iOS reports it, and its own deletes.
    struct Phone {
        var memory: SwipeLeanMemory
        var field = UUID()
        var text = ""
        func languages(_ word: String) -> SwipeLanguages? { SwipeWordFileTests.lexicon?.languages(of: word) }
        init(saved: Float = 0) { memory = SwipeLeanMemory(saved: saved); show("") }
        mutating func show(_ now: String, after: String = "") {
            text = now
            memory.saw(now, isEmpty: now.isEmpty && after.isEmpty, field: field, table: SwipeEverydayTests.table, languagesOf: languages)
        }
        mutating func type(_ words: String) { for character in words { show(text + String(character)) } }
        mutating func delete(_ count: Int, told: Bool = true) {
            for _ in 0..<count { memory.deletedOne(); text.removeLast(); if told { show(text) } }
            if !told { show(text) }
        }
        mutating func send() { show("") }
        mutating func write(_ message: String) { type(message); send() }
        /// What a word swiped now would be read with.
        var lean: Float { memory.lean(before: text, table: SwipeEverydayTests.table, languagesOf: languages) }
        mutating func close() -> Float? {
            memory.end(table: SwipeEverydayTests.table, languagesOf: languages)
            return memory.toKeep
        }
    }

    func testANewMessageLeansToTheLastOne_howeverItWasWritten() {
        var phone = Phone()
        XCTAssertEqual(phone.lean, 0)
        phone.write("Are you coming home")
        XCTAssertEqual(phone.lean, -SwipeLean.carried)
        // One word is a message, and its last word counts (review of beta 50: "hola" after an English message said nothing).
        for word in ["hola", "gracias", "bueno", "dale"] {
            var one = phone
            one.write(word)
            XCTAssertGreaterThan(one.lean, SwipeLean.clear, word)
        }
        phone.write("Ya voy para la casa")
        // Begun with a tapped letter or word, message after message.
        for start in ["A ", "Y ", "Ok "] {
            phone.type(start)
            XCTAssertGreaterThan(phone.lean, SwipeLean.clear, start)
            phone.type("vos te espero")
            phone.send()
        }
        // Two English words turn it round.
        phone.type("are you ")
        XCTAssertLessThan(phone.lean, 0)
    }

    func testADeletedWordWasNeverWritten_aSentOneWas() {
        var phone = Phone()
        phone.write("Ya voy para la casa")
        for told in [true, false] {   // iOS tells of each delete, or of several at once
            phone.type("To be ")
            phone.delete(6, told: told)
            XCTAssertEqual(phone.lean, SwipeLean.carried, "a wrong word deleted leaves the language as it was")
        }
        phone.type("Are you coming homee")
        phone.delete(1)
        phone.send()
        XCTAssertEqual(phone.lean, -SwipeLean.carried, "a letter deleted, then sent: it counts")
    }

    func testTheCursorMovedToTheStart_isNoNewMessage_anotherFieldIs() {
        var phone = Phone()
        phone.type("Are you coming home")
        phone.show("", after: "Are you coming home")
        XCTAssertEqual(phone.lean, 0, "still the first message")
        phone.send()
        XCTAssertEqual(phone.lean, -SwipeLean.carried)
        phone.type("Ya voy para la casa")
        phone.field = UUID()
        phone.show("")
        XCTAssertEqual(phone.lean, SwipeLean.carried)
    }

    func testOneNumberIsKept_andOnlyIfSomethingWasWritten() throws {
        var phone = Phone()
        phone.type("Ya voy")
        let kept = try XCTUnwrap(phone.close())
        XCTAssertGreaterThan(kept, 0)
        var next = Phone(saved: kept)
        XCTAssertEqual(next.lean, SwipeLean.carried)
        XCTAssertNil(next.close(), "nothing written: a number another keyboard kept meanwhile stays")
        XCTAssertEqual(Phone(saved: .infinity).lean, 0)
    }

    // MARK: What the readers do with it

    /// A finger straight through the keys of `word`, the points a tenth of a key apart.
    func line(_ word: String, liftedAt lift: KeyPoint? = nil) -> [KeyPoint] {
        let keys = SwipeKeys.qwerty
        var stops = keys.path(for: word)!.map { keys.centres[Int($0)] }
        if let lift { stops[stops.count - 1] = lift }
        var points = [stops[0]]
        for (a, b) in zip(stops, stops.dropFirst()) {
            let count = max(1, Int(hypotf(b.x - a.x, b.y - a.y) / 0.1))
            for step in 1...count {
                let part = Float(step) / Float(count)
                points.append(KeyPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
            }
        }
        return points
    }

    /// What a network that saw exactly the letters of each spelling would say, mixed half and half.
    func emissions(_ spellings: [(String, Float)]) -> [Float] {
        let keys = SwipeKeys.qwerty, width = keys.letters.count + 1, frames = 32
        var chance = [Float](repeating: 1e-4, count: frames * width)
        for (word, share) in spellings {
            let path = keys.path(for: word)!
            for frame in 0..<frames {
                let at = frame * path.count / frames, first = frame == 0 || (frame - 1) * path.count / frames != at
                chance[frame * width + (first ? Int(path[at]) : width - 1)] += share
            }
        }
        for frame in 0..<frames {
            let total = chance[(frame * width)..<((frame + 1) * width)].reduce(0, +)
            for key in 0..<width { chance[frame * width + key] = logf(chance[frame * width + key] / total) }
        }
        return chance
    }

    func testTheLeaningDecidesBetweenLanguages_inBothReaders() {
        let lexicon = SwipeLexicon(words: [SwipeWord("al", frequency: 150, languages: .spanish), SwipeWord("all", frequency: 158, languages: .english)])
        let neural = NeuralSwipeDecoder(sources: [(lexicon, SwipeTrie(lexicon: lexicon))]), classic = SwipeDecoder(lexicons: [lexicon])
        let seen = emissions([("al", 1)])
        for (lean, wanted) in [(Float(3), "al"), (0, "all"), (-3, "all")] {
            XCTAssertEqual(neural.decodeWithOwn(emissions: seen, frames: 32, lean: lean).found.first?.word, wanted)
            XCTAssertEqual(classic.decode(line("al"), lean: lean).first?.word, wanted)
        }
    }

    func testWhereTheFingerLifted_tellsLaFromLas() {
        let lexicon = SwipeLexicon(words: [SwipeWord("la", frequency: 200, languages: .spanish), SwipeWord("las", frequency: 200, languages: .spanish)])
        let decoder = NeuralSwipeDecoder(sources: [(lexicon, SwipeTrie(lexicon: lexicon))])
        // The network alone lets the longer word win even when it's surer of the short one (a letter more counts in its favour).
        let seen = emissions([("la", 0.8), ("las", 0.2)])
        XCTAssertEqual(decoder.decodeWithOwn(emissions: seen, frames: 32).found.first?.word, "las")
        // Lifted on the a; or back past the s, as people do for "las".
        XCTAssertEqual(decoder.decodeWithOwn(emissions: seen, frames: 32, points: line("la")).found.first?.word, "la")
        XCTAssertEqual(decoder.decodeWithOwn(emissions: seen, frames: 32, points: line("las", liftedAt: KeyPoint(x: 1.8, y: 1.75))).found.first?.word, "las")
    }

    func testALineIsNearestItsOwnWord_andNoLineMeasuresNothing() throws {
        let keys = SwipeKeys.qwerty, line = try XCTUnwrap(SwipeLineFit(self.line("comiste")))
        let own = line.measure(keys.path(for: "comiste")!, keys: keys), other = line.measure(keys.path(for: "comité")!, keys: keys)
        XCTAssertLessThan(own.line, 0.01)
        XCTAssertGreaterThan(other.line, own.line)
        XCTAssertNil(SwipeLineFit([]))
        XCTAssertNil(SwipeLineFit([KeyPoint(x: 1, y: 1), KeyPoint(x: 1, y: 1)]))
        XCTAssertNil(SwipeLineFit([KeyPoint(x: 1, y: 1), KeyPoint(x: .nan, y: 1)]))
    }

    // MARK: The user's own words

    func learned(_ words: [(String, Int)]) -> LearnedWords {
        var learned = LearnedWords()
        for (word, times) in words { for _ in 0..<times { learned.learn(word, after: nil, midSentence: true, day: 100) } }
        return learned
    }

    func testAWordWrittenOften_gains_andOneNoListHas_canBeSwiped() {
        let lexicon = SwipeLexicon(words: [SwipeWord("cabal", frequency: 90, languages: .spanish), SwipeWord("canal", frequency: 120, languages: .spanish),
                                           SwipeWord("grosero", frequency: 90, languages: [.spanish, .flagged])])
        let habits = SwipeHabits(learned([("cabal", 40), ("canal", 2), ("grosero", 40), ("jein", 9), ("asaver", 3), ("casa", 1)]), day: 100, lexicon: lexicon)
        XCTAssertEqual(Set(habits.gains.keys), ["cabal"], "often enough, in the list and not flagged")
        XCTAssertLessThanOrEqual(habits.gains["cabal"]!, SwipeHabits.most)
        XCTAssertEqual(habits.words.map(\.text), ["jein"], "written four times or more")
        XCTAssertEqual(habits.words.first?.languages, .own)
        let own = SwipeLexicon.own(["Laura"], habits: habits.words)
        XCTAssertNotNil(own.languages(of: "jein"))
        XCTAssertNotNil(own.languages(of: "Laura"))
        // Read as the likelier word, by either reader.
        let decoder = SwipeDecoder(lexicons: [lexicon]), path = line("canal")
        XCTAssertEqual(decoder.decode(path).first?.word, "canal")
        let between = zip(line("canal"), line("cabal")).map { KeyPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
        XCTAssertEqual(decoder.decode(between).first?.word, "canal")
        XCTAssertEqual(decoder.decode(between, habits: habits.gains).first?.word, "cabal")
        let neural = NeuralSwipeDecoder(sources: [(lexicon, SwipeTrie(lexicon: lexicon))]), unsure = emissions([("canal", 0.5), ("cabal", 0.5)])
        XCTAssertEqual(neural.decodeWithOwn(emissions: unsure, frames: 32, points: between).found.first?.word, "canal")
        XCTAssertEqual(neural.decodeWithOwn(emissions: unsure, frames: 32, points: between, habits: habits.gains).found.first?.word, "cabal")
    }

    func testASlipLeftIn_neverStandsInForTheRightSpelling() {
        let lexicon = SwipeLexicon(words: [SwipeWord("teléfono", frequency: 120, languages: .spanish), SwipeWord("mañana", frequency: 150, languages: .spanish),
                                           SwipeWord("pero", frequency: 180, languages: .spanish)])
        let habits = SwipeHabits(learned([("telefono", 9), ("manana", 9), ("perro", 9)]), day: 100, lexicon: lexicon)
        XCTAssertEqual(habits.words.map(\.text), ["perro"], "other letters on the same keys are another word")
        XCTAssertLessThanOrEqual(habits.words[0].frequency, SwipeLexicon.ownFrequency)
        XCTAssertTrue(lexicon.hasSpelling(of: "Telefono") && !lexicon.hasSpelling(of: "perro") && !lexicon.hasSpelling(of: "x"))
    }

    func testWhatWasForgotten_orNeverWritten_countsNothing() {
        let lexicon = SwipeLexicon(words: [SwipeWord("cabal", frequency: 90, languages: .spanish)])
        var words = learned([("cabal", 40), ("jein", 9)])
        words.forget("cabal")
        words.forget("jein")
        let habits = SwipeHabits(words, day: 100, lexicon: lexicon)
        XCTAssertTrue(habits.gains.isEmpty && habits.words.isEmpty)
        XCTAssertTrue(SwipeHabits(LearnedWords(), day: 100, lexicon: lexicon).gains.isEmpty)
    }

    func testTheScaleGoesBothWays() {
        for frequency: UInt8 in [30, 100, 150, 215] { XCTAssertEqual(WordScale.frequency(WordScale.share(frequency)), frequency) }
        XCTAssertEqual(WordScale.frequency(0), 0)
        XCTAssertEqual(WordScale.frequency(1), 245)
    }

    // MARK: The counts

    func testTheCountsGoByLanguage() {
        var counts = SwipeCounts()
        counts.start(after: 0.1)
        for languages: SwipeLanguages in [.spanish, .spanish, .english, [.english, .spanish], .own] { counts.typed(languages) }
        counts.turnedDown(.spanish)
        counts.turnedDown(.own)
        XCTAssertTrue(counts.line!.contains("turned down of typed: Spanish 1 of 2, English 0 of 1, in both 1 of 2; 0 learned words no list has;"), counts.line!)
    }

    // MARK: The word file

    func number(_ word: String) -> Int { SwipeWordFileTests.byText[word].map { Int($0.frequency) } ?? -1 }
    func isSpanish(_ word: String) -> Bool { SwipeWordFileTests.byText[word]?.languages.contains(.spanish) == true }

    func testEverydaySpanishIsThere() {
        let missing = """
            vi dime eh pa dile dilo diles hazlo hazme quédate avísame ayúdame cuéntame imagínate perdóname créeme comiste saliste terminaste hablaste
            olvidaste desayunaste dormiste entendiste pediste pagaste trajiste preguntaste contestaste cenaste amaneciste descansaste
            cenamos desayuné almorzamos tele casita hermanito buenísimo profe mami okey ajá decime contame avisame comprame dejalo
            """.split(whereSeparator: \.isWhitespace).map(String.init).filter { !isSpanish($0) }
        XCTAssertEqual(missing, [], "not there, or as English only")
    }

    func testWhatPeopleSay_isAsCommonAsItIs() {
        XCTAssertGreaterThan(number("yo"), 165, "128 in the Android list, under 87 English words that look like it")
        for word in ["tu", "te", "mi", "si", "ya", "voy", "qué", "estoy"] { XCTAssertGreaterThan(number(word), 145, word) }
    }

    func testEnglishStayedAsItWas() throws {
        for (word, was) in [("to", 215), ("the", 222), ("you", 171), ("this", 200), ("from", 191), ("with", 195), ("that", 192), ("like", 160),
                            ("love", 160), ("play", 156), ("over", 171), ("home", 160), ("work", 164), ("just", 156), ("tomorrow", 150)] { XCTAssertEqual(number(word), was, word); XCTAssertFalse(isSpanish(word), word) }
        for word in try String(contentsOf: SwipeWordFileTests.root.appendingPathComponent("SpikeKit/Tests/Data/spoken-english.txt"), encoding: .utf8).split(separator: "\n").filter({ !$0.hasPrefix("#") })
            .compactMap({ $0.split(separator: " ").first.map(String.init) }) { XCTAssertGreaterThanOrEqual(number(word), 150, word) }
    }

    /// Said more than it's written, so its number would have gone up with the others'.
    func testCrudeWordsDidntGetEasier() throws {
        let flagged = try XCTUnwrap(SwipeWordFileTests.lexicon).allWords.filter { $0.languages == [.spanish, .flagged] }
        XCTAssertGreaterThan(flagged.count, 100)
        // In beta 49's list: none over 128, 7743 together.
        XCTAssertLessThanOrEqual(flagged.map { Int($0.frequency) }.max()!, 128)
        XCTAssertLessThanOrEqual(flagged.reduce(0) { $0 + Int($1.frequency) }, 7743)
    }

    func testNothingCrudeOrMisspelt_wasAdded() {
        for word in ["pendejada", "chingando", "pelotudo", "culito", "meados", "ademas", "tambien", "familiá", "luná", "iii", "https"] {
            XCTAssertEqual(number(word), -1, word)
        }
    }
}
