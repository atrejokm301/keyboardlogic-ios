import Foundation

// Beta 35: swiping isn't verbatim like dictation. The word that fits the sentence may come out, but only a word that was
// traced: the words before may only change a swipe into a word whose letters the finger went near, at least the
// setting's share of them, in order, starting where it landed and ending where it lifted, or into a word on the very
// same keys (pero/perro, creo/creó: there only the words before can tell). Otherwise the reader's own best word for the
// line is typed, as with nothing before it. Whatever reads the path: the network or the classic reader.
//
// Everything is counted in keys (`KeyPoint`): one key across is 1, one row down `SwipeKeys.rowPitch`. Nothing here keeps
// anything: a path is a word.

public struct SwipeTracedSettings: Equatable, Sendable {
    /// The share of a word's letters the finger must have gone near (repeats in a row count once: "perro" is p-e-r-o).
    /// Three settings: Exact 0.90, Balanced 0.85 (the default), Smart 0.80.
    public var minimum: Float = 0.85
    /// How near the finger must pass a key's middle for its letter to count, in keys (a row down counts 1.75): about a
    /// key across, most of a row up or down. Measured on real swipes from FUTO's dataset (beta 35, 2,854 known
    /// words): at 0.75 only 85% of right words had 85% of their letters traced (people cut corners: "the" seldom dips to
    /// the h), at 1.25 97.4%, at 1.5 98.7%; at 1.5 the rule kept back the fewest right words the words before had fixed.
    public var radius: Float = 1.5
    /// How near the finger must lift from the word's last key. Fingers lift less carefully than they land (the classic
    /// reader allows 2.4 keys at the end, 1.6 at the start): at 1.5 only 96.4% of right words passed (the same swipes).
    public var liftRadius: Float = 2.4

    public init(minimum: Float = 0.85, radius: Float = 1.5, liftRadius: Float = 2.4) {
        self.minimum = minimum
        self.radius = radius
        self.liftRadius = liftRadius
    }
}

/// The setting (beta 35): how much of a word must be swiped through for the words before to pick it.
public enum SwipeEffort: String, CaseIterable, Sendable {
    case exact, balanced, smart

    /// Balanced: 85% of the letters.
    public static let standard: SwipeEffort = .balanced
    public static let key = "swipeEffort"

    public var minimum: Float {
        switch self {
        case .exact: return 0.90
        case .balanced: return 0.85
        case .smart: return 0.80
        }
    }

    public var title: String {
        switch self {
        case .exact: return "Exact 90%"
        case .balanced: return "Balanced 85%"
        case .smart: return "Smart 80%"
        }
    }

    public var settings: SwipeTracedSettings { SwipeTracedSettings(minimum: minimum) }

    public static func load(_ value: String?) -> SwipeEffort {
        value.flatMap(SwipeEffort.init(rawValue:)) ?? .standard
    }
}

public enum SwipeTraced {
    /// How much of a word the swipe traced: letters passed near, in order, and whether the first one was where the
    /// finger landed and the last where it lifted.
    public struct Share: Equatable, Sendable {
        public let traced: Int
        public let letters: Int
        public let first: Bool
        public let last: Bool

        public init(traced: Int, letters: Int, first: Bool, last: Bool = true) {
            self.traced = traced
            self.letters = letters
            self.first = first
            self.last = last
        }

        public var fraction: Float { letters == 0 ? 0 : Float(traced) / Float(letters) }

        /// Enough of the word was traced, from its first letter to its last ("the" isn't a swipe of "there": review).
        public func passes(_ minimum: Float) -> Bool {
            // A hair under, so 17 of 20 is 85% however the division rounds.
            first && last && letters > 0 && Float(traced) >= minimum * Float(letters) - 1e-4
        }
    }

