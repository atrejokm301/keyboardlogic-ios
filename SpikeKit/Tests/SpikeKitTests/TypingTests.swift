import CoreGraphics
import XCTest
@testable import SpikeKit

final class KeyboardLayoutTests: XCTestCase {
    /// iPhone SE, 16, 17 Pro and 17 Pro Max widths, then the iPhone Duo's (build 13): its outer screen (466) and its
    /// inner one upright (669) and sideways (951: that screen is tall enough either way, so the keys keep their full
    /// height). Sideways with short keys: a phone turned (956), the Duo closed and turned (678). 452, 655 and 801 are
    /// what iOS gave the keyboard on an iPhone Duo (closed, open upright, open sideways).
    private let widths: [CGFloat] = [320, 393, 402, 440, 452, 466, 655, 669, 801, 951]
    private let sidewaysWidths: [CGFloat] = [956, 678]

    private func layout(_ page: KeyboardPage = .letters, width: CGFloat = 440, size: KeySize = .two,
                        globe: Bool = false, sideways: Bool = false) -> KeyboardLayout {
        KeyboardLayout(page: page, metrics: .forSize(size, width: width, compactHeight: sideways), showsGlobe: globe)
    }

    /// Every width, key size, page and globe choice upright, and every one of those sideways too.
    private func allLayouts() -> [KeyboardLayout] {
        let upright = widths.map { ($0, false) } + sidewaysWidths.map { ($0, true) }
        return upright.flatMap { width, sideways in
            KeySize.allCases.flatMap { size in
                KeyboardPage.allCases.flatMap { page in
                    [false, true].map { layout(page, width: width, size: size, globe: $0, sideways: sideways) }
                }
            }
        }
    }

    func test_letters_haveApplesRows() {
        let keys = layout().keys
        XCTAssertEqual((0..<4).map { row in keys.filter { $0.row == row }.count }, [10, 9, 9, 4])
        XCTAssertEqual(keys.filter { $0.row == 2 }.map(\.id), ["shift", "z", "x", "c", "v", "b", "n", "m", "delete"])
        XCTAssertEqual(keys.filter { $0.row == 3 }.map(\.id), ["page-numbers", "hide", "space", "return"])
        XCTAssertEqual(layout(globe: true).keys.filter { $0.row == 3 }.map(\.id),
                       ["page-numbers", "globe", "hide", "space", "return"])
    }

    func test_numbersAndSymbols_haveTheirRows() {
        XCTAssertEqual(layout(.numbers).keys.filter { $0.row == 2 }.map(\.id),
                       ["page-symbols", ".", ",", "?", "!", "'", "delete"])
        XCTAssertEqual(layout(.symbols).keys.filter { $0.row == 3 }.first?.id, "page-letters")
        XCTAssertEqual(layout(.numbers).keys.filter { $0.row == 0 }.map(\.id).joined(), "1234567890")
    }

    func test_everyKey_staysInsideTheView_andKeysNeverOverlap() {
        for layout in allLayouts() {
            let m = layout.metrics
            for key in layout.keys {
                XCTAssertGreaterThanOrEqual(key.frame.minX, 0, "\(key.id) at width \(m.width)")
                XCTAssertLessThanOrEqual(key.frame.maxX, m.width + 0.001, "\(key.id) at width \(m.width)")
                XCTAssertGreaterThanOrEqual(key.frame.minY, m.barHeight)
                XCTAssertLessThanOrEqual(key.frame.maxY, m.totalHeight + 0.001)
                XCTAssertGreaterThan(key.frame.width, 10, "\(key.id) is too narrow at width \(m.width)")
            }
            for row in 0..<4 {
                let frames = layout.keys.filter { $0.row == row }.map(\.frame)
                for (left, right) in zip(frames, frames.dropFirst()) {
                    XCTAssertLessThanOrEqual(left.maxX, right.minX + 0.001, "row \(row) overlaps at width \(m.width)")
                }
            }
        }
    }

    func test_lettersRows_areCentredLikeApples() throws {
        for width in widths {
            let layout = layout(width: width)
            let a = try XCTUnwrap(layout.key(id: "a")), l = try XCTUnwrap(layout.key(id: "l"))
            let z = try XCTUnwrap(layout.key(id: "z")), m = try XCTUnwrap(layout.key(id: "m"))
            XCTAssertEqual(a.frame.minX, width - l.frame.maxX, accuracy: 0.001)
            XCTAssertEqual(z.frame.minX, width - m.frame.maxX, accuracy: 0.001)
            XCTAssertGreaterThan(a.frame.minX, layout.metrics.sideInset + 1, "row 1 is indented")
        }
    }

    func test_keySizes_setTheHeight() {
        XCTAssertEqual(KeySize.allCases.map(\.keyHeight), [41, 45, 49, 53, 57])
        XCTAssertEqual(KeyboardMetrics.forSize(.two, width: 440, compactHeight: false).totalHeight, 53 + 4 * 45 + 3 * 11 + 7)
        let sideways = KeyboardMetrics.forSize(.five, width: 900, compactHeight: true)
        XCTAssertEqual(sideways.keyHeight, 36)
        XCTAssertLessThan(sideways.totalHeight, KeyboardMetrics.forSize(.one, width: 900, compactHeight: false).totalHeight)
    }

    /// Measured from screenshots of Apple's keyboard on an iPhone 17 Pro Max (440 pt wide), to within 0.6 pt (two
    /// screen pixels). The bottom row too (build 11), up to where the space bar begins: since beta 47 its end
    /// (Apple's: 325.3) and return's beginning (331.3) are ours.
    func test_letters_matchApplesMeasurements() throws {
        let layout = layout()
        func frame(_ id: String) throws -> CGRect { try XCTUnwrap(layout.key(id: id)).frame }
        XCTAssertEqual(try frame("q").minX, 6.7, accuracy: 0.6)
        XCTAssertEqual(try frame("q").width, 37.3, accuracy: 0.6)
        XCTAssertEqual(try frame("w").minX, 49.7, accuracy: 0.6)
        XCTAssertEqual(try frame("p").maxX, 433.6, accuracy: 0.6)
        XCTAssertEqual(try frame("q").minY, 53, accuracy: 0.001, "53 pt from the top to the first row")
        XCTAssertEqual(try frame("q").height, 45)
        XCTAssertEqual(try frame("a").minY - frame("q").minY, 56, accuracy: 0.001, "rows 56 pt apart")
        XCTAssertEqual(try frame("a").minX, 28.0, accuracy: 0.6)
        XCTAssertEqual(try frame("shift").width, 50.0, accuracy: 0.6)
        XCTAssertEqual(try frame("z").minX, 71.3, accuracy: 0.6)
        XCTAssertEqual(try frame("delete").minX, 383.3, accuracy: 0.6)
        XCTAssertEqual(try frame("page-numbers").minX, 6.7, accuracy: 0.6)
        XCTAssertEqual(try frame("page-numbers").width, 48.0, accuracy: 0.6)
        XCTAssertEqual(try frame("hide").minX, 60.7, accuracy: 0.6)
        XCTAssertEqual(try frame("hide").width, 48.0, accuracy: 0.6)
        XCTAssertEqual(try frame("space").minX, 114.7, accuracy: 0.6)
        XCTAssertEqual(try frame("return").maxX, 433.7, accuracy: 0.6)
        XCTAssertEqual(try frame("space").minY, try frame("z").minY + 56, accuracy: 0.001)
    }

