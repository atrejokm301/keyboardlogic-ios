import XCTest
@testable import SpikeKit

/// Build 20: the bars beside "Listening".
final class ListeningBarsTests: XCTestCase {
    func testInSilenceTheyRestInTheirOwnShape() {
        let heights = ListeningBars().heights(rest: 8, tallest: 22)
        XCTAssertEqual(heights, ListeningBars.shape.map { $0 * 8 })
        XCTAssertEqual(heights.count, 7)
        XCTAssertEqual(heights[3], heights.max(), "tallest in the middle")
    }

    func testANewLevelGoesToTheMiddleAndRipplesOut() {
        var bars = ListeningBars()
        bars.add(1)
        var heights = bars.heights(rest: 8, tallest: 22)
        XCTAssertEqual(heights[3], 22, "the middle bar takes the new level")
        XCTAssertEqual(heights[2], 0.8 * 8, "its neighbours haven't heard it yet")
        bars.add(0)
        heights = bars.heights(rest: 8, tallest: 22)
        XCTAssertEqual(heights[3], 8, "silence again in the middle")
        XCTAssertEqual(heights[2], 0.8 * 22, "the loud level moved one step out…")
        XCTAssertEqual(heights[4], 0.8 * 22, "…on both sides")
        bars.add(0)
        bars.add(0)
        heights = bars.heights(rest: 8, tallest: 22)
        XCTAssertEqual(heights[0], 0.3 * 22, accuracy: 1e-9, "…until it reaches the ends")
        XCTAssertEqual(heights[6], 0.3 * 22, accuracy: 1e-9)
        bars.add(0)
        XCTAssertEqual(bars.heights(rest: 8, tallest: 22), ListeningBars.shape.map { $0 * 8 }, "and then it's gone")
    }

    func testAlwaysSymmetricAndWithinBounds() {
        var bars = ListeningBars()
        for level in [0.2, 0.9, -3, 7, .nan, .infinity, 0.5, 0.1, 1] {
            bars.add(level)
            let heights = bars.heights(rest: 8, tallest: 22)
            for index in 0..<3 { XCTAssertEqual(heights[index], heights[6 - index]) }
            for (index, height) in heights.enumerated() {
                XCTAssertTrue(height.isFinite)
                XCTAssertGreaterThanOrEqual(height, ListeningBars.shape[index] * 8 - 1e-9)
                XCTAssertLessThanOrEqual(height, ListeningBars.shape[index] * 22 + 1e-9)
            }
        }
        XCTAssertEqual(bars.recent.count, 4, "only the last few levels, nothing else")
    }

    func testOddLevels() {
        var bars = ListeningBars()
        bars.add(.infinity)
        XCTAssertEqual(bars.recent[0], 1, "as loud as it gets")
        bars.add(.nan)
        XCTAssertEqual(bars.recent[0], 0)
        bars.add(-.infinity)
        XCTAssertEqual(bars.recent[0], 0)
    }

    func testTheEndsFade() {
        XCTAssertEqual(ListeningBars.alphas.count, ListeningBars.count)
        XCTAssertEqual(ListeningBars.alphas[3], 1)
        XCTAssertLessThan(ListeningBars.alphas[0], ListeningBars.alphas[1])
        XCTAssertEqual(ListeningBars.alphas, ListeningBars.alphas.reversed())
    }
}
