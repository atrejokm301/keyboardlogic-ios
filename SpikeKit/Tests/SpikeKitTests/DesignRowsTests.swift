import XCTest
@testable import SpikeKit

/// Beta 42: how a set of pills wraps (`Design.rows`), in the app and in the keyboard's settings.
final class DesignRowsTests: XCTestCase {
    private func counts(_ widths: [CGFloat], within room: CGFloat, spacing: CGFloat = 8) -> [Int] {
        Design.rows(widths: widths, spacing: spacing, within: room).map(\.count)
    }

    func test_everythingFits_oneRow() {
        XCTAssertEqual(counts([44, 60, 72], within: 192), [3], "44 + 60 + 72 and two gaps of 8 is exactly 192")
        XCTAssertEqual(counts([44, 60, 72], within: 191).count, 2, "one point less needs a second row")
    }

    func test_nothingToLayOut() {
        XCTAssertEqual(counts([], within: 300), [])
        XCTAssertEqual(counts([80], within: 300), [1])
    }

    /// The six engines: ElevenLabs+, ElevenLabs, Gemini, Transcribe Live, Parakeet, Kirinki. At 422 (the folded Duo) each row
    /// is as full as it can be; at 470 filling the first would leave 4 and 2.
    func test_sixEngines_readThreeAndThree() {
        XCTAssertEqual(counts([118, 110, 78, 136, 94, 75], within: 422), [3, 3])
        XCTAssertEqual(counts([118, 110, 78, 136, 94, 75], within: 470), [3, 3])
    }

    /// Filling each row first would leave Crisp alone under five others.
    func test_theLastPillIsNeverLeftAlone_whenItCanHaveCompany() {
        XCTAssertEqual(counts([44, 44, 64, 83, 44, 66], within: 340), [3, 3])
    }

    /// Even rows never cost an extra row, and the order never changes.
    func test_fewestRowsFirst_inOrder() {
        for widths in [[60, 60, 60, 60, 60], [200, 40, 40, 200], [40, 200, 200, 40], [90, 30, 30, 90, 30]] as [[CGFloat]] {
            for room in stride(from: CGFloat(200), through: 420, by: 20) {
                let rows = Design.rows(widths: widths, spacing: 8, within: room)
                XCTAssertEqual(rows.flatMap(Array.init), Array(widths.indices), "every pill once, in order (\(widths) in \(room))")
                var greedy = 1, x: CGFloat = 0
                for width in widths {
                    if x > 0, x + 8 + width > room { greedy += 1; x = width } else { x += (x > 0 ? 8 : 0) + width }
                }
                XCTAssertEqual(rows.count, greedy, "as few rows as filling each one up (\(widths) in \(room))")
                for row in rows where row.count > 1 {
                    XCTAssertLessThanOrEqual(widths[row].reduce(0, +) + 8 * CGFloat(row.count - 1), room, "\(row) of \(widths) in \(room)")
                }
            }
        }
    }

    /// Large text: a pill wider than the room still gets a row, and the others keep theirs.
    func test_aPillWiderThanTheRoom_getsARowOfItsOwn() {
        XCTAssertEqual(counts([500, 60, 60], within: 300), [1, 2])
        XCTAssertEqual(counts([60, 500, 60], within: 300), [1, 1, 1])
        XCTAssertEqual(counts([500, 500], within: 300), [1, 1])
        XCTAssertEqual(counts([500], within: 0), [1], "before the first layout the room is 0")
    }

    /// The keyboard's engine lines stay one line long on the folded Duo (about 62 letters of footnote text).
    func test_engineLines_fitOneLine() {
        for engine in DictationChoice.allCases {
            for keySaved in [true, false] {
                for ready in [true, false] {
                    let line = engine.line(keySaved: keySaved, ready: ready)
                    XCTAssertLessThanOrEqual(line.count, 64, line)
                    XCTAssertTrue(line.hasSuffix("."), line)
                }
            }
        }
        XCTAssertNotEqual(DictationChoice.gemini.line(keySaved: true), DictationChoice.gemini.line(keySaved: false))
    }
}
