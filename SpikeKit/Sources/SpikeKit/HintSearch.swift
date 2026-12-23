import Foundation

/// A speech model as the hint search sees it: one window of audio (15 s at most), already heard, whose guesses can
/// be asked for step by step. The real ones are in LocalSpeech; the tests use a made-up one.
public protocol HintModel {
    /// What the model remembers of the pieces written so far.
    associatedtype Memory
    /// Steps of audio in the window (0.08 s each).
    var frames: Int { get }
    /// The id that means "nothing new here".
    var blank: Int { get }
    /// A piece of text by its id; a leading space starts a word.
    func text(of piece: Int) -> String
    func start() throws -> Memory
    func remember(_ piece: Int, after memory: Memory) throws -> Memory
    func guesses(at frame: Int, _ memory: Memory) throws -> HintGuesses
}

/// The model's best guesses at one step, best first.
public struct HintGuesses: Sendable {
    public var pieces: [Int32]
    /// Raw scores, not probabilities; only their differences mean something.
    public var scores: [Float]
    /// The probability of the first one, among everything the model knows.
    public var bestProbability: Float
    /// How many steps the model wants to move on.
    public var advance: Int

    public init(pieces: [Int32], scores: [Float], bestProbability: Float, advance: Int) {
        self.pieces = pieces
        self.scores = scores
        self.bestProbability = bestProbability
        self.advance = advance
    }
}

enum HintSearchError: Error {
    /// A reading's memory was dropped while it was still needed (a bug here, never the model's).
    case lostMemory
}

/// Reads a window again with a push for the listed words: a small beam search over the model's own guesses, where
/// finishing a listed word is worth its push. It never invents a word: a word has to be among what the model heard.
/// Besides the model's best guess, only guesses that start or go on with a listed word are followed, so away from the
/// listed words it reads exactly what the engine does (198 of 198 clips on the Mac).
public struct HintSearch<Model: HintModel> {
    /// Readings kept at each step.
    let width: Int
    /// Readings and guesses this far (in log probability) behind the best aren't followed: a listed word brings at most its
    /// push, so one further behind can't win.
    let gap: Float
    /// The most pieces written at one step.
    static var mostPerFrame: Int { 4 }

    private let model: Model
    private let words: HintWords

    public init(_ model: Model, words: HintWords, width: Int = 4) {
        self.model = model
        self.words = words
        self.width = max(1, width)
        gap = words.strongest + 2
    }

    /// One reading's pieces so far, as a chain back to the start. Readings with the same pieces share it, so the model is
    /// asked once for each. Nothing points forward strongly, and what the model remembers is dropped once no reading is
    /// waiting on it: a window looks at hundreds of these, and each one's memory is ~13 KB (2026-12-19: kept, they leaked
    /// until Core ML stopped the whole process).
    private final class Trail {
        let piece: Int
        let before: Trail?
        /// Readings waiting at a later step with this as their last piece.
        var waiting = 0
        private var after: [Int: Weak] = [:]
        /// The memory this one's is made from, until it's made.
        private var parent: Model.Memory?
        private var memory: Model.Memory?
        private var heard: [Int: HintGuesses] = [:]

        private struct Weak { weak var trail: Trail? }

        init(piece: Int, before: Trail?, parent: Model.Memory? = nil, memory: Model.Memory? = nil) {
            self.piece = piece
            self.before = before
            self.parent = parent
            self.memory = memory
        }

        /// The same pieces and one more. Only asked of a reading being looked at, whose memory is there.
        func then(_ piece: Int) -> Trail {
            if let known = after[piece]?.trail {
                // It may have dropped its memory meanwhile: it can be made again from here.
                if known.memory == nil, known.parent == nil { known.parent = memory }
                return known
            }
            let next = Trail(piece: piece, before: self, parent: memory)
            after[piece] = Weak(trail: next)
            return next
        }

        func guesses(at frame: Int, _ model: Model) throws -> HintGuesses {
            if let known = heard[frame] { return known }
            if memory == nil, let parent {
                memory = try model.remember(piece, after: parent)
                self.parent = nil
            }
            guard let memory else { throw HintSearchError.lostMemory }
            let made = try model.guesses(at: frame, memory)
            heard[frame] = made
            return made
        }

        /// Nothing is waiting on it: only its place in the chain stays.
        func rest() {
            guard waiting == 0 else { return }
            memory = nil
            parent = nil
            heard = [:]
        }

        var pieces: [Int] {
            var list: [Int] = []
            var trail: Trail? = self
            while let here = trail, here.before != nil {
                list.append(here.piece)
                trail = here.before
            }
            return list.reversed()
        }
    }

    private struct Reading {
        var trail: Trail
        var score: Float
        /// Where the word being written is in the lists; nil once no listed word fits.
        var place: HintWords.Place?
        /// Letters of it matched so far.
        var matched: Int
        /// Pieces written at this step already.
        var here: Int
    }

    /// Readings that agree on the last three pieces and on the listed word under way count as one: the better stays.
    /// Without this the beam fills up with copies that differ by an earlier comma.
    private struct Key: Hashable {
        let last: Int, second: Int, third: Int
        let place: HintWords.Place?
    }

    private struct Step {
        var readings: [Reading] = []
        var index: [Key: Int] = [:]

