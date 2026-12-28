import CoreGraphics
import XCTest
@testable import SpikeKit

/// Build 29: split keys on the iPhone Duo's inner screen. iOS gives this keyboard 655 pt of that screen
/// upright and 801 sideways.
final class SplitKeysTests: XCTestCase {
    private let innerWidths: [CGFloat] = [655, 669, 801, 951]
    private let narrowWidths: [CGFloat] = [320, 393, 402, 440, 452, 466, 599]
    private let splits: [SplitKeys] = [.small, .big]

    private func metrics(_ split: SplitKeys, width: CGFloat = 801, size: KeySize = .two,
                         compact: Bool = false) -> KeyboardMetrics {
        .forSize(size, width: width, compactHeight: compact, split: split)
    }

    private func layout(_ split: SplitKeys, width: CGFloat = 801, page: KeyboardPage = .letters, size: KeySize = .two,
                        globe: Bool = false, compact: Bool = false) -> KeyboardLayout {
        KeyboardLayout(page: page, metrics: metrics(split, width: width, size: size, compact: compact), showsGlobe: globe)
    }

    private func frame(_ layout: KeyboardLayout, _ id: String) throws -> CGRect {
        try XCTUnwrap(layout.key(id: id), id).frame
    }

    /// Every inner width, split choice, key size, page and globe (the inner screen is never low).
    private func allSplitLayouts() -> [KeyboardLayout] {
        innerWidths.flatMap { width in splits.flatMap { split in KeySize.allCases.flatMap { size in
            KeyboardPage.allCases.flatMap { page in [false, true].map { globe in
                layout(split, width: width, page: page, size: size, globe: globe)
            } }
        } } }
    }

    // MARK: Beta 38: the bar's split button

    func test_toggled_splitKeysBecomeWhole_wholeKeysGoBackToTheLastSize() {
        for size in splits {
            XCTAssertEqual(size.toggled(lastSize: size), .off)
            XCTAssertEqual(SplitKeys.off.toggled(lastSize: size), size)
        }
        XCTAssertEqual(SplitKeys.small.toggled(lastSize: .big), .off, "split now: always whole, whatever was remembered")
    }

    func test_toggled_neverSplitBefore_splitsSmall_neverStaysWhole() {
        XCTAssertEqual(SplitKeys.off.toggled(lastSize: nil), .small)
        XCTAssertEqual(SplitKeys.off.toggled(lastSize: .off), .small)
    }

    /// The button shows exactly where a tap on it would change the keys.
    func test_canSplit_isWhereTheKeysReallySplit() {
        XCTAssertTrue(KeyboardMetrics.canSplit(width: 600, compactHeight: false))
        XCTAssertFalse(KeyboardMetrics.canSplit(width: 599, compactHeight: false))
        XCTAssertFalse(KeyboardMetrics.canSplit(width: 801, compactHeight: true), "a low screen")
        for width in innerWidths + narrowWidths {
            for compact in [false, true] {
                XCTAssertEqual(KeyboardMetrics.canSplit(width: width, compactHeight: compact),
                               metrics(.small, width: width, compact: compact).isSplit, "\(width), low: \(compact)")
            }
        }
    }

    // MARK: Off, or too narrow: nothing changes

    func test_offOrNarrow_isTheWholeKeyboard_exactly() {
        for width in innerWidths + narrowWidths {
            for size in KeySize.allCases {
                for compact in [false, true] {
                    let whole = KeyboardMetrics.forSize(size, width: width, compactHeight: compact)
                    XCTAssertEqual(metrics(.off, width: width, size: size, compact: compact), whole)
                    XCTAssertFalse(whole.isSplit)
                    if width < KeyboardMetrics.splitMinimumWidth {
                        for split in splits {
                            XCTAssertEqual(metrics(split, width: width, size: size, compact: compact), whole, "\(width)")
                        }
                    }
                }
            }
        }
        // A low screen never splits, however wide: an iPhone held sideways (iOS may give it ~800 pt).
        for width: CGFloat in [801, 806, 951] {
            for split in splits {
                XCTAssertEqual(metrics(split, width: width, compact: true),
                               KeyboardMetrics.forSize(.two, width: width, compactHeight: true), "\(width)")
            }
        }
        // With the screen's width too (the Duo's outer screen, build 22's margins).
        XCTAssertEqual(KeyboardMetrics.forSize(.two, width: 452, compactHeight: false, screenWidth: 466, split: .big),
                       KeyboardMetrics.forSize(.two, width: 452, compactHeight: false, screenWidth: 466))
    }

