import XCTest
@testable import SpikeKit

/// Beta 21: the neural swipe decoder's parts that run without the network: the word tree, the search,
/// and the swipe as the network reads it. The network's output here is made up (a word spelled out
/// moment by moment); how well real swipes are read was measured on public recordings, where this code
/// matched the Python test of FUTO Swipe to the swipe.
final class NeuralSwipeTests: XCTestCase {
    private let keys = SwipeKeys.qwerty

    private let words: [(String, UInt8)] = [
        ("pero", 170), ("perro", 120), ("caro", 110), ("carro", 105), ("casa", 150), ("cosa", 150),
        ("caso", 140), ("hola", 140), ("que", 220), ("para", 190), ("por", 195), ("si", 190), ("sí", 150),
        ("gracias", 150), ("cipote", 60), ("asi", 120), ("así", 160),
    ]

    private func lexicon(_ list: [(String, UInt8)], _ languages: SwipeLanguages = .spanish) -> SwipeLexicon {
        SwipeLexicon(words: list.map { SwipeWord($0.0, frequency: $0.1, languages: languages) })
    }

    /// Made-up network output for 32 moments spelling `word`'s keys: each key holds a run of moments
    /// (likelihood 0.9), with blanks between some of them; everything else shares what's left.
    private func spelled(_ word: String, sure: Float = 0.9) -> [Float] {
        let path = keys.path(for: word) ?? []
        let width = keys.letters.count + 1
        let frames = 32
        var classes: [Int] = []
        let each = max(1, (frames - path.count) / max(1, path.count))
        for (index, key) in path.enumerated() {
            classes += Array(repeating: Int(key), count: each)
            if index.isMultiple(of: 2) { classes.append(width - 1) }
        }
        while classes.count < frames { classes.append(width - 1) }
        classes = Array(classes.prefix(frames))
        let rest = log((1 - sure) / Float(width - 1)), likely = log(sure)
        var emissions = [Float](repeating: rest, count: frames * width)
        for (frame, wanted) in classes.enumerated() { emissions[frame * width + wanted] = likely }
        return emissions
    }

    private func decoder(_ sources: [SwipeLexicon]) -> NeuralSwipeDecoder {
        NeuralSwipeDecoder(sources: sources.map { ($0, SwipeTrie(lexicon: $0)) })
    }

