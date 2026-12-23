import XCTest
@testable import SpikeKit

/// Build 25: the diagnostics' own arithmetic (how fingers touch the keys, and touches in the whole window).
final class TouchContactsTests: XCTestCase {
    func testThirds() {
        XCTAssertEqual(TouchContacts.Third.at(x: 0, width: 452), .left)
        XCTAssertEqual(TouchContacts.Third.at(x: 150, width: 452), .left)
        XCTAssertEqual(TouchContacts.Third.at(x: 151, width: 452), .middle)
        XCTAssertEqual(TouchContacts.Third.at(x: 226, width: 452), .middle, "T, G and the space bar's centre")
        XCTAssertEqual(TouchContacts.Third.at(x: 301, width: 452), .middle)
        XCTAssertEqual(TouchContacts.Third.at(x: 302, width: 452), .right)
        XCTAssertEqual(TouchContacts.Third.at(x: 452, width: 452), .right)
        // Outside the keys, or no width yet: still an answer, never a crash.
        XCTAssertEqual(TouchContacts.Third.at(x: -5, width: 452), .left)
        XCTAssertEqual(TouchContacts.Third.at(x: 900, width: 452), .right)
        XCTAssertEqual(TouchContacts.Third.at(x: 10, width: 0), .middle)
        XCTAssertEqual(TouchContacts.Third.at(x: .nan, width: 452), .middle)
    }

    func testNothingLanded_noLine() {
        XCTAssertNil(TouchContacts().line)
        XCTAssertNil(WindowTouches().line)
    }

    func testCountsOverlapsAndTheMostFingers() {
        var contacts = TouchContacts()
        contacts.landed(in: .left, othersDown: 0)
        contacts.landed(in: .right, othersDown: 1)
        contacts.landed(in: .middle, othersDown: 2)
        contacts.landed(in: .left, othersDown: 0)
        contacts.landed(in: .left, othersDown: -3)   // a count that can't be: taken as none
        XCTAssertEqual(contacts.landings, 5)
        XCTAssertEqual(contacts.withAnotherDown, 2)
        XCTAssertEqual(contacts.mostDownAtOnce, 3)
        XCTAssertEqual(contacts.groups.map(\.landings), [3, 1, 1])
    }

    func testLine_typicalIsTheMedian_andShortestAndSmallestAreKept() {
        var contacts = TouchContacts()
        for (ms, radius) in [(80.0, 22.0), (40.0, 20.0), (60.0, 21.0)] {
            contacts.landed(in: .left, othersDown: 0)
            contacts.lifted(in: .left, milliseconds: ms, radius: radius)
        }
        for (ms, radius) in [(30.0, 18.0), (50.0, 16.5)] {
            contacts.landed(in: .middle, othersDown: 1)
            contacts.lifted(in: .middle, milliseconds: ms, radius: radius)
        }
        contacts.landed(in: .right, othersDown: 0)   // still down, or cancelled: counted, no time
        XCTAssertEqual(contacts.line,
                       "6 landings on the keys, 2 while another finger was down (2 down at once at the most); "
                       + "left third 3 (3 timed): down 60 ms typically, 40 ms the shortest, contact 21.0 pt typically, 20.0 pt the smallest; "
                       + "middle third 2 (2 timed): down 40 ms typically, 30 ms the shortest, contact 17.2 pt typically, 16.5 pt the smallest; "
                       + "right third 1")
    }

    func testLine_typicalIsNotTheAverage_oneHeldKeyDoesNotMoveIt() {
        var contacts = TouchContacts()
        for (ms, radius) in [(40.0, 20.0), (60.0, 21.0), (5000.0, 40.0)] {   // two taps and a held delete
            contacts.landed(in: .right, othersDown: 0)
            contacts.lifted(in: .right, milliseconds: ms, radius: radius)
        }
        contacts.landed(in: .right, othersDown: 0)   // cancelled by iOS: a landing, never timed
        XCTAssertEqual(contacts.line,
                       "4 landings on the keys, 0 while another finger was down (1 down at once at the most); "
                       + "left third 0; middle third 0; "
                       + "right third 4 (3 timed): down 60 ms typically, 40 ms the shortest, contact 21.0 pt typically, 20.0 pt the smallest")
    }

