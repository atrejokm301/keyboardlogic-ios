import XCTest
@testable import SpikeKit

/// Beta 56: one word swiped with both thumbs. The strokes' outputs are made up here (a row per moment, sure of its key): how
/// well the network reads real strokes isn't tested here.
final class TwoThumbSwipeTests: XCTestCase {
    private let keys = SwipeKeys.qwerty

    private func decoder(_ words: [String]) -> NeuralSwipeDecoder {
        let lexicon = SwipeLexicon(words: words.map { SwipeWord($0, frequency: 120, languages: .english) })
        return NeuralSwipeDecoder(sources: [(lexicon, SwipeTrie(lexicon: lexicon))])
    }

    /// A finger that is on each letter from its time until the next one's.
    private func stroke(_ letters: String, at times: [Double], lifted: Double) -> ThumbStroke {
        let frames = 32, width = keys.letters.count + 1
        let codes = letters.map { Int(keys.code(for: $0)!) }
        var track: [TimedKeyPoint] = []
        for (index, code) in codes.enumerated() {
            let end = index + 1 < times.count ? times[index + 1] : lifted
            for step in 0..<10 { track.append(TimedKeyPoint(keys.centres[code], time: times[index] + (end - times[index]) * Double(step) / 10)) }
        }
        var emissions = [Float](repeating: -12, count: frames * width)
        var said = Set<Int>()
        for frame in 0..<frames {
            let time = track[0].time + (track.last!.time - track[0].time) * (Double(frame) + 0.5) / Double(frames)
            let index = times.lastIndex { $0 <= time } ?? 0
            let column = said.insert(index).inserted ? codes[index] : width - 1
            emissions[frame * width + column] = -0.01
        }
        return ThumbStroke(emissions: emissions, frames: frames, track: track, lifted: lifted)!
    }

    private func first(_ words: [String], _ strokes: [ThumbStroke]) -> String? {
        decoder(words).decodeWithOwn(strokes: strokes).found.first?.word
    }

    func testTwoStrokesSpellOneWord() {
        let words = ["life", "file", "lie", "fe", "li"]
        XCTAssertEqual(first(words, [stroke("li", at: [0, 0.2], lifted: 0.3), stroke("fe", at: [0.35, 0.5], lifted: 0.6)]), "life")
        // The same strokes the other way round in time are the other word.
        XCTAssertEqual(first(["life", "feli"], [stroke("li", at: [0.4, 0.6], lifted: 0.7), stroke("fe", at: [0, 0.2], lifted: 0.3)]), "feli")
    }

    func testAThumbMayLandEarlyAndWait() {
        // The left thumb is on f from the start, long before its turn, and stays until then.
        XCTAssertEqual(first(["life", "file"], [stroke("li", at: [0.05, 0.3], lifted: 0.4), stroke("fe", at: [0, 0.5], lifted: 0.6)]), "life")
    }

    func testLettersComeFromTheThumbsInTurn() {
        XCTAssertEqual(first(["work", "wrok", "wok"], [stroke("wr", at: [0, 0.4], lifted: 0.5), stroke("ok", at: [0.2, 0.6], lifted: 0.7)]), "work")
    }

    func testATapIsALetter() {
        let t = ThumbStroke(tapAt: keys.centres[Int(keys.code(for: "t")!)], from: 0, until: 0.08, keys: keys)
        XCTAssertEqual(first(["the", "he", "rhe"], [t, stroke("he", at: [0.05, 0.3], lifted: 0.4)]), "the")
    }

    func testAThumbStillOnItsLetterGivesItAgain() {
        XCTAssertEqual(first(["ana", "an"], [stroke("a", at: [0], lifted: 0.6),
                                            ThumbStroke(tapAt: keys.centres[Int(keys.code(for: "n")!)], from: 0.2, until: 0.3, keys: keys)]), "an")
        // …when the list has nothing shorter, at least.
        XCTAssertEqual(first(["ana"], [stroke("a", at: [0], lifted: 0.6),
                                      ThumbStroke(tapAt: keys.centres[Int(keys.code(for: "n")!)], from: 0.2, until: 0.3, keys: keys)]), "ana")
    }

