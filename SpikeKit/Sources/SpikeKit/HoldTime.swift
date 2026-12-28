import Foundation

/// Beta 51: how long a key is held before its symbols open, and the space bar before it moves the cursor. Both waited a time
/// of their own until then, 0.4 and 0.45 s. Saved in milliseconds.
public enum HoldTime {
    public static let key = "holdMilliseconds"
    public static let standard = 600
    public static let shortest = 100
    /// As far up as Gboard's own slider goes.
    public static let longest = 1000
    public static let step = 5

    /// The nearest time that can be picked.
    public static func snapped(_ milliseconds: Double) -> Int {
        guard milliseconds.isFinite else { return standard }
        let inside = min(Double(longest), max(Double(shortest), milliseconds))
        return Int((inside / Double(step)).rounded()) * step
    }

    public static func load(from defaults: UserDefaults) -> Int {
        (defaults.object(forKey: key) as? NSNumber).map { snapped($0.doubleValue) } ?? standard
    }

    public static func save(_ milliseconds: Int, to defaults: UserDefaults) {
        defaults.set(snapped(Double(milliseconds)), forKey: key)
    }

    // MARK: With a short time, what's a hold and what only looks like one

    /// A finger that moved less than this (keys; under 2 pt) is where it was: resting fingers creep a little. With `rest`, one
    /// slower than about 45 pt a second rests, and the slowest start of a swipe is more than twice that.
    public static let still = 0.04
    /// Symbols open only for a finger that has rested this long. A swipe is on its way by then: about one in six
    /// leaves its key 100 ms after landing or later.
    public static let rest: TimeInterval = 0.04
    /// A finger that never quite rests isn't kept waiting longer than this past the hold time.
    static let patience: TimeInterval = 0.25

    /// The hold time is over: nil when the symbols may open now, else how much longer to wait for the finger to rest.
    /// `over`: how long ago it was over. `resting`: how long the finger has been where it is.
    public static func wait(over: TimeInterval, resting: TimeInterval) -> TimeInterval? {
        guard resting < rest, over < patience else { return nil }
        return max(0.005, rest - resting)
    }

    /// A space bar let go this soon after it was touched, the cursor not moved, was tapped: it types its space, also when a
    /// short hold time had opened the cursor pad meanwhile. (Taps are down for 50 to 80 ms, a slow one for more.)
    public static let tap: TimeInterval = 0.3

    /// Beta 55: how long return is held before the emoji bubble: the user's hold time, but never so short that a slow tap,
    /// meant to send, opens the emoji.
    public static func onReturn(_ hold: TimeInterval) -> TimeInterval { max(hold, tap) }
}
