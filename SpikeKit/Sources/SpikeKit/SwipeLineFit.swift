import Foundation

// Beta 50: how well a finger's line fits one word's keys, for the neural reader. Its network is right far more often than
// the classic reader, but it loses short hops ("la" came out "las", "hacer" as "hace"), which the line itself shows. So
// each word the network found is measured the classic reader's way too (SHARK2: by shape and by place), and by where the
// finger lifted. Nothing here keeps anything: a line is a word.

public struct SwipeLineFit: Sendable {
    /// Points the line and each word's path are cut into.
    static let samples = 32
    /// A last hop shorter than this (keys) is to a neighbour on the same row: a → s, e → r, i → o.
    static let shortHop: Float = 1.3
    /// How far past the last key's middle fingers lift, along the way they came (keys): after a hop to a neighbour they
    /// slide on. The middle of 48,656 public recordings (Spanish 0.35 and 0.07, English 0.23 and 0.10).
    static let slideShort: Float = 0.3
    static let slideLong: Float = 0.08

    /// The line as drawn, and moved to the middle and scaled to one size.
    private let x: [Float], y: [Float], scaledX: [Float], scaledY: [Float]
    private let start: KeyPoint, end: KeyPoint

    /// Nil for a line with no length (a finger that never moved).
    public init?(_ points: [KeyPoint]) {
        guard let start = points.first, let end = points.last else { return nil }
        let length = SwipeDecoder.length(of: points)
        guard length.isFinite, length > 0 else { return nil }
        var x = [Float](repeating: 0, count: Self.samples), y = x
        points.withUnsafeBufferPointer { p in
            SwipeDecoder.resample(count: p.count, x: { p[$0].x }, y: { p[$0].y }, length: length, into: &x, &y)
        }
        self.x = x
        self.y = y
        SwipeDecoder.normalize(&x, &y)
        scaledX = x
        scaledY = y
        self.start = start
        self.end = end
    }

    /// How far the line is from `path` (keys, two or more): `line`, the classic reader's cost by shape, place and start
    /// with its own settings; `lift`, how far the finger lifted from where it does for this last key (keys, squared); and
    /// whether the last hop is to a neighbour.
    public func measure(_ path: [UInt8], keys: SwipeKeys, settings: SwipeSettings = SwipeSettings())
        -> (line: Float, lift: Float, endsShort: Bool) {
        guard path.count >= 2 else { return (0, 0, false) }
        let centres = path.map { keys.centres[Int($0)] }
        var px = [Float](repeating: 0, count: Self.samples), py = px
        SwipeDecoder.resample(count: centres.count, x: { centres[$0].x }, y: { centres[$0].y }, length: keys.length(of: path),
                              into: &px, &py)
        let place = Self.apart(x, y, px, py)
        SwipeDecoder.normalize(&px, &py)
        let shape = Self.apart(scaledX, scaledY, px, py)
        let from = centres[0], before = centres[centres.count - 2], last = centres[centres.count - 1]
        let began = (start.x - from.x) * (start.x - from.x) + (start.y - from.y) * (start.y - from.y)
        let line = 0.5 * (shape / (settings.shapeSigma * settings.shapeSigma) + place / (settings.placeSigma * settings.placeSigma)
            + began / (settings.startSigma * settings.startSigma))
        // Along the way the finger came, and across it.
        let hop = max(1e-3, hypotf(last.x - before.x, last.y - before.y))
        let ux = (last.x - before.x) / hop, uy = (last.y - before.y) / hop
        let dx = end.x - last.x, dy = end.y - last.y
        let short = hop < Self.shortHop
        let along = dx * ux + dy * uy - (short ? Self.slideShort : Self.slideLong), across = dy * ux - dx * uy
        return (line, along * along + across * across, short)
    }

    private static func apart(_ ax: [Float], _ ay: [Float], _ bx: [Float], _ by: [Float]) -> Float {
        var sum: Float = 0
        for index in 0..<samples {
            let dx = ax[index] - bx[index], dy = ay[index] - by[index]
            sum += dx * dx + dy * dy
        }
        return sum / Float(samples)
    }
}
