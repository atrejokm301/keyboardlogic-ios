import Foundation

// Beta 21: which word a swipe means, read from a neural network's output instead of from the path's shape.
//
// The network (FUTO Swipe, run by `SwipeNet` in the keyboard) reads the finger's path and says, for each
// of 32 moments along it, how likely each key is to be the letter being swiped then, or none ("blank").
// Spelling a word that way is CTC (connectionist temporal classification): a word is likely if the
// moments can be split, in order, into runs of its letters with blanks between. This finds the likeliest
// words by following the best partial words moment by moment (prefix beam search), only ever along the
// paths of a word list (`SwipeTrie`), so it can only give real words, and only words of the list.
// It is our own code, written from the textbook algorithm; FUTO's decoder was never read.
//
// Words come out as `SwipeCandidate`s, so everything after the decoder (the bar, the words held back
// after a delete, the counts) works the same with either decoder.

public struct NeuralSwipeSettings: Equatable, Sendable {
    /// How many partial words are followed at once.
    public var beam = 100
    /// While partial words are compared, each key one has counts this much in its favour (log units):
    /// a likelihood only falls as a word gets longer, so without it the shortest beginnings would always win.
    public var pruneLetterBonus: Double = 2.0
    /// The same for whole words.
    public var letterBonus: Double = 2.5
    /// What each step up the frequency scale (1.09 times as common, `WordScale`) is worth. 0.07 until beta 50, when the
    /// Spanish numbers changed; 0.08 then did better in Spanish and no worse in English (0.05–0.10 tried).
    public var frequencyWeight: Double = 0.08
    /// What a word of the other language costs, when the words before say which one is being written.
    /// (6 scored 0.04 points better on English-only public swipes; 4 keeps switching languages easier.)
    public var otherLanguageCost: Double = 4
    /// What a word the lists flag as possibly offensive costs (it can still be swiped).
    public var flaggedCost: Double = 4
    /// What a word just swiped here and deleted costs (`DeletedSwipes`). At 6 the deleted word came back
    /// first 36 times in 8,000 public swipes; at 12 twice, and 20 did no better.
    public var demotedCost: Double = 12
    /// Beta 50: how much the line itself counts beside what the network read (`SwipeLineFit`; only when `decode` is given
    /// the points): the classic reader's cost of each word, how far from the word's last key the finger lifted, and a
    /// last hop to a neighbour, which the network makes up ("la" → "las") more often than it misses. Measured on public
    /// recordings, words before counted: Spanish 88.2 → 89.5%, English 90.3 → 90.8% (held out). Learning the balance of all
    /// the measures by regression did no better on recordings held back.
    public var lineWeight: Double = 0.4
    public var liftWeight: Double = 0.6
    public var shortHopCost: Double = 0.3
    /// Beta 50: the most a word of the other language costs when the leaning is known (`SwipeLean`: that much, natural log).
    public var mostLanguageCost: Double = 5
    /// Beta 50: what the user's own use of a word is worth (`SwipeHabits`, natural log): as much as the lists'
    /// numbers.
    public var habitWeight: Double = 0.95
    public init() {}

    /// The bonus from the words before (`SwipeContextBonus`) in this decoder's units: 0.8, the same balance against a
    /// word's frequency as the classic reader's 0.4 against its 0.035 (both 11.4 frequency steps a bit), so words on one
    /// path ("pero"/"perro" after "mi") are picked as in beta 20; 0.6 left "mi pero". Measured on public swipes:
    /// encyclopedia-like sentences liked 0.6 by a hair (dev half a 89.29 vs 89.25%, half b 89.80 vs 89.76%, Spanish 84.38
    /// vs 84.03%), everyday sentences liked 0.8 (held-out Tatoeba lines: Spanish 89.01 vs 89.54%, English recordings 94.42
    /// vs 94.89%). Beta 35 tried 1.0 (held to the swipe by `SwipeTraced`): a hair better on public everyday sentences, but
    /// on 1,298 sentences made from the Salvadoran and Bible lists it turned vos forms into tú forms (querés → quieres,
    /// hablás → hablas, sos → sus): the starter pairs come from public text. So 0.8 stays, with the rule.
    public static let context: SwipeContextSettings = {
        var settings = SwipeContextSettings()
        settings.weight = 0.8
        return settings
    }()
}

public struct NeuralSwipeDecoder: Sendable {
    /// Each word list with its tree: the main one, then the personal words.
    public let sources: [(lexicon: SwipeLexicon, trie: SwipeTrie)]
    public var settings: NeuralSwipeSettings

