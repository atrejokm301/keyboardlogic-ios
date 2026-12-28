import Foundation

/// Beta 53: words people write that the swipe word list doesn't have (names, shorthand, brands: "idk", "Ken", "whatsapp"),
/// each with how common it is on that list's 0–255 scale. Autocorrect weighs "the user meant exactly this" with them. They're
/// never offered and can't be swiped. The file (Keyboard/known-words.txt, counted in film dialogue) is mapped, not copied: a
/// word and its number a line, sorted by bytes, looked up by halving.
public final class KnownWords: @unchecked Sendable {
    private let data: Data
    public let count: Int

    /// Nil if it isn't such a file, sorted as it should be: looking a word up never checks again.
    public init?(data: Data) {
        var lines = 0
        let sound: Bool = data.withUnsafeBytes { raw in
            var at = 0, last = 0..<0
            while at < raw.count {
                var tab = at
                while tab < raw.count, raw[tab] != 9 { tab += 1 }
                var end = tab + 1, number = 0
                while end < raw.count, raw[end] != 10 {
                    guard (48...57).contains(raw[end]), end - tab <= 3 else { return false }
                    number = number * 10 + Int(raw[end]) - 48
                    end += 1
                }
                guard tab > at, end < raw.count, end > tab + 1, number <= 255 else { return false }
                if lines > 0 {
                    guard UnsafeRawBufferPointer(rebasing: raw[last]).lexicographicallyPrecedes(raw[at..<tab]) else { return false }
                }
                last = at..<tab
                lines += 1
                at = end + 1
            }
            return lines > 0
        }
        guard sound else { return nil }
        self.data = data
        count = lines
    }

    /// How common the word is, whatever its capitals; nil if it isn't here.
    public func commonness(of word: String) -> UInt8? {
        let wanted = Array(word.lowercased().precomposedStringWithCanonicalMapping.utf8)
        guard !wanted.isEmpty else { return nil }
        return data.withUnsafeBytes { raw -> UInt8? in
            var low = 0, high = raw.count   // both at a line's start (or the end)
            while low < high {
                var at = (low + high) / 2
                while at > low, raw[at - 1] != 10 { at -= 1 }
                var tab = at
                while raw[tab] != 9 { tab += 1 }
                let line = raw[at..<tab]
                if line.elementsEqual(wanted) {
                    var number = 0, digit = tab + 1
                    while raw[digit] != 10 { number = number * 10 + Int(raw[digit]) - 48; digit += 1 }
                    return UInt8(number)
                }
                if line.lexicographicallyPrecedes(wanted) {
                    var next = tab
                    while raw[next] != 10 { next += 1 }
                    low = next + 1
                } else {
                    high = at
                }
            }
            return nil
        }
    }
}

/// Beta 53: writing that is informal on purpose, whatever the word.
public enum Informal {
    /// Three or more of a letter in a row: "siii", "holaaa", "nooo". No slip of a finger does that.
    public static func isStretched(_ word: String) -> Bool {
        var last: Character?, run = 0
        for character in word.lowercased() {
            run = character == last ? run + 1 : 1
            last = character
            if run >= 3, character.isLetter { return true }
        }
        return false
    }

    /// "jajaja", "jeje", "haha", "jajajsja": four letters or more of j or h and vowels, a slip or two among them.
    public static func isLaugh(_ word: String) -> Bool {
        let letters = word.lowercased().map(Letters.base)
        guard letters.count >= 4, let first = letters.first(where: { "jh".contains($0) }) else { return false }
        let sounds = letters.filter { $0 == first }.count, vowels = letters.filter { "aeiou".contains($0) }
        guard sounds >= 2, let vowel = vowels.first, vowels.allSatisfy({ $0 == vowel }) else { return false }
        return letters.count - sounds - vowels.count <= letters.count / 5
    }

    /// The word with each stretched letter once, and twice: "holaaa" → "hola", "holaa"; "sooon" → "son", "soon".
    static func unstretched(_ word: String) -> [String] {
        func kept(_ most: Int) -> String {
            var out = "", last: Character?, run = 0
            for character in word {
                let same = last.map { String($0).lowercased() == String(character).lowercased() } ?? false
                run = same ? run + 1 : 1
                last = character
                if run <= most { out.append(character) }
            }
            return out
        }
        return [kept(1), kept(2)]
    }
}
