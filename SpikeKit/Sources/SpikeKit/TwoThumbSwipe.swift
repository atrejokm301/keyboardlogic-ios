import Foundation

// Beta 56: one word swiped with both thumbs. Each thumb slides over the letters near it, and the word ends when no thumb is
// left on the keys.
//
// The network was trained on one finger, so each stroke is read by it alone; joining the two lines into one would draw a jump
// across the keyboard that no finger made. What comes back is, for each stroke, which letters it may spell and when. This
// finds the words whose letters can be dealt out over the strokes: in order within a stroke, and nearly in order of time
// across them (a thumb that lands early and waits is no mistake, one that has left before its turn costs a little). Our own
// code; no other keyboard's was read. Nothing here keeps anything: a line is a word.

/// One finger's stroke of a word two thumbs swipe, as the network read it.
public struct ThumbStroke: Sendable {
    /// Rows of one log-probability per key, then the blank's.
    let emissions: [Float]
    let frames: Int
    /// For each row, since when and until when the finger was about where it is in that row (seconds).
    let from: [Double], until: [Double]
    let isTap: Bool
    /// Where the finger landed and lifted.
    let start: KeyPoint, end: KeyPoint

    /// A finger that stayed this near where it landed tapped (keys, a row down counting as one). More is a short slide, and in
    /// a word of both thumbs that's letters: d-e-s, a-s, b-n. (Whether anything is swiped at all still takes
    /// `SwipeTrack.startDistance`, so ordinary taps never get here.)
    public static let tapReach: Float = 0.4

    public static func isTap(_ points: [KeyPoint], reach: Float = tapReach) -> Bool {
        guard let first = points.first else { return true }
        return points.allSatisfy { hypotf($0.x - first.x, ($0.y - first.y) / SwipeKeys.rowPitch) < reach }
    }

    /// How far a finger may drift and still be "there", in keys.
    static let resting: Float = 0.6
    /// How surely a tap means the key under it (keys), and what it costs to leave a tap out of the word: a thumb that
    /// only brushed the keys.
    static let tapSigma: Float = 0.55
    static let tapSkipped: Float = -9

    /// A stroke that slid: `emissions` is the network's output for `track`, which has its times. `lifted`: when the finger
    /// left (a finger at rest sends no points, so the track can end before it).
    public init?(emissions: [Float], frames: Int, track: [TimedKeyPoint], lifted: Double = -1) {
        guard frames > 0, emissions.count % frames == 0, let first = track.first, let last = track.last, first.time >= 0,
              last.time >= first.time else { return nil }
        self.emissions = emissions
        self.frames = frames
        isTap = false
        start = first.point
        end = last.point
        var from: [Double] = [], until: [Double] = []
        var at = 0
        for frame in 0..<frames {
            let time = first.time + (last.time - first.time) * (Double(frame) + 0.5) / Double(frames)
            while at + 1 < track.count, track[at + 1].time <= time { at += 1 }
            let here = track[at].point
            func near(_ index: Int) -> Bool {
                hypotf(track[index].point.x - here.x, track[index].point.y - here.y) <= Self.resting
            }
            var low = at, high = at
            while low > 0, near(low - 1) { low -= 1 }
            while high + 1 < track.count, near(high + 1) { high += 1 }
            from.append(min(time, track[low].time))
            until.append(max(time, high + 1 < track.count ? track[high + 1].time : max(last.time, lifted)))
        }
        self.from = from
        self.until = until
    }

    /// A tap: the keys near where it landed.
    public init(tapAt point: KeyPoint, from: Double, until: Double, keys: SwipeKeys) {
        let costs = keys.centres.map { centre -> Float in
            let dx = centre.x - point.x, dy = centre.y - point.y
            return -(dx * dx + dy * dy) / (2 * Self.tapSigma * Self.tapSigma)
        }
        let total = log(costs.reduce(0) { $0 + exp($1) } + 1e-12)
        emissions = costs.map { $0 - total } + [Self.tapSkipped]
        frames = 1
        self.from = [from]
        self.until = [max(from, until)]
        isTap = true
        start = point
        end = point
    }
}

public struct TwoThumbSettings: Equatable, Sendable {
    /// How many partial words are followed at each length.
    /// 60 to 300 did as well on made-up thumbs; time grows with it.
    public var beam = 80
    /// What a letter swiped after the next one was already left costs, per second between them, and at most.
    public var disorder: Double = 25
    public var mostDisorder: Double = 9
    /// What it costs when a thumb still on its last letter gives it again ("ana": a held while the other thumb does n).
    public var heldAgain: Double = 3
    /// What it costs per key, squared, that a stroke's first letter is from where the finger landed and its last from where it
    /// lifted: the network drops short last hops ("puedes" as "puede"), which the finger's own ends show.
    public var landWeight: Double = 0.6
    public var liftWeight: Double = 1.2
    /// A letter this unlikely everywhere on a stroke isn't tried there.
    public var leastLikely: Float = -11
    public init() {}
}