    /// Every tree must have been made from its list, and all lists laid out on the same keys.
    public init(sources: [(lexicon: SwipeLexicon, trie: SwipeTrie)], settings: NeuralSwipeSettings = NeuralSwipeSettings()) {
        self.sources = sources.filter { $0.trie.fits($0.lexicon) && $0.lexicon.keys == sources.first?.lexicon.keys }
        self.settings = settings
    }

    public var keys: SwipeKeys? { sources.first?.lexicon.keys }

    /// The words a swipe may mean, likeliest first. `emissions` is the network's output: `frames` rows of
    /// one log-probability per key, in the lists' key order, then the blank's. The rest is as in
    /// `SwipeDecoder.decode`; `bonus` is in this decoder's units (natural log), so `SwipeContextBonus`
    /// is asked with its own weight for it.
    public func decode(emissions: [Float], frames: Int, firstKey: UInt8? = nil, prefer: SwipeLanguages? = nil,
                       limit: Int = 5, bonus: [String: Float] = [:], demoted: Set<String> = []) -> [SwipeCandidate] {
        decodeWithOwn(emissions: emissions, frames: frames, firstKey: firstKey, prefer: prefer, limit: limit, bonus: bonus,
                      demoted: demoted).found
    }

    /// Beta 35: `decode`, and from the same search the word that comes first without `bonus` (the words before): the
    /// user's own line's best word, for `SwipeTraced.choose`. The search doesn't depend on the bonus, so this is exactly
    /// what a second decode without it would put first (review of beta 35: one search, not two). Nil when `bonus` is
    /// empty. Beta 50: `lean` says how surely which language is being written (`SwipeLean`) in place of `prefer`'s yes or
    /// no; `points` is the finger's line, measured beside the network (`SwipeLineFit`; left out when empty); `habits` is
    /// what each word gains from how often the user writes it (`SwipeHabits.gains`), before or without any words before.
    public func decodeWithOwn(emissions: [Float], frames: Int, firstKey: UInt8? = nil, prefer: SwipeLanguages? = nil,
                              limit: Int = 5, bonus: [String: Float] = [:], demoted: Set<String> = [], lean: Float? = nil,
                              points: [KeyPoint] = [], habits: [String: Float] = [:]) -> (found: [SwipeCandidate], own: SwipeCandidate?) {
        guard let keys, limit > 0, frames > 0 else { return ([], nil) }
        let width = keys.letters.count + 1
        guard emissions.count == frames * width else { return ([], nil) }
        let line = settings.lineWeight > 0 || settings.liftWeight > 0 ? SwipeLineFit(points) : nil
        return emissions.withUnsafeBufferPointer { e in
            ranked(prefer: prefer, limit: limit, bonus: bonus, demoted: demoted, lean: lean, line: line, habits: habits) {
                Self.search($0, e, frames: frames, width: width, firstKey: firstKey, settings: settings)
            }
        }
    }

    /// Beta 56: `decodeWithOwn` for a word both thumbs swiped, from each finger's stroke (`TwoThumbSearch`).
    public func decodeWithOwn(strokes: [ThumbStroke], limit: Int = 5, bonus: [String: Float] = [:], demoted: Set<String> = [],
                              lean: Float? = nil, habits: [String: Float] = [:],
                              thumbs: TwoThumbSettings = TwoThumbSettings()) -> (found: [SwipeCandidate], own: SwipeCandidate?) {
        guard let keys, limit > 0 else { return ([], nil) }
        return ranked(prefer: nil, limit: limit, bonus: bonus, demoted: demoted, lean: lean, line: nil, habits: habits) {
            TwoThumbSearch.search($0, strokes, keys: keys, settings: thumbs)
        }
    }

