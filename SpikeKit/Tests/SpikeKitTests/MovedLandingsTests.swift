import XCTest
@testable import SpikeKit

/// Beta 39: a finger past the edge of the screen iOS thinks the keyboard is on is reported at that edge. The numbers
/// are the Duo's: keys 655 pt wide on a "466-pt-wide screen".
final class MovedLandingsTests: XCTestCase {
    private var landings = MovedLandings()
    private let edge: CGFloat = 466
    private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// What iOS does for one finger: asks about the place it came down, then about the place it moved that to.
    @discardableResult
    private func land(_ x: CGFloat, _ y: CGFloat, time: TimeInterval, movedTo last: CGFloat = 465.67) -> (reported: CGPoint, answer: CGPoint?) {
        XCTAssertNil(landings.asked(about: at(x, y), at: time, edge: edge), "the first question is about the true place")
        let reported = at(min(x, last), (y * 3).rounded(.down) / 3)
        return (reported, landings.asked(about: reported, at: time, edge: edge))
    }

    func test_aFingerPastTheEdge_isPutBack() {
        let finger = land(560, 75.8, time: 1)
        XCTAssertEqual(finger.reported.x, 465.67)
        XCTAssertEqual(finger.answer, at(560, 75.8), "the view asked for is the one under the finger")
        XCTAssertEqual(landings.landed(at: finger.reported, time: 1, edge: edge), .cameDown(at(560, 75.8)))
    }

    /// Where exactly iOS puts it isn't known on the phone: the two questions tell, not the edge.
    func test_movedToAnywhereByTheEdge_isPutBack() {
        for (index, last) in [CGFloat(466), 459, 452, 430].enumerated() {
            let time = TimeInterval(index), finger = land(560, 75, time: time, movedTo: last)
            XCTAssertEqual(finger.answer, at(560, 75), "moved to \(last)")
            XCTAssertEqual(landings.landed(at: finger.reported, time: time, edge: edge), .cameDown(at(560, 75)), "moved to \(last)")
        }
    }

    func test_aFingerWellShortOfTheEdge_staysWhereItIs() {
        for x: CGFloat in [3, 200, 455] {
            let finger = land(x, 131, time: TimeInterval(x))
            XCTAssertNil(finger.answer)
            XCTAssertEqual(landings.landed(at: finger.reported, time: TimeInterval(x), edge: edge), .asReported)
        }
    }

    func test_aFingerPastTheEdgeThatIOSDidNotMove_staysWhereItIs() {
        XCTAssertNil(landings.asked(about: at(560, 75), at: 1, edge: edge))
        XCTAssertNil(landings.asked(about: at(560, 75), at: 1, edge: edge))
        XCTAssertEqual(landings.landed(at: at(560, 75), time: 1, edge: edge), .asReported)
    }

    func test_askedOnlyAboutTheTruePlace_isPutBackAllTheSame() {
        XCTAssertNil(landings.asked(about: at(560, 75), at: 1, edge: edge))
        XCTAssertEqual(landings.landed(at: at(465.67, 75), time: 1, edge: edge), .cameDown(at(560, 75)))
    }

    /// An iOS that never asks about the true place: by the edge, only the finger's first move can tell.
    func test_byTheEdge_withNoQuestionAboutAnotherPlace_isUnknown() {
        for x: CGFloat in [465.67, 459, 456] {
            XCTAssertNil(landings.asked(about: at(x, 75), at: TimeInterval(x), edge: edge))
            XCTAssertEqual(landings.landed(at: at(x, 75), time: TimeInterval(x), edge: edge), .unknown)
        }
        var never = MovedLandings()
        XCTAssertEqual(never.landed(at: at(465.67, 75), time: 1, edge: edge), .unknown, "never asked at all")
    }

    /// Fingers do come down by the edge. Once iOS has asked about a true place and moved the finger, it's known to ask, so
    /// one it asks nothing else about really is there and needn't wait.
    func test_byTheEdge_onceIOSIsKnownToAsk_staysWhereItIs() {
        XCTAssertNil(land(460, 131, time: 1).answer)
        XCTAssertEqual(landings.landed(at: at(460, 131), time: 1, edge: edge), .unknown, "nothing known yet")
        let moved = land(560, 75, time: 2)
        XCTAssertEqual(landings.landed(at: moved.reported, time: 2, edge: edge), .cameDown(at(560, 75)))
        for x: CGFloat in [456, 460, 465.67] {
            XCTAssertNil(land(x, 131, time: TimeInterval(x)).answer)
            XCTAssertEqual(landings.landed(at: at(x, 131), time: TimeInterval(x), edge: edge), .asReported)
        }
    }

    /// Known to ask, but about this finger it asked nothing, or about another finger only: nothing says where it came down.
    func test_byTheEdge_withNoQuestionAboutThisFinger_isUnknown_evenOnceIOSIsKnownToAsk() {
        let moved = land(560, 75, time: 1)
        XCTAssertEqual(landings.landed(at: moved.reported, time: 1, edge: edge), .cameDown(at(560, 75)))
        XCTAssertEqual(landings.landed(at: at(465.67, 131), time: 2, edge: edge), .unknown, "no question at all")
        land(460, 187, time: 3)
        XCTAssertEqual(landings.landed(at: at(465.67, 131), time: 3, edge: edge), .unknown, "one about another row's finger")
        XCTAssertEqual(landings.landed(at: at(460, 187), time: 4, edge: edge), .unknown, "one of an older event")
    }

