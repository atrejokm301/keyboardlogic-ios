import Foundation

// Swipe typing (build 14): which word a finger's path over the keys means.
//
// SHARK2 (Kristensson and Zhai, 2004). Every word has an ideal path: straight lines between the centres
// of its letters' keys. A swipe is compared with the paths of the words that start and end near where
// it started and ended, in two ways: by shape (both made the same size and laid over each other) and by
// place (as drawn on the keys). The closer on both, and the more common the word, the better.
//
// Everything is counted in keys (`KeyPoint`), so the keyboard's width doesn't matter. Nothing here keeps
// or logs a path: a path is a word.

/// One word a swipe may mean.
public struct SwipeCandidate: Equatable, Sendable {
    public let word: String
    public let frequency: UInt8
    public let languages: SwipeLanguages
    /// Lower is better. Words that trace the same path ("pero", "perro") differ only by how common they are.
    public let cost: Float
    /// How far the swipe is from the word's path, whatever the word: 0 is a perfect trace.
    public let fit: Float
    /// The same for words that trace the same path (and for no others in one answer).
    public let path: Int
}

public struct SwipeSettings: Equatable, Sendable {
    /// Points each path is cut into.
    public var samples = 32
    /// How far, in keys, a swipe may start from a word's first key and end from its last. People land on
    /// the first key about as surely as they tap it, and lift less carefully.
    public var startRadius: Float = 1.6
    public var endRadius: Float = 2.4
    /// A word's path may be this many times shorter or longer than the swipe, give or take `lengthSlack` keys.
    public var lengthRatio: Float = 1.9
    public var lengthSlack: Float = 1.5
    /// How far off counts as one "step" of doubt: in shape (paths scaled to size 1) and in place (keys).
    public var shapeSigma: Float = 0.23
    public var placeSigma: Float = 0.4
    /// The same for where the swipe starts and where it ends, in keys.
    public var startSigma: Float = 0.56
    public var endSigma: Float = 0.64
    /// How much longer or shorter than a word's path a swipe may be, as a ratio: "there" passes the
    /// same keys as "the" and then goes on, and only its length tells them apart. 0 leaves length out.
    public var lengthSigma: Float = 0
    /// What one step of the word lists' frequency scale (0–255) is worth.
    public var frequencyWeight: Float = 0.035
    /// What a word costs for not being in the language being written (`decode`'s `prefer`): "all" and
    /// Spanish "al" trace the same path, and only the words around them say which was meant.
    public var otherLanguageCost: Float = 2
    /// What a flagged word costs (`SwipeLanguages.flagged`): it wins only where the path leaves little
    /// doubt. A personal word is never held back.
    public var flaggedCost: Float = 2
    /// A swipe shorter than this many keys is not one.
    public var shortest: Float = 0.6
    /// A word whose path is further from the swipe than this isn't offered: the finger wrote something
    /// else, or nothing. (99 of 100 public swipes whose first guess was right fit better than this.)
    public var worstFit: Float = 9
    /// Beta 20: what a word costs that was just swiped here and deleted at once (`decode`'s `demoted`):
    /// the same path would give it back, and the delete just said it's wrong. Enough to put it behind
    /// the other likely words (the bar's three places go to them), not out of reach: with nothing else
    /// near the path it's still given.
    public var demotedCost: Float = 6
    /// Beta 50: what a leaning (`SwipeLean`) and the user's own use of a word (`SwipeHabits`), both natural log, are worth
    /// on this scale, where a step of frequency is 0.035 and not the neural reader's 0.08; and the most the other language
    /// costs.
    public var logWeight: Float = 0.42
    public var mostLanguageCost: Float = 2.2

    public init() {}
}

public struct SwipeDecoder: Sendable {
    public let lexicons: [SwipeLexicon]
    public var settings: SwipeSettings

    /// The lexicons must be laid out on the same keys (the first one's are used).
    public init(lexicons: [SwipeLexicon], settings: SwipeSettings = SwipeSettings()) {
        self.lexicons = lexicons
        self.settings = settings
    }

