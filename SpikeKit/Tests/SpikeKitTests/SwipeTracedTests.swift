import XCTest
@testable import SpikeKit

/// Beta 35: the words before pick only a word that was swiped through.
final class SwipeTracedTests: XCTestCase {
    private let keys = SwipeKeys.qwerty

    /// A line through each key's middle of `word`, `step` keys between points, pushed by `offset` keys at one letter.
    private func line(_ word: String, step: Float = 0.1, miss letter: Int? = nil, by offset: KeyPoint = KeyPoint(x: 0, y: 0)) -> [KeyPoint] {
        let stops = keys.path(for: word)!.enumerated().map { index, code -> KeyPoint in
            let centre = keys.centres[Int(code)]
            return index == letter ? KeyPoint(x: centre.x + offset.x, y: centre.y + offset.y) : centre
        }
        var points = [stops[0]]
        for (a, b) in zip(stops, stops.dropFirst()) {
            let count = max(1, Int(hypotf(b.x - a.x, b.y - a.y) / step))
            for piece in 1...count {
                let part = Float(piece) / Float(count)
                points.append(KeyPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
            }
        }
        return points
    }

    private func share(_ points: [KeyPoint], _ word: String) -> SwipeTraced.Share {
        SwipeTraced.share(points, path: keys.path(for: word)!, keys: keys, radius: SwipeTracedSettings().radius)
    }

    func test_aCleanLine_tracesEveryLetter() {
        for word in ["hola", "perro", "mañana", "the", "chivo", "bendiciones"] {
            let traced = share(line(word), word)
            XCTAssertEqual(traced.traced, traced.letters, word)
            XCTAssertTrue(traced.first)
        }
    }

    func test_aLetterSkippedByARow_isNotTraced() {
        // "hola" swiped with the o pulled two rows down (onto the bottom row): the line never comes near o, so 3 of 4.
        // (A key next to the line counts: about a key across, most of a row up or down.)
        let points = line("hola", miss: 1, by: KeyPoint(x: 0, y: 2 * SwipeKeys.rowPitch))
        let traced = share(points, "hola")
        XCTAssertEqual(traced.traced, 3)
        XCTAssertFalse(traced.passes(0.85))
        XCTAssertTrue(traced.passes(0.75))
    }

    func test_theFirstLetter_mustBeWhereTheFingerLanded() {
        // "ola" traced inside "hola": h is where it landed, o-l-a all passed, but for "ola" the first letter is o.
        let points = line("hola")
        XCTAssertTrue(share(points, "hola").first)
        XCTAssertFalse(share(points, "ola").first)
        XCTAssertFalse(share(points, "ola").passes(0.80))
    }

    func test_shares_roundAsTheSettingSaysThem() {
        // 17 of 20 is 85%; short words need every letter at 85% (5 of 6 is 83%).
        XCTAssertTrue(SwipeTraced.Share(traced: 17, letters: 20, first: true).passes(0.85))
        XCTAssertFalse(SwipeTraced.Share(traced: 5, letters: 6, first: true).passes(0.85))
        XCTAssertTrue(SwipeTraced.Share(traced: 6, letters: 7, first: true).passes(0.85))
        XCTAssertFalse(SwipeTraced.Share(traced: 6, letters: 7, first: true).passes(0.90))
        XCTAssertTrue(SwipeTraced.Share(traced: 4, letters: 5, first: true).passes(0.80))
        XCTAssertFalse(SwipeTraced.Share(traced: 7, letters: 7, first: false).passes(0.80))
        XCTAssertFalse(SwipeTraced.Share(traced: 7, letters: 7, first: true, last: false).passes(0.80))
    }

    func test_theLastLetter_mustBeWhereTheFingerLifted() {
        // "but" lies along a swipe of "beautiful" (b, u, t all passed), but the finger lifted on l. (A word that ends on the
        // same key the longer one ends on still passes: "the" in "there", "toda" in "todavia".)
        let points = line("beautiful")
        XCTAssertTrue(share(points, "beautiful").passes(0.85))
        XCTAssertEqual(share(points, "but").traced, 3)
        XCTAssertFalse(share(points, "but").last)
        XCTAssertFalse(share(points, "but").passes(0.80))
    }

    private func candidate(_ word: String, _ cost: Float) -> SwipeCandidate {
        SwipeCandidate(word: word, frequency: 100, languages: .spanish, cost: cost, fit: 0, path: 0)
    }

    func test_theWordsBefore_bringOutOnlyATracedWord() {
        let points = line("pero")
        // The words before put "perro" first: it's on the very same line, so it's traced and may come out.
        let pero = candidate("pero", 2)
        var chosen = SwipeTraced.choose([candidate("perro", 1), pero], own: pero, points: points, keys: keys,
                                        settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.first?.word, "perro")
        XCTAssertFalse(chosen.moved)
        // "puerto" lies on the very same top-row line (p…u…e, r…t…o), so it's traced as much as "pero" is.
        XCTAssertEqual(share(points, "puerto").traced, 6)
        // They put "palo" first, which leaves the row (a, l): it wasn't swiped through, so the line's own word stays.
        chosen = SwipeTraced.choose([candidate("palo", 1), pero], own: pero, points: points, keys: keys,
                                    settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.map(\.word), ["pero", "palo"])
        XCTAssertTrue(chosen.moved)
        XCTAssertTrue(chosen.keptToLine)
        // With nothing from the words before, the reader's order stands, whatever was traced.
        chosen = SwipeTraced.choose([candidate("palo", 1), candidate("pero", 2)], own: nil, points: points, keys: keys,
                                    settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.first?.word, "palo")
        XCTAssertFalse(chosen.moved)
        XCTAssertTrue(SwipeTraced.choose([], own: pero, points: points, keys: keys, settings: SwipeTracedSettings()).found.isEmpty)
    }

    /// The review of beta 35: what the rule must still let through, and what it must not.
    func test_review_twinsOwnMissingAndDeletedWords() {
        // A sloppy "pero" (its o pulled off): "perro" is on the very same keys, so the words before ("mi") still decide.
        let sloppy = line("pero", miss: 3, by: KeyPoint(x: 0, y: 2 * SwipeKeys.rowPitch))
        XCTAssertFalse(share(sloppy, "perro").passes(0.85))
        let pero = candidate("pero", 2)
        var chosen = SwipeTraced.choose([candidate("perro", 1), pero], own: pero, points: sloppy, keys: keys,
                                        settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.first?.word, "perro")
        // The words before pushed the line's own word out of the list: it comes back first when nothing
        // else may.
        let clean = line("pero")
        chosen = SwipeTraced.choose([candidate("palo", 1), candidate("pala", 2), candidate("pelo", 3)], own: pero, points: clean,
                                    keys: keys, settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.first?.word, "pero")
        XCTAssertTrue(chosen.keptToLine)
        XCTAssertEqual(chosen.found.count, 4)
        // A word just deleted here doesn't come back by the rule, traced or not: "puerto" lies on pero's line.
        chosen = SwipeTraced.choose([candidate("palo", 1), candidate("puerto", 2), pero], own: pero, demoted: ["puerto"],
                                    points: clean, keys: keys, settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.first?.word, "pero")
        // Capitals and accents: "Pero" is the line's own word whatever its case.
        chosen = SwipeTraced.choose([candidate("palo", 1), candidate("Pero", 2)], own: candidate("pero", 2), points: clean, keys: keys,
                                    settings: SwipeTracedSettings())
        XCTAssertEqual(chosen.found.first?.word, "Pero")
    }

    func test_theSavedSetting() {
        XCTAssertEqual(SwipeEffort.load(nil), .balanced)
        XCTAssertEqual(SwipeEffort.load("exact").minimum, 0.90)
        XCTAssertEqual(SwipeEffort.load("smart").minimum, 0.80)
        XCTAssertEqual(SwipeEffort.load("nonsense"), .balanced)
        XCTAssertEqual(SwipeEffort.allCases.map(\.title), ["Exact 90%", "Balanced 85%", "Smart 80%"])
        XCTAssertTrue(SettingsStore.keys.contains(SwipeEffort.key))
    }
}
