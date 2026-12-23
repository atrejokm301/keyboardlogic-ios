import Foundation

/// One window's second reading: with the lists' full push, and with only a light one (`DictationHints.lightPush`).
public struct HintReading: Equatable, Sendable {
    public let text: String
    /// What still comes up with a light push was nearly as likely as the engine's own word. Empty when the first one has no
    /// listed word (then it isn't asked for).
    public let light: String

    public init(_ text: String, light: String = "") {
        self.text = text
        self.light = light
    }
}

/// Puts the listed words the hint search found into the text the engine wrote by itself (beta 31). Everything else
/// in that text stays: its words, numbers, commas and capitals. A word is swapped only for a word on the lists, only
/// where the two readings differ, and only when both sound alike on paper (so a slip in lining them up can't put
/// a word in the wrong place).
///
/// A real word needs more: "Alicia" isn't "Elisha", "gasa" isn't "gaza" and "Adam Smith" isn't "Adán Smith", though one sounds
/// like the other (the review's clips, 2026-12-19). It gives way only to a listed word that came up with the light push too.
/// What isn't a word ("Azdot", "Akav") gives way to the full push. Accents go by how it was said: "Fíjate" → "Fijate" anywhere, but
/// "mira" → "mirá" only where a command can be ("hace tamales" isn't "hacé tamales").
public enum HintSplice {
    public struct Result: Equatable, Sendable {
        public let text: String
        /// Places changed (for the log, which never holds words).
        public let changes: Int
    }

    typealias Token = SpokenCleanup.Token

    /// The most words swapped at one place, on either side ("andavos" → "andá vos", "want to" → "wanna").
    static let longest = 4
    /// How different the letters may be: this share of the longer side ("going to" / "gonna" is 4 of 7).
    static let mostDifferent = 0.6
    /// The same when the words are cut differently and only the full push found it ("Melquise ve que" / "Melquisedec" is 4 of 13).
    static let mostDifferentUnsure = 0.35
    /// A made-up word shorter than this may well be a name ("Deb").
    static let shortestUnknown = 4
    /// Past this many words nothing is compared (about ten minutes of speech).
    static let mostWords = 2_000

    /// A word of the second reading, and where it stands in its window.
    private struct Heard {
        let token: Token
        /// On the lists, and not beside a cut: there it may be half of another word ("mirando" cut as "mirá", "ando").
        let listed: Bool
        /// It also came up with the light push.
        let sure: Bool
        let startsSentence: Bool
    }

    /// - Parameter readings: the same audio read with the hints, window by window.
    /// - Parameter isWhole: false when there was more audio than was read.
    /// - Parameter text: what the engine wrote.
    /// - Parameter isReal: a word that exists (the keyboard's own word list, and the personal
    ///   dictionary).
    public static func apply(_ readings: [HintReading], isWhole: Bool = true, to text: String, words: HintWords,
                             isReal exists: (String) -> Bool) -> Result {
        let unchanged = Result(text: text, changes: 0)
        guard !words.isEmpty else { return unchanged }
        func isReal(_ word: String) -> Bool { word.count < shortestUnknown || exists(word) }
        var heard: [Heard] = []
        for (window, reading) in readings.enumerated() {
            let tokens = reading.text.split(whereSeparator: \.isWhitespace).map { Token(String($0)) }
            func count(_ tokens: [Token]) -> [String: Int] { tokens.reduce(into: [:]) { $0[$1.key, default: 0] += 1 } }
            let full = count(tokens), light = count(reading.light.split(whereSeparator: \.isWhitespace).map { Token(String($0)) })
            for (index, token) in tokens.enumerated() {
                let atCut = (index == 0 && window > 0) || (index == tokens.count - 1 && (window < readings.count - 1 || !isWhole))
                // As often with the light push as with the full one: otherwise one of them may be another word ("Alicia asked who
                // Elisha was").
                let sure = light[token.key, default: 0] >= full[token.key, default: 0]
                heard.append(Heard(token: token, listed: !atCut && words.contains(token.core), sure: sure,
                                   startsSentence: index == 0 || tokens[index - 1].endsSentence))
            }
        }
        // Nothing listed in the second reading: nothing to do (the usual case, and quick).
        guard heard.contains(where: \.listed) else { return unchanged }
        var own = text.split(whereSeparator: \.isWhitespace).map { Token(String($0)) }
        guard !own.isEmpty, own.count <= mostWords, heard.count <= mostWords else { return unchanged }

        var changes = 0
        // From the end, so the places before keep their numbers.
        for (mine, theirs) in differences(own.map(\.key), heard.map(\.token.key)).reversed() {
            guard (1...longest).contains(mine.count), (1...longest).contains(theirs.count) else { continue }
            if mine.count == theirs.count {
                // Word for word, when every pair sounds alike; only the listed ones are swapped.
                let pairs = Array(zip(mine, theirs))
                guard pairs.allSatisfy({ alike(own[$0].core, heard[$1].token.core) }) else { continue }
                for (a, b) in pairs where heard[b].listed && !words.contains(own[a].core) {
                    guard heard[b].sure || !isReal(own[a].core) || isSaidSo(heard[b].token, for: own, at: a) else { continue }
                    own[a].core = cased(heard[b], like: own[a], ownStartsSentence: a == 0 || own[a - 1].endsSentence)
                    changes += 1
                }
            } else if let swapped = joined(heard[theirs], for: Array(own[mine]), words: words, isReal: isReal,
                                           ownStartsSentence: mine.lowerBound == 0 || own[mine.lowerBound - 1].endsSentence) {
                own.replaceSubrange(mine, with: swapped)
                changes += 1
            }
        }
        guard changes > 0 else { return unchanged }
        // The engine's text has single spaces between words; keep any around it.
        let leading = String(text.prefix(while: \.isWhitespace))
        let trailing = text.allSatisfy(\.isWhitespace) ? "" : String(text.reversed().prefix(while: \.isWhitespace).reversed())
        return Result(text: leading + own.map(\.text).joined(separator: " ") + trailing, changes: changes)
    }