    /// How long a path is, in keys.
    public static func length(of points: [KeyPoint]) -> Float {
        var total: Float = 0
        for index in points.indices.dropFirst() {
            total += hypotf(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y)
        }
        return total
    }

    /// The words a swipe may mean, likeliest first. `firstKey` keeps only words that start on that key.
    /// `prefer` is the language being written, if the words before say so: words of the other one are
    /// still offered, a little behind. The user's own words belong to both. Beta 20: `bonus` is what a
    /// word (lowercased) gains from the words before it (`SwipeContextBonus`), `demoted` the words just
    /// swiped here and deleted (`demotedCost` each). Beta 50: `lean` and `habits` as in
    /// `NeuralSwipeDecoder.decodeWithOwn`.
    public func decode(_ swipe: [KeyPoint], firstKey: UInt8? = nil, prefer: SwipeLanguages? = nil,
                       limit: Int = 5, bonus: [String: Float] = [:], demoted: Set<String> = [], lean: Float? = nil,
                       habits: [String: Float] = [:]) -> [SwipeCandidate] {
        guard let keys = lexicons.first?.keys, limit > 0, swipe.count >= 2 else { return [] }
        let prefer = lean.map(SwipeLean.language) ?? prefer
        let otherLanguage = lean.map { min(settings.mostLanguageCost, settings.logWeight * abs($0)) } ?? settings.otherLanguageCost
        let n = max(8, settings.samples)
        let swipeLength = Self.length(of: swipe)
        guard swipeLength >= settings.shortest, swipeLength.isFinite else { return [] }

        // The swipe, cut into n points the same distance apart: as drawn, and scaled for its shape.
        var gx = [Float](repeating: 0, count: n), gy = [Float](repeating: 0, count: n)
        swipe.withUnsafeBufferPointer { points in
            Self.resample(count: points.count, x: { points[$0].x }, y: { points[$0].y }, length: swipeLength, into: &gx, &gy)
        }
        var sx = gx, sy = gy
        Self.normalize(&sx, &sy)

        // The keys near the swipe's two ends.
        let start = swipe[0], end = swipe[swipe.count - 1]
        func near(_ point: KeyPoint, within radius: Float) -> [(key: Int, cost: Float)] {
            keys.centres.indices.compactMap {
                let dx = keys.centres[$0].x - point.x, dy = keys.centres[$0].y - point.y
                return dx * dx + dy * dy <= radius * radius ? ($0, dx * dx + dy * dy) : nil
            }
        }
        let startCost = 0.5 / (settings.startSigma * settings.startSigma)
        let endCost = 0.5 / (settings.endSigma * settings.endSigma)
        if let firstKey, Int(firstKey) >= keys.centres.count { return [] }
        let firsts = firstKey.map { [(key: Int($0), cost: Float(0))] } ?? near(start, within: settings.startRadius)
        let lasts = near(end, within: settings.endRadius)
        guard !firsts.isEmpty, !lasts.isEmpty else { return [] }

        struct Scored {
            var lexicon: Int
            var group: Int
            var cost: Float       // by shape and place only
            var best: Float       // with its most common word's frequency
        }
        var scored: [Scored] = []
        var tx = [Float](repeating: 0, count: n), ty = [Float](repeating: 0, count: n)
        var ux = tx, uy = ty
        let shape = 0.5 / (settings.shapeSigma * settings.shapeSigma)
        let place = 0.5 / (settings.placeSigma * settings.placeSigma)
        let shortestPath = swipeLength / settings.lengthRatio - settings.lengthSlack
        let longestPath = swipeLength * settings.lengthRatio + settings.lengthSlack
        let centreX = keys.centres.map(\.x), centreY = keys.centres.map(\.y)
        let lengthCost = settings.lengthSigma > 0 ? 0.5 / (settings.lengthSigma * settings.lengthSigma) : 0

        for (lexiconIndex, lexicon) in lexicons.enumerated() where lexicon.keys == keys {
            let k = lexicon.keyCount
            lexicon.data.withUnsafeBytes { raw in
                func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
                for first in firsts {
                    for last in lasts {
                        let bucket = first.key * k + last.key
                        let ends = startCost * first.cost + endCost * last.cost
                        let from = word32(lexicon.bucketStart + bucket * 4), to = word32(lexicon.bucketStart + bucket * 4 + 4)
                        for group in from..<to {
                            let pathLength = Float(bitPattern: UInt32(littleEndian:
                                raw.loadUnaligned(fromByteOffset: lexicon.groupLength + group * 4, as: UInt32.self)))
                            guard pathLength >= shortestPath, pathLength <= longestPath else { continue }
                            let keyFrom = word32(lexicon.groupKeyOffset + group * 4)
                            let keyTo = word32(lexicon.groupKeyOffset + group * 4 + 4)
                            let base = lexicon.keyBlob + keyFrom
                            Self.resample(count: keyTo - keyFrom, x: { centreX[Int(raw[base + $0])] },
                                          y: { centreY[Int(raw[base + $0])] }, length: pathLength, into: &tx, &ty)
                            // By place: how far apart the two are, point by point, on the keys. The
                            // distances are squared before they're averaged, so one corner missed by a
                            // key counts for more than a small wobble all the way along.
                            var placeSum: Float = 0
                            for index in 0..<n {
                                let dx = gx[index] - tx[index], dy = gy[index] - ty[index]
                                placeSum += dx * dx + dy * dy
                            }
                            // By shape: the same, with both scaled to one size around their middles.
                            ux = tx
                            uy = ty
                            Self.normalize(&ux, &uy)
                            var shapeSum: Float = 0
                            for index in 0..<n {
                                let dx = sx[index] - ux[index], dy = sy[index] - uy[index]
                                shapeSum += dx * dx + dy * dy
                            }
                            let stretch = logf(swipeLength / max(pathLength, 0.25))
                            let cost = shape * shapeSum / Float(n) + place * placeSum / Float(n) + ends
                                + lengthCost * stretch * stretch
                            guard cost <= settings.worstFit else { continue }
                            let top = Float(raw[lexicon.groupMaxFrequency + group])
                            scored.append(Scored(lexicon: lexiconIndex, group: group, cost: cost,
                                                 best: cost - settings.frequencyWeight * top))
                        }
                    }
                }
            }
        }
        // A path's best case is its commonest word in the language being written.
        scored.sort { $0.best < $1.best }
        func languageCost(_ languages: SwipeLanguages) -> Float {
            guard !languages.contains(.own) else { return 0 }
            let flagged = languages.contains(.flagged) ? settings.flaggedCost : 0
            guard let prefer, languages.isDisjoint(with: prefer) else { return flagged }
            return flagged + otherLanguage
        }

        // What a word gains from the words before it, or loses for having just been deleted here.
        // Only words that gain need their spelling read before they are kept.
        let mostBonus = max(0, bonus.values.max() ?? 0) + settings.logWeight * max(0, habits.values.max() ?? 0)
        func adjustment(_ word: String) -> Float {
            guard !bonus.isEmpty || !demoted.isEmpty || !habits.isEmpty else { return 0 }
            let lowered = word.lowercased()
            var change: Float = 0
            if let gain = bonus[lowered], gain > 0 { change -= gain }
            if let gain = habits[lowered], gain > 0 { change -= settings.logWeight * gain }
            if demoted.contains(lowered) { change += settings.demotedCost }
            return change
        }

        // The words of the best paths, until no path left could still hold a better word (one that
        // gains the most any word gains included).
        var found: [SwipeCandidate] = []
        var seen: [String: Int] = [:]
        // One path can be in two lists (the main one and the personal one), and is then scored
        // twice, to the very same cost: its words are still "on one path".
        var pathOf: [UInt32: Int] = [:]
        for (rank, entry) in scored.enumerated() {
            let path = pathOf[entry.cost.bitPattern] ?? rank
            pathOf[entry.cost.bitPattern] = path
            if found.count >= limit {
                let kth = found.map(\.cost).sorted()[limit - 1]
                if entry.best - mostBonus > kth { break }
            }
            let lexicon = lexicons[entry.lexicon]
            lexicon.data.withUnsafeBytes { raw in
                func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
                let from = word32(lexicon.groupFirstWord + entry.group * 4), to = word32(lexicon.groupFirstWord + entry.group * 4 + 4)
                for index in from..<to {
                    let frequency = raw[lexicon.wordFrequency + index]
                    let languages = SwipeLanguages(rawValue: raw[lexicon.wordFlags + index])
                    let text = lexicon.text(of: index, in: raw)
                    let candidate = SwipeCandidate(word: text, frequency: frequency,
                                                   languages: languages,
                                                   cost: entry.cost - settings.frequencyWeight * Float(frequency)
                                                       + languageCost(languages) + adjustment(text),
                                                   fit: entry.cost, path: path)
                    // The same word in two lists (the main one and the personal one): the better of the
                    // two, and as a personal word it isn't flagged.
                    if let at = seen[candidate.word] {
                        var both = candidate.languages.union(found[at].languages)
                        if both.contains(.own) { both.remove(.flagged) }
                        let better = candidate.cost < found[at].cost ? candidate : found[at]
                        found[at] = SwipeCandidate(word: better.word, frequency: better.frequency, languages: both,
                                                   cost: better.cost, fit: better.fit, path: found[at].path)
                    } else {
                        seen[candidate.word] = found.count
                        found.append(candidate)
                    }
                }
            }
        }
        found.sort { $0.cost != $1.cost ? $0.cost < $1.cost : $0.word < $1.word }
        return Array(found.prefix(limit))
    }