    /// The bottom row, on every page, width, key size and with or without a globe: 123 and the hide key equally wide where
    /// Apple's are, the space bar from the left edge of x (c with a globe) to the right edge of m, and a small return in
    /// what's left (since beta 47; Apple's space bar ends at n and return begins at m).
    func test_bottomRow_longSpaceBar_smallReturn() throws {
        for layout in allLayouts() {
            let m = layout.metrics
            let context = "\(layout.page) at width \(m.width), \(m.keyHeight)-pt keys, globe \(layout.showsGlobe)"
            let row3 = layout.keys.filter { $0.row == 3 }
            let space = try XCTUnwrap(layout.key(id: "space"), context)
            let returnKey = try XCTUnwrap(layout.key(id: "return"), context)
            let delete = try XCTUnwrap(layout.key(id: "delete"), context)
            XCTAssertEqual(row3.map(\.id).suffix(3), ["hide", "space", "return"], context)
            XCTAssertEqual(row3.first?.kind, .page(layout.page == .letters ? .numbers : .letters), context)
            XCTAssertEqual(space.frame.minX, m.sideInset + (layout.showsGlobe ? 3.5 : 2.5) * m.pitch,
                           accuracy: 0.001, context)
            XCTAssertEqual(space.frame.maxX, m.width - m.sideInset - 1.5 * m.pitch, accuracy: 0.001, context)
            // As long as the six letters over it (x to m), or five with a globe.
            XCTAssertEqual(space.frame.width, (layout.showsGlobe ? 5 : 6) * m.pitch - m.keyGap, accuracy: 0.001, context)
            XCTAssertEqual(returnKey.frame.minX, space.frame.maxX + m.keyGap, accuracy: 0.001, context)
            XCTAssertEqual(returnKey.frame.maxX, m.width - m.sideInset, accuracy: 0.001, context)
            // Still a key and a half: never narrower than delete over it, and well under Apple's.
            XCTAssertGreaterThan(returnKey.frame.width, delete.frame.width, context)
            XCTAssertLessThan(returnKey.frame.width, 0.6 * (2.5 * m.pitch - m.keyGap), context)
            let left = Array(row3.prefix(while: { $0.id != "space" }))
            XCTAssertEqual(left.count, layout.showsGlobe ? 3 : 2, context)
            XCTAssertEqual(try XCTUnwrap(left.first).frame.minX, m.sideInset, accuracy: 0.001, context)
            XCTAssertEqual(try XCTUnwrap(left.last).frame.maxX + m.keyGap, space.frame.minX, accuracy: 0.001, context)
            for (a, b) in zip(left, left.dropFirst()) {
                XCTAssertEqual(b.frame.minX, a.frame.maxX + m.keyGap, accuracy: 0.001, context)
                XCTAssertEqual(b.frame.width, a.frame.width, accuracy: 0.001, context)
            }
            if layout.page == .letters {
                let first = try XCTUnwrap(layout.key(id: layout.showsGlobe ? "c" : "x"), context)
                XCTAssertEqual(space.frame.minX, first.frame.minX, accuracy: 0.001, context)
                XCTAssertEqual(space.frame.maxX, try XCTUnwrap(layout.key(id: "m")).frame.maxX, accuracy: 0.001, context)
            }
            // Never narrower than a letter key, even at 320 pt with a globe.
            XCTAssertTrue(left.allSatisfy { $0.frame.width >= m.unit }, context)
        }
    }

    /// Beta 47, on a folded Duo (452 of the screen's 466 pt, key size 3): a smaller return. Until beta 46 the emoji key was at
    /// 106.9 to 154.3 and return began at 343.5.
    func test_bottomRow_whereEmojiAndReturnWereHitByMistake_isTheSpaceBar() throws {
        let metrics = KeyboardMetrics.forSize(.three, width: 452, compactHeight: false, screenWidth: 466)
        for page in KeyboardPage.allCases {
            let layout = KeyboardLayout(page: page, metrics: metrics, showsGlobe: false)
            let space = try XCTUnwrap(layout.key(id: "space")).frame
            XCTAssertEqual(space.minX, 114.5, accuracy: 0.05)
            XCTAssertEqual(space.width, 268.8, accuracy: 0.05, "177.2 before")
            XCTAssertEqual(try XCTUnwrap(layout.key(id: "return")).frame.width, 62.7, accuracy: 0.05, "108.5 before")
            XCTAssertEqual(try XCTUnwrap(layout.key(id: "hide")).frame.maxX, 108.5, accuracy: 0.05)
            for x in stride(from: CGFloat(109), through: 389, by: 1) {
                XCTAssertEqual(layout.key(at: CGPoint(x: x, y: space.midY))?.id, "space", "\(page) at \(x)")
            }
            XCTAssertEqual(layout.key(at: CGPoint(x: 390, y: space.midY))?.id, "return")
            XCTAssertEqual(layout.key(at: CGPoint(x: 452, y: metrics.totalHeight))?.id, "return", "to the very corner")
            // A thumb that comes down low on delete, in the gap over return.
            for x in stride(from: CGFloat(394), through: 452, by: 2) {
                XCTAssertEqual(layout.key(at: CGPoint(x: x, y: space.minY - 0.5))?.id, "delete", "\(page) at \(x)")
            }
            XCTAssertEqual(layout.touchArea(for: try XCTUnwrap(layout.key(id: "hide"))).width, 54.25, accuracy: 0.05)
            XCTAssertEqual(layout.touchArea(for: try XCTUnwrap(layout.key(id: "return"))).width, 62.7, accuracy: 0.05, "to the edge")
        }
    }

    /// Beta 47: the gaps around return and the hide key (the emoji key until beta 55) belong to the keys that were meant when those
    /// two are hit by mistake. On every width, whole and split, nothing in a gap is lost.
    func test_returnAndEmoji_takeOnlyWhatLandsOnThem() throws {
        var layouts = allLayouts()
        for width in [655, 801, 951] as [CGFloat] {
            for split in [SplitKeys.small, .big] {
                let metrics = KeyboardMetrics.forSize(.three, width: width, compactHeight: false, split: split)
                XCTAssertTrue(metrics.isSplit)
                layouts += KeyboardPage.allCases.map { KeyboardLayout(page: $0, metrics: metrics, showsGlobe: false) }
            }
        }
        for layout in layouts {
            let m = layout.metrics, context = "\(layout.page) \(m.width) split \(m.isSplit) globe \(layout.showsGlobe)"
            let bars = layout.keys.filter { $0.kind == .space }
            let hide = try XCTUnwrap(layout.keys.first { $0.kind == .hide }), ret = try XCTUnwrap(layout.key(id: "return"))
            let first = try XCTUnwrap(bars.first), last = try XCTUnwrap(bars.last)
            func at(_ x: CGFloat, _ y: CGFloat) -> LaidOutKey? { layout.key(at: CGPoint(x: x, y: y)) }
            for part in [0.05, 0.5, 0.95] as [CGFloat] {
                XCTAssertEqual(at(last.frame.maxX + part * (ret.frame.minX - last.frame.maxX), ret.frame.midY)?.id, last.id, context)
                XCTAssertEqual(at(hide.frame.maxX + part * (first.frame.minX - hide.frame.maxX), ret.frame.midY)?.id, first.id, context)
                for key in [hide, ret] {
                    let x = key.frame.minX + part * key.frame.width
                    for y in [0.05, 0.45, 0.55, 0.95] as [CGFloat] {
                        XCTAssertEqual(at(x, key.frame.minY - m.rowGap * (1 - y))?.row, 2, "\(key.id), \(context)")
                    }
                    for y in [key.frame.minY + 0.1, key.frame.midY, key.frame.maxY, m.totalHeight] {
                        XCTAssertEqual(at(x, y)?.id, key.id, context)
                    }
                }
            }
            XCTAssertEqual(at(m.width, ret.frame.midY)?.id, "return", context)
            XCTAssertGreaterThanOrEqual(layout.touchArea(for: ret).width, 44, "a thumb still fits: \(context)")
        }
    }

