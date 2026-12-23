import Foundation

/// The bars beside "Listening" (build 20): seven thin bars, tallest in the middle and fading toward the
/// ends. Each new mic level goes to the middle bar and the older ones move outward, so the voice ripples
/// out from the centre; in silence the bars rest small, in the same shape. Only levels are kept, never
/// sound.
public struct ListeningBars: Equatable, Sendable {
    public static let count = 7
    /// How tall each bar is next to the middle one.
    public static let shape: [Double] = [0.3, 0.55, 0.8, 1.0, 0.8, 0.55, 0.3]
    /// How solid each bar is: the ends fade.
    public static let alphas: [Double] = [0.35, 0.6, 0.85, 1, 0.85, 0.6, 0.35]

    /// The newest level first (the middle bar's), then one step out, and so on to the ends.
    public private(set) var recent: [Double] = Array(repeating: 0, count: ListeningBars.count / 2 + 1)

    public init() {}

    /// A new level from the mic, 0 (silence) to 1 (loud).
    public mutating func add(_ level: Double) {
        recent.insert(level.isNaN ? 0 : max(0, min(1, level)), at: 0)
        recent.removeLast()
    }

    /// Each bar's height, left to right: in silence `rest` times the shape, growing to `tallest` times the
    /// shape at full level.
    public func heights(rest: Double, tallest: Double) -> [Double] {
        (0..<Self.count).map { index in
            let out = abs(index - Self.count / 2)
            return Self.shape[index] * (rest + (tallest - rest) * recent[out])
        }
    }
}