        mutating func add(_ reading: Reading) {
            let trail = reading.trail
            let key = Key(last: trail.piece, second: trail.before?.piece ?? -1,
                          third: trail.before?.before?.piece ?? -1, place: reading.place)
            if let at = index[key] {
                guard reading.score > readings[at].score else { return }
                readings[at].trail.waiting -= 1
                readings[at] = reading
            } else {
                index[key] = readings.count
                readings.append(reading)
            }
            trail.waiting += 1
        }
    }

    /// The window's text. Throws when the model does; the caller then keeps the engine's own text.
    public func read() throws -> String {
        let frames = model.frames
        guard frames > 0 else { return "" }
        let root = Trail(piece: -1, before: nil, memory: try model.start())
        var steps: [Int: Step] = [:]
        var first = Step()
        first.add(Reading(trail: root, score: 0, place: words.start, matched: 0, here: 0))
        steps[0] = first
        var letters: [Int: [UInt32]] = [:]
        func lettersOf(_ piece: Int) -> [UInt32] {
            if let known = letters[piece] { return known }
            let made = HintWords.letters(model.text(of: piece))
            letters[piece] = made
            return made
        }

        for frame in 0..<frames {
            try Task.checkCancellation()
            guard let step = steps.removeValue(forKey: frame) else { continue }
            var looked = step.readings.map(\.trail)
            for trail in looked { trail.waiting -= 1 }
            defer { for trail in looked { trail.rest() } }
            var now = best(step.readings)
            let top = worth(now[0])
            now = now.filter { worth($0) > top - gap }
            var depth = now
            while !depth.isEmpty {
                var further: [Reading] = []
                for reading in depth {
                    let guesses = try reading.trail.guesses(at: frame, model)
                    guard let bestScore = guesses.scores.first else { continue }
                    let total = bestScore - log(max(guesses.bestProbability, 1e-9))
                    let inListedWord = reading.place.map { !$0.isStart } ?? false
                    for (rank, (piece32, score)) in zip(guesses.pieces, guesses.scores).enumerated() {
                        guard score >= bestScore - gap else { break }
                        let piece = Int(piece32)
                        let chance = score - total
                        if piece == model.blank {
                            // Waiting a step is another way to say the same word: worth it only inside a listed one.
                            guard rank == 0 || inListedWord else { continue }
                            var next = reading
                            next.score += chance
                            next.here = 0
                            steps[frame + max(1, guesses.advance), default: Step()].add(next)
                            continue
                        }
                        let text = lettersOf(piece)
                        if text.first(where: { $0 != 0x20 }) == 0x3C {
                            // "<unk>" and the like are never typed; as the best guess, the reading goes on past it.
                            if rank == 0 {
                                var next = reading
                                next.score += chance
                                next.here = 0
                                steps[frame + max(1, guesses.advance), default: Step()].add(next)
                            }
                            continue
                        }
                        var next = reading
                        next.score += chance
                        let finished = follow(text, &next)
                        guard rank == 0 || finished || next.place.map({ !$0.isStart }) ?? false else { continue }
                        next.trail = reading.trail.then(piece)
                        next.here = reading.here + 1
                        if guesses.advance > 0 || next.here >= Self.mostPerFrame {
                            next.here = 0
                            steps[frame + max(1, guesses.advance), default: Step()].add(next)
                        } else if worth(next) > top - gap {
                            further.append(next)
                            looked.append(next.trail)
                        }
                    }
                }
                depth = further.isEmpty ? [] : best(further)
            }
        }

        // Readings end a little past the last step; a listed word that ends there counts too.
        var winner: (score: Float, trail: Trail)?
        for at in steps.keys.sorted() {
            for reading in steps[at]!.readings {
                let score = reading.score + (reading.place.flatMap(words.push(endingAt:)) ?? 0)
                if winner == nil || score > winner!.score { winner = (score, reading.trail) }
            }
        }
        let text = (winner?.trail.pieces ?? []).map(model.text(of:)).joined()
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A reading's score, with part of the push while a listed word is under way, so it isn't dropped before it ends.
    private func worth(_ reading: Reading) -> Float {
        guard let place = reading.place, !place.isStart else { return reading.score }
        return reading.score + words.strongest * min(1, Float(reading.matched) / 5)
    }

    private func best(_ readings: [Reading]) -> [Reading] {
        guard readings.count > 1 else { return readings }
        // Equal ones keep their order.
        let ranked = readings.enumerated().sorted {
            let a = worth($0.element), b = worth($1.element)
            return a == b ? $0.offset < $1.offset : a > b
        }
        return ranked.prefix(width).map(\.element)
    }

    /// Follows a piece's letters through the lists: a listed word that ends in it adds its push. True when one did.
    private func follow(_ letters: [UInt32], _ reading: inout Reading) -> Bool {
        var finished = false
        var counted = 0
        var startsWord = false
        for letter in letters {
            if HintWords.endsWord(letter) {
                if let place = reading.place, let push = words.push(endingAt: place) {
                    reading.score += push
                    finished = true
                }
                reading.place = words.start
                if letter == 0x20 { startsWord = true }
            } else {
                counted += 1
                reading.place = reading.place.flatMap { words.next($0, letter) }
            }
        }
        if reading.place == nil || reading.place?.isStart == true {
            reading.matched = 0
        } else {
            reading.matched = startsWord ? counted : reading.matched + counted
        }
        return finished
    }
}