    /// Build 11 lowers the keys' bottom edge by 3 pt (4 → 7 pt under the bottom row): Apple's position, and
    /// taps in those 3 pt now reach the bottom row instead of falling outside the keyboard.
    func test_bottomRow_catchesTapsInTheNewStrip() throws {
        for layout in allLayouts() {
            let m = layout.metrics
            let space = try XCTUnwrap(layout.key(id: "space"))
            XCTAssertEqual(m.totalHeight - space.frame.maxY, 7, accuracy: 0.001)
            let low = CGPoint(x: space.frame.midX, y: space.frame.maxY + 6)
            XCTAssertEqual(layout.key(at: low)?.id, "space")
            XCTAssertEqual(m.zone(of: low), .underBottomRowNew)
        }
    }

    func test_zones_sortTouchesByEdge() throws {
        let layout = layout()
        let m = layout.metrics
        let q = try XCTUnwrap(layout.key(id: "q")), space = try XCTUnwrap(layout.key(id: "space"))
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: 10)), .bar)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: m.touchTop - 0.1)), .bar)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: m.touchTop)), .aboveTopRow)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: q.frame.minY - 0.1)), .aboveTopRow)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: q.frame.minY)), .keys)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: space.frame.maxY)), .keys)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: space.frame.maxY + 4)), .underBottomRow)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: space.frame.maxY + 4.1)), .underBottomRowNew)
        XCTAssertEqual(m.zone(of: CGPoint(x: 100, y: m.totalHeight)), .underBottomRowNew)
    }

    func test_tapInsideAKey_typesThatKey() {
        for layout in allLayouts() {
            for key in layout.keys {
                XCTAssertEqual(layout.key(at: CGPoint(x: key.frame.midX, y: key.frame.midY))?.id, key.id)
            }
        }
    }

    func test_tapsInGapsAndEdges_goToTheNearestKey() throws {
        let layout = layout()
        let q = try XCTUnwrap(layout.key(id: "q")), w = try XCTUnwrap(layout.key(id: "w"))
        let a = try XCTUnwrap(layout.key(id: "a"))
        // Just right of q, inside the gap: q is nearer than w.
        XCTAssertEqual(layout.key(at: CGPoint(x: q.frame.maxX + 1, y: q.frame.midY))?.id, "q")
        XCTAssertEqual(layout.key(at: CGPoint(x: w.frame.minX - 1, y: q.frame.midY))?.id, "w")
        // Left of a, in the half-key indent of row 1.
        XCTAssertEqual(layout.key(at: CGPoint(x: 0, y: a.frame.midY))?.id, "a")
        // The gap between rows splits halfway.
        let gapMiddle = q.frame.maxY + layout.metrics.rowGap / 2
        XCTAssertEqual(layout.key(at: CGPoint(x: q.frame.midX, y: gapMiddle - 1))?.row, 0)
        XCTAssertEqual(layout.key(at: CGPoint(x: q.frame.midX, y: gapMiddle + 1))?.row, 1)
        // Half a row gap above the top row belongs to it; the bottom padding to the bottom row.
        XCTAssertEqual(layout.key(at: CGPoint(x: q.frame.midX, y: q.frame.minY - 1))?.id, "q")
        XCTAssertEqual(layout.key(at: CGPoint(x: q.frame.midX, y: layout.metrics.touchTop + 0.5))?.id, "q")
        XCTAssertEqual(layout.key(at: CGPoint(x: 220, y: layout.metrics.totalHeight - 1))?.id, "space")
    }

    /// Review finding (build 10): the globe button covered only 3 pt of the 15-pt gap to its left, while
    /// `key(at:)` gives the globe half of it, so taps there were lost. Every key's touch area must match
    /// `key(at:)`, and a row's areas must meet with no gap between them.
    func test_touchArea_isExactlyWhereKeyAtGivesTheKey() {
        for layout in allLayouts() {
            let m = layout.metrics
            for key in layout.keys {
                let area = layout.touchArea(for: key).insetBy(dx: 0.5, dy: 0.5)
                for point in [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY),
                              CGPoint(x: area.minX, y: area.maxY), CGPoint(x: area.maxX, y: area.maxY),
                              CGPoint(x: area.midX, y: area.midY)] {
                    XCTAssertEqual(layout.key(at: point)?.id, key.id,
                                   "\(key.id) at \(point), \(layout.page) width \(m.width) globe \(layout.showsGlobe)")
                }
            }
            for row in 0..<4 {
                let areas = layout.keys.filter { $0.row == row }.map { layout.touchArea(for: $0) }
                XCTAssertEqual(areas.first?.minX, 0)
                XCTAssertEqual(areas.last?.maxX, m.width)
                for (left, right) in zip(areas, areas.dropFirst()) {
                    XCTAssertEqual(left.maxX, right.minX, accuracy: 0.001, "row \(row) at width \(m.width)")
                }
            }
        }
    }

    /// Review of build 10: the globe's button takes the globe's touch area for the measured point, so a
    /// tap the tap fix moves onto the globe (up to a third of a key) must mean the key the finger touched.
    func test_keyTouched_neverTakesTheGlobeFromTheAimedPoint() {
        for width in widths {
            let layout = layout(width: width, globe: true)
            guard let globe = layout.keys.first(where: { $0.kind == .globe }),
                  let hide = layout.keys.first(where: { $0.kind == .hide }),
                  let space = layout.keys.first(where: { $0.kind == .space }) else { return XCTFail("no globe, hide or space") }
            let area = layout.touchArea(for: globe)
            let onHide = CGPoint(x: area.maxX + 4, y: globe.frame.midY)   // just right of the globe's button
            let onGlobe = CGPoint(x: globe.frame.midX, y: globe.frame.midY)
            XCTAssertEqual(layout.key(at: onHide)?.id, hide.id)
            XCTAssertEqual(layout.key(touched: onHide, aimed: onGlobe)?.id, hide.id, "width \(width)")
            let onSpace = CGPoint(x: space.frame.minX + 2, y: space.frame.midY)
            XCTAssertEqual(layout.key(touched: onSpace, aimed: onGlobe)?.id, space.id, "width \(width)")
            // Every other key still comes from the aimed point.
            let n = layout.keys.first { $0.id == "n" }!, m = layout.keys.first { $0.id == "m" }!
            XCTAssertEqual(layout.key(touched: CGPoint(x: n.frame.midX, y: n.frame.midY),
                                      aimed: CGPoint(x: m.frame.midX, y: m.frame.midY))?.id, "m")
            XCTAssertNil(layout.key(touched: onHide, aimed: CGPoint(x: 10, y: -5)), "aimed above the keys")
        }
    }

    /// Build 13, the iPhone Duo: the keys stretch to the inner screen, and no point of the keyboard is
    /// left without a key, on any page, edge to edge.
    func test_onTheDuosScreens_everyPointOfTheKeysMeansAKey() {
        for width in [452, 466, 655, 669, 801, 951] as [CGFloat] {
            for page in KeyboardPage.allCases {
                let layout = layout(page, width: width)
                let m = layout.metrics
                var y = m.touchTop
                while y <= m.totalHeight {
                    var x: CGFloat = 0
                    while x <= width {
                        XCTAssertNotNil(layout.key(at: CGPoint(x: x, y: y)), "\(page) at \(x), \(y), width \(width)")
                        x += 3.5
                    }
                    XCTAssertNotNil(layout.key(at: CGPoint(x: width, y: y)), "the right edge at \(y), width \(width)")
                    y += 4
                }
            }
            // The letters fill the width: ten keys, nine gaps and the side insets, whatever the screen.
            let letters = layout(width: width)
            let q = letters.key(id: "q")!, p = letters.key(id: "p")!
            XCTAssertEqual(q.frame.minX, letters.metrics.sideInset, accuracy: 0.001)
            XCTAssertEqual(p.frame.maxX, width - letters.metrics.sideInset, accuracy: 0.001)
            XCTAssertEqual(letters.metrics.totalHeight, layout(width: 440).metrics.totalHeight, "the height never depends on the width")
        }
    }

    // MARK: Build 22: where iOS narrows the keyboard, the keys are as wide as Apple's

    func test_sideMargin_isApplesLessWhatIOSTookAtThatSide() {
        // No screen width known, or a phone that gives the keyboard its whole width: Apple's margin.
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 440, screenWidth: nil), 6.5)
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 440, screenWidth: 440), 6.5)
        // The Duo's outer screen: iOS takes 7 pt a side, more than the margin, so none of ours is left.
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 452, screenWidth: 466), 0)
        // Less taken than the margin: the rest stays.
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 434, screenWidth: 440), 3.5)
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 448, screenWidth: 466), 0, "9 pt a side still counts")
        // More than 9 pt a side is another keyboard (the Duo's inner screen sideways: 75 pt a side).
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 447, screenWidth: 466), 6.5)
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 801, screenWidth: 951), 6.5)
        // A keyboard wider than its screen (a test view hosted wide on a small simulator): left alone.
        XCTAssertEqual(KeyboardMetrics.sideInset(width: 452, screenWidth: 402), 6.5)
    }

    func test_onAPhoneThatGivesTheWholeWidth_nothingChanges() {
        for width in widths + sidewaysWidths {
            for size in KeySize.allCases {
                for sideways in [false, true] {
                    let before = KeyboardMetrics.forSize(size, width: width, compactHeight: sideways)
                    XCTAssertEqual(before.sideInset, 6.5)
                    XCTAssertEqual(KeyboardMetrics.forSize(size, width: width, compactHeight: sideways, screenWidth: nil), before)
                    XCTAssertEqual(KeyboardMetrics.forSize(size, width: width, compactHeight: sideways, screenWidth: width), before)
                }
            }
        }
        // An iPhone 17 Pro Max, 440 pt: the keys Apple's keyboard was first measured on.
        XCTAssertEqual(KeyboardMetrics.forSize(.two, width: 440, compactHeight: false, screenWidth: 440).unit, 37.3, accuracy: 0.001)
    }

    /// Apple's own keyboard on the iPhone Duo's outer screen (466 pt), measured on a Duo simulator
    /// 2026-12-09, in points from the screen's left edge: q 6.7–46.4, p 419.7–459.7, a 29.3–69.3,
    /// l 396.7–436.7, shift 6.7–60.3, z 75.3–115.3, m 350.7–390.7, delete 405.7–459.7. Keys 45 pt tall,
    /// 11 pt between rows. iOS gives our keyboard the middle 452 pt (7 pt taken at each side).
    func test_onTheDuosOuterScreen_theKeysSitWhereApplesSit() throws {
        let metrics = KeyboardMetrics.forSize(.two, width: 452, compactHeight: false, screenWidth: 466)
        XCTAssertEqual(metrics.sideInset, 0)
        XCTAssertEqual(metrics.unit, 39.8, accuracy: 0.001)
        XCTAssertEqual(KeyboardMetrics.forSize(.two, width: 452, compactHeight: false).unit, 38.5, accuracy: 0.001, "before build 22")
        XCTAssertEqual(metrics.keyHeight, 45)
        XCTAssertEqual(metrics.rowGap, 11)
        let layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)
        let taken: CGFloat = 7
        let apples: [(String, CGFloat, CGFloat)] = [
            ("q", 6.7, 46.4), ("p", 419.7, 459.7), ("a", 29.3, 69.3), ("l", 396.7, 436.7),
            ("shift", 6.7, 60.3), ("z", 75.3, 115.3), ("m", 350.7, 390.7), ("delete", 405.7, 459.7),
        ]
        for (id, left, right) in apples {
            let key = try XCTUnwrap(layout.key(id: id))
            XCTAssertEqual(key.frame.minX + taken, left, accuracy: 1, "\(id) starts where Apple's does")
            XCTAssertEqual(key.frame.maxX + taken, right, accuracy: 1, "\(id) ends where Apple's does")
        }
        // Before build 22 the same keys were up to 6 pt off: q began 13.5 pt in, where Apple's begins 6.7.
        let before = KeyboardLayout(page: .letters, metrics: .forSize(.two, width: 452, compactHeight: false), showsGlobe: false)
        XCTAssertEqual(try XCTUnwrap(before.key(id: "q")).frame.minX + taken, 13.5, accuracy: 0.001)
    }

    /// With no margin of our own the first and last keys touch the view's edges: they stay inside, every
    /// point still means a key, and the pop-ups and accent menus stay inside too.
    func test_onTheDuosOuterScreen_nothingLeavesTheView() throws {
        for size in KeySize.allCases {
            for page in KeyboardPage.allCases {
                for globe in [false, true] {
                    let metrics = KeyboardMetrics.forSize(size, width: 452, compactHeight: false, screenWidth: 466)
                    let layout = KeyboardLayout(page: page, metrics: metrics, showsGlobe: globe)
                    for key in layout.keys {
                        XCTAssertGreaterThanOrEqual(key.frame.minX, 0, "\(key.id)")
                        XCTAssertLessThanOrEqual(key.frame.maxX, 452.001, "\(key.id)")
                        XCTAssertGreaterThan(key.frame.width, 10, "\(key.id)")
                        let popup = layout.popupFrame(for: key)
                        XCTAssertGreaterThanOrEqual(popup.minX, 0, "\(key.id)'s pop-up")
                        XCTAssertLessThanOrEqual(popup.maxX, 452.001, "\(key.id)'s pop-up")
                        // The hold menu of a key that has one (every letter since beta 24, ? and !).
                        let accents = HoldSymbols.menu(for: key.id, uppercase: false)
                        for cell in layout.variantCells(for: key, count: accents.count) {
                            XCTAssertGreaterThanOrEqual(cell.minX, 0, "\(key.id)'s accents")
                            XCTAssertLessThanOrEqual(cell.maxX, 452.001, "\(key.id)'s accents")
                        }
                    }
                    for row in 0..<4 {
                        let frames = layout.keys.filter { $0.row == row }.map(\.frame)
                        for (left, right) in zip(frames, frames.dropFirst()) {
                            XCTAssertLessThanOrEqual(left.maxX, right.minX + 0.001, "row \(row) overlaps")
                        }
                    }
                    var x: CGFloat = 0
                    while x <= 452 {
                        XCTAssertNotNil(layout.key(at: CGPoint(x: x, y: metrics.rowTop(1) + 5)), "\(page) at \(x)")
                        x += 2
                    }
                }
            }
        }
    }

    func test_tapsOnTheBarOrOutside_typeNothing() {
        let layout = layout()
        XCTAssertNil(layout.key(at: CGPoint(x: 100, y: layout.metrics.touchTop - 0.5)))
        XCTAssertEqual(layout.metrics.touchTop, layout.metrics.keysTop - layout.metrics.rowGap / 2)
        XCTAssertNil(layout.key(at: CGPoint(x: -1, y: 100)))
        XCTAssertNil(layout.key(at: CGPoint(x: 100, y: layout.metrics.totalHeight + 1)))
    }

    func test_popups_stayInsideTheView_forEveryCharacter_atEverySize() {
        for layout in allLayouts() {
            for key in layout.keys where key.isCharacter {
                let popup = layout.popupFrame(for: key)
                XCTAssertGreaterThanOrEqual(popup.minY, 0, "\(key.id) size \(layout.metrics.keyHeight)")
                XCTAssertGreaterThanOrEqual(popup.minX, 0, "\(key.id) at width \(layout.metrics.width)")
                XCTAssertLessThanOrEqual(popup.maxX, layout.metrics.width, "\(key.id) at width \(layout.metrics.width)")
                XCTAssertLessThan(popup.minY, key.frame.minY, "\(key.id)'s pop-up should rise above the key")
            }
        }
    }

    func test_accentMenus_stayInside_andTheFirstVariantSitsOverTheKey() {
        for layout in allLayouts() {
            for key in layout.keys where !HoldSymbols.menu(for: key.id, uppercase: false).isEmpty {
                let count = HoldSymbols.menu(for: key.id, uppercase: false).count
                let cells = layout.variantCells(for: key, count: count)
                XCTAssertEqual(cells.count, count)
                for cell in cells {
                    XCTAssertGreaterThanOrEqual(cell.minX, 0, "\(key.id) at width \(layout.metrics.width)")
                    XCTAssertLessThanOrEqual(cell.maxX, layout.metrics.width, "\(key.id) at width \(layout.metrics.width)")
                    XCTAssertGreaterThanOrEqual(cell.minY, 0, "\(key.id) size \(layout.metrics.keyHeight)")
                }
                XCTAssertTrue(cells[0].minX <= key.frame.midX && key.frame.midX <= cells[0].maxX,
                              "\(key.id): the first accent should be over the key at width \(layout.metrics.width)")
            }
        }
    }

    func test_popupsAndMenus_neverGoAboveTheTop_evenWithoutTheBar() throws {
        let layout = KeyboardLayout(page: .letters, metrics: KeyboardMetrics(width: 393, keyHeight: 56, barHeight: 0),
                                    showsGlobe: false)
        for id in ["q", "e", "u", "p"] {
            let key = try XCTUnwrap(layout.key(id: id))
            XCTAssertGreaterThanOrEqual(layout.popupFrame(for: key).minY, 0, id)
            for cell in layout.variantCells(for: key, count: 4) {
                XCTAssertGreaterThanOrEqual(cell.minY, 0, id)
            }
        }
    }

    func test_accentMenu_staysInside_whenAMenuIsLongerThanTheRoomOnItsSide() throws {
        let layout = layout(width: 320)
        let f = try XCTUnwrap(layout.key(id: "f"))
        for cell in layout.variantCells(for: f, count: 8) {
            XCTAssertGreaterThanOrEqual(cell.minX, 0)
            XCTAssertLessThanOrEqual(cell.maxX, 320)
        }
    }

    func test_accentMenu_growsAwayFromTheNearEdge() throws {
        let layout = layout()
        let a = try XCTUnwrap(layout.key(id: "a")), o = try XCTUnwrap(layout.key(id: "o"))
        let fromA = layout.variantCells(for: a, count: 6)
        XCTAssertLessThan(fromA[0].minX, fromA[1].minX, "a is on the left: the menu grows right")
        let fromO = layout.variantCells(for: o, count: 5)
        XCTAssertGreaterThan(fromO[0].minX, fromO[1].minX, "o is on the right: the menu grows left")
    }

    func test_variantIndex_picksTheNearestCell() {
        let cells = [CGRect(x: 0, y: 0, width: 30, height: 40), CGRect(x: 30, y: 0, width: 30, height: 40)]
        func index(_ x: CGFloat, up: CGFloat = 0, _ cells: [CGRect]) -> Int? {
            KeyboardLayout.variantIndex(at: CGPoint(x: x, y: 100 - up), openedAt: CGPoint(x: 0, y: 100), cells: cells)
        }
        XCTAssertEqual(index(5, cells), 0)
        XCTAssertEqual(index(59, cells), 1)
        XCTAssertEqual(index(500, cells), 1)
        XCTAssertEqual(index(59, up: 200, cells), 1, "one row: how high the finger is doesn't matter")
        XCTAssertNil(index(5, []))
    }

    /// Beta 52: m's ten in two rows: from the period to the right, then the upper row to the "!".
    func test_mHasTwoRows_thePeriodOverIt_allWithinTwoCellsAndOneUp() throws {
        for layout in allLayouts() where layout.page == .letters {
            let key = try XCTUnwrap(layout.key(id: "m")), marks = HoldSymbols.menu(for: "m", uppercase: false)
            let cells = layout.variantCells(for: key, count: marks.count)
            let byPlace = zip(marks, cells).sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }.map(\.0)
            XCTAssertEqual(byPlace, [":", "-", "/", "&", "!", "¿", "?", ".", ",", ";"], "width \(layout.metrics.width)")
            if layout.metrics.width >= 375 {   // (narrower, five cells of 32 pt don't fit around it: 16 pt off at 320)
                XCTAssertLessThan(abs(cells[0].midX - key.frame.midX), 10, "the period over the key at width \(layout.metrics.width)")
            }
            for (a, b) in zip(cells, cells.dropFirst()) { XCTAssertFalse(a.insetBy(dx: 0.5, dy: 0.5).intersects(b.insetBy(dx: 0.5, dy: 0.5))) }
            // The same slides wherever on the key the finger landed: as many cells across as they're apart, and up for the upper row.
            for start in [CGPoint(x: key.frame.minX, y: key.frame.minY), CGPoint(x: key.frame.midX, y: key.frame.midY), CGPoint(x: key.frame.maxX, y: key.frame.maxY)] {
                for (index, cell) in cells.enumerated() {
                    let point = CGPoint(x: start.x + cell.midX - cells[0].midX, y: start.y - (index < 5 ? 0 : 0.75 * cell.height))
                    XCTAssertEqual(KeyboardLayout.variantIndex(at: point, openedAt: start, cells: cells), index, marks[index])
                }
            }
        }
    }
}