    // MARK: The halves

    func test_split_keepsEveryKey_andTheRowsAsTheIPadCutsThem() throws {
        let split = layout(.small)
        XCTAssertTrue(split.metrics.isSplit)
        let ids = split.keys.map(\.id)
        let whole = KeyboardLayout(page: .letters, metrics: .forSize(.two, width: 801, compactHeight: false), showsGlobe: false)
        XCTAssertEqual(Set(ids), Set(whole.keys.map(\.id)).union([KeyboardLayout.splitSpaceID]))
        XCTAssertEqual(Set(ids).count, ids.count, "ids stay unique (the key views are kept by id)")
        let middle = split.metrics.width / 2
        func side(_ row: Int) -> (left: [String], right: [String]) {
            let keys = split.keys.filter { $0.row == row }
            return (keys.filter { $0.frame.midX < middle }.map(\.id), keys.filter { $0.frame.midX > middle }.map(\.id))
        }
        XCTAssertEqual(side(0).left, ["q", "w", "e", "r", "t"])
        XCTAssertEqual(side(0).right, ["y", "u", "i", "o", "p"])
        XCTAssertEqual(side(1).left, ["a", "s", "d", "f", "g"])
        XCTAssertEqual(side(1).right, ["h", "j", "k", "l"])
        XCTAssertEqual(side(2).left, ["shift", "z", "x", "c", "v"])
        XCTAssertEqual(side(2).right, ["b", "n", "m", "delete"])
        XCTAssertEqual(side(3).left, ["page-numbers", "hide", "space"])
        XCTAssertEqual(side(3).right, [KeyboardLayout.splitSpaceID, "return"])
        XCTAssertEqual(layout(.small, globe: true).keys.filter { $0.row == 3 }.map(\.id),
                       ["page-numbers", "globe", "hide", "space", KeyboardLayout.splitSpaceID, "return"])
    }