    /// The same letters, and the accent as it was said. A vos command that takes one ("mirá", "andá", "hacé") is also the everyday
    /// "mira", "anda", "hace", so it needs a place where a command can be: a sentence or clause starting, or "vos" after it.
    private static func isSaidSo(_ heard: Token, for own: [Token], at index: Int) -> Bool {
        guard bare(own[index].core) == bare(heard.core) else { return false }
        guard let last = heard.key.last, "áéí".contains(last), own[index].key.last != last else { return true }
        return index == 0 || !own[index - 1].trail.isEmpty || (index + 1 < own.count && own[index + 1].key == "vos")
    }

    /// One word heard as two, or two as one: what goes in their place, or nil when it can't be told well enough.
    private static func joined(_ theirs: ArraySlice<Heard>, for mine: [Token], words: HintWords, isReal: (String) -> Bool,
                               ownStartsSentence: Bool) -> [Token]? {
        let listed = theirs.filter(\.listed)
        // No more than one unlisted word comes along ("andá vos"), and none of the engine's own is listed already.
        guard !listed.isEmpty, theirs.count - listed.count <= 1, !mine.contains(where: { words.contains($0.core) }),
              // A sentence end inside either side: the two readings cut the words differently.
              !mine.dropLast().contains(where: \.endsSentence), !theirs.dropLast().contains(where: { $0.token.endsSentence }) else { return nil }
        // Real words all of them: only for a sure one ("want to" → "wanna", pushed lightly in the first place).
        let sure = listed.allSatisfy(\.sure)
        guard sure || mine.contains(where: { !isReal($0.core) }) else { return nil }
        let before = mine.map(\.core).joined()
        // The unlisted word stays out when the listed one is as close without it ("Akav" heard as "a Acab").
        func away(_ side: [Heard]) -> Int { distance(bare(before), bare(side.map(\.token.core).joined())) }
        let side = theirs.count > listed.count && away(Array(listed)) <= away(Array(theirs)) ? Array(listed) : Array(theirs)
        guard alike(before, side.map(\.token.core).joined(), most: sure || side.count == mine.count ? mostDifferent : mostDifferentUnsure) else { return nil }
        var swapped = side.map(\.token)
        swapped[0].core = cased(side[0], like: mine[0], ownStartsSentence: ownStartsSentence)
        swapped[0].lead = mine[0].lead
        swapped[swapped.count - 1].trail = mine[mine.count - 1].trail
        return swapped
    }

    /// The listed word with the capital it should have: its own ("Acab"), unless that capital only came from starting
    /// a sentence in the second reading; and one where the engine's text starts a sentence.
    private static func cased(_ heard: Heard, like own: Token, ownStartsSentence: Bool) -> String {
        let word = heard.token.core
        guard let first = word.first, let ownFirst = own.core.first else { return word }
        if first.isUppercase, heard.startsSentence, ownFirst.isLowercase { return first.lowercased() + word.dropFirst() }
        if first.isLowercase, ownStartsSentence, ownFirst.isUppercase { return first.uppercased() + word.dropFirst() }
        return word
    }

    /// Letters only, small, without accents: few enough of them differ.
    static func alike(_ a: String, _ b: String, most: Double = mostDifferent) -> Bool {
        let x = bare(a), y = bare(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(distance(x, y)) <= most * Double(max(x.count, y.count))
    }

    private static func bare(_ text: String) -> [Character] {
        Array(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter(\.isLetter))
    }

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where i <= a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...max(1, b.count) where j <= b.count {
                let cost = min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                corner = row[j]
                row[j] = cost
            }
        }
        return row[b.count]
    }

    /// Where two word lists differ, in order: ranges between their longest common run of words.
    static func differences(_ a: [String], _ b: [String]) -> [(Range<Int>, Range<Int>)] {
        // Same start and end are cut off first; most of a dictation is.
        var head = 0
        while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
        var tail = 0
        while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        let n = a.count - head - tail, m = b.count - head - tail
        guard n > 0 || m > 0 else { return [] }
        var longest = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        if n > 0, m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    longest[i][j] = a[head + i] == b[head + j] ? longest[i + 1][j + 1] + 1
                        : max(longest[i + 1][j], longest[i][j + 1])
                }
            }
        }
        var result: [(Range<Int>, Range<Int>)] = []
        var i = 0, j = 0, fromI = 0, fromJ = 0
        func close() {
            if i > fromI || j > fromJ { result.append((head + fromI..<head + i, head + fromJ..<head + j)) }
        }
        while i < n, j < m {
            if a[head + i] == b[head + j] {
                close()
                i += 1
                j += 1
                fromI = i
                fromJ = j
            } else if longest[i + 1][j] >= longest[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        i = n
        j = m
        close()
        return result
    }
}
