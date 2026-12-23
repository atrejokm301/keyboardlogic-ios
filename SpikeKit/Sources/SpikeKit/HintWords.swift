import Foundation

// Word hints for dictation on this iPhone (beta 31). No training: the models already rank their guesses at every
// step, and a word from the lists gets a small push when it's among them.
//
// Three parts, all here so the Mac tests cover them without a model:
// - `HintWords`: the lists, as one sorted table that can be followed letter by letter.
// - `HintSearch`: reads one window of audio again, with the push (`HintModel` is the model behind it).
// - `HintSplice`: puts only the listed words found that way into the text the engine wrote by itself. So a
//   dictation is always the engine's text, with at most a few words swapped for words on the lists.

/// The words dictation on this iPhone listens for. Single words only, matched without regard to capitals, accents
/// counted ("mirá" isn't "mira").
public struct HintWords: Sendable {
    /// One list: its words, the shortest word taken (short ones are too easy to mishear) and how hard it pushes, in
    /// the model's own units (natural-log probability).
    public struct List: Sendable {
        public let words: [String]
        public let shortest: Int
        public let push: Float

        public init(_ words: [String], shortest: Int = 4, push: Float) {
            self.words = words
            self.shortest = shortest
            self.push = push
        }
    }

    /// How far into the table the letters so far lead: the rows `low..<high` all start with them.
    struct Place: Hashable, Sendable {
        var low: Int32
        var high: Int32
        var letters: Int32
        var isStart: Bool { letters == 0 }
    }

    private let rows: [[UInt32]]
    private let pushes: [Float]
    /// The hardest push of any word (0 when there are none).
    public let strongest: Float

    public var count: Int { rows.count }
    public var isEmpty: Bool { rows.isEmpty }

    public static let none = HintWords([])

    public init(_ lists: [List]) {
        var found: [[UInt32]: Float] = [:]
        for list in lists {
            for word in list.words {
                let letters = Self.letters(word)
                // One word of letters, "-" and "'" ("Abed-nego", "ain't"); phrases and digits can't be followed.
                guard letters.count >= max(1, list.shortest), letters.allSatisfy(Self.isInWord) else { continue }
                // On two lists: the harder push counts.
                found[letters] = max(found[letters] ?? 0, list.push)
            }
        }
        let sorted = found.sorted { $0.key.lexicographicallyPrecedes($1.key) }
        rows = sorted.map(\.key)
        pushes = sorted.map(\.value)
        strongest = pushes.max() ?? 0
    }

    private init(rows: [[UInt32]], pushes: [Float]) {
        self.rows = rows
        self.pushes = pushes
        strongest = pushes.max() ?? 0
    }

    /// The same words, none pushed harder than `most`: what comes up then was nearly as likely as the engine's own word.
    public func lighter(_ most: Float) -> HintWords { HintWords(rows: rows, pushes: pushes.map { min($0, most) }) }

    var start: Place { Place(low: 0, high: Int32(rows.count), letters: 0) }

    /// The place one letter further, or nil when no listed word goes on that way.
    func next(_ place: Place, _ letter: UInt32) -> Place? {
        let depth = Int(place.letters)
        // Rows are sorted, so the ones with this letter at this depth are neighbours: find both ends.
        func firstRow(where isPast: (UInt32) -> Bool) -> Int32 {
            var low = place.low, high = place.high
            while low < high {
                let middle = (low + high) / 2
                let row = rows[Int(middle)]
                // A row that ends here sorts before every longer one.
                if row.count > depth, isPast(row[depth]) { high = middle } else { low = middle + 1 }
            }
            return low
        }
        let low = firstRow { $0 >= letter }
        let high = firstRow { $0 > letter }
        return low < high ? Place(low: low, high: high, letters: place.letters + 1) : nil
    }

    /// The push of the word that ends exactly here, or nil when none does.
    func push(endingAt place: Place) -> Float? {
        guard !place.isStart, place.low < place.high, rows[Int(place.low)].count == Int(place.letters) else { return nil }
        return pushes[Int(place.low)]
    }

    /// `word` is on the lists.
    public func contains(_ word: String) -> Bool {
        var place = start
        for letter in Self.letters(word) {
            guard let further = next(place, letter) else { return false }
            place = further
        }
        return push(endingAt: place) != nil
    }

    /// Small letters, accents in one piece ("é", never "e" + "´"), curly apostrophes made straight.
    static func letters(_ text: String) -> [UInt32] {
        text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars.map { $0 == "’" ? 0x27 : $0.value }
    }

    static func isInWord(_ letter: UInt32) -> Bool {
        if letter == 0x27 || letter == 0x2D { return true }
        return Unicode.Scalar(letter).map(\.properties.isAlphabetic) ?? false
    }

    /// What ends a word inside a model's text piece: a space or a punctuation mark.
    static func endsWord(_ letter: UInt32) -> Bool {
        switch Unicode.Scalar(letter) {
        case " ", ".", ",", ";", ":", "?", "!", "¿", "¡", "\"", "(", ")", "[", "]", "…": return true
        default: return false
        }
    }
}

/// Which words each offline engine listens for, and how hard each list pushes (beta 31). The pushes were picked on setup lines
/// and then checked once on others: measure again before changing one.
public enum DictationHints {
    static let parakeetPush: Float = 6
    static let kirinkiPush: Float = 4
    /// Much lighter: people say "want to" and "kind of" quickly too. At 1, 2 of 401 recorded clips turned casual where Parakeet
    /// heard the formal words; at 3, 7 did.
    static let casualPush: Float = 1
    /// What a listed word has to win with before it takes the place of a real word ("Alicia", "gasa"): see `HintSplice`.
    public static let lightPush: Float = 1

    /// Parakeet: the lists ElevenLabs gets as its keyterm library, and the ★ words.
    public static func parakeet(library: [String], starred: [String]) -> HintWords {
        HintWords([.init(library, push: parakeetPush), .init(starred, shortest: 3, push: parakeetPush)])
    }

    /// Kirinki only writes English: casual words as they're said, Bible names in English, and the ★ words (those with an
    /// accent or ñ can't come up: it has no such letters).
    public static func kirinki(casual: [String], names: [String], starred: [String]) -> HintWords {
        HintWords([.init(casual, shortest: 3, push: casualPush), .init(names, push: kirinkiPush),
                   .init(starred, shortest: 3, push: kirinkiPush)])
    }
}
