import CoreGraphics
import Foundation

// The swipe line's shape (build 19): a smooth curve through the finger's points, cut to its last stretch
// and, when tapered, thinning toward its tail. Only the drawing uses it: the decoder still gets the raw
// points. Nothing here is logged or kept: a path is a word.

/// How the line ends behind the finger.
public enum SwipeTrailShape: String, CaseIterable, Sendable {
    /// Thins to a point behind the finger, like a comet.
    case tapered
    /// The same width all along (builds 14–18).
    case even

    public var title: String {
        switch self {
        case .tapered: return "Tapered"
        case .even: return "Even"
        }
    }
}

/// How much of what's behind the line shows through it (build 19: a little).
public enum SwipeTrailOpacity: String, CaseIterable, Sendable {
    case light, medium, strong

    /// The colours' alpha.
    public var alpha: CGFloat {
        switch self {
        case .light: return 0.5
        case .medium: return 0.7
        case .strong: return 0.9   // builds 14–18
        }
    }

    public var title: String { "\(Int((alpha * 100).rounded()))%" }
}

public enum SwipeTrailGeometry {
    /// A smooth line through `raw`: points every `spacing` (counted from the finger back, so they slide
    /// along with it instead of shimmering), each then averaged with its neighbours (a bell curve `soften`
    /// points wide, so a sharp turn at a key becomes a curve). Near the ends the averaging narrows evenly
    /// on both sides, so nothing is pulled off the path: it starts at the first raw point and ends
    /// exactly under the finger.
    public static func smoothed(_ raw: [CGPoint], spacing: CGFloat = 3, soften: CGFloat = 12) -> [CGPoint] {
        guard raw.count > 2, spacing > 0 else { return raw }
        // Even spacing, whatever the touch rate, from the finger back to the tail.
        var even: [CGPoint] = [raw[raw.count - 1]]
        var since: CGFloat = 0
        for index in stride(from: raw.count - 1, to: 0, by: -1) {
            var a = raw[index]
            let b = raw[index - 1]
            var gap = distance(a, b)
            while gap > 0, since + gap >= spacing {
                let t = (spacing - since) / gap
                let point = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                even.append(point)
                a = point
                gap = distance(a, b)
                since = 0
            }
            since += gap
        }
        if distance(even[even.count - 1], raw[0]) > 1e-9 { even.append(raw[0]) }
        even.reverse()
        guard even.count > 2 else { return even }
        let last = even.count - 1
        let sigma = max(soften / spacing, 0.01)   // in points of the line
        let widest = Int((3 * sigma).rounded(.up))
        // Bell weights for each reach, its width narrowed with it.
        let weights: [[CGFloat]] = (0...widest).map { reach in
            let width = max(CGFloat(reach) / 3, 0.01)
            return (0...reach).map { exp(-CGFloat($0 * $0) / (2 * width * width)) }
        }
        var soft = even
        for index in 1..<last {
            let reach = min(widest, index, last - index)
            let w = weights[reach]
            var x = even[index].x * w[0], y = even[index].y * w[0], total = w[0]
            for step in stride(from: 1, through: reach, by: 1) {
                x += (even[index - step].x + even[index + step].x) * w[step]
                y += (even[index - step].y + even[index + step].y) * w[step]
                total += 2 * w[step]
            }
            soft[index] = CGPoint(x: x / total, y: y / total)
        }
        return soft
    }

    /// The last `length` points of the line, measured back from its end; the first point is placed
    /// exactly, so the tail slides along instead of jumping from point to point.
    public static func lastStretch(_ line: [CGPoint], length: CGFloat) -> [CGPoint] {
        guard line.count > 1 else { return line }
        var kept: CGFloat = 0
        var index = line.count - 1
        while index > 0 {
            let piece = distance(line[index - 1], line[index])
            if kept + piece >= length {
                let t = piece > 0 ? (length - kept) / piece : 0
                let cut = CGPoint(x: line[index].x + (line[index - 1].x - line[index].x) * t,
                                  y: line[index].y + (line[index - 1].y - line[index].y) * t)
                return [cut] + line[index...]
            }
            kept += piece
            index -= 1
        }
        return line
    }

    /// The line cut into pieces of `pieceLength`, counted from its end (the finger) back to its tail,
    /// each with how far its middle is from the finger. Each piece runs tail to head like the line, and
    /// neighbours share their end point, so nothing's missing between them. The first piece is the finger's.
    /// With `overlap`, each piece also runs that much further toward the tail, over its neighbour: drawn
    /// with flat ends, pieces that only touch leave a faint line where their soft edges meet.
    public static func pieces(_ line: [CGPoint], pieceLength: CGFloat,
                              overlap: CGFloat = 0) -> [(points: [CGPoint], fromHead: CGFloat)] {
        guard line.count > 1, pieceLength > 0 else { return line.isEmpty ? [] : [(line, 0)] }
        // How far each point is from the finger, along the line.
        let count = line.count
        var back = [CGFloat](repeating: 0, count: count)
        for index in stride(from: count - 2, through: 0, by: -1) {
            back[index] = back[index + 1] + distance(line[index], line[index + 1])
        }
        let total = back[0]
        func point(at s: CGFloat) -> CGPoint {
            for index in 0..<count - 1 where back[index] >= s && back[index + 1] <= s {
                let span = back[index] - back[index + 1]
                guard span > 0 else { return line[index] }
                let t = (back[index] - s) / span
                return CGPoint(x: line[index].x + (line[index + 1].x - line[index].x) * t,
                               y: line[index].y + (line[index + 1].y - line[index].y) * t)
            }
            return s >= total ? line[0] : line[count - 1]
        }
        var result: [(points: [CGPoint], fromHead: CGFloat)] = []
        var near: CGFloat = 0
        while near < total {
            let far = min(total, near + pieceLength)
            let reach = min(total, far + max(0, overlap))
            var points = [point(at: reach)]
            for index in 0..<count where back[index] < reach && back[index] > near { points.append(line[index]) }
            points.append(point(at: near))
            result.append((points, (near + far) / 2))
            near = far
        }
        return result
    }

    /// The line's width at `fromHead` points behind the finger: `full` near the finger and, tapered,
    /// thinning from a third of the way back to a sixth of it at `length`.
    public static func width(fromHead: CGFloat, full: CGFloat, length: CGFloat, shape: SwipeTrailShape) -> CGFloat {
        guard shape == .tapered, length > 0 else { return full }
        let fullFor = length * 0.35
        guard fromHead > fullFor else { return full }
        let t = min(1, (fromHead - fullFor) / (length - fullFor))
        return full * (1 - t * (1 - 1.0 / 6))
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
    static func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
}
