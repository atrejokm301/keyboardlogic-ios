import XCTest
@testable import SpikeKit

/// The per-dictation sound line (2026-12-11, for quiet speech) and the voice-processing test switch.
final class SoundSummaryTests: XCTestCase {
    private func tone(_ dbfs: Double, seconds: Double, rate: Int = 16_000) -> [Float] {
        // A sine's RMS is its amplitude / √2.
        let amplitude = pow(10, dbfs / 20) * 2.squareRoot()
        return (0..<Int(seconds * Double(rate))).map { Float(amplitude * sin(Double($0) * 2 * .pi * 440 / Double(rate))) }
    }

    func testLoudSpeechQuietRoomAndClipping() throws {
        var samples = tone(-60, seconds: 1)            // the room
        samples += tone(-20, seconds: 1)               // speaking
        samples += tone(-12, seconds: 0.1)             // the loudest moment
        samples += [1, -1, 1]                          // three samples at full scale
        let sound = try XCTUnwrap(SoundSummary(samples: samples, sampleRate: 16_000))
        XCTAssertEqual(sound.loudestDBFS, -12, accuracy: 0.5)
        XCTAssertEqual(sound.speechDBFS, -20, accuracy: 0.5)
        XCTAssertEqual(sound.quietDBFS, -60, accuracy: 0.5)
        XCTAssertEqual(sound.clipped, 3)
        XCTAssertEqual(sound.note, "sound: loudest -12 dBFS, speech -20, quiet -60, 3 clipped")
    }

    func testWhisperLevelsAreReportedNotDropped() throws {
        let sound = try XCTUnwrap(SoundSummary(samples: tone(-70, seconds: 0.5) + tone(-48, seconds: 2),
                                               sampleRate: 16_000))
        XCTAssertEqual(sound.speechDBFS, -48, accuracy: 0.5)
        XCTAssertEqual(sound.quietDBFS, -70, accuracy: 0.5, "the 10th percentile of 25 pieces, 5 of them the room")
        XCTAssertEqual(sound.clipped, 0)
    }

    func testTooShortOrSilentAudio() throws {
        XCTAssertNil(SoundSummary(samples: tone(-20, seconds: 0.05), sampleRate: 16_000), "under one 100 ms piece")
        let silent = try XCTUnwrap(SoundSummary(samples: [Float](repeating: 0, count: 3_200), sampleRate: 16_000))
        XCTAssertEqual(silent.loudestDBFS, LevelSummary.floorDBFS)
        XCTAssertEqual(silent.note, "sound: loudest -160 dBFS, speech -160, quiet -160, 0 clipped")
    }

    func testVoiceProcessingIsOnUnlessTurnedOff() throws {
        XCTAssertTrue(MicProcessing.voiceProcessing(in: nil), "no shared settings (no Full Access): as before")
        let name = "SoundSummaryTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(MicProcessing.voiceProcessing(in: defaults), "never set: on")
        defaults.set(false, forKey: MicProcessing.defaultsKey)
        XCTAssertFalse(MicProcessing.voiceProcessing(in: defaults))
        defaults.set(true, forKey: MicProcessing.defaultsKey)
        XCTAssertTrue(MicProcessing.voiceProcessing(in: defaults))
    }
}