    func test_split_halvesSitAtTheSides_withTheRoomBetween() throws {
        for width in innerWidths {
            for split in splits {
                let laid = layout(split, width: width)
                let m = laid.metrics
                XCTAssertEqual(try frame(laid, "q").minX, KeyboardMetrics.splitSideInset, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "p").maxX, width - KeyboardMetrics.splitSideInset, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "shift").minX, KeyboardMetrics.splitSideInset, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "delete").maxX, width - KeyboardMetrics.splitSideInset, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "return").maxX, width - KeyboardMetrics.splitSideInset, accuracy: 0.001)
                XCTAssertEqual(m.unit, min(split.keyWidth!, (width - 4 - 54 - KeyboardMetrics.splitMinimumGap) / 10),
                               accuracy: 0.001, "\(split) at \(width)")
                XCTAssertGreaterThanOrEqual(m.splitGap, KeyboardMetrics.splitMinimumGap - 0.001)
                // The room between the halves, row by row (the space bar is cut under g/v and h/b).
                XCTAssertEqual(try frame(laid, "y").minX - frame(laid, "t").maxX, m.keyGap + m.splitGap, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "h").minX - frame(laid, "g").maxX, m.keyGap + m.splitGap, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "b").minX - frame(laid, "v").maxX, m.keyGap + m.splitGap, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "space").maxX, try frame(laid, "v").maxX, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, KeyboardLayout.splitSpaceID).minX, try frame(laid, "b").minX, accuracy: 0.001)
                // Beta 47: to the end of m, and a small return after it.
                XCTAssertEqual(try frame(laid, KeyboardLayout.splitSpaceID).maxX, try frame(laid, "m").maxX, accuracy: 0.001)
                XCTAssertEqual(try frame(laid, "return").minX, try frame(laid, "m").maxX + m.keyGap, accuracy: 0.001)
            }
        }
        // Small keys are the outer screen's size; big ones wider; both as tall as the key size says.
        XCTAssertEqual(layout(.small).metrics.unit, 40, accuracy: 0.001)
        XCTAssertEqual(layout(.big).metrics.unit, 48, accuracy: 0.001)
        XCTAssertEqual(try frame(layout(.big, size: .four), "q").height, KeySize.four.keyHeight)
        // Upright on the inner screen (655 pt) big keys still fit with 117 pt between the halves; on a
        // keyboard just wide enough to split they narrow so the halves stay 100 pt apart.
        XCTAssertEqual(layout(.big, width: 655).metrics.unit, 48, accuracy: 0.001)
        XCTAssertEqual(layout(.big, width: 655).metrics.splitGap, 117, accuracy: 0.001)
        XCTAssertEqual(layout(.big, width: 600).metrics.unit, (600 - 4 - 54 - 100) / 10, accuracy: 0.001)
        XCTAssertEqual(layout(.big, width: 600).metrics.splitGap, 100, accuracy: 0.001)
    }

    func test_split_everyLayout_keysInside_noOverlap_inOrder_heightUnchanged() {
        for laid in allSplitLayouts() {
            let m = laid.metrics
            let context = "\(laid.page) at \(m.width), keys \(m.keyHeight), globe \(laid.showsGlobe)"
            XCTAssertTrue(m.isSplit, context)
            XCTAssertEqual(m.totalHeight, KeyboardMetrics.forSize(KeySize.allCases.first { $0.keyHeight == m.keyHeight } ?? .one,
                                                                 width: m.width, compactHeight: false).totalHeight,
                           context)
            for row in 0..<4 {
                let keys = laid.keys.filter { $0.row == row }
                for (a, b) in zip(keys, keys.dropFirst()) {
                    XCTAssertLessThanOrEqual(a.frame.maxX, b.frame.minX - m.keyGap + 0.001, "\(a.id)|\(b.id) \(context)")
                }
                for key in keys {
                    XCTAssertGreaterThanOrEqual(key.frame.minX, KeyboardMetrics.splitSideInset - 0.001, "\(key.id) \(context)")
                    XCTAssertLessThanOrEqual(key.frame.maxX, m.width - KeyboardMetrics.splitSideInset + 0.001, "\(key.id) \(context)")
                    XCTAssertGreaterThan(key.frame.width, 20, "\(key.id) \(context)")
                }
            }
        }
    }

    // MARK: Which key a touch means

    func test_split_aTouchBetweenTheHalves_typesNothing_besideAKeyItTypesThatKey() throws {
        for laid in allSplitLayouts() {
            let m = laid.metrics
            for row in 0..<4 {
                let keys = laid.keys.filter { $0.row == row }
                let y = m.rowTop(row) + m.keyHeight / 2
                // The widest gap in the row is the room between the halves.
                guard let (inner, outer) = zip(keys, keys.dropFirst()).max(by: {
                    ($0.1.frame.minX - $0.0.frame.maxX) < ($1.1.frame.minX - $1.0.frame.maxX)
                }) else { continue }
                let context = "row \(row), \(laid.page) at \(m.width)"
                XCTAssertGreaterThan(outer.frame.minX - inner.frame.maxX, 2 * m.splitReach, context)
                let middle = CGPoint(x: (inner.frame.maxX + outer.frame.minX) / 2, y: y)
                XCTAssertNil(laid.key(at: middle), context)
                XCTAssertTrue(laid.isBetweenHalves(middle), context)
                XCTAssertEqual(laid.key(at: CGPoint(x: inner.frame.maxX + m.splitReach - 1, y: y))?.id, inner.id, context)
                XCTAssertNil(laid.key(at: CGPoint(x: inner.frame.maxX + m.splitReach + 1, y: y)), context)
                XCTAssertEqual(laid.key(at: CGPoint(x: outer.frame.minX - m.splitReach + 1, y: y))?.id, outer.id, context)
                XCTAssertNil(laid.key(at: CGPoint(x: outer.frame.minX - m.splitReach - 1, y: y)), context)
                // Every key's own middle types it; the far edges still type the row's end keys.
                for key in keys {
                    XCTAssertEqual(laid.key(at: CGPoint(x: key.frame.midX, y: y))?.id, key.id, context)
                    XCTAssertFalse(laid.isBetweenHalves(CGPoint(x: key.frame.midX, y: y)), context)
                }
                XCTAssertEqual(laid.key(at: CGPoint(x: 0, y: y))?.id, keys.first?.id, context)
                XCTAssertEqual(laid.key(at: CGPoint(x: m.width, y: y))?.id, keys.last?.id, context)
            }
            XCTAssertFalse(laid.isBetweenHalves(CGPoint(x: m.width / 2, y: 1)), "the bar is never between the halves")
        }
    }

    func test_split_touchAreas_matchWhatATouchTypes() throws {
        for laid in allSplitLayouts() where laid.page == .letters {
            for key in laid.keys {
                let area = laid.touchArea(for: key)
                for x in stride(from: area.minX + 0.5, through: area.maxX - 0.5, by: 3) {
                    XCTAssertEqual(laid.key(at: CGPoint(x: x, y: area.midY))?.id, key.id, "\(key.id) at \(x)")
                }
                for x in [area.minX - 1, area.maxX + 1] where x > 0 && x < laid.metrics.width {
                    XCTAssertNotEqual(laid.key(at: CGPoint(x: x, y: area.midY))?.id, key.id, "\(key.id) at \(x)")
                }
            }
        }
    }

    func test_whole_touchAreas_unchanged() {
        // The reach only limits split keys: on whole ones every area still meets its neighbours'.
        let whole = KeyboardLayout(page: .letters, metrics: .forSize(.two, width: 801, compactHeight: false), showsGlobe: true)
        for row in 0..<4 {
            let keys = whole.keys.filter { $0.row == row }
            for (a, b) in zip(keys, keys.dropFirst()) {
                XCTAssertEqual(whole.touchArea(for: a).maxX, whole.touchArea(for: b).minX, accuracy: 0.001)
            }
            XCTAssertEqual(whole.touchArea(for: keys[0]).minX, 0)
            XCTAssertEqual(whole.touchArea(for: keys[keys.count - 1]).maxX, 801)
        }
        XCTAssertFalse(whole.isBetweenHalves(CGPoint(x: 400, y: 100)))
    }

    // MARK: Swipes, autocorrect, the tap test and the tap fix

    func test_split_swipeFrame_putsEveryLetterWhereTheWordPathsExpectIt_andClosesTheRoom() throws {
        let keys = SwipeKeys.qwerty
        for laid in allSplitLayouts() where laid.page == .letters {
            let swipeFrame = try XCTUnwrap(SwipeFrame(layout: laid))
            for key in laid.keys {
                guard case .character(let text) = key.kind, let letter = text.first,
                      let code = keys.code(for: letter) else { continue }
                let point = swipeFrame.keyPoint(CGPoint(x: key.frame.midX, y: key.frame.midY))
                XCTAssertEqual(point.x, keys.centres[Int(code)].x, accuracy: 0.02, "\(letter) at \(laid.metrics.width)")
                XCTAssertEqual(point.y, keys.centres[Int(code)].y, accuracy: 0.02, "\(letter) at \(laid.metrics.width)")
            }
            // Across the room the decoder's x never goes back, and the room adds at most a key of travel.
            let t = try frame(laid, "t"), y = try frame(laid, "y")
            var last = -Float.infinity
            for x in stride(from: t.midX, through: y.midX, by: 1) {
                let now = swipeFrame.keyPoint(CGPoint(x: x, y: t.midY)).x
                XCTAssertGreaterThanOrEqual(now, last - 0.0001)
                last = now
            }
            XCTAssertEqual(swipeFrame.keyPoint(CGPoint(x: y.midX, y: t.midY)).x - swipeFrame.keyPoint(CGPoint(x: t.midX, y: t.midY)).x,
                           1, accuracy: 0.02)
        }
    }

    func test_split_aSwipeAcrossTheRoom_readsTheSameWordAsOnWholeKeys() throws {
        let lexicon = SwipeLexicon(words: [("hola", 140), ("gracias", 150), ("the", 222), ("they", 180), ("you", 200),
                                           ("bueno", 150), ("world", 150), ("tu", 160), ("yo", 170), ("hoy", 120)]
            .map { SwipeWord($0.0, frequency: $0.1, languages: .spanish) })
        let decoder = SwipeDecoder(lexicons: [lexicon])
        for split in splits {
            for width: CGFloat in [655, 801] {
                let laid = layout(split, width: width)
                let swipeFrame = try XCTUnwrap(SwipeFrame(layout: laid))
                for word in ["hola", "gracias", "the", "they", "you", "bueno", "world", "hoy"] {
                    // A finger through the middle of each key on the split keys, ten points per stretch.
                    var points: [KeyPoint] = []
                    var from: CGPoint?
                    for character in word {
                        let key = try frame(laid, String(character))
                        let to = CGPoint(x: key.midX, y: key.midY)
                        if let start = from {
                            for step in 1...10 {
                                let part = CGFloat(step) / 10
                                points.append(swipeFrame.keyPoint(CGPoint(x: start.x + (to.x - start.x) * part,
                                                                     y: start.y + (to.y - start.y) * part)))
                            }
                        } else {
                            points.append(swipeFrame.keyPoint(to))
                        }
                        from = to
                    }
                    XCTAssertEqual(decoder.decode(points).first?.word, word, "\(word), \(split) at \(width)")
                }
            }
        }
    }

    /// Review of build 29: a swipe starting or ending beside t, h or b (within the half key where a tap
    /// still types that key) must read as that key, not as y, g or v across the room.
    func test_split_aSwipeFromBesideAnInnerKey_isReadAsThatKey() throws {
        let pairs: [(String, String)] = [("to", "yo"), ("ten", "yen"), ("hot", "got"), ("have", "gave"),
                                         ("hola", "gola"), ("ban", "van"), ("bien", "vien"), ("but", "buy"),
                                         ("cat", "cay"), ("yo", "to"), ("got", "hot"), ("van", "ban")]
        var words: [(String, UInt8)] = []
        for (a, b) in pairs { words += [(a, 150), (b, 150)] }
        let decoder = SwipeDecoder(lexicons: [SwipeLexicon(words: words.map { SwipeWord($0.0, frequency: $0.1, languages: .spanish) })])
        for split in splits {
            for width: CGFloat in [655, 801] {
                let laid = layout(split, width: width)
                let swipeFrame = try XCTUnwrap(SwipeFrame(layout: laid))
                let m = laid.metrics
                for (word, _) in pairs {
                    let letters = word.map(String.init)
                    // Each stop at its key's middle, but the first and last pushed toward the room by
                    // (reach - 2) pt when that key is beside it (t, g, v push right; y, h, b push left).
                    func stop(_ index: Int) throws -> CGPoint {
                        let key = try frame(laid, letters[index])
                        var point = CGPoint(x: key.midX, y: key.midY)
                        if index == 0 || index == letters.count - 1 {
                            let push = key.width / 2 + m.splitReach - 2
                            if ["t", "g", "v"].contains(letters[index]) { point.x += push }
                            if ["y", "h", "b"].contains(letters[index]) { point.x -= push }
                        }
                        return point
                    }
                    let first = try stop(0)
                    XCTAssertEqual(laid.key(at: first)?.id, letters[0], "a tap there types \(letters[0])")
                    var points = [swipeFrame.keyPoint(first)]
                    var from = first
                    for index in 1..<letters.count {
                        let to = try stop(index)
                        for step in 1...10 {
                            let part = CGFloat(step) / 10
                            points.append(swipeFrame.keyPoint(CGPoint(x: from.x + (to.x - from.x) * part,
                                                                      y: from.y + (to.y - from.y) * part)))
                        }
                        from = to
                    }
                    XCTAssertEqual(decoder.decode(points).first?.word, word, "\(word), \(split) at \(width)")
                }
            }
        }
    }

    func test_split_autocorrectSeesTheKeysWhereTheyAre() throws {
        let laid = layout(.small)
        let letters = LetterKeys(metrics: laid.metrics)
        for key in laid.keys where key.isCharacter {
            guard case .character(let text) = key.kind, let letter = text.first else { continue }
            XCTAssertEqual(letters.centre(of: letter), CGPoint(x: key.frame.midX, y: key.frame.midY), String(letter))
        }
        // A half-typed word's taps follow their letters from whole keys onto split ones and back.
        let whole = LetterKeys(metrics: .forSize(.two, width: 801, compactHeight: false))
        let onT = try XCTUnwrap(whole.centre(of: "t"))
        let moved = try XCTUnwrap(whole.point(CGPoint(x: onT.x + 3, y: onT.y), typed: "t", on: letters))
        XCTAssertEqual(laid.key(at: moved)?.id, "t")
    }

    func test_tapTest_eitherSpaceBarIsTheSpace() throws {
        let laid = layout(.small)
        var run = TapTestSession(phrases: ["a b"], startedAt: Date())
        let a = try frame(laid, "a"), right = try XCTUnwrap(laid.key(id: KeyboardLayout.splitSpaceID))
        _ = run.record(hit: laid.key(id: "a"), point: CGPoint(x: a.midX, y: a.midY), in: laid)
        _ = run.record(hit: right, point: CGPoint(x: right.frame.midX, y: right.frame.midY), in: laid)
        XCTAssertEqual(run.records.map(\.expected), ["a", "space"])
        XCTAssertEqual(run.records.map(\.hit), ["a", "space"])
        XCTAssertFalse(run.records[1].isMiss)
        XCTAssertEqual(run.records[1].dx, 0, accuracy: 0.001, "measured from the space bar that was hit")
        // A tap between the halves is a sideways miss on its row, not one onto the bar.
        var gap = TapTestSession(phrases: ["t"], startedAt: Date())
        let t = try frame(laid, "t"), y = try frame(laid, "y")
        let between = CGPoint(x: (t.maxX + y.minX) / 2, y: t.midY)
        XCTAssertTrue(laid.isBetweenHalves(between))
        _ = gap.record(hit: nil, point: between, in: laid)
        let gapTap = try XCTUnwrap(gap.records.first)
        XCTAssertTrue(gapTap.isMiss)
        XCTAssertFalse(gapTap.isUpDownMiss)
        XCTAssertEqual(gapTap.hitRow, 0)
        // A space aimed at the right bar but landing beside it is measured from the right bar.
        var near = TapTestSession(phrases: [" "], startedAt: Date())
        let besideRight = CGPoint(x: right.frame.minX - 4, y: right.frame.midY)
        _ = near.record(hit: laid.key(at: besideRight), point: besideRight, in: laid)
        XCTAssertFalse(try XCTUnwrap(near.records.first).isWild)
        // A letter landing on a space bar is still a miss.
        var other = TapTestSession(phrases: ["b"], startedAt: Date())
        _ = other.record(hit: right, point: CGPoint(x: right.frame.midX, y: right.frame.midY), in: laid)
        XCTAssertTrue(try XCTUnwrap(other.records.first).isMiss)
    }

    func test_tapFix_isKeptApart_forSplitKeys() throws {
        let suite = "SplitKeysTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let whole = TapCalibration(dy: 0.2, dxLeft: 0.1, dxRight: -0.1, taps: 40)
        let split = TapCalibration(dy: -0.1, dxLeft: 0.05, dxRight: 0.05, taps: 35)
        whole.save(for: .two, width: 801, to: defaults)
        XCTAssertNil(TapCalibration.load(for: .two, width: 801, splitKeyWidth: 40, from: defaults),
                     "a habit on whole keys isn't used on split ones")
        split.save(for: .two, width: 801, splitKeyWidth: 40, to: defaults)
        XCTAssertEqual(TapCalibration.load(for: .two, width: 801, from: defaults), whole)
        XCTAssertEqual(TapCalibration.load(for: .two, width: 801, splitKeyWidth: 40, from: defaults), split)
        XCTAssertNil(TapCalibration.load(for: .two, width: 801, splitKeyWidth: 48, from: defaults), "small and big keys apart")
        TapCalibration.reset(for: .two, width: 801, splitKeyWidth: 40, in: defaults)
        XCTAssertNil(TapCalibration.load(for: .two, width: 801, splitKeyWidth: 40, from: defaults))
        XCTAssertEqual(TapCalibration.load(for: .two, width: 801, from: defaults), whole, "resetting split leaves whole")
        XCTAssertEqual(layout(.small).metrics.splitKeyWidth, 40)
        XCTAssertEqual(layout(.big).metrics.splitKeyWidth, 48)
        XCTAssertNil(layout(.off).metrics.splitKeyWidth)
    }
}