    /// The words at the ends `search` finds in each list's tree, likeliest first, and the first without `bonus`.
    private func ranked(prefer: SwipeLanguages?, limit: Int, bonus: [String: Float], demoted: Set<String>, lean: Float?,
                        line: SwipeLineFit?, habits: [String: Float],
                        search: (SwipeTrie) -> [End]) -> (found: [SwipeCandidate], own: SwipeCandidate?) {
        guard let keys else { return ([], nil) }
        let prefer = lean.map(SwipeLean.language) ?? prefer
        let otherLanguage = lean.map { min(settings.mostLanguageCost, Double(abs($0))) } ?? settings.otherLanguageCost
        func languageCost(_ languages: SwipeLanguages) -> Double {
            guard !languages.contains(.own) else { return 0 }
            let flagged = languages.contains(.flagged) ? settings.flaggedCost : 0
            guard let prefer, languages.isDisjoint(with: prefer) else { return flagged }
            return flagged + otherLanguage
        }
        func adjustment(_ word: String) -> Double {
            guard !bonus.isEmpty || !demoted.isEmpty || !habits.isEmpty else { return 0 }
            let lowered = word.lowercased()
            var change: Double = 0
            if let gain = bonus[lowered], gain > 0 { change -= Double(gain) }
            if let gain = habits[lowered], gain > 0 { change -= settings.habitWeight * Double(gain) }
            if demoted.contains(lowered) { change += settings.demotedCost }
            return change
        }

        var found: [SwipeCandidate] = []
        var seen: [String: Int] = [:]
        // Words that trace the same keys share a path id, in either list (both are laid out on the same keys).
        // Within one list they also share the likelihood to the last bit; across lists it can differ a hair,
        // as each list's search keeps other partial words, so the id comes from the keys themselves.
        var pathOf: [[UInt8]: Int] = [:]
        for source in sources {
            let ends = search(source.trie)
            source.lexicon.data.withUnsafeBytes { raw in
                func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
                let lexicon = source.lexicon
                for end in ends {
                    let keysFrom = word32(lexicon.groupKeyOffset + end.group * 4)
                    let keysTo = word32(lexicon.groupKeyOffset + end.group * 4 + 4)
                    let traced = Array(raw[(lexicon.keyBlob + keysFrom)..<(lexicon.keyBlob + keysTo)])
                    let path = pathOf[traced] ?? pathOf.count
                    pathOf[traced] = path
                    var base = end.likelihood + settings.letterBonus * Double(end.depth)
                    if let line {
                        let measured = line.measure(traced, keys: keys)
                        base -= settings.lineWeight * Double(measured.line) + settings.liftWeight * Double(measured.lift)
                            + (measured.endsShort ? settings.shortHopCost : 0)
                    }
                    let from = word32(lexicon.groupFirstWord + end.group * 4), to = word32(lexicon.groupFirstWord + end.group * 4 + 4)
                    for index in from..<to {
                        let frequency = raw[lexicon.wordFrequency + index]
                        let languages = SwipeLanguages(rawValue: raw[lexicon.wordFlags + index])
                        let text = lexicon.text(of: index, in: raw)
                        let score = base + settings.frequencyWeight * Double(frequency) - languageCost(languages) - adjustment(text)
                        let candidate = SwipeCandidate(word: text, frequency: frequency, languages: languages,
                                                       cost: Float(-score), fit: Float(-end.likelihood), path: path)
                        if let at = seen[text] {
                            var both = languages.union(found[at].languages)
                            if both.contains(.own) { both.remove(.flagged) }
                            let better = candidate.cost < found[at].cost ? candidate : found[at]
                            found[at] = SwipeCandidate(word: better.word, frequency: better.frequency, languages: both,
                                                       cost: better.cost, fit: better.fit, path: found[at].path)
                        } else {
                            seen[text] = found.count
                            found.append(candidate)
                        }
                    }
                }
            }
        }
        func before(_ a: SwipeCandidate, _ b: SwipeCandidate, _ cost: (SwipeCandidate) -> Float) -> Bool {
            cost(a) != cost(b) ? cost(a) < cost(b) : a.frequency != b.frequency ? a.frequency > b.frequency : a.word < b.word
        }
        // The swiped line's own best: each word's gain from the words before given back (the same word, the same
        // gain).
        let own = bonus.isEmpty ? nil : found.min {
            before($0, $1) { $0.cost + max(0, bonus[$0.word.lowercased()] ?? 0) }
        }
        found.sort { before($0, $1) { $0.cost } }
        return (Array(found.prefix(limit)), own)
    }

    /// A finished word's path at the end: its group in the list, how many keys it has, and how likely the
    /// network's output is to spell it (natural log).
    struct End {
        let group: Int
        let depth: Int
        let likelihood: Double
    }

    static let impossible = -Double.greatestFiniteMagnitude

    @inline(__always)
    static func logAdd(_ a: Double, _ b: Double) -> Double {
        if a == impossible { return b }
        if b == impossible { return a }
        return a > b ? a + log1p(exp(b - a)) : b + log1p(exp(a - b))
    }