extension SwipeTraced {
    /// How much of `path` two thumbs traced: each letter near any stroke's line, the first near where a finger landed, the last
    /// near where one lifted. In no order: the search has seen to that.
    public static func share(strokes: [[KeyPoint]], path: [UInt8], keys: SwipeKeys, radius: Float, liftRadius: Float) -> Share {
        let strokes = strokes.filter { !$0.isEmpty }
        guard let firstKey = path.first, let lastKey = path.last, !strokes.isEmpty,
              path.allSatisfy({ Int($0) < keys.centres.count }) else { return Share(traced: 0, letters: path.count, first: false, last: false) }
        func centre(_ key: UInt8) -> KeyPoint { keys.centres[Int(key)] }
        let traced = path.filter { key in
            strokes.contains { points in
                points.indices.contains { distance2(centre(key), points[$0], points[min($0 + 1, points.count - 1)]) <= radius * radius }
            }
        }.count
        return Share(traced: traced, letters: path.count,
                     first: strokes.contains { distance2(centre(firstKey), $0[0], $0[0]) <= radius * radius },
                     last: strokes.contains { distance2(centre(lastKey), $0[$0.count - 1], $0[$0.count - 1]) <= liftRadius * liftRadius })
    }
}

enum TwoThumbSearch {
    /// How likely a stroke's rows up to each one spell the letters given to it so far, ending in a blank or in the last.
    private final class Line {
        let blank: [Double], letter: [Double]
        /// The likelihood of the whole stroke if nothing more comes from it, and the most it can still be.
        let whole: Double, best: Double
        let lastKey: Int
        let from: Double, until: Double

        init(blank: [Double], letter: [Double], whole: Double, best: Double, lastKey: Int, from: Double, until: Double) {
            self.blank = blank
            self.letter = letter
            self.whole = whole
            self.best = best
            self.lastKey = lastKey
            self.from = from
            self.until = until
        }
    }

    private struct Partial {
        var node: Int
        var lines: [Line]
        var stroke: Int
        var from: Double, until: Double
        var cost: Double
        var rank: Double
    }