final class TypingRulesTests: XCTestCase {
    func test_accents_spanishFirst_andCapitals() {
        XCTAssertEqual(AccentVariants.variants(for: "a", uppercase: false).first, "á")
        XCTAssertEqual(AccentVariants.variants(for: "u", uppercase: false).prefix(2), ["ú", "ü"])
        XCTAssertEqual(AccentVariants.variants(for: "n", uppercase: true), ["Ñ"])
        XCTAssertEqual(AccentVariants.variants(for: "?", uppercase: false), ["¿"])
        XCTAssertEqual(AccentVariants.variants(for: "z", uppercase: false), [])
    }

    // Beta 24: hold a letter for a symbol.
    func test_holdSymbols_everyLetterHasOne_andTheTopRowHoldsTheDigits() {
        for letter in "abcdefghijklmnopqrstuvwxyz" {
            XCTAssertNotNil(HoldSymbols.hint(for: String(letter)), "\(letter)")
        }
        XCTAssertEqual("qwertyuiop".compactMap { HoldSymbols.hint(for: String($0)) }.joined(), "1234567890")
        let all = "abcdefghijklmnopqrstuvwxyz".compactMap { HoldSymbols.hint(for: String($0)) }
        XCTAssertEqual(Set(all).count, 26, "no symbol on two keys")
        XCTAssertEqual(HoldSymbols.hint(for: "m"), ".,?", "its period first")
    }