    /// How much of `path` (keys, a repeat in a row once) the swipe `points` traced. A letter counts when the finger's line
    /// passes within `radius` of its key's middle after the letters before it were passed; the first one counts only near
    /// where the finger landed.
    public static func share(_ points: [KeyPoint], path: [UInt8], keys: SwipeKeys, radius: Float, liftRadius: Float? = nil) -> Share {
        guard !points.isEmpty, !path.isEmpty, path.allSatisfy({ Int($0) < keys.centres.count }) else {
            return Share(traced: 0, letters: path.count, first: false, last: false)
        }
        // The line's pieces: from each point to the next (a single point is a piece of its own).
        let pieces = points.count == 1 ? [(points[0], points[0])] : Array(zip(points, points.dropFirst()))
        let radius2 = radius * radius
        func near(_ letter: Int, _ piece: Int) -> Bool {
            distance2(keys.centres[Int(path[letter])], pieces[piece].0, pieces[piece].1) <= radius2
        }
        // best[s]: the most letters of those so far traced in order using pieces 0...s (one letter may share a piece
        // with the one before it: a quick pass over two keys side by side).
        var best = [Int](repeating: 0, count: pieces.count)
        for letter in path.indices {
            var row = [Int](repeating: 0, count: pieces.count)
            for piece in pieces.indices {
                let here = best[piece] + (near(letter, piece) ? 1 : 0)
                row[piece] = max(piece > 0 ? row[piece - 1] : 0, here)
            }
            best = row
        }
        // Landing: the first piece, or the finger's first point if it barely moved; lifting: the last piece.
        let landed = distance2(keys.centres[Int(path[0])], pieces[0].0, pieces[0].0) <= radius2 || near(0, 0)
        let lift = liftRadius ?? radius
        let lifted = distance2(keys.centres[Int(path[path.count - 1])], pieces[pieces.count - 1].1, pieces[pieces.count - 1].1) <= lift * lift
            || near(path.count - 1, pieces.count - 1)
        return Share(traced: best[pieces.count - 1], letters: path.count, first: landed, last: lifted)
    }

    /// `found` (likeliest first, the words before counted) with the first word that may come out put first: the reader's
    /// own best word for the line without the words before (`own`), a word on its very keys, or a word that was traced
    /// enough of and not just deleted here (`demoted`, lowercased). When none of `found` may (the words before pushed
    /// `own` out of it), `own` itself goes first. So the words before can only bring out a word that was traced
    /// (measured, beta 35: the rule on every word broke more than it fixed, as the reader already offers only words near
    /// the line). As it was when `own` is nil: the words before said nothing. `keptToLine`: `own` was put back first.
    public static func choose(_ found: [SwipeCandidate], own: SwipeCandidate?, demoted: Set<String> = [], points: [KeyPoint],
                              keys: SwipeKeys, settings: SwipeTracedSettings) -> (found: [SwipeCandidate], moved: Bool, keptToLine: Bool) {
        choose(found, own: own, demoted: demoted, keys: keys, settings: settings) {
            share(points, path: $0, keys: keys, radius: settings.radius, liftRadius: settings.liftRadius)
        }
    }

    /// The same with the share worked out by `share` (beta 56: two thumbs' strokes).
    public static func choose(_ found: [SwipeCandidate], own: SwipeCandidate?, demoted: Set<String> = [], keys: SwipeKeys,
                              settings: SwipeTracedSettings, share: ([UInt8]) -> Share)
        -> (found: [SwipeCandidate], moved: Bool, keptToLine: Bool) {
        guard let first = found.first, let own else { return (found, false, false) }
        let ownWord = own.word.lowercased(), ownPath = keys.path(for: own.word)
        func may(_ candidate: SwipeCandidate) -> Bool {
            let word = candidate.word.lowercased()
            if word == ownWord { return true }
            if demoted.contains(word) { return false }
            guard let path = keys.path(for: candidate.word) else { return false }
            // The same keys: the words before are all that can tell them apart (mi perro, yo creo).
            if path == ownPath { return true }
            return share(path).passes(settings.minimum)
        }
        if may(first) { return (found, false, false) }
        var reordered = found
        if let at = found.indices.dropFirst().first(where: { may(found[$0]) }) {
            let chosen = reordered.remove(at: at)
            reordered.insert(chosen, at: 0)
            return (reordered, true, chosen.word.lowercased() == ownWord)
        }
        reordered.removeAll { $0.word.lowercased() == ownWord }
        reordered.insert(own, at: 0)
        return (reordered, true, true)
    }

    /// Squared distance from `point` to the piece of line from `a` to `b`, a row counting `SwipeKeys.rowPitch` keys
    /// (the centres and the points are both in those units already).
    static func distance2(_ point: KeyPoint, _ a: KeyPoint, _ b: KeyPoint) -> Float {
        let dx = b.x - a.x, dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        var t: Float = 0
        if length2 > 0 { t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length2)) }
        let x = a.x + t * dx - point.x, y = a.y + t * dy - point.y
        return x * x + y * y
    }
}