    /// The word paths these strokes may spell together, each once, with its likelihood.
    static func search(_ trie: SwipeTrie, _ strokes: [ThumbStroke], keys: SwipeKeys, settings: TwoThumbSettings) -> [NeuralSwipeDecoder.End] {
        let width = keys.letters.count + 1
        guard !strokes.isEmpty, strokes.allSatisfy({ $0.emissions.count == $0.frames * width }) else { return [] }
        let blankKey = width - 1
        // For each stroke: the most the rows after each one can still give, and the best each key does anywhere.
        let rest = strokes.map { stroke -> [Double] in
            var rest = [Double](repeating: 0, count: stroke.frames)
            var sum = 0.0
            for frame in stride(from: stroke.frames - 1, through: 0, by: -1) {
                rest[frame] = sum
                sum += Double(stroke.emissions[(frame * width)..<((frame + 1) * width)].max() ?? 0)
            }
            return rest
        }
        let peak = strokes.map { stroke in
            (0..<width).map { key in (0..<stroke.frames).map { stroke.emissions[$0 * width + key] }.max() ?? -.infinity }
        }
        let empty = strokes.map { stroke -> Line in
            var blank: [Double] = []
            var sum = 0.0
            for frame in 0..<stroke.frames {
                sum += Double(stroke.emissions[frame * width + blankKey])
                blank.append(sum)
            }
            let most = Double((0..<stroke.frames).reduce(Float(0)) { $0 + (stroke.emissions[($1 * width)..<(($1 + 1) * width)].max() ?? 0) })
            return Line(blank: blank, letter: [Double](repeating: NeuralSwipeDecoder.impossible, count: stroke.frames), whole: sum,
                        best: most, lastKey: -1, from: 0, until: 0)
        }

        /// `line` with one letter more from stroke `s`; nil when its rows can't give it.
        func add(_ key: Int, to line: Line, of s: Int) -> Line? {
            let stroke = strokes[s]
            let impossible = NeuralSwipeDecoder.impossible
            var blank = [Double](repeating: impossible, count: stroke.frames), letter = blank
            var best = impossible, bestFrame = 0, bestArrival = impossible
            for frame in 0..<stroke.frames {
                let row = frame * width
                let before: Double
                if frame == 0 {
                    before = line.lastKey < 0 ? 0 : impossible
                } else {
                    before = key == line.lastKey ? line.blank[frame - 1] : NeuralSwipeDecoder.logAdd(line.blank[frame - 1], line.letter[frame - 1])
                }
                let e = Double(stroke.emissions[row + key])
                let arrival = before <= impossible ? impossible : before + e
                let stay = frame > 0 && letter[frame - 1] > impossible ? letter[frame - 1] + e : impossible
                letter[frame] = NeuralSwipeDecoder.logAdd(arrival, stay)
                if frame > 0 {
                    let total = NeuralSwipeDecoder.logAdd(blank[frame - 1], letter[frame - 1])
                    blank[frame] = total <= impossible ? impossible : total + Double(stroke.emissions[row + blankKey])
                }
                let total = NeuralSwipeDecoder.logAdd(blank[frame], letter[frame])
                if total > impossible { best = max(best, total + rest[s][frame]) }
                if arrival > impossible, arrival + rest[s][frame] > bestArrival {
                    bestArrival = arrival + rest[s][frame]
                    bestFrame = frame
                }
            }
            guard best > impossible else { return nil }
            let end = stroke.frames - 1
            return Line(blank: blank, letter: letter, whole: NeuralSwipeDecoder.logAdd(blank[end], letter[end]), best: best, lastKey: key,
                        from: stroke.from[bestFrame], until: stroke.until[bestFrame])
        }

        var found: [Int: (depth: Int, likelihood: Double)] = [:]
        var partials = [Partial(node: 0, lines: empty, stroke: -1, from: 0, until: 0, cost: 0, rank: 0)]
        return trie.data.withUnsafeBytes { raw -> [NeuralSwipeDecoder.End] in
            func word32(_ at: Int) -> UInt32 { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
            let centres = keys.centres
            func apart(_ key: Int, _ point: KeyPoint) -> Double { Double(SwipeTraced.distance2(centres[key], point, point)) }
            var depth = 0
            while !partials.isEmpty, depth < 64 {
                depth += 1
                var next: [Partial] = []
                for partial in partials {
                    let count = Int(raw[trie.childCountAt + partial.node])
                    guard count > 0 else { continue }
                    let first = Int(word32(trie.firstChildAt + partial.node * 4))
                    for child in first..<(first + count) {
                        let key = Int(raw[trie.keyAt + child])
                        for s in strokes.indices {
                            let line = partial.lines[s]
                            if key == line.lastKey, partial.stroke != s {
                                // The thumb is still there from before: its letter again.
                                let late = max(0, partial.from - line.until)
                                let cost = partial.cost + settings.heldAgain + min(settings.mostDisorder, settings.disorder * late)
                                next.append(Partial(node: child, lines: partial.lines, stroke: s, from: line.from, until: line.until,
                                                    cost: cost, rank: partial.lines.reduce(-cost) { $0 + $1.best }))
                            }
                            guard peak[s][key] > settings.leastLikely, let longer = add(key, to: line, of: s) else { continue }
                            var cost = partial.cost
                            if partial.stroke >= 0, partial.stroke != s {
                                // The letter before was reached only after this thumb had left this one.
                                cost += min(settings.mostDisorder, settings.disorder * max(0, partial.from - longer.until))
                            }
                            if line.lastKey < 0, !strokes[s].isTap { cost += settings.landWeight * apart(key, strokes[s].start) }
                            var lines = partial.lines
                            lines[s] = longer
                            next.append(Partial(node: child, lines: lines, stroke: s, from: longer.from, until: longer.until, cost: cost,
                                                rank: lines.reduce(-cost) { $0 + $1.best }))
                        }
                    }
                }
                if next.count > settings.beam {
                    var order = Array(next.indices)
                    NeuralSwipeDecoder.selectBest(&order, by: next.map(\.rank), count: next.count, keep: settings.beam)
                    next = order.prefix(settings.beam).map { next[$0] }
                }
                partials = next
                for partial in partials {
                    let group = Int(Int32(bitPattern: word32(trie.groupAt + partial.node * 4)))
                    guard group >= 0 else { continue }
                    var likelihood = partial.lines.reduce(-partial.cost) { $0 + $1.whole }
                    for (s, line) in partial.lines.enumerated() where line.lastKey >= 0 && !strokes[s].isTap {
                        likelihood -= settings.liftWeight * apart(line.lastKey, strokes[s].end)
                    }
                    if likelihood > (found[group]?.likelihood ?? -.greatestFiniteMagnitude) { found[group] = (depth, likelihood) }
                }
            }
            return found.map { NeuralSwipeDecoder.End(group: $0.key, depth: $0.value.depth, likelihood: $0.value.likelihood) }
                .sorted { $0.likelihood > $1.likelihood }.prefix(settings.beam).map { $0 }
        }
    }
}