    /// `count` points along a path, the same distance apart, first and last included.
    static func resample(count: Int, x: (Int) -> Float, y: (Int) -> Float, length: Float,
                         into outX: inout [Float], _ outY: inout [Float]) {
        let n = outX.count
        guard count >= 1 else { return }
        guard count >= 2, length > 0 else {
            for index in 0..<n {
                outX[index] = x(0)
                outY[index] = y(0)
            }
            return
        }
        let step = length / Float(n - 1)
        var ax = x(0), ay = y(0)
        outX[0] = ax
        outY[0] = ay
        var made = 1
        var walked: Float = 0      // along the path, up to (ax, ay)
        var next = 1
        while made < n - 1, next < count {
            let bx = x(next), by = y(next)
            let segment = hypotf(bx - ax, by - ay)
            let target = step * Float(made)
            if walked + segment >= target, segment > 0 {
                let part = (target - walked) / segment
                ax += (bx - ax) * part
                ay += (by - ay) * part
                walked = target
                outX[made] = ax
                outY[made] = ay
                made += 1
            } else {
                walked += segment
                ax = bx
                ay = by
                next += 1
            }
        }
        // Rounding can leave the last few unset: they are the path's end.
        let lastX = x(count - 1), lastY = y(count - 1)
        while made < n {
            outX[made] = lastX
            outY[made] = lastY
            made += 1
        }
    }

    /// Moves a path's middle to (0, 0) and scales it so its longer side is 1. A path that is nearly a
    /// point keeps its size: scaling it up would only magnify a finger's wobble.
    static func normalize(_ x: inout [Float], _ y: inout [Float]) {
        let n = x.count
        guard n > 0 else { return }
        var minX = x[0], maxX = x[0], minY = y[0], maxY = y[0], sumX: Float = 0, sumY: Float = 0
        for index in 0..<n {
            minX = min(minX, x[index])
            maxX = max(maxX, x[index])
            minY = min(minY, y[index])
            maxY = max(maxY, y[index])
            sumX += x[index]
            sumY += y[index]
        }
        let middleX = sumX / Float(n), middleY = sumY / Float(n)
        let side = max(maxX - minX, maxY - minY, 0.25)
        for index in 0..<n {
            x[index] = (x[index] - middleX) / side
            y[index] = (y[index] - middleY) / side
        }
    }
}
