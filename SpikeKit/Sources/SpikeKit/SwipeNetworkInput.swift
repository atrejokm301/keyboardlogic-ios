import Foundation

// Beta 21: a swipe as the neural swipe network (FUTO Swipe, run by `SwipeNet`) reads it. Written from
// the network's model card (its input and resampler); our own code.

/// One point of a swipe, and when the finger was there.
public struct TimedKeyPoint: Equatable, Sendable {
    public var point: KeyPoint
    /// Seconds, counted from any fixed moment; negative when not known.
    public var time: Double

    public init(_ point: KeyPoint, time: Double) {
        self.point = point
        self.time = time
    }
}

public enum SwipeNetworkInput {
    /// The swipe goes in as this many points.
    public static let points = 64
    /// The network takes the centres of at most this many keys.
    public static let maxKeys = 64

    /// The network's frame is the canvas of the public recordings it learned from: the three letter rows,
    /// 0 to 1 across and down, ten keys across (Q's centre at 0.05) and three rows down (the top row's
    /// centre at 1/6). Split keys and key sizes don't matter: points come in as on the whole keyboard
    /// (`SwipeFrame.keyPoint`).
    public static func framed(_ point: KeyPoint) -> (x: Double, y: Double) {
        (0.05 + 0.1 * Double(point.x), 1.0 / 6 + Double(point.y) / (3 * Double(SwipeKeys.rowPitch)))
    }

    /// The recordings' fingers stayed within about this (across the edge keys, half a row above the top
    /// row, a third below the bottom one): a finger that wanders further is read as at the edge.
    static let across: ClosedRange<Double> = 0...1
    static let down: ClosedRange<Double> = -0.5...1.3

    /// [x0 … x63, y0 … y63]: the swipe at 60 points a second by its times, then 64 points evenly spaced
    /// through those (the model card's resampler, to the same rounding). Without times (any negative, or
    /// all the same), 64 points evenly spaced through the points as they came.
    public static func features(_ track: [TimedKeyPoint]) -> [Float] {
        guard !track.isEmpty else { return [Float](repeating: 0, count: 2 * points) }
        var x = track.map { min(max(framed($0.point).x, across.lowerBound), across.upperBound) }
        var y = track.map { min(max(framed($0.point).y, down.lowerBound), down.upperBound) }
        if !track.contains(where: { $0.time < 0 }) {
            // In milliseconds, as the card's resampler counts.
            let t = track.map { ($0.time - track[0].time) * 1000 }
            if let last = t.last, last > 1e-3, last.isFinite {
                // At most 4,096 points (over a minute of swiping): one bad time can't make millions, or trap.
                let count = max(2, Int(min(last / (1000.0 / 60), 4095).rounded(.toNearestOrEven)) + 1)
                let times = linspace(0, last, count)
                let newX = times.map { interpolate($0, t, x) }
                let newY = times.map { interpolate($0, t, y) }
                x = newX
                y = newY
            }
        }
        let positions = (0..<x.count).map(Double.init)
        let spots = linspace(0, Double(x.count - 1), points)
        return spots.map { Float(interpolate($0, positions, x)) } + spots.map { Float(interpolate($0, positions, y)) }
    }

    /// The keys' centres in the network's frame, [x0, y0, x1, y1, …], then zeros up to `maxKeys`, and
    /// which of the places are keys.
    public static func keyCentres(_ keys: SwipeKeys) -> (centres: [Float], mask: [Bool]) {
        var centres = [Float](repeating: 0, count: 2 * maxKeys)
        var mask = [Bool](repeating: false, count: maxKeys)
        for (index, centre) in keys.centres.prefix(maxKeys).enumerated() {
            let place = framed(centre)
            centres[2 * index] = Float(place.x)
            centres[2 * index + 1] = Float(place.y)
            mask[index] = true
        }
        return (centres, mask)
    }

    /// `count` values from `a` to `b`, evenly spaced, both ends exact (numpy's linspace).
    static func linspace(_ a: Double, _ b: Double, _ count: Int) -> [Double] {
        guard count > 1 else { return [a] }
        let step = (b - a) / Double(count - 1)
        return (0..<count).map { $0 == count - 1 ? b : a + Double($0) * step }
    }

    /// numpy's interp: straight lines between the given points (`xp` rising, maybe repeating a value),
    /// the end values beyond them.
    static func interpolate(_ x: Double, _ xp: [Double], _ fp: [Double]) -> Double {
        guard let lastIndex = xp.indices.last else { return 0 }
        if x < xp[0] { return fp[0] }
        if x >= xp[lastIndex] { return fp[lastIndex] }
        // The last place at or before x.
        var low = 0, high = lastIndex
        while high - low > 1 {
            let middle = (low + high) / 2
            if xp[middle] <= x { low = middle } else { high = middle }
        }
        if xp[low] == x { return fp[low] }
        return (fp[low + 1] - fp[low]) / (xp[low + 1] - xp[low]) * (x - xp[low]) + fp[low]
    }
}