    /// The node a key path ends at, walking down from the root.
    private func node(for path: [UInt8], in trie: SwipeTrie) -> Int? {
        trie.data.withUnsafeBytes { raw -> Int? in
            var node = 0
            for key in path {
                let first = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: trie.firstChildAt + node * 4, as: UInt32.self)))
                let count = Int(raw[trie.childCountAt + node])
                guard let child = (first..<(first + count)).first(where: { raw[trie.keyAt + $0] == key }) else { return nil }
                node = child
            }
            return node
        }
    }

    private func group(at node: Int, in trie: SwipeTrie) -> Int32 {
        trie.data.withUnsafeBytes { Int32(bitPattern: UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: trie.groupAt + node * 4, as: UInt32.self))) }
    }

    // MARK: The tree

    func testEveryWordsPathEndsAtItsGroup() {
        let list = lexicon(words)
        let trie = SwipeTrie(lexicon: list)
        XCTAssertTrue(trie.fits(list))
        var groups = Set<Int32>()
        for (word, _) in words {
            guard let path = keys.path(for: word), let end = node(for: path, in: trie) else {
                return XCTFail("\(word): no path in the tree")
            }
            let found = group(at: end, in: trie)
            XCTAssertGreaterThanOrEqual(found, 0, word)
            groups.insert(found)
        }
        // Doubles merge ("pero"/"perro", "caro"/"carro"), accents don't count ("si"/"sí", "asi"/"así").
        XCTAssertEqual(groups.count, trie.groupCount)
        XCTAssertEqual(trie.groupCount, words.count - 4)
        XCTAssertNil(node(for: [UInt8(keys.letters.firstIndex(of: "z")!)], in: trie), "no word starts with z")
    }

    func testTheSavedTreeLoadsAndOnlyForItsList() throws {
        let list = lexicon(words)
        let data = SwipeTrie.serialize(list)
        let loaded = try XCTUnwrap(SwipeTrie(data: data))
        XCTAssertTrue(loaded.fits(list))
        XCTAssertTrue(loaded.matches(list))
        XCTAssertEqual(loaded.nodeCount, SwipeTrie(lexicon: list).nodeCount)
        XCTAssertFalse(loaded.fits(lexicon(words.dropLast())), "a tree for another list must not be used")
        XCTAssertFalse(loaded.matches(lexicon(words.dropLast())))
    }

    /// Review of beta 21: a list remade with other frequencies only keeps every count and its size, but its
    /// groups can be numbered differently (sorted by frequency within a bucket: cosa and casa both run c…a).
    /// `fits` can't see that; `matches` must, or each path would end at the other word's group.
    func testATreeForTheSameWordsNumberedOtherwiseIsCaught() throws {
        let before = lexicon([("cosa", 150), ("casa", 120), ("hola", 100)])
        let after = lexicon([("cosa", 120), ("casa", 150), ("hola", 100)])
        let tree = try XCTUnwrap(SwipeTrie(data: SwipeTrie.serialize(before)))
        XCTAssertTrue(tree.fits(after), "the counts and the size alone can't tell these lists apart")
        XCTAssertNotEqual(SwipeTrie.pathChecksum(of: before), SwipeTrie.pathChecksum(of: after))
        XCTAssertFalse(tree.matches(after))
        XCTAssertTrue(tree.matches(before))
        XCTAssertTrue(SwipeTrie(lexicon: after).matches(after))
    }

    func testADamagedTreeIsRefused() {
        let data = SwipeTrie.serialize(lexicon(words))
        XCTAssertNil(SwipeTrie(data: data.prefix(data.count - 5)), "cut short")
        var wrongMagic = data
        wrongMagic[0] ^= 0xFF
        XCTAssertNil(SwipeTrie(data: wrongMagic))
        // A node's key past the keyboard's keys.
        let trie = SwipeTrie(data: data)!
        var badKey = data
        badKey[trie.keyAt + 1] = 200
        XCTAssertNil(SwipeTrie(data: badKey))
        // A child list running past the end.
        var badChildren = data
        badChildren.replaceSubrange(trie.firstChildAt..<(trie.firstChildAt + 4), with: withUnsafeBytes(of: UInt32(trie.nodeCount).littleEndian) { Data($0) })
        XCTAssertNil(SwipeTrie(data: badChildren))
        // Two children on one key (review of beta 21: a node could then have more children than there are
        // keys, past the search's arrays), or children out of key order.
        let rootFirst = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: trie.firstChildAt, as: UInt32.self))) }
        XCTAssertGreaterThanOrEqual(data[trie.childCountAt], 2)
        var twins = data
        twins[trie.keyAt + rootFirst + 1] = twins[trie.keyAt + rootFirst]
        XCTAssertNil(SwipeTrie(data: twins))
        var swapped = data
        swapped.swapAt(trie.keyAt + rootFirst, trie.keyAt + rootFirst + 1)
        XCTAssertNil(SwipeTrie(data: swapped))
        // An old tree (version 1, no checksum) isn't read.
        var old = data
        old[4] = 1
        XCTAssertNil(SwipeTrie(data: old))
    }

    // MARK: The search

    func testASpelledWordComesFirst() {
        let decoder = decoder([lexicon(words)])
        for word in ["cosa", "hola", "gracias", "para", "cipote"] {
            let found = decoder.decode(emissions: spelled(word), frames: 32)
            XCTAssertEqual(found.first?.word, word, "\(word) → \(found.map(\.word))")
        }
    }

    func testWordsOnOnePathShareItAndGoByFrequency() {
        let found = decoder([lexicon(words)]).decode(emissions: spelled("pero"), frames: 32, limit: 6)
        let pero = found.first { $0.word == "pero" }, perro = found.first { $0.word == "perro" }
        XCTAssertEqual(found.first?.word, "pero", "the more common one first: \(found.map(\.word))")
        XCTAssertNotNil(perro)
        XCTAssertEqual(pero?.path, perro?.path)
        XCTAssertEqual(pero?.fit, perro?.fit)
    }

    func testFirstKeyLimitsTheStart() {
        let c = UInt8(keys.letters.firstIndex(of: "c")!)
        let found = decoder([lexicon(words)]).decode(emissions: spelled("hola"), frames: 32, firstKey: c, limit: 10)
        XCTAssertFalse(found.contains { $0.word.first != "c" }, "\(found.map(\.word))")
    }

    func testDeletedWordsGoDownAndTheWordsBeforeLiftOthers() {
        let decoder = decoder([lexicon(words)])
        let demoted = decoder.decode(emissions: spelled("pero"), frames: 32, demoted: ["pero"])
        XCTAssertEqual(demoted.first?.word, "perro", "\(demoted.map(\.word))")
        let lifted = decoder.decode(emissions: spelled("pero"), frames: 32, bonus: ["perro": 6])
        XCTAssertEqual(lifted.first?.word, "perro", "\(lifted.map(\.word))")
    }

    /// Beta 35: one search gives the line's own best word too, exactly what a decode without the words before puts first.
    func testOwnBest_isTheFirstWordWithoutTheWordsBefore() {
        let decoder = decoder([lexicon(words)])
        for word in ["pero", "hola", "cosa", "casa"] {
            for bonus: [String: Float] in [["perro": 6], ["hola": 2, "hoja": 5], ["cosas": 3, "casa": 1], [:]] {
                for demoted: Set<String> in [[], [word]] {
                    let read = decoder.decodeWithOwn(emissions: spelled(word), frames: 32, limit: 6, bonus: bonus, demoted: demoted)
                    let plain = decoder.decode(emissions: spelled(word), frames: 32, limit: 6, demoted: demoted)
                    XCTAssertEqual(read.found, decoder.decode(emissions: spelled(word), frames: 32, limit: 6, bonus: bonus, demoted: demoted))
                    XCTAssertEqual(read.own?.word, bonus.isEmpty ? nil : plain.first?.word, "\(word) \(bonus) \(demoted)")
                }
            }
        }
    }

    /// Review of beta 21: a personal word on a list word's path (cossa traces c-o-s-a, as cosa does) is
    /// its twin, so the bar offers it first. Each list has its own search, and a search that must drop
    /// partial words (the keyboard's beam of 100 on 252,123 words; here a beam of 3 on a few) gives the
    /// twins a slightly different fit: the path id must come from the keys, not the fit.
    func testAnOwnWordOnAListWordsPathSharesItsPath() {
        let own = SwipeLexicon(words: [SwipeWord("cossa", frequency: 150, languages: .own)])
        var decoder = decoder([lexicon(words), own])
        decoder.settings.beam = 3
        let found = decoder.decode(emissions: spelled("cosa"), frames: 32, limit: 6)
        let cosa = found.first { $0.word == "cosa" }, cossa = found.first { $0.word == "cossa" }
        XCTAssertNotNil(cosa)
        XCTAssertNotNil(cossa)
        XCTAssertNotEqual(cosa?.fit, cossa?.fit, "the case this guards: the two searches' fits differ")
        XCTAssertEqual(cosa?.path, cossa?.path, "\(found.map { "\($0.word) \($0.path) \($0.fit)" })")
        XCTAssertNotEqual(cosa?.path, found.first { $0.word == "casa" }?.path)
    }

    func testOwnWordsAreSearchedToo() {
        let own = SwipeLexicon(words: [SwipeWord("chivo", frequency: 150, languages: .own)])
        let found = decoder([lexicon(words), own]).decode(emissions: spelled("chivo"), frames: 32)
        XCTAssertEqual(found.first?.word, "chivo")
        XCTAssertTrue(found.first?.languages.contains(.own) ?? false)
    }

    func testTheOtherLanguageCostsWhenSet() {
        // Two words on one path ("ss" is one key on the way): the English one far more common.
        var decoder = decoder([SwipeLexicon(words: [SwipeWord("casa", frequency: 100, languages: .spanish),
                                                    SwipeWord("cassa", frequency: 200, languages: .english)])])
        decoder.settings.otherLanguageCost = 0
        XCTAssertEqual(decoder.decode(emissions: spelled("casa"), frames: 32, prefer: .spanish).first?.word, "cassa")
        decoder.settings.otherLanguageCost = 50
        XCTAssertEqual(decoder.decode(emissions: spelled("casa"), frames: 32, prefer: .spanish).first?.word, "casa")
        XCTAssertEqual(decoder.decode(emissions: spelled("casa"), frames: 32).first?.word, "cassa", "no language known: no cost")
    }

    func testWrongSizedOutputGivesNothing() {
        let decoder = decoder([lexicon(words)])
        XCTAssertTrue(decoder.decode(emissions: [0, 1, 2], frames: 32).isEmpty)
        XCTAssertTrue(decoder.decode(emissions: [], frames: 0).isEmpty)
    }

    func testAListLaidOutOnOtherKeysIsLeftOut() {
        let other = SwipeKeys(letters: Array("abc"), centres: [KeyPoint(x: 0, y: 0), KeyPoint(x: 1, y: 0), KeyPoint(x: 2, y: 0)])
        let odd = SwipeLexicon(words: [SwipeWord("cab", frequency: 100, languages: .english)], keys: other)
        let decoder = NeuralSwipeDecoder(sources: [(lexicon(words), SwipeTrie(lexicon: lexicon(words))), (odd, SwipeTrie(lexicon: odd))])
        XCTAssertEqual(decoder.sources.count, 1)
    }

    // MARK: The swipe as the network reads it

    func testFramedMatchesTheRecordingsCanvas() {
        let q = SwipeNetworkInput.framed(keys.centres[keys.letters.firstIndex(of: "q")!])
        XCTAssertEqual(q.x, 0.05, accuracy: 1e-6)
        XCTAssertEqual(q.y, 1.0 / 6, accuracy: 1e-6)
        let m = SwipeNetworkInput.framed(keys.centres[keys.letters.firstIndex(of: "m")!])
        XCTAssertEqual(m.x, 0.05 + 0.1 * 7.5, accuracy: 1e-6)
        XCTAssertEqual(m.y, 5.0 / 6, accuracy: 1e-6)
    }

    func testFeaturesFollowTimeNotPointCount() {
        // Q to P in 0.3 s, then a long rest on P, given as many points as the move.
        var track: [TimedKeyPoint] = []
        for step in 0...10 { track.append(TimedKeyPoint(KeyPoint(x: Float(step) * 0.9, y: 0), time: 10 + Double(step) * 0.03)) }
        for step in 1...10 { track.append(TimedKeyPoint(KeyPoint(x: 9, y: 0), time: 10.3 + Double(step) * 0.07)) }
        let timed = SwipeNetworkInput.features(track)
        XCTAssertEqual(timed.count, 128)
        XCTAssertEqual(Double(timed[0]), 0.05, accuracy: 1e-6)
        XCTAssertEqual(Double(timed[63]), 0.95, accuracy: 1e-6)
        // 1 s in all, 0.3 s of it moving: about 30% of the points are on the way, the rest on P.
        let moving = timed[0..<64].filter { $0 < 0.949 }.count
        XCTAssertTrue((16...24).contains(moving), "\(moving) of 64 moving")
        // Without times, points are spread by count: half on the way.
        let untimed = SwipeNetworkInput.features(track.map { TimedKeyPoint($0.point, time: -1) })
        let movingUntimed = untimed[0..<64].filter { $0 < 0.949 }.count
        XCTAssertTrue((29...34).contains(movingUntimed), "\(movingUntimed) of 64 moving")
        XCTAssertTrue(timed[64...].allSatisfy { abs($0 - Float(1.0 / 6)) < 1e-6 })
    }

    func testAFingerFarOffTheKeysIsHeldToTheEdge() {
        let track = [TimedKeyPoint(KeyPoint(x: -5, y: -20), time: 0), TimedKeyPoint(KeyPoint(x: 30, y: 40), time: 0.2)]
        let features = SwipeNetworkInput.features(track)
        XCTAssertEqual(features[0], 0)
        XCTAssertEqual(features[63], 1)
        XCTAssertEqual(Double(features[64]), -0.5, accuracy: 1e-6)
        XCTAssertEqual(Double(features[127]), 1.3, accuracy: 1e-6)
    }

    /// Review of beta 21: a bad time (a minute-long or endless swipe) neither traps nor makes millions of points.
    func testABadTimeStillGivesSixtyFourPoints() {
        let start = TimedKeyPoint(KeyPoint(x: 0, y: 0), time: 0)
        for end in [1e9, Double.infinity, Double.nan, 90] {
            let features = SwipeNetworkInput.features([start, TimedKeyPoint(KeyPoint(x: 9, y: 0), time: end)])
            XCTAssertEqual(features.count, 128, "\(end)")
            XCTAssertTrue(features.allSatisfy(\.isFinite), "\(end)")
        }
    }

    func testOnePointOrNoTimeStillGivesSixtyFourPoints() {
        let one = SwipeNetworkInput.features([TimedKeyPoint(KeyPoint(x: 2, y: 0), time: 5)])
        XCTAssertEqual(one.count, 128)
        XCTAssertTrue(one[0..<64].allSatisfy { abs($0 - 0.25) < 1e-6 })
        XCTAssertEqual(SwipeNetworkInput.features([]).count, 128)
        let still = SwipeNetworkInput.features([TimedKeyPoint(KeyPoint(x: 0, y: 0), time: 1), TimedKeyPoint(KeyPoint(x: 1, y: 0), time: 1)])
        XCTAssertEqual(Double(still[0]), 0.05, accuracy: 1e-6)
        XCTAssertEqual(Double(still[63]), 0.15, accuracy: 1e-6)
    }

    func testInterpolateIsNumpys() {
        let xp: [Double] = [0, 10, 10, 20], fp: [Double] = [0, 1, 5, 6]
        XCTAssertEqual(SwipeNetworkInput.interpolate(-1, xp, fp), 0)
        XCTAssertEqual(SwipeNetworkInput.interpolate(5, xp, fp), 0.5)
        XCTAssertEqual(SwipeNetworkInput.interpolate(10, xp, fp), 5, "a repeated place takes its last value")
        XCTAssertEqual(SwipeNetworkInput.interpolate(15, xp, fp), 5.5)
        XCTAssertEqual(SwipeNetworkInput.interpolate(25, xp, fp), 6)
        XCTAssertEqual(SwipeNetworkInput.linspace(0, 1, 5), [0, 0.25, 0.5, 0.75, 1])
    }

    func testKeyCentresFillOnlyTheKeysPlaces() {
        let layout = SwipeNetworkInput.keyCentres(keys)
        XCTAssertEqual(layout.centres.count, 128)
        XCTAssertEqual(layout.mask.filter { $0 }.count, 26)
        XCTAssertTrue(layout.mask[0..<26].allSatisfy { $0 })
        XCTAssertTrue(layout.centres[52...].allSatisfy { $0 == 0 })
    }

    /// FUTO's licence allows its name only in the notice that swipe typing is powered by it.
    func testTheChipsNeverNameFuto() {
        XCTAssertEqual(SwipeEngine.allCases.map(\.title), ["Neural", "Classic"])
        XCTAssertEqual(SwipeEngine.standard, .futo)
        XCTAssertEqual(SwipeEngine.load(nil), .futo)
        XCTAssertEqual(SwipeEngine.load("classic"), .classic)
        XCTAssertEqual(SwipeEngine.load("something else"), .futo)
        XCTAssertEqual(NeuralSwipeSettings.context.weight, 0.8)  // beta 35 tried 1.0: it turned vos forms into tú forms
    }

    func testTheTrackKeepsEveryPointWithItsTime() {
        var track = SwipeTrack(start: KeyPoint(x: 0, y: 0), time: 1)
        _ = track.add(KeyPoint(x: 0.01, y: 0), time: 1.01)   // too close to keep for the classic decoder
        _ = track.add(KeyPoint(x: 1, y: 0), time: 1.02)
        XCTAssertEqual(track.points.count, 2)
        XCTAssertEqual(track.timed.map(\.time), [1, 1.01, 1.02])
        for step in 0..<2000 { _ = track.add(KeyPoint(x: Float(step % 9), y: 0), time: 2 + Double(step) / 1000) }
        XCTAssertLessThanOrEqual(track.timed.count, 1200)
        XCTAssertEqual(track.timed.last?.time ?? 0, 2 + 1999.0 / 1000, accuracy: 1e-9)
        XCTAssertTrue(zip(track.timed, track.timed.dropFirst()).allSatisfy { $0.time <= $1.time }, "times stay in order")
    }
}
