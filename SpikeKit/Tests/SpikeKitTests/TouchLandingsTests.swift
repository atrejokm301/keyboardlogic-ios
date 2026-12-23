import XCTest
@testable import SpikeKit

/// The bookkeeping behind "N of M landings never reached the keys" (build 10): a typing session is
/// read by this line, so it must never say 0 when touches were lost.
final class TouchLandingsTests: XCTestCase {
    private var ledger = TouchLandings<Int>()

    func test_aTouchTheKeysGet_isNotLost() {
        ledger.landed(1, at: 0)
        ledger.reachedKeys(1)
        ledger.ended(1, at: 0.1, cancelled: false, recognized: [])
        ledger.close()
        XCTAssertEqual(ledger.counts.landed, 1)
        XCTAssertEqual(ledger.counts.lost, 0)
        XCTAssertEqual(ledger.counts.line, "0 of 1 landings never reached the keys")
    }

    func test_aTouchThatEndsWithoutReachingTheKeys_isLost_onceTheGraceHasPassed() {
        ledger.landed(1, at: 0)
        ledger.ended(1, at: 0.1, cancelled: false, recognized: [])
        ledger.landed(2, at: 0.3)
        XCTAssertEqual(ledger.counts.lost, 0, "it may still reach the keys right after its end")
        ledger.landed(3, at: 0.7)
        XCTAssertEqual(ledger.counts.lost, 1)
        XCTAssertTrue(ledger.isWaiting(2), "2 hasn't ended, so it's still waiting")
    }

    func test_heldBack_thenDelivered_isLate_notLost() {
        ledger.landed(1, at: 0)
        ledger.lookedAfterLanding(1, recognized: ["_UISystemGestureGateGestureRecognizer"])
        ledger.ended(1, at: 0.1, cancelled: false, recognized: [])
        ledger.reachedKeys(1)
        ledger.close()
        XCTAssertEqual(ledger.counts.lost, 0)
        XCTAssertEqual(ledger.counts.late, 1)
        XCTAssertEqual(ledger.counts.recognizedMeanwhile, [:], "only lost touches name recognizers")
        XCTAssertEqual(ledger.counts.line, "0 of 1 landings never reached the keys; 1 reached them late")
    }

    /// Review finding 2: iOS can give a new touch a finished one's id at normal typing speed. The old
    /// one, still waiting, never reached the keys and must be counted, not overwritten.
    func test_anIdComingBack_countsTheOldTouchAsLost() {
        ledger.landed(7, at: 0)
        ledger.ended(7, at: 0.05, cancelled: false, recognized: [])
        ledger.landed(7, at: 0.2)
        XCTAssertEqual(ledger.counts.lost, 1)
        ledger.reachedKeys(7)
        ledger.close()
        XCTAssertEqual(ledger.counts.lost, 1, "the new touch reached the keys")
        XCTAssertEqual(ledger.counts.landed, 2)
    }

    /// Review finding 1: when one of iOS's recognizers takes a touch, the witness may never see it end.
    /// Closing the keyboard still counts it.
    func test_aTouchWhoseEndIsNeverSeen_isLostWhenTheKeyboardCloses() {
        ledger.landed(1, at: 0)
        ledger.lookedAfterLanding(1, recognized: ["SomeRecognizer"])
        ledger.landed(2, at: 5)
        XCTAssertEqual(ledger.counts.lost, 0, "no end seen, so the time alone doesn't settle it")
        ledger.reachedKeys(2)
        ledger.close()
        XCTAssertEqual(ledger.counts.lost, 1)
        XCTAssertEqual(ledger.counts.lostEndUnseen, 1)
        XCTAssertEqual(ledger.counts.recognizedMeanwhile, ["SomeRecognizer": 1])
        XCTAssertEqual(ledger.counts.line,
                       "1 of 2 landings never reached the keys (1 with no end seen), while these had recognized: SomeRecognizer 1×")
    }

    func test_cancelledAndNamed_countedOncePerTouch() {
        ledger.landed(1, at: 0)
        ledger.lookedAfterLanding(1, recognized: ["A", "B"])
        ledger.ended(1, at: 0.1, cancelled: true, recognized: ["A"])
        ledger.close()
        XCTAssertEqual(ledger.counts.lostCancelled, 1)
        XCTAssertEqual(ledger.counts.recognizedMeanwhile, ["A": 1, "B": 1])
    }

    func test_newsAboutTouchesNotWaiting_isIgnored() {
        ledger.reachedKeys(9)
        ledger.lookedAfterLanding(9, recognized: ["A"])
        ledger.ended(9, at: 1, cancelled: true, recognized: ["A"])
        ledger.close()
        XCTAssertEqual(ledger.counts, TouchLandings<Int>.Counts())
    }

    func test_reset_forgetsTouchesAndCounts() {
        ledger.landed(1, at: 0)
        ledger.ended(1, at: 0.1, cancelled: false, recognized: [])
        ledger.reset()
        ledger.close()
        XCTAssertEqual(ledger.counts, TouchLandings<Int>.Counts())
        XCTAssertFalse(ledger.isWaiting(1))
    }
}