    func test_holdSymbols_aKeyWithoutAccents_typesItsSymbolWhenLetGo() {
        XCTAssertEqual(HoldSymbols.menu(for: "l", uppercase: false), [")"])
        XCTAssertEqual(HoldSymbols.menu(for: "q", uppercase: true), ["1"])
        XCTAssertEqual(HoldSymbols.menu(for: "m", uppercase: false), [".", ",", ";", "?", "¿", ":", "-", "/", "&", "!"])
    }

    func test_holdSymbols_spanishAccentsStayFirst_symbolRightAfterThem() {
        XCTAssertEqual(HoldSymbols.menu(for: "a", uppercase: false), ["á", "@", "à", "ä", "â", "ã", "å"])
        XCTAssertEqual(HoldSymbols.menu(for: "u", uppercase: false), ["7", "ú", "ü", "ù", "û"])
        XCTAssertEqual(HoldSymbols.menu(for: "n", uppercase: false), ["ñ", "!", "¡"])
        // ç isn't Spanish: holding c gives the ' its corner shows, ç one slide away.
        XCTAssertEqual(HoldSymbols.menu(for: "c", uppercase: false), ["'", "ç"])
    }

    func test_holdSymbols_capitalsApplyToAccentsOnly() {
        XCTAssertEqual(HoldSymbols.menu(for: "e", uppercase: true), ["3", "É", "È", "Ë", "Ê"])
        XCTAssertEqual(HoldSymbols.menu(for: "n", uppercase: true), ["Ñ", "!", "¡"])
    }