    func testLifted_leavesOutValuesThatCannotBeRight() {
        var contacts = TouchContacts()
        contacts.landed(in: .middle, othersDown: 0)
        contacts.lifted(in: .middle, milliseconds: -4, radius: 20)
        contacts.lifted(in: .middle, milliseconds: .infinity, radius: 20)
        contacts.lifted(in: .middle, milliseconds: 90_000, radius: 20)
        XCTAssertTrue(contacts.groups[1].milliseconds.isEmpty)
        // A time with no size reported keeps the time.
        contacts.lifted(in: .middle, milliseconds: 55, radius: 0)
        contacts.lifted(in: .middle, milliseconds: 45, radius: .nan)
        XCTAssertEqual(contacts.groups[1].milliseconds, [55, 45])
        XCTAssertTrue(contacts.groups[1].radii.isEmpty)
        XCTAssertEqual(contacts.line,
                       "1 landings on the keys, 0 while another finger was down (1 down at once at the most); "
                       + "left third 0; middle third 1 (2 timed): down 50 ms typically, 45 ms the shortest; right third 0")
    }

    func testLifted_stopsKeepingPastTheCap_landingsStillCount() {
        var contacts = TouchContacts()
        for _ in 0..<(TouchContacts.mostKept + 25) {
            contacts.landed(in: .right, othersDown: 0)
            contacts.lifted(in: .right, milliseconds: 50, radius: 20)
        }
        XCTAssertEqual(contacts.groups[2].landings, TouchContacts.mostKept + 25)
        XCTAssertEqual(contacts.groups[2].milliseconds.count, TouchContacts.mostKept)
        XCTAssertEqual(contacts.groups[2].radii.count, TouchContacts.mostKept)
    }

    func testMedian() {
        XCTAssertNil(TouchContacts.median([]))
        XCTAssertEqual(TouchContacts.median([7]), 7)
        XCTAssertEqual(TouchContacts.median([9, 1]), 5)
        XCTAssertEqual(TouchContacts.median([3, 100, 1]), 3)
    }

    func testWindow_allOnTheTypingScreen() {
        var window = WindowTouches()
        for _ in 0..<61 { window.landedOnTypingScreen() }
        XCTAssertEqual(window.notOnTypingScreen, 0)
        XCTAssertEqual(window.line, "whole window: 61 landings, 0 not on the typing screen")
    }

    func testWindow_namesWhatTookTheOthers_commonestFirst() {
        var window = WindowTouches()
        for _ in 0..<10 { window.landedOnTypingScreen() }
        window.landedElsewhere(view: "UIView", place: "over the keyboard")
        window.landedElsewhere(view: "UIButton", place: "below the keyboard")
        window.landedElsewhere(view: "UIView", place: "over the keyboard")
        XCTAssertEqual(window.landings, 13)
        XCTAssertEqual(window.notOnTypingScreen, 3)
        XCTAssertEqual(window.line, "whole window: 13 landings, 3 not on the typing screen "
                       + "(UIView over the keyboard 2, UIButton below the keyboard 1)")
    }

    func testWindow_listsFiveKindsAtMost_andCutsLongNames() {
        var window = WindowTouches()
        for index in 0..<7 { window.landedElsewhere(view: "View\(index)", place: "over the keyboard") }
        XCTAssertEqual(window.line, "whole window: 7 landings, 7 not on the typing screen "
                       + "(View0 over the keyboard 1, View1 over the keyboard 1, View2 over the keyboard 1, "
                       + "View3 over the keyboard 1, View4 over the keyboard 1, and 2 more kinds)")
        var long = WindowTouches()
        long.landedElsewhere(view: String(repeating: "X", count: 200), place: "above the keyboard")
        XCTAssertEqual(long.elsewhere.keys.first, String(repeating: "X", count: 60) + " above the keyboard")
    }
}