    func testAShortSlideIsLettersNotATap() {
        func centre(_ letter: Character) -> KeyPoint { keys.centres[Int(keys.code(for: letter)!)] }
        // d to e to s is under a key from where it landed, but no tap; a finger that only rolls is one.
        XCTAssertFalse(ThumbStroke.isTap([centre("d"), centre("e"), centre("s")]))
        XCTAssertFalse(ThumbStroke.isTap([centre("a"), KeyPoint(x: centre("a").x + 0.7, y: centre("a").y)]))
        XCTAssertTrue(ThumbStroke.isTap([centre("d"), KeyPoint(x: centre("d").x + 0.2, y: centre("d").y + 0.2)]))
        XCTAssertTrue(ThumbStroke.isTap([]))
    }

    func testWhereAThumbLiftsSaysWhichWord() {
        // The network heard only "e" at the end; the finger lifted on s.
        let p = ThumbStroke(tapAt: keys.centres[Int(keys.code(for: "p")!)], from: 0, until: 0.1, keys: keys)
        let onS = stroke("es", at: [0.2, 0.4], lifted: 0.5), onE = stroke("e", at: [0.2], lifted: 0.5)
        XCTAssertEqual(first(["pe", "pes"], [p, onS]), "pes")
        XCTAssertEqual(first(["pe", "pes"], [p, onE]), "pe")
    }

    func testNothingOrBrokenStrokesGiveNoWord() {
        XCTAssertNil(first(["life"], []))
        XCTAssertNil(ThumbStroke(emissions: [0, 0, 0], frames: 2, track: [TimedKeyPoint(KeyPoint(x: 0, y: 0), time: 0)]))
        XCTAssertNil(ThumbStroke(emissions: [0, 0], frames: 2, track: [TimedKeyPoint(KeyPoint(x: 0, y: 0), time: -1)]))
    }

    func testTracedShareCountsEitherThumb() {
        func line(_ letters: String) -> [KeyPoint] { letters.map { keys.centres[Int(keys.code(for: $0)!)] } }
        let life = keys.path(for: "life")!
        let both = SwipeTraced.share(strokes: [line("li"), line("fe")], path: life, keys: keys, radius: 1.5, liftRadius: 2.4)
        XCTAssertTrue(both.passes(0.9))
        let one = SwipeTraced.share(strokes: [line("li")], path: life, keys: keys, radius: 1.5, liftRadius: 2.4)
        XCTAssertFalse(one.passes(0.85))
    }

    func testLettersOfBothFingersAreTakenBackTogetherOrNotAtAll() {
        let field = UUID()
        let w = TypedOnTouch(text: "w", before: "I ", edits: [.insert("w")], editCount: 5, field: field)
        let o = TypedOnTouch(text: "o", before: "I w", edits: [.insert("o")], editCount: 6, field: field)
        var session = ComposingSession()
        XCTAssertEqual(session.takeBack([w, o], editCount: 6, field: field, textBefore: "I wo"), [.deleteBackward(2)])
        XCTAssertEqual(session.takeBack([w, o], editCount: 7, field: field, textBefore: "I wo"), [])   // something was typed since
        XCTAssertEqual(session.takeBack([w, o], editCount: 6, field: field, textBefore: "I w"), [])    // the field shows something else
        let late = TypedOnTouch(text: "o", before: "I wx", edits: [.insert("o")], editCount: 7, field: field)
        XCTAssertEqual(session.takeBack([w, late], editCount: 7, field: field, textBefore: "I wxo"), [])   // another edit between them
        XCTAssertEqual(session.takeBack([TypedOnTouch](), editCount: 6, field: field, textBefore: "I wo"), [])
    }
}
