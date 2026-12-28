import XCTest
@testable import SpikeKit

/// Beta 51: the hold time for symbols and the cursor (600 ms, down to 100, by 5), and the top row, numbers first.
final class HoldTimeTests: XCTestCase {
    func defaults() -> UserDefaults {
        let name = "hold-\(UUID())"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testSixHundredUnlessPicked_andAnyPickIsKept() {
        let defaults = defaults()
        XCTAssertEqual(HoldTime.load(from: defaults), 600)
        for pick in stride(from: HoldTime.shortest, through: HoldTime.longest, by: HoldTime.step) {
            HoldTime.save(pick, to: defaults)
            XCTAssertEqual(HoldTime.load(from: defaults), pick)
        }
    }

    func testFromAHundredToAThousand_byFive() {
        for (given, kept) in [(230.0, 230), (232.4, 230), (232.6, 235), (99, 100), (-5, 100), (1002, 1000), (1e12, 1000), (.nan, 600), (.infinity, 600)] {
            XCTAssertEqual(HoldTime.snapped(given), kept, "\(given)")
        }
        let defaults = defaults()
        defaults.set(3, forKey: HoldTime.key)
        XCTAssertEqual(HoldTime.load(from: defaults), 100)
        defaults.set("soon", forKey: HoldTime.key)
        XCTAssertEqual(HoldTime.load(from: defaults), 600)
    }

    /// Beta 55: a slow tap on return still sends, however short the hold time the user picked.
    func testReturnIsNeverHeldForLessThanASlowTap() {
        XCTAssertEqual(HoldTime.onReturn(0.1), 0.3)
        XCTAssertEqual(HoldTime.onReturn(0.6), 0.6)
        XCTAssertEqual(HoldTime.onReturn(1), 1)
    }

    func testTheSymbolsWaitForTheFingerToRest_notForEver() {
        XCTAssertNil(HoldTime.wait(over: 0, resting: 0.6), "a finger that never moved: at once")
        XCTAssertNil(HoldTime.wait(over: 0, resting: HoldTime.rest))
        XCTAssertEqual(HoldTime.wait(over: 0, resting: 0.01)!, 0.03, accuracy: 1e-9)
        XCTAssertGreaterThan(HoldTime.wait(over: 0.1, resting: HoldTime.rest - 1e-6)!, 0.004, "never a timer of nothing")
        XCTAssertNil(HoldTime.wait(over: 0.25, resting: 0), "a finger that trembles")
    }

    func testTheTopRowGivesItsNumberFirst_thenItsAccents() {
        for (key, number) in zip("qwertyuiop", "1234567890") {
            for uppercase in [false, true] {
                let menu = HoldSymbols.menu(for: String(key), uppercase: uppercase)
                XCTAssertEqual(menu.first, String(number), "\(key)")
                XCTAssertEqual(Array(menu.dropFirst()), AccentVariants.variants(for: String(key), uppercase: uppercase), "\(key)")
            }
        }
        // Only there: á and ñ stay first on theirs.
        XCTAssertEqual(HoldSymbols.menu(for: "a", uppercase: false).first, "á")
        XCTAssertEqual(HoldSymbols.menu(for: "n", uppercase: false).first, "ñ")
    }
}
