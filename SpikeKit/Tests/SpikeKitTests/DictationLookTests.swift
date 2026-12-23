import XCTest
@testable import SpikeKit

/// Beta 22: what the keyboard shows while dictating.
final class DictationLookTests: XCTestCase {
    /// Beta 23: it starts on a look (Ice), not Plain. Plain is still there to pick.
    func test_iceIsTheDefault_andUnknownNamesFallBackToIt() {
        XCTAssertEqual(DictationLook.standard, .ice)
        XCTAssertTrue(DictationLook.standard.drawsArt, "the default is one of the looks")
        XCTAssertEqual(DictationLook.load(nil), .ice)
        XCTAssertEqual(DictationLook.load(""), .ice)
        XCTAssertEqual(DictationLook.load("rainbow"), .ice, "the rainbow is the swipe line's only")
        XCTAssertEqual(DictationLook.load("plain"), .plain, "Plain stays a choice")
        XCTAssertEqual(DictationLook.load("aura"), .aura)
        XCTAssertEqual(DictationLook.allCases.first, .plain, "first in the picker")
        XCTAssertFalse(DictationLook.plain.drawsArt)
        XCTAssertTrue(DictationLook.allCases.dropFirst().allSatisfy(\.drawsArt))
    }

    /// Looks that were taken out again: their names fall back to the default (Ice since beta 23).
    func test_retiredLooks_fallBackToTheDefault() {
        for gone in ["glow", "matrix", "powerUp", "impact", "bass", "warp", "storm", "phonk", "plasma",
                     "inferno", "toxic", "legendary", "flare"] {
            XCTAssertNil(DictationLook(rawValue: gone), gone)
            XCTAssertEqual(DictationLook.load(gone), .ice, gone)
        }
    }

    /// The saved names are what the settings keep: renaming one would lose a saved pick. Round 2's four come
    /// first, then round 3's designs.
    func test_savedNames_areStable() {
        XCTAssertEqual(DictationLook.allCases.map(\.rawValue),
                       ["plain", "aura", "ice", "cyber", "void",
                        "charge", "shield", "nebula", "beam", "city", "vortex"])
        XCTAssertEqual(DictationLook.allCases.filter(\.drawsArt).count, 10)
    }

    func test_titles_areUniqueAndShort() {
        let titles = DictationLook.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        XCTAssertTrue(titles.allSatisfy { $0.count <= 12 }, "\(titles)")
    }

    func test_theSettingTravelsWithTheOthers() {
        XCTAssertTrue(SettingsStore.keys.contains(SettingsStore.Key.dictationLook))
    }

    // MARK: The pulse

    func test_smooth_risesFastAndFallsSlowly() {
        var pulse = DictationPulse()
        pulse.add(1)
        XCTAssertEqual(pulse.smooth, DictationPulse.rise, accuracy: 1e-9)
        let top = pulse.smooth
        pulse.add(0)
        XCTAssertEqual(pulse.smooth, top * (1 - DictationPulse.fall), accuracy: 1e-9)
        for _ in 0..<60 { pulse.add(0) }
        XCTAssertLessThan(pulse.smooth, 0.01)
    }

    func test_levelsOutsideZeroToOne_andNaN_areClamped() {
        var pulse = DictationPulse()
        pulse.add(.nan)
        XCTAssertEqual(pulse.smooth, 0)
        pulse.add(-3)
        XCTAssertEqual(pulse.smooth, 0)
        for _ in 0..<40 { pulse.add(9) }
        XCTAssertLessThanOrEqual(pulse.smooth, 1)
        XCTAssertGreaterThan(pulse.smooth, 0.99)
    }

    func test_aLoudSyllable_isABeat_butAHeldOneIsNot() {
        var pulse = DictationPulse()
        XCTAssertFalse(pulse.add(0.5))
        XCTAssertTrue(pulse.add(0.8), "a rise past the beat level")
        for _ in 0..<20 { XCTAssertFalse(pulse.add(0.9), "held loud: no new beat until it drops") }
        XCTAssertFalse(pulse.add(0.3))
        XCTAssertTrue(pulse.add(0.8), "dropped, then loud again")
    }

    /// No strobe: however the voice jumps, beats come at most once every `beatGap` levels (0.4 s at 10 a second).
    func test_beats_neverComeCloserThanTheGap() {
        XCTAssertGreaterThanOrEqual(DictationPulse.beatGap, 4, "at most 2.5 flashes a second")
        var pulse = DictationPulse()
        var beats: [Int] = []
        for index in 0..<200 where pulse.add(index % 2 == 0 ? 1 : 0) { beats.append(index) }
        XCTAssertFalse(beats.isEmpty)
        for (a, b) in zip(beats, beats.dropFirst()) { XCTAssertGreaterThanOrEqual(b - a, DictationPulse.beatGap) }
    }

    func test_quietSpeech_neverBeats() {
        var pulse = DictationPulse()
        for index in 0..<100 { XCTAssertFalse(pulse.add(index % 3 == 0 ? 0.65 : 0.2)) }
    }
}