    /// A question about a place past the edge isn't enough: iOS may ask while a finger moves there.
    func test_byTheEdge_afterAQuestionThatMovedNothing_isStillUnknown() {
        XCTAssertNil(landings.asked(about: at(560, 75), at: 1, edge: edge))
        XCTAssertEqual(landings.landed(at: at(460, 131), time: 2, edge: edge), .unknown)
    }

    func test_eachEventStandsAlone() {
        land(560, 75, time: 1)
        XCTAssertEqual(landings.landed(at: at(465.67, 75), time: 2, edge: edge), .unknown, "a landing of another event")
        XCTAssertNil(landings.asked(about: at(600, 75), at: 3, edge: edge))   // asked about once, then nothing came of it
        XCTAssertNil(landings.asked(about: at(465.67, 75), at: 4, edge: edge), "the next event doesn't take it over")
    }

    func test_twoFingersInOneEvent_onTwoRows() {
        let high = land(620, 75, time: 1), low = land(500, 187.4, time: 1)
        XCTAssertEqual(landings.landed(at: low.reported, time: 1, edge: edge), .cameDown(at(500, 187.4)))
        XCTAssertEqual(landings.landed(at: high.reported, time: 1, edge: edge), .cameDown(at(620, 75)))
    }

    func test_twoFingersInOneEvent_askedAboutBothFirst() {
        XCTAssertNil(landings.asked(about: at(620, 75), at: 1, edge: edge))
        XCTAssertNil(landings.asked(about: at(500, 187), at: 1, edge: edge))
        XCTAssertEqual(landings.asked(about: at(465.67, 187), at: 1, edge: edge), at(500, 187))
        XCTAssertEqual(landings.asked(about: at(465.67, 75), at: 1, edge: edge), at(620, 75))
    }

    /// The simulator asks finger by finger. Should iOS ask about both true places first, the left hand's finger still
    /// isn't taken for the right hand's.
    func test_twoFingersInOneEvent_atTheSameHeight_askedAboutBothFirst() {
        XCTAssertNil(landings.asked(about: at(620, 75), at: 1, edge: edge))
        XCTAssertNil(landings.asked(about: at(100, 75), at: 1, edge: edge))
        XCTAssertEqual(landings.asked(about: at(465.67, 75), at: 1, edge: edge), at(620, 75))
        XCTAssertNil(landings.asked(about: at(100, 75), at: 1, edge: edge))
        XCTAssertEqual(landings.landed(at: at(100, 75), time: 1, edge: edge), .asReported)
        XCTAssertEqual(landings.landed(at: at(465.67, 75), time: 1, edge: edge), .cameDown(at(620, 75)))
    }

    /// The same when iOS asks only about true places.
    func test_twoFingersInOneEvent_atTheSameHeight_neverAskedAboutTheEdge() {
        XCTAssertNil(landings.asked(about: at(620, 75), at: 1, edge: edge))
        XCTAssertNil(landings.asked(about: at(100, 75), at: 1, edge: edge))
        XCTAssertEqual(landings.landed(at: at(100, 75), time: 1, edge: edge), .asReported)
        XCTAssertEqual(landings.landed(at: at(465.67, 75), time: 1, edge: edge), .cameDown(at(620, 75)))
    }

    func test_twoFingersInOneEvent_atTheSameHeight_waitForTheirMoves() {
        XCTAssertEqual(land(500, 75, time: 1).answer, at(500, 75))
        XCTAssertEqual(land(620, 75, time: 1).answer, at(620, 75), "each view is still the one under its finger")
        XCTAssertEqual(landings.landed(at: at(465.67, 75), time: 1, edge: edge), .unknown)
    }

    func test_twoFingersInOneEvent_atTheSameHeight_oneShortOfTheEdge() {
        for order in [[100, 620], [620, 100]] as [[CGFloat]] {
            let time = TimeInterval(order[0]), fingers = order.map { land($0, 75, time: time) }
            let left = fingers[order[0] == 100 ? 0 : 1], right = fingers[order[0] == 100 ? 1 : 0]
            XCTAssertNil(left.answer)
            XCTAssertEqual(right.answer, at(620, 75))
            XCTAssertEqual(landings.landed(at: left.reported, time: time, edge: edge), .asReported)
            XCTAssertEqual(landings.landed(at: right.reported, time: time, edge: edge), .cameDown(at(620, 75)))
        }
    }

    func test_askedAgain_answersTheSame() {
        let finger = land(560, 75, time: 1)
        XCTAssertEqual(landings.asked(about: finger.reported, at: 1, edge: edge), at(560, 75))
        XCTAssertEqual(land(560, 75, time: 1).answer, at(560, 75))
        XCTAssertEqual(landings.landed(at: finger.reported, time: 1, edge: edge), .cameDown(at(560, 75)))
    }
}
