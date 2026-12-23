import Foundation

/// Running loudness statistics for mono float samples (full scale = ±1.0).
public struct LevelAccumulator: Equatable, Sendable {
    public private(set) var sampleCount: Int = 0
    public private(set) var sumOfSquares: Double = 0
    public private(set) var peak: Double = 0
    /// NaN or infinite samples are skipped and counted here instead of poisoning the stats.
    public private(set) var nonFiniteCount: Int = 0

    public init() {}

    public mutating func add<S: Sequence>(_ samples: S) where S.Element == Float {
        for sample in samples {
            guard sample.isFinite else {
                nonFiniteCount += 1
                continue
            }
            let value = Double(sample)
            sumOfSquares += value * value
            peak = max(peak, abs(value))
            sampleCount += 1
        }
    }

    public var rms: Double {
        sampleCount == 0 ? 0 : (sumOfSquares / Double(sampleCount)).squareRoot()
    }

    public var summary: LevelSummary {
        LevelSummary(sampleCount: sampleCount,
                     rmsDBFS: LevelSummary.dbfs(rms),
                     peakDBFS: LevelSummary.dbfs(peak))
    }
}

/// JSON-friendly loudness summary. Digital silence reports `floorDBFS` instead of -infinity.
public struct LevelSummary: Codable, Equatable, Sendable {
    public static let floorDBFS: Double = -160
    /// Above this the samples are not digital silence (a real microphone's noise floor is far higher).
    public static let signalThresholdDBFS: Double = -100
    /// Speech close to an iPhone mic averages well above this; a quiet room stays below it.
    public static let voiceThresholdDBFS: Double = -50

    public var sampleCount: Int
    public var rmsDBFS: Double
    public var peakDBFS: Double

    public init(sampleCount: Int, rmsDBFS: Double, peakDBFS: Double) {
        self.sampleCount = sampleCount
        self.rmsDBFS = rmsDBFS
        self.peakDBFS = peakDBFS
    }

    /// True when real (non-zero) audio arrived.
    public var hasSignal: Bool { sampleCount > 0 && peakDBFS > Self.signalThresholdDBFS }
    /// True when the audio is loud enough to be someone talking near the phone.
    public var soundsLikeVoice: Bool { hasSignal && rmsDBFS > Self.voiceThresholdDBFS }

    public static func dbfs(_ linear: Double) -> Double {
        guard linear.isFinite, linear > 0 else { return floorDBFS }
        return max(floorDBFS, 20 * log10(linear))
    }
}

/// How loud a whole dictation reached the keyboard, for the log (numbers only): the loudest 100 ms, a typical
/// spoken part (the 90th percentile of the 100 ms pieces), a quiet part (the 10th: the room or the mic's hiss)
/// and how many samples hit full scale. For whispered dictations that come back empty: the cloud handles −52
/// dBFS fine on the Mac, so the log has to show what the iPhone hands over.
public struct SoundSummary: Equatable, Sendable {
    public var loudestDBFS: Double
    public var speechDBFS: Double
    public var quietDBFS: Double
    public var clipped: Int

    public static let windowSeconds = 0.1

    public init?(samples: [Float], sampleRate: Int) {
        let window = max(1, Int(Double(sampleRate) * Self.windowSeconds))
        guard samples.count >= window else { return nil }
        var levels: [Double] = []
        levels.reserveCapacity(samples.count / window)
        var clipped = 0
        var start = 0
        while start + window <= samples.count {
            var accumulator = LevelAccumulator()
            accumulator.add(samples[start..<start + window])
            levels.append(LevelSummary.dbfs(accumulator.rms))
            start += window
        }
        for sample in samples where sample.isFinite && abs(sample) >= 0.999 { clipped += 1 }
        levels.sort()
        func percentile(_ fraction: Double) -> Double {
            levels[min(levels.count - 1, Int((Double(levels.count - 1) * fraction).rounded()))]
        }
        loudestDBFS = levels[levels.count - 1]
        speechDBFS = percentile(0.9)
        quietDBFS = percentile(0.1)
        self.clipped = clipped
    }

    public var note: String {
        String(format: "sound: loudest %.0f dBFS, speech %.0f, quiet %.0f, %d clipped", loudestDBFS, speechDBFS,
               quietDBFS, clipped)
    }
}

/// Whether dictation asks iOS for its voice processing (echo cancellation, and with it Apple's own gain and noise
/// cleanup). On since build 11. A test switch in the app (Account › Testing tools) turns it off, to compare
/// whispers with the raw microphone (2026-12-11). Kept in the App Group's settings; with no Full Access the
/// keyboard can't read them, but then it has no dictation either.
public enum MicProcessing {
    public static let defaultsKey = "micVoiceProcessing"

    public static func voiceProcessing(in defaults: UserDefaults?) -> Bool {
        defaults?.object(forKey: defaultsKey) as? Bool ?? true
    }
}