    func test_holdSymbols_keysOffTheLettersPage_keepTheirAccentsOnly() {
        XCTAssertEqual(HoldSymbols.menu(for: "?", uppercase: false), ["¿"])
        XCTAssertEqual(HoldSymbols.menu(for: "1", uppercase: false), [])
        XCTAssertEqual(HoldSymbols.menu(for: "space", uppercase: false), [])
        XCTAssertNil(HoldSymbols.hint(for: "?"))
    }

    private func tapShift(_ shift: inout ShiftState, at seconds: TimeInterval) {
        shift.press(at: Date(timeIntervalSince1970: seconds))
        shift.release()
    }

    func test_shift_oneTapIsOneCapital() {
        var shift = ShiftState()
        tapShift(&shift, at: 0)
        XCTAssertEqual(shift.mode, .once)
        shift.didType()
        XCTAssertEqual(shift.mode, .off)
    }

    func test_shift_quickDoubleTapLocks_andATapUnlocks() {
        var shift = ShiftState()
        tapShift(&shift, at: 0)
        tapShift(&shift, at: 0.2)
        XCTAssertEqual(shift.mode, .locked)
        shift.didType()
        shift.didEdit()
        shift.setAutomatic(false)
        XCTAssertEqual(shift.mode, .locked, "typing and automatic capitals never undo caps lock")
        tapShift(&shift, at: 5)
        XCTAssertEqual(shift.mode, .off)
    }

    func test_shift_slowSecondTap_turnsItOffInstead() {
        var shift = ShiftState()
        tapShift(&shift, at: 0)
        tapShift(&shift, at: 1)
        XCTAssertEqual(shift.mode, .off)
    }

    func test_shift_doubleTapLocks_whenAutomaticCapitalsHadTurnedShiftOn() {
        var shift = ShiftState()
        shift.setAutomatic(true)
        tapShift(&shift, at: 0)
        XCTAssertEqual(shift.mode, .off)
        tapShift(&shift, at: 0.2)
        XCTAssertEqual(shift.mode, .locked)
    }

    func test_shift_tapLetterTap_isNotADoubleTap() {
        var shift = ShiftState()
        tapShift(&shift, at: 0)
        shift.didType()
        tapShift(&shift, at: 0.2)
        XCTAssertEqual(shift.mode, .once)
    }

    func test_shift_tappingRightAfterUnlocking_givesOneCapital() {
        var shift = ShiftState()
        tapShift(&shift, at: 0)
        tapShift(&shift, at: 0.2)
        tapShift(&shift, at: 1)
        tapShift(&shift, at: 1.2)
        XCTAssertEqual(shift.mode, .once, "unlock then tap is not a new double tap")
    }

    func test_shift_heldWhileTyping_capitalisesEveryLetter() {
        for automatic in [false, true] {
            var shift = ShiftState()
            shift.setAutomatic(automatic)
            shift.press(at: Date(timeIntervalSince1970: 0))
            for _ in 0..<3 {
                XCTAssertTrue(shift.isUppercase, "automatic: \(automatic)")
                shift.didType()
            }
            XCTAssertTrue(shift.isUppercase)
            shift.release()
            XCTAssertEqual(shift.mode, .off, "letting go after typing ends the capitals")
            XCTAssertFalse(shift.isUppercase)
        }
    }

    func test_shift_heldThenLetGoWithoutTyping_isAPlainTap() {
        var shift = ShiftState()
        shift.press(at: Date(timeIntervalSince1970: 0))
        shift.release()
        XCTAssertEqual(shift.mode, .once)
        XCTAssertTrue(shift.isUppercase)
    }

    func test_shift_spaceTypedWhileShiftIsHeld_keepsThePress() {
        var shift = ShiftState()
        shift.press(at: Date(timeIntervalSince1970: 0))
        shift.didEdit()
        shift.setAutomatic(false)
        shift.release()
        XCTAssertEqual(shift.mode, .once, "automatic capitals wait while shift is held")
    }

    func test_shift_automaticCapitalsWaitForTheNextEdit_afterTheUserChose() {
        var shift = ShiftState()
        shift.setAutomatic(true)
        tapShift(&shift, at: 0)
        shift.setAutomatic(true)
        XCTAssertEqual(shift.mode, .off, "a late text-changed message mustn't undo the user's tap")
        shift.didEdit()
        shift.setAutomatic(true)
        XCTAssertEqual(shift.mode, .once)
        shift.press(at: Date(timeIntervalSince1970: 5))
        shift.setAutomatic(false)
        XCTAssertTrue(shift.isUppercase, "never while shift is held")
    }

    func test_autoCapitals_sentences() {
        let yes: [String?] = [nil, "", " ", "Hola. ", "Hola? ", "¡Ya! ", "Bueno… ", "Hola.\n", "Hola\n", "Hola. ¿", "¿", "Fin.   "]
        for text in yes {
            XCTAssertTrue(AutoCapitalization.shouldCapitalize(before: text, mode: .sentences), "\(String(describing: text))")
        }
        for text in ["Hola.", "hola ", "hola", "Hola, ", "Hola. ¿q"] {
            XCTAssertFalse(AutoCapitalization.shouldCapitalize(before: text, mode: .sentences), text)
        }
    }

    func test_autoCapitals_otherModes() {
        XCTAssertTrue(AutoCapitalization.shouldCapitalize(before: "hola ", mode: .words))
        XCTAssertFalse(AutoCapitalization.shouldCapitalize(before: "hola", mode: .words))
        XCTAssertFalse(AutoCapitalization.shouldCapitalize(before: nil, mode: .off))
        XCTAssertTrue(AutoCapitalization.shouldCapitalize(before: "abc", mode: .allCharacters))
    }

