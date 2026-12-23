import CoreGraphics
import XCTest
@testable import SpikeKit

/// Build 19: the swipe line's shape. Drawing only; the decoder never sees these points.
final class SwipeTrailShapeTests: XCTestCase {
    private func length(_ line: [CGPoint]) -> CGFloat {
        zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    private func close(_ a: CGPoint, _ b: CGPoint, _ within: CGFloat = 1e-6) -> Bool {
        hypot(a.x - b.x, a.y - b.y) <= within
    }

    func testTheSmoothLineStartsAtTheFirstPointAndEndsUnderTheFinger() {
        let raw = [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 10), CGPoint(x: 60, y: 50), CGPoint(x: 120, y: 55)]
        let line = SwipeTrailGeometry.smoothed(raw)
        XCTAssertTrue(close(line.first!, raw.first!))
        XCTAssertTrue(close(line.last!, raw.last!), "the head must stay under the finger")
        XCTAssertGreaterThan(line.count, 40, "a dense line, a point every 3 pt or so")
        for (a, b) in zip(line, line.dropFirst()) {
            XCTAssertLessThanOrEqual(hypot(b.x - a.x, b.y - a.y), 3.01, "no long straight pieces")
        }
    }

    func testACornerIsRoundedWithoutOvershooting() {
        // Right, then straight down: the old line had a sharp corner at (100, 0).
        let raw = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]
        let line = SwipeTrailGeometry.smoothed(raw)
        let nearest = line.map { hypot($0.x - 100, $0.y) }.min()!
        XCTAssertGreaterThan(nearest, 5, "the corner is cut into a curve (6.8 pt with a 12-pt bell)")
        for point in line {
            XCTAssertTrue((-1e-9...100 + 1e-9).contains(point.x) && (-1e-9...100 + 1e-9).contains(point.y),
                          "never outside the points' own box: \(point)")
        }
    }

    func testAStraightSwipeStaysStraight() {
        let raw = (0...6).map { CGPoint(x: CGFloat($0) * 17, y: 30) }
        XCTAssertTrue(SwipeTrailGeometry.smoothed(raw).allSatisfy { abs($0.y - 30) < 1e-9 })
    }

    func testTheSamePathGivesTheSameCurveAtAnyTouchRate() {
        // A curve sampled sparsely (a fast finger) and densely (a slow one): the same line.
        func arc(_ count: Int) -> [CGPoint] {
            (0...count).map { let a = CGFloat($0) / CGFloat(count) * .pi; return CGPoint(x: 100 - 60 * cos(a), y: 80 - 60 * sin(a)) }
        }
        let sparse = SwipeTrailGeometry.smoothed(arc(12)), dense = SwipeTrailGeometry.smoothed(arc(120))
        XCTAssertTrue(close(sparse.last!, dense.last!))
        for point in sparse {
            let nearest = dense.map { hypot($0.x - point.x, $0.y - point.y) }.min()!
            XCTAssertLessThan(nearest, 2.5, "the sparse curve lies on the dense one: \(point)")
        }
    }

    func testTwoPointsOrFewerAreLeftAsTheyAre() {
        let two = [CGPoint(x: 1, y: 2), CGPoint(x: 30, y: 4)]
        XCTAssertEqual(SwipeTrailGeometry.smoothed(two), two)
        XCTAssertEqual(SwipeTrailGeometry.smoothed([]), [])
    }

    func testTheLastStretchIsCutToItsLengthExactly() {
        let line = (0...100).map { CGPoint(x: CGFloat($0) * 3, y: 0) }   // 300 pt
        let stretch = SwipeTrailGeometry.lastStretch(line, length: 220)
        XCTAssertEqual(length(stretch), 220, accuracy: 1e-6)
        XCTAssertTrue(close(stretch.first!, CGPoint(x: 80, y: 0)), "the tail lands between points: \(stretch.first!)")
        XCTAssertEqual(stretch.last, line.last)
        // Shorter than that: all of it.
        let short = Array(line.prefix(10))
        XCTAssertEqual(SwipeTrailGeometry.lastStretch(short, length: 220), short)
    }

    func testThePiecesCoverTheWholeLineFromTheFingerBack() {
        let raw = [CGPoint(x: 0, y: 0), CGPoint(x: 80, y: 20), CGPoint(x: 90, y: 120), CGPoint(x: 200, y: 140)]
        let line = SwipeTrailGeometry.lastStretch(SwipeTrailGeometry.smoothed(raw), length: 220)
        let pieces = SwipeTrailGeometry.pieces(line, pieceLength: 14)
        XCTAssertEqual(pieces.reduce(0) { $0 + length($1.points) }, length(line), accuracy: 1e-6)
        XCTAssertTrue(close(pieces[0].points.last!, line.last!), "the first piece is the finger's")
        XCTAssertTrue(close(pieces.last!.points.first!, line.first!), "the last one ends at the tail")
        for (nearer, farther) in zip(pieces, pieces.dropFirst()) {
            XCTAssertTrue(close(nearer.points.first!, farther.points.last!), "neighbours meet")
            XCTAssertLessThan(nearer.fromHead, farther.fromHead)
        }
        for piece in pieces { XCTAssertLessThanOrEqual(length(piece.points), 14 + 1e-6) }
        XCTAssertEqual(pieces.count, Int((length(line) / 14).rounded(.up)))
    }

    func testAPieceAcrossOneLongStepIsCutInsideIt() {
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0)]
        let pieces = SwipeTrailGeometry.pieces(line, pieceLength: 20)
        XCTAssertEqual(pieces.map { length($0.points) }, [20, 20, 10].map { CGFloat($0) })
        XCTAssertEqual(pieces.map(\.fromHead), [10, 30, 45].map { CGFloat($0) })
    }

    func testOverlappingPiecesRunOnOverTheirTailSideNeighbour() {
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0)]
        let pieces = SwipeTrailGeometry.pieces(line, pieceLength: 20, overlap: 1)
        // From the finger (x = 50) back: 50→29, 30→9, 10→0 (the last can't run past the tail).
        XCTAssertEqual(pieces.map { ($0.points.first!.x * 1e6).rounded() / 1e6 }, [29, 9, 0].map { CGFloat($0) })
        XCTAssertEqual(pieces.map { $0.points.last!.x }, [50, 30, 10].map { CGFloat($0) })
        XCTAssertEqual(pieces.map(\.fromHead), [10, 30, 45].map { CGFloat($0) }, "widths still go by the piece itself")
    }

    func testTaperedThinsTowardTheTailAndEvenNever() {
        let full: CGFloat = 14, total: CGFloat = 220
        func width(_ d: CGFloat, _ shape: SwipeTrailShape) -> CGFloat {
            SwipeTrailGeometry.width(fromHead: d, full: full, length: total, shape: shape)
        }
        for d in stride(from: CGFloat(0), through: total, by: 10) { XCTAssertEqual(width(d, .even), full) }
        XCTAssertEqual(width(0, .tapered), full, "the full width at the finger")
        XCTAssertEqual(width(total * 0.35, .tapered), full)
        XCTAssertEqual(width(total, .tapered), full / 6, accuracy: 1e-9)
        var last = full
        for d in stride(from: total * 0.35, through: total, by: 5) {
            XCTAssertLessThanOrEqual(width(d, .tapered), last)
            last = width(d, .tapered)
        }
    }

    func testTheStrongestStillIsTheOldLine() {
        XCTAssertEqual(SwipeTrailOpacity.strong.alpha, 0.9)
        XCTAssertEqual(SwipeTrailOpacity.allCases.map(\.title), ["50%", "70%", "90%"])
        XCTAssertTrue(SwipeTrailOpacity.allCases.allSatisfy { $0.alpha > 0 && $0.alpha < 1 })
    }
}