    /// CTC prefix beam search along the tree. Each partial word keeps two likelihoods: of the output so
    /// far ending in a blank, and ending in its last letter (needed because a letter that repeats in the
    /// output is one letter, unless a blank came between).
    static func search(_ trie: SwipeTrie, _ e: UnsafeBufferPointer<Float>, frames: Int, width: Int,
                       firstKey: UInt8?, settings: NeuralSwipeSettings) -> [End] {
        let beam = max(1, settings.beam)
        let blank = width - 1
        let capacity = beam * (1 + trie.keyCount)
        var node = [Int32](repeating: 0, count: capacity), blankEnd = [Double](repeating: 0, count: capacity)
        var letterEnd = [Double](repeating: 0, count: capacity), rank = [Double](repeating: 0, count: capacity)
        var nextNode = node, nextBlank = blankEnd, nextLetter = letterEnd
        var order = [Int](repeating: 0, count: capacity)
        // Which of this moment's entries a node is (open addressing; at most `beam` live nodes).
        var tableSize = 16
        while tableSize < beam * 4 { tableSize *= 2 }
        var tableNode = [Int32](repeating: -1, count: tableSize), tableSlot = [Int32](repeating: 0, count: tableSize)
        let mask = tableSize - 1

        var count = 1
        node[0] = 0
        blankEnd[0] = 0
        letterEnd[0] = impossible

        return trie.data.withUnsafeBytes { raw -> [End] in
            func first(_ n: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: trie.firstChildAt + n * 4, as: UInt32.self))) }
            func children(_ n: Int) -> Int { Int(raw[trie.childCountAt + n]) }
            func key(_ n: Int) -> Int { Int(raw[trie.keyAt + n]) }
            func depth(_ n: Int) -> Int { Int(raw[trie.depthAt + n]) }
            func group(_ n: Int) -> Int {
                Int(Int32(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: trie.groupAt + n * 4, as: UInt32.self))))
            }

            for frame in 0..<frames {
                let row = frame * width
                let blankHere = Double(e[row + blank])
                for slot in 0..<tableSize { tableNode[slot] = -1 }
                var nextCount = 0
                // Staying on the same partial word: a blank, or its last letter again.
                for index in 0..<count {
                    let n = Int(node[index])
                    let total = logAdd(blankEnd[index], letterEnd[index])
                    let k = key(n)
                    nextNode[nextCount] = node[index]
                    nextBlank[nextCount] = total + blankHere
                    nextLetter[nextCount] = k == Int(SwipeTrie.noKey) ? impossible : letterEnd[index] + Double(e[row + k])
                    var slot = (n &* 2_654_435_761) & mask
                    while tableNode[slot] != -1 { slot = (slot + 1) & mask }
                    tableNode[slot] = node[index]
                    tableSlot[slot] = Int32(nextCount)
                    nextCount += 1
                }
                // One letter more.
                for index in 0..<count {
                    let n = Int(node[index])
                    let childCount = children(n)
                    guard childCount > 0 else { continue }
                    let total = logAdd(blankEnd[index], letterEnd[index])
                    let k = key(n)
                    let from = first(n)
                    for child in from..<(from + childCount) {
                        let ck = key(child)
                        if n == 0, let firstKey, ck != Int(firstKey) { continue }
                        // The same letter twice needs a blank between, or it's still the one letter.
                        let before = ck == k ? blankEnd[index] : total
                        let x = before + Double(e[row + ck])
                        var slot = (child &* 2_654_435_761) & mask
                        var hit = -1
                        while tableNode[slot] != -1 {
                            if Int(tableNode[slot]) == child { hit = Int(tableSlot[slot]); break }
                            slot = (slot + 1) & mask
                        }
                        if hit >= 0 {
                            nextLetter[hit] = logAdd(nextLetter[hit], x)
                        } else {
                            nextNode[nextCount] = Int32(child)
                            nextBlank[nextCount] = impossible
                            nextLetter[nextCount] = x
                            nextCount += 1
                        }
                    }
                }
                // Keep the best `beam`, each key counted in its favour.
                for index in 0..<nextCount {
                    rank[index] = logAdd(nextBlank[index], nextLetter[index])
                        + settings.pruneLetterBonus * Double(depth(Int(nextNode[index])))
                    order[index] = index
                }
                let kept = min(beam, nextCount)
                if nextCount > beam { Self.selectBest(&order, by: rank, count: nextCount, keep: beam) }
                for index in 0..<kept {
                    let from = order[index]
                    node[index] = nextNode[from]
                    blankEnd[index] = nextBlank[from]
                    letterEnd[index] = nextLetter[from]
                }
                count = kept
            }
            var ends: [End] = []
            for index in 0..<count {
                let n = Int(node[index])
                let g = group(n)
                guard g >= 0 else { continue }
                ends.append(End(group: g, depth: depth(n), likelihood: logAdd(blankEnd[index], letterEnd[index])))
            }
            return ends
        }
    }

    /// Moves the `keep` highest-ranked of the first `count` indices in `order` to its front (in no order).
    static func selectBest(_ order: inout [Int], by rank: [Double], count: Int, keep: Int) {
        var low = 0, high = count - 1
        let target = keep - 1
        while low < high {
            let pivot = rank[order[(low + high) / 2]]
            var i = low, j = high
            while i <= j {
                while rank[order[i]] > pivot { i += 1 }
                while rank[order[j]] < pivot { j -= 1 }
                if i <= j {
                    order.swapAt(i, j)
                    i += 1
                    j -= 1
                }
            }
            if target <= j { high = j } else if target >= i { low = i } else { return }
        }
    }
}
