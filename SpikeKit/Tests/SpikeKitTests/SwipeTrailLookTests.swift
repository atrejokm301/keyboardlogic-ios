import XCTest
@testable import SpikeKit

/// Beta 13: the swipe line's looks.
final class SwipeTrailLookTests: XCTestCase {
    func test_rainbowStaysTheDefault_andUnknownNamesFallBackToIt() {
        XCTAssertEqual(SwipeTrailLook.load(nil), .rainbow)
        XCTAssertEqual(SwipeTrailLook.load("plasma"), .rainbow)
        XCTAssertEqual(SwipeTrailLook.load("matrixRain"), .matrixRain)
        XCTAssertEqual(SwipeTrailLook.load("fireworks"), .fireworks)
        XCTAssertEqual(SwipeTrailLook.allCases.first, .rainbow, "first in the picker")
    }

    /// Looks that were taken out again: a name saved by an old copy falls back to the rainbow instead of
    /// failing.
    func test_lookTakenOut_fallsBackToTheRainbow() {
        for gone in ["matrix", "fire", "chrome", "emoji", "snake", "flowers", "ripples", "fairyLights"] {
            XCTAssertNil(SwipeTrailLook(rawValue: gone), gone)
            XCTAssertEqual(SwipeTrailLook.load(gone), .rainbow, gone)
        }
    }

    /// The saved names are what the settings keep: renaming one would lose a saved pick.
    func test_savedNames_areStable() {
        XCTAssertEqual(SwipeTrailLook.allCases.map(\.rawValue),
                       ["rainbow", "matrixRain", "neon", "glitter", "lightning", "hearts", "galaxy", "glitch", "pixel",
                        "fireworks", "graffiti", "comic", "slash", "magic", "aura", "accent"])
    }

    func test_titles_areUniqueAndShort() {
        let titles = SwipeTrailLook.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        XCTAssertTrue(titles.allSatisfy { $0.count <= 12 }, "\(titles)")
    }

    func test_onlyLineLooksFollowTheShape_andFlyingLooksLingerLonger() {
        XCTAssertTrue(SwipeTrailLook.rainbow.followsShape)
        XCTAssertFalse(SwipeTrailLook.matrixRain.followsShape)
        XCTAssertEqual(SwipeTrailLook.rainbow.linger, 0.2, "the rainbow fades as in builds 14–37")
        for look in SwipeTrailLook.allCases { XCTAssertLessThanOrEqual(look.linger, 0.6, look.rawValue) }
        // Looks whose pieces stay behind or fly off finish instead of vanishing mid-air.
        for look in [SwipeTrailLook.matrixRain, .glitter, .hearts, .fireworks, .graffiti, .comic, .magic, .aura, .galaxy, .lightning] {
            XCTAssertGreaterThan(look.linger, SwipeTrailLook.neon.linger, look.rawValue)
        }
    }

    /// Beta 40: a look that ends with a finish needs the time for it; one without fades at once, as it always did.
    func test_looksWithAFinish_lingerForIt_andTheRainbowHasNone() {
        let finishing = SwipeTrailLook.allCases.filter(\.hasFinish)
        XCTAssertEqual(Set(finishing), [.matrixRain, .lightning, .galaxy, .fireworks, .aura])
        for look in finishing { XCTAssertGreaterThanOrEqual(look.linger, 0.3, look.rawValue) }
        XCTAssertFalse(SwipeTrailLook.rainbow.hasFinish)
    }

    func test_theLookMovesWithTheOtherSettings() {
        XCTAssertTrue(SettingsStore.keys.contains(SettingsStore.Key.trailLook))
        XCTAssertEqual(SettingsStore.Key.trailLook, "swipeTrailLook")
    }
}
