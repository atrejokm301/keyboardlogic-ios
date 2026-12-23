import XCTest
@testable import SpikeKit

/// Beta 43: the app's "Ready to dictate" says what the keyboard will do at the next tap.
final class EngineStatusTests: XCTestCase {
    private func status(_ engine: DictationChoice, needsKey: Bool = false, _ parakeet: EngineStatus.Parakeet = .missing,
                        apple: Bool = false) -> EngineStatus {
        .of(engine, needsKey: needsKey, parakeet: parakeet, appleReady: apple)
    }

    func testAnEngineWithItsKeyIsReadyWhateverElseIsMissing() {
        for engine in [DictationChoice.auto, .elevenLabs, .gemini, .transcribeLive] {
            for parakeet in EngineStatus.Parakeet.allCases {
                XCTAssertEqual(status(engine, parakeet), .ready(nil), "\(engine) \(parakeet)")
            }
        }
    }

    func testKirinkiComesWithTheAppSoItsAlwaysReady() {
        XCTAssertEqual(status(.kirinki), .ready(nil))
    }

    /// The keyboard keeps the mic off until its first load on a version is done.
    func testParakeetIsReadyOnlyOnceTheKeyboardLoadedIt() {
        XCTAssertEqual(status(.parakeet, .ready), .ready(nil))
        XCTAssertEqual(status(.parakeet, .unprepared), .waiting("Open the keyboard and keep it open. Parakeet needs up to two minutes."))
        XCTAssertEqual(status(.parakeet, .missing), .waiting("Parakeet isn't on this iPhone yet."))
        // Nothing stands in for it.
        XCTAssertEqual(status(.parakeet, .unprepared, apple: true), status(.parakeet, .unprepared))
    }

    func testWithoutItsKeyElevenLabsPlusSaysWhoWrites() {
        XCTAssertEqual(status(.auto, needsKey: true, .ready), .ready("With Parakeet: no key yet."))
        // Parakeet not loaded yet can't take over in the middle of a dictation: Apple's engine does, if it can.
        XCTAssertEqual(status(.auto, needsKey: true, .unprepared, apple: true), .ready("With Apple's speech: no key yet."))
        XCTAssertEqual(status(.auto, needsKey: true, .unprepared), .waiting(EngineStatus.unprepared))
        XCTAssertEqual(status(.auto, needsKey: true, .missing, apple: true), .ready("With Apple's speech: no key yet."))
        XCTAssertEqual(status(.auto, needsKey: true, .missing), .waiting("It needs your ElevenLabs key."))
    }

    func testWithoutItsKeyElevenLabsAloneNeverCountsOnParakeet() {
        XCTAssertEqual(status(.elevenLabs, needsKey: true, .ready), .waiting("It needs your ElevenLabs key."))
        XCTAssertEqual(status(.elevenLabs, needsKey: true, .ready, apple: true), .ready("With Apple's speech: no key yet."))
    }

    func testTheGeminiEnginesHaveNoStandIn() {
        for engine in [DictationChoice.gemini, .transcribeLive] {
            XCTAssertEqual(status(engine, needsKey: true, .ready, apple: true), .waiting("It needs your Gemini key."), "\(engine)")
        }
    }
}