    func test_doubleSpace_typesAPeriod_onlyRightAfterAWord() {
        let now = Date(timeIntervalSince1970: 10)
        let justNow = now.addingTimeInterval(-0.3)
        XCTAssertTrue(DoubleSpacePeriod.applies(before: "hola ", lastSpaceAt: justNow, now: now))
        XCTAssertTrue(DoubleSpacePeriod.applies(before: "año 2026 ", lastSpaceAt: justNow, now: now))
        XCTAssertFalse(DoubleSpacePeriod.applies(before: "hola ", lastSpaceAt: now.addingTimeInterval(-2), now: now), "too slow")
        XCTAssertFalse(DoubleSpacePeriod.applies(before: "hola ", lastSpaceAt: nil, now: now))
        XCTAssertFalse(DoubleSpacePeriod.applies(before: "hola. ", lastSpaceAt: justNow, now: now), "already punctuated")
        XCTAssertFalse(DoubleSpacePeriod.applies(before: "hola  ", lastSpaceAt: justNow, now: now))
        XCTAssertFalse(DoubleSpacePeriod.applies(before: " ", lastSpaceAt: justNow, now: now))
        XCTAssertFalse(DoubleSpacePeriod.applies(before: nil, lastSpaceAt: justNow, now: now))
        XCTAssertFalse(DoubleSpacePeriod.applies(before: "hola", lastSpaceAt: justNow, now: now), "the cursor moved off the space")
        XCTAssertTrue(DoubleSpacePeriod.applies(before: "dijo \"sí\" ", lastSpaceAt: justNow, now: now), "after a closing quote")
    }
}

final class TapTestTests: XCTestCase {
    private func key(_ id: String, row: Int, x: CGFloat = 0, y: CGFloat = 0) -> LaidOutKey {
        LaidOutKey(id: id, kind: .character(id), frame: CGRect(x: x, y: y, width: 40, height: 40), row: row)
    }

    func test_phrase_walksLettersAndSpaces_thenTheNextPhrase() {
        var test = PhraseTest(phrases: ["ab c", "", "d"])
        var expected: [String] = []
        var finishedPhrase: [Bool] = []
        while let id = test.expectedKeyID {
            expected.append(id)
            finishedPhrase.append(test.advance())
        }
        XCTAssertEqual(expected, ["a", "b", "space", "c", "d"])
        XCTAssertEqual(finishedPhrase, [false, false, false, true, true])
        XCTAssertTrue(test.isFinished)
        XCTAssertFalse(test.advance())
    }

    func test_phrase_progressForTheBar() {
        var test = PhraseTest(phrases: ["hola", "si"])
        test.advance()
        XCTAssertEqual(test.progress?.done, "h")
        XCTAssertEqual(test.progress?.next, "o")
        XCTAssertEqual(test.progress?.rest, "la")
        XCTAssertEqual(test.counterText, "1/2")
        XCTAssertTrue(PhraseTest.defaultPhrases.allSatisfy { $0.allSatisfy { $0 == " " || ("a"..."z").contains($0) } },
                      "test phrases must need no shift and no accent menu")
    }

    private let letters = KeyboardLayout(page: .letters, metrics: .forSize(.two, width: 440, compactHeight: false), showsGlobe: false)

    private func tap(_ session: inout TapTestSession, on id: String) throws -> TapTestSession.Outcome? {
        let key = try XCTUnwrap(letters.key(id: id))
        return session.record(hit: key, point: CGPoint(x: key.frame.midX, y: key.frame.midY), in: letters)
    }

    func test_session_recordsEachTap_andFinishesAfterTheLastLetter() throws {
        var session = TapTestSession(phrases: ["ab", "c"], startedAt: Date())
        XCTAssertEqual(try tap(&session, on: "a"), .next)
        XCTAssertEqual(try tap(&session, on: "x"), .next, "a miss still moves on")
        XCTAssertEqual(try tap(&session, on: "c"), .finished)
        XCTAssertNil(try tap(&session, on: "c"))
        XCTAssertEqual(session.records.map(\.hit), ["a", "x", "c"])
        XCTAssertEqual(session.records.map(\.expected), ["a", "b", "c"])
    }

    func test_session_barTap_isRecordedAsAMiss() {
        var session = TapTestSession(phrases: ["q"], startedAt: Date())
        XCTAssertEqual(session.record(hit: nil, point: CGPoint(x: 20, y: 30), in: letters), .finished)
        XCTAssertEqual(session.records.first?.isUpDownMiss, true)
    }

    func test_session_fiveMissesInARow_stopTheTest_andAreNotKept() throws {
        var session = TapTestSession(phrases: ["abcdefghij"], startedAt: Date())
        for id in ["a", "b", "c"] { XCTAssertEqual(try tap(&session, on: id), .next) }
        for _ in 0..<4 { XCTAssertEqual(try tap(&session, on: "m"), .next) }
        XCTAssertEqual(try tap(&session, on: "m"), .stoppedForRealTyping)
        XCTAssertEqual(session.records.map(\.hit), ["a", "b", "c"], "the five misses look like real typing and are dropped")
    }

    func test_session_aChanceHitInRealTyping_doesNotKeepWhatCameBefore() throws {
        var session = TapTestSession(phrases: ["abcdefghijklmnop"], startedAt: Date())
        for id in ["a", "b", "c", "d"] { _ = try tap(&session, on: id) }
        // Real typing with the test left on: one tap happens to match the expected "g".
        for id in ["x", "x", "g", "x", "x", "x", "x"] { XCTAssertEqual(try tap(&session, on: id), .next) }
        XCTAssertEqual(try tap(&session, on: "x"), .stoppedForRealTyping)
        XCTAssertEqual(session.records.map(\.hit), ["a", "b", "c", "d"])
    }

    func test_session_fourMissesThenAHit_keepsEverything() throws {
        var session = TapTestSession(phrases: ["abcdefghij"], startedAt: Date())
        for _ in 0..<4 { XCTAssertEqual(try tap(&session, on: "m"), .next) }
        XCTAssertEqual(try tap(&session, on: "e"), .next)
        for _ in 0..<4 { XCTAssertEqual(try tap(&session, on: "m"), .next) }
        XCTAssertEqual(session.records.count, 9)
    }

    func test_session_earlyEnd_dropsEverythingAfterTheLastThreeHitsInARow() throws {
        var session = TapTestSession(phrases: ["abcdefghijklmnopqrstuvwxyz"], startedAt: Date())
        for id in ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l"] { _ = try tap(&session, on: id) }
        for id in ["h", "o", "l", "a"] { _ = try tap(&session, on: id) }   // "hola" typed for real, then the X
        XCTAssertEqual(try XCTUnwrap(session.recordsToSave(completed: false)).count, 12)
    }

    func test_session_earlyEnd_withoutThreeHitsInARow_savesNothing() throws {
        var session = TapTestSession(phrases: ["abcdefghijklmnopqrstuvwxyz"], startedAt: Date())
        for id in ["a", "b", "x", "d", "e", "x", "g", "h", "x", "j", "k", "x"] { _ = try tap(&session, on: id) }
        XCTAssertNil(session.recordsToSave(completed: false))
    }

    func test_session_finishedRun_dropsRealTypingAtTheEnd() throws {
        var session = TapTestSession(phrases: ["abcdefgh"], startedAt: Date())
        for id in ["a", "b", "c", "d"] { _ = try tap(&session, on: id) }
        // Real typing finishes the test. Each tap lands right next to the expected key (e f g h), so
        // only the three-hits rule can drop them, not the wild-tap rule.
        for id in ["r", "d", "f"] { XCTAssertEqual(try tap(&session, on: id), .next) }
        XCTAssertEqual(try tap(&session, on: "j"), .finished)
        XCTAssertFalse(session.records.suffix(4).contains(where: \.isWild), "the test needs near misses")
        XCTAssertEqual(session.recordsToSave(completed: true)?.map(\.hit), ["a", "b", "c", "d"])
    }

