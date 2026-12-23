import Foundation

/// Cuts a dictation into windows the hint search can read (beta 31): the models hear 15 s at a time. Each cut is at the
/// quietest tenth of a second near the end of a window, so it falls between words whenever there's a pause. A word cut
/// in two only loses its hint: the text itself is the engine's, which has its own way of joining long audio.
public enum HintWindows {
    static let sampleRate = DictationSession.sampleRate
    /// What the models take at once.
    public static let longest = 15 * sampleRate
    /// How far back from a window's end a quiet spot is looked for.
    static let search = 5 * sampleRate
    private static let spot = sampleRate / 10
    private static let hop = sampleRate / 50

    public static func cut(_ samples: [Float]) -> [Range<Int>] {
        guard !samples.isEmpty else { return [] }
        var windows: [Range<Int>] = []
        var start = 0
        while samples.count - start > longest {
            let end = quietest(samples, from: start + longest - search, to: start + longest)
            windows.append(start..<end)
            start = end
        }
        windows.append(start..<samples.count)
        return windows
    }

    /// The middle of the quietest tenth of a second between two places.
    private static func quietest(_ samples: [Float], from: Int, to: Int) -> Int {
        var best = to
        var least = Float.infinity
        var at = from
        while at + spot <= to {
            var energy: Float = 0
            for sample in samples[at..<(at + spot)] { energy += sample * sample }
            // On a tie (digital silence) the later one: fewer windows.
            if energy <= least {
                least = energy
                best = at + spot / 2
            }
            at += hop
        }
        return best
    }
}