    func test_session_wildTaps_areNeverSaved_nearMissesAre() throws {
        for (stray, kept) in [("p", 11), ("s", 12)] {   // d expected: p is far away, s is next to it
            var session = TapTestSession(phrases: ["abcdefghijkl"], startedAt: Date())
            for id in ["a", "b", "c", stray, "e", "f", "g", "h", "i", "j", "k", "l"] { _ = try tap(&session, on: id) }
            let saved = try XCTUnwrap(session.recordsToSave(completed: true))
            XCTAssertEqual(saved.count, kept, stray)
            XCTAssertEqual(saved.contains { $0.hit == stray }, stray == "s")
        }
    }

    func test_session_savingRule() throws {
        var finished = TapTestSession(phrases: ["abc"], startedAt: Date())
        for id in ["a", "b", "c"] { _ = try tap(&finished, on: id) }
        XCTAssertEqual(finished.recordsToSave(completed: true)?.count, 3, "a finished run needs no minimum")
        var nothingTrusted = TapTestSession(phrases: ["ab"], startedAt: Date())
        for id in ["x", "x"] { _ = try tap(&nothingTrusted, on: id) }
        XCTAssertNil(nothingTrusted.recordsToSave(completed: true), "no three hits in a row: nothing to save")
        var nine = TapTestSession(phrases: ["abcdefghijk"], startedAt: Date())
        for id in ["a", "b", "c", "d", "e", "f", "g", "h", "i"] { _ = try tap(&nine, on: id) }
        XCTAssertNil(nine.recordsToSave(completed: false), "9 taps")
        var ten = TapTestSession(phrases: ["abcdefghijk"], startedAt: Date())
        for id in ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"] { _ = try tap(&ten, on: id) }
        XCTAssertEqual(ten.recordsToSave(completed: false)?.count, 10, "10 taps")
    }

    func test_tapRecord_offsetsFromTheKeyCentre() {
        let q = key("q", row: 0, x: 100, y: 60)
        let centre = TapRecord(expected: q, hit: q, point: CGPoint(x: 120, y: 80))
        XCTAssertEqual(centre.dx, 0)
        XCTAssertEqual(centre.dy, 0)
        let low = TapRecord(expected: q, hit: q, point: CGPoint(x: 130, y: 100))
        XCTAssertEqual(low.dx, 0.25)
        XCTAssertEqual(low.dy, 0.5)
        XCTAssertFalse(low.isMiss)
    }

    func test_summary_splitsMissesAndLeavesTheSpaceBarOutOfTheAverages() {
        let q = key("q", row: 0, y: 60), w = key("w", row: 0, x: 46, y: 60), a = key("a", row: 1, y: 112)
        let space = LaidOutKey(id: "space", kind: .space, frame: CGRect(x: 0, y: 270, width: 200, height: 40), row: 3)
        let records = [
            TapRecord(expected: q, hit: q, point: CGPoint(x: 20, y: 80 + 8)),    // 0.2 low
            TapRecord(expected: q, hit: w, point: CGPoint(x: 44, y: 80)),        // sideways miss
            TapRecord(expected: q, hit: a, point: CGPoint(x: 20, y: 110)),       // up/down miss, 0.75 low
            TapRecord(expected: space, hit: space, point: CGPoint(x: 199, y: 290)),
        ]
        let summary = TapTestSummary(records: records, keySize: 2, keyHeight: 44)
        XCTAssertEqual(summary.taps, 4)
        XCTAssertEqual(summary.misses, 2)
        XCTAssertEqual(summary.upDownMisses, 1)
        XCTAssertEqual(summary.sidewaysMisses, 1)
        XCTAssertEqual(summary.meanDY, (0.2 + 0 + 0.75) / 3, accuracy: 1e-9)
        XCTAssertEqual(summary.meanDX, (0 + 0.6 + 0) / 3, accuracy: 1e-9)
        XCTAssertTrue(summary.line.hasPrefix("Tap test, key size 2 (44 pt keys): 4 taps, 2 missed (1 up/down, 1 sideways)."), summary.line)
        XCTAssertTrue(summary.line.hasSuffix("On average taps land 32% of a key too low and 20% too far right."), summary.line)
        XCTAssertEqual(summary.barLine, "Size 2: 2 of 4 taps missed (1 up/down). Taps land 32% low, 20% right.")
    }

    func test_summary_deadCentre() {
        let q = key("q", row: 0, y: 60)
        let summary = TapTestSummary(records: [TapRecord(expected: q, hit: q, point: CGPoint(x: 20, y: 80))], keySize: 3, keyHeight: 48)
        XCTAssertTrue(summary.line.hasSuffix("land dead centre up and down and dead centre sideways."), summary.line)
        XCTAssertEqual(summary.barLine, "Size 3: 0 of 1 taps missed (0 up/down). Taps land centred up/down, centred sideways.")
    }

    func test_summary_highAndLeft() {
        let q = key("q", row: 0, y: 60)
        let summary = TapTestSummary(records: [TapRecord(expected: q, hit: q, point: CGPoint(x: 10, y: 70))], keySize: 4, keyHeight: 52)
        XCTAssertTrue(summary.line.hasSuffix("land 25% of a key too high and 25% too far left."), summary.line)
        XCTAssertEqual(summary.barLine, "Size 4: 0 of 1 taps missed (0 up/down). Taps land 25% high, 25% left.")
    }

    func test_summary_withNoTaps() {
        XCTAssertEqual(TapTestSummary(records: [], keySize: 1, keyHeight: 40).line, "Tap test, key size 1 (40 pt keys): no taps")
        XCTAssertEqual(TapTestSummary(records: [], keySize: 1, keyHeight: 40).barLine, "Size 1: no taps")
    }

    func test_tapOnTheBar_isAnUpDownMiss() {
        let q = key("q", row: 0, y: 60)
        let record = TapRecord(expected: q, hit: nil, point: CGPoint(x: 20, y: 30))
        XCTAssertTrue(record.isMiss)
        XCTAssertTrue(record.isUpDownMiss)
    }

    func test_file_savesRealGeometry_andNeverOverwrites() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let layout = KeyboardLayout(page: .letters, metrics: .forSize(.three, width: 440, compactHeight: false), showsGlobe: false)
        let q = try XCTUnwrap(layout.key(id: "q"))
        let records = [TapRecord(expected: q, hit: q, point: CGPoint(x: q.frame.midX, y: q.frame.maxY))]
        let file = TapTestFile(build: "4", startedAt: Date(timeIntervalSince1970: 0), finishedAt: Date(timeIntervalSince1970: 60),
                               completed: false, layout: layout,
                               summary: TapTestSummary(records: records, keySize: 3, keyHeight: 48), records: records)
        let first = try file.save(in: folder)
        let second = try file.save(in: folder)
        XCTAssertNotEqual(first, second)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = try decoder.decode(TapTestFile.self, from: Data(contentsOf: first))
        XCTAssertEqual(loaded, file)
        XCTAssertEqual(loaded.keyFrames["q"], [q.frame.minX, q.frame.minY, q.frame.width, q.frame.height].map(Double.init))
        XCTAssertEqual(loaded.keyFrames.count, layout.keys.count)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}
