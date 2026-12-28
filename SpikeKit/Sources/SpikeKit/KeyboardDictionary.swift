import CoreGraphics
import Foundation

/// A word the taps could mean.
public struct WordCandidate: Equatable, Sendable {
    public var text: String
    public var languages: SwipeLanguages
    /// How common it is, 0–255 (`SwipeWord.frequency`).
    public var commonness: Double
    /// What reading the taps as this word costs beyond what was typed (`TouchAlignment`).
    public var cost: Double

    public init(text: String, languages: SwipeLanguages, commonness: Double, cost: Double) {
        self.text = text
        self.languages = languages
        self.commonness = commonness
        self.cost = cost
    }
}

/// Beta 53: the keyboard's own dictionary, in Apple's place. It answers what UITextChecker did until beta 52: is this a word,
/// what could these taps mean, and how could this word go on. The words are the swipe list's, with how common each is, found
/// through that list's tree (`SwipeTrie`), both mapped from files the keyboard already has; plus `KnownWords`, which are only
/// ever recognised.
///
/// Nothing is written or kept between calls. Safe on any thread.
public final class KeyboardDictionary: @unchecked Sendable {
    public let words: SwipeLexicon
    public let tree: SwipeTrie
    let known: KnownWords?

    /// Nil if the tree wasn't made from these words.
    public init?(words: SwipeLexicon, tree: SwipeTrie, known: KnownWords?) {
        guard tree.fits(words) else { return nil }
        self.words = words
        self.tree = tree
        self.known = known
    }

    /// Built in memory, the tree too (tests).
    public convenience init(words: SwipeLexicon, known: KnownWords? = nil) {
        self.init(words: words, tree: SwipeTrie(lexicon: words), known: known)!
    }

    // MARK: Is it a word?

    /// One letter has no path over the keys, so no list has these.
    static let single: [WordLanguage: [String: Double]] = [.english: ["i": 215, "a": 215],
                                                           .spanish: ["a": 215, "y": 210, "o": 190, "e": 150, "u": 120]]

    static func flag(_ language: WordLanguage) -> SwipeLanguages { language == .english ? .english : .spanish }

    /// Never offered and never put in; typed in full, it's what the user means. The list flags most; these are the forms it
    /// leaves out.
    static func isCrude(_ word: SwipeWord) -> Bool { word.languages.contains(.flagged) || crude.contains(word.text.lowercased()) }

    /// The word list's words over this word's keys, with each one's number and lists.
    private func group(of word: String) -> [SwipeWord] {
        guard let path = words.keys.path(for: word) else { return [] }
        return words.data.withUnsafeBytes { raw in
            func number(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
            let bucket = Int(path[0]) * words.keyCount + Int(path[path.count - 1])
            for group in number(words.bucketStart + bucket * 4)..<number(words.bucketStart + bucket * 4 + 4) {
                let from = number(words.groupKeyOffset + group * 4), to = number(words.groupKeyOffset + group * 4 + 4)
                guard to - from == path.count, (0..<path.count).allSatisfy({ raw[words.keyBlob + from + $0] == path[$0] }) else { continue }
                return entries(group, raw)   // one group per path
            }
            return []
        }
    }

    private func entries(_ group: Int, _ raw: UnsafeRawBufferPointer) -> [SwipeWord] {
        func number(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        return (number(words.groupFirstWord + group * 4)..<number(words.groupFirstWord + group * 4 + 4)).map { index in
            SwipeWord(words.text(of: index, in: raw), frequency: raw[words.wordFrequency + index],
                      languages: SwipeLanguages(rawValue: raw[words.wordFlags + index]))
        }
    }

    /// "cabron".
    func isCrudeButForItsAccent(_ word: String) -> Bool {
        let letters = Self.plain(word)
        return group(of: word).contains { Self.isCrude($0) && Self.plain($0.text) == letters }
    }

    private static let crude: Set<String> = ["puto", "putos", "putas", "pendejo", "pendejos", "mierdas", "cabrones", "culos", "tetas", "maricones", "maricas", "vergas",
                                            "chingar", "chinga", "chingue", "chingada", "jodida", "jodidos", "jodidas", "malparido", "pinche", "zorras", "panocha",
                                            "panochas", "pajero", "pajeros", "retard", "retards", "retarded"]

    /// Whether the list has the word, spelled so: "daniel" isn't one, "Hola" is ("hola").
    public func isWord(_ word: String, in language: WordLanguage? = nil) -> Bool {
        let lower = word.lowercased()
        if word.count == 1 { return WordLanguage.allCases.contains { (language ?? $0) == $0 && Self.single[$0]?[lower] != nil } }
        let flag: SwipeLanguages = language.map(Self.flag) ?? []
        return group(of: word).contains { ($0.text == word || $0.text == lower) && $0.languages.contains(flag) }
    }

    /// How common the word is as written, whatever its capitals: on the word list, or one people write that isn't. 0: neither.
    public func commonness(of word: String) -> Double {
        let lower = word.lowercased()
        if word.count == 1 { return WordLanguage.allCases.compactMap { Self.single[$0]?[lower] }.max() ?? 0 }
        let listed = group(of: word).filter { $0.text.lowercased() == lower }.map(\.frequency).max() ?? 0
        return Double(max(listed, known?.commonness(of: lower) ?? 0))
    }

    /// How common a word is that the list doesn't have but a regular form of one it does: a plural ("chumpas"), a verb with its
    /// pronouns ("orarle", "buscandolas"), a dropped g ("textin"). Rarer than the word it's made from, and 0 if it's no such form.
    /// (Independent review: s lies beside a and e, so every plural the list lacks came out without its s.)
    func commonnessAsForm(_ word: String) -> Double {
        let letters = Self.plain(word)
        guard letters.count >= 4, letters.allSatisfy(\.isLetter) else { return 0 }
        func listed(_ count: Int, adding: String = "") -> (commonness: Double, languages: SwipeLanguages)? {
            let start = String(letters.prefix(count)) + adding
            guard start.count >= 3, let found = plainWord(start, everyday: true) else { return nil }
            return (found.commonness, found.languages)
        }
        var best = 0.0
        func made(from base: Double) { best = max(best, min(Self.mostForForm, base - Self.formIsRarer)) }
        let last = letters[letters.count - 1], before = letters[letters.count - 2]
        if last == "s" {
            // Not after s, x, z, ch or sh ("muchs" is a slip), nor of the commonest words of all ("thes").
            let hisses = "sxz".contains(before) || before == "h" && "cs".contains(letters[letters.count - 3])
            if !hisses, let base = listed(letters.count - 1), base.commonness < Self.neverPlural { made(from: base.commonness) }
            if before == "e", !"aeiou".contains(letters[letters.count - 3]), let base = listed(letters.count - 2), base.commonness < Self.neverPlural {
                made(from: base.commonness)
            }
        }
        if last == "n", before == "i", let base = listed(letters.count, adding: "g"), base.languages.contains(.english) { made(from: base.commonness) }
        // One or two pronouns at the end of a verb. ("paralos" is "para los": words that go before a pronoun aren't verbs.)
        var stem = letters
        for _ in 0..<2 {
            guard let pronoun = Self.pronouns.first(where: { stem.count - $0.count >= 4 && stem.suffix($0.count).elementsEqual($0) }) else { break }
            stem.removeLast(pronoun.count)
            if let base = listed(stem.count), base.languages.contains(.spanish), !Self.beforePronouns.contains(String(stem)) { made(from: base.commonness) }
        }
        return best
    }

    static let formIsRarer = 30.0, mostForForm = 110.0, neverPlural = 195.0
    private static let pronouns = ["nos", "los", "las", "les", "me", "te", "se", "lo", "la", "le"]
    private static let beforePronouns: Set<String> = ["para", "sobre", "entre", "hasta", "desde", "cuando", "como", "donde", "pero", "porque", "todos", "todas",
                                                      "quien", "aunque", "ahora", "siempre", "tambien", "solo", "hacia", "segun", "contra", "mientras"]

    /// The commonest word with these letters, accents and apostrophes aside, and its lists. `everyday`: no abbreviations ("OS"),
    /// and names only with their capital typed.
    func plainWord(_ word: String, everyday: Bool = false) -> (commonness: Double, languages: SwipeLanguages, text: String)? {
        let lower = word.lowercased()
        if word.count == 1 {
            var languages: SwipeLanguages = [], most = 0.0
            for language in WordLanguage.allCases {
                if let value = Self.single[language]?[lower] { languages.insert(Self.flag(language)); most = max(most, value) }
            }
            return most > 0 ? (most, languages, lower == "i" ? "I" : lower) : nil
        }
        let letters = Self.plain(word)
        let same = group(of: word).filter {
            !Self.isCrude($0) && Self.plain($0.text) == letters && (!everyday || $0.text == word || $0.text == $0.text.lowercased() || $0.text.hasPrefix("I'"))
        }
        guard let best = same.max(by: { $0.frequency < $1.frequency }) else { return nil }
        return (Double(best.frequency), same.reduce(into: SwipeLanguages()) { $0.formUnion($1.languages) }, best.text)
    }

    /// Spanish words with the same letters and other accents ("como": "cómo"), the commonest first.
    public func accentTwins(of word: String) -> [String] {
        let letters = Self.plain(word), lower = word.lowercased()
        return group(of: word).filter {
            $0.languages.contains(.spanish) && !Self.isCrude($0) && $0.text.lowercased() != lower && Self.plain($0.text) == letters
        }.sorted { $0.frequency > $1.frequency }.map(\.text)
    }

    /// "daniel": "Daniel", for a word the list has with other capitals only: a name, not letters that stand for something ("PR"),
    /// nor a commoner word without its accent ("dias" is "días", whoever is called Dias), nor slang that is also a name ("mara",
    /// "simon").
    func withItsCapitals(_ word: String) -> String? {
        let lower = word.lowercased(), all = group(of: word).filter { !Self.isCrude($0) }, same = all.filter { $0.text.lowercased() == lower }
        guard !same.contains(where: { $0.text == lower || $0.text == word }), known?.commonness(of: lower) == nil,
              let name = same.filter({ $0.text.dropFirst() == $0.text.dropFirst().lowercased() }).max(by: { $0.frequency < $1.frequency }) else { return nil }
        let letters = Self.plain(word)
        return all.contains { $0.text == $0.text.lowercased() && $0.frequency > name.frequency && Self.plain($0.text) == letters } ? nil : name.text
    }

    /// Its letters as the keys type them: no accents, no capitals, no apostrophes.
    static func plain(_ word: String) -> [Character] {
        word.filter { !Letters.isApostrophe($0) }.map(Letters.base)
    }

    // MARK: How could it go on?

    /// Longer words that start with these letters (accents and capitals aside), the commonest first.
    public func completions(of start: String, in language: WordLanguage, limit: Int = 8) -> [WordCandidate] {
        let wanted = Self.plain(start)
        var path: [UInt8] = []
        for letter in wanted {
            guard let key = words.keys.code(for: letter) else { return [] }
            if path.last != key { path.append(key) }
        }
        guard !path.isEmpty, limit > 0 else { return [] }
        let flag = Self.flag(language)
        var best: [WordCandidate] = []
        tree.data.withUnsafeBytes { nodes in
            words.data.withUnsafeBytes { raw in
                func child(_ node: Int) -> Int { Int(UInt32(littleEndian: nodes.loadUnaligned(fromByteOffset: tree.firstChildAt + node * 4, as: UInt32.self))) }
                func group(_ node: Int) -> Int { Int(Int32(bitPattern: UInt32(littleEndian: nodes.loadUnaligned(fromByteOffset: tree.groupAt + node * 4, as: UInt32.self)))) }
                func number(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
                var node = 0
                for key in path {
                    let first = child(node), count = Int(nodes[tree.childCountAt + node])
                    guard let next = (first..<(first + count)).first(where: { nodes[tree.keyAt + $0] == key }) else { return }
                    node = next
                }
                // Level by level: nodes are numbered so, and the children of a run of neighbours are one run too.
                var from = node, to = node + 1
                while from < to {
                    for node in from..<to {
                        let at = group(node)
                        // A word no commoner than the last of a full list can't get in.
                        guard at >= 0, best.count < limit || Double(raw[words.groupMaxFrequency + at]) > best[limit - 1].commonness else { continue }
                        for index in number(words.groupFirstWord + at * 4)..<number(words.groupFirstWord + at * 4 + 4) {
                            let common = Double(raw[words.wordFrequency + index]), lists = SwipeLanguages(rawValue: raw[words.wordFlags + index])
                            guard lists.contains(flag), !lists.contains(.flagged),
                                  best.count < limit || common > best[limit - 1].commonness else { continue }
                            let text = words.text(of: index, in: raw), letters = Self.plain(text)
                            guard letters.count > wanted.count, letters.starts(with: wanted), !Self.crude.contains(text.lowercased()) else { continue }
                            let place = best.firstIndex { $0.commonness < common } ?? best.count
                            best.insert(WordCandidate(text: text, languages: lists, commonness: common, cost: 0), at: place)
                            if best.count > limit { best.removeLast() }
                        }
                    }
                    var low = Int.max, high = 0
                    for node in from..<to where nodes[tree.childCountAt + node] > 0 {
                        low = min(low, child(node))
                        high = max(high, child(node) + Int(nodes[tree.childCountAt + node]))
                    }
                    guard high > 0 else { break }
                    from = low
                    to = high
                }
            }
        }
        return best
    }

    // MARK: What could these taps mean?

    /// Groups looked at closely, nearest and commonest first.
    private static let closest = 80

    /// The words within `most` of what was typed, the likeliest first (`Autocorrector.commonnessWorth` a step of how common).
    /// None that is flagged as possibly offensive.
    ///
    /// The tree is walked with a row of costs per node, as `TouchAlignment` counts them except that a doubled letter costs
    /// nothing (a path has it once), and a branch is left as soon as every way on costs too much. The words found are then
    /// counted exactly.
    public func candidates(for typed: [TypedLetter], keys: LetterKeys, most: Double = 6, limit: Int = 12) -> [WordCandidate] {
        let n = typed.count, k = words.keyCount
        guard n >= 2, n <= 28 else { return [] }
        let literal = TouchAlignment.literalCost(typed, keys: keys)
        let taps = typed.map { (letter: $0.text.first ?? " ", origin: $0.origin) }
        let codes = taps.map { words.keys.code(for: Letters.base($0.letter)) ?? 254 }
        // Each tap's cost as the letter it typed is taken off wherever that tap is counted, so the walk stops as early for a sloppy
        // finger as for a careful one. A hair over `most`: these are Floats, the words found are counted again in Doubles.
        let own = taps.map { Float(TouchAlignment.match($0, $0.letter, keys)) }, bound = Float(most) + 0.01
        var match = [Float](repeating: 0, count: n * k)
        for tap in 0..<n {
            for key in 0..<k { match[tap * k + key] = Float(TouchAlignment.match(taps[tap], words.keys.letters[key], keys)) - own[tap] }
        }
        let extra = zip(TouchAlignment.extraCosts(taps, keys: keys), own).map { Float($0) - $1 }
        let missing = Float(TouchAlignment.missingLetter), swapped = Float(TouchAlignment.swappedLetters)
        let deepest = n + 4, width = n + 1
        var rows = [Float](repeating: 0, count: (deepest + 1) * width)
        for tap in 1...n { rows[tap] = rows[tap - 1] + extra[tap - 1] }
        var found: [(group: Int, cost: Float)] = []
        tree.data.withUnsafeBytes { nodes in
            func number(_ at: Int) -> UInt32 { UInt32(littleEndian: nodes.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
            rows.withUnsafeMutableBufferPointer { rows in
                match.withUnsafeBufferPointer { match in
                    func walk(_ node: Int, _ depth: Int, _ parent: UInt8) {
                        let first = Int(number(tree.firstChildAt + node * 4)), count = Int(nodes[tree.childCountAt + node])
                        guard count > 0, depth < deepest else { return }
                        let up = depth * width, row = up + width
                        for child in first..<(first + count) {
                            let key = nodes[tree.keyAt + child], column = Int(key)
                            rows[row] = rows[up] + missing
                            var least = rows[row]
                            for tap in 1...n {
                                let here = match[(tap - 1) * k + column]
                                var cost = min(rows[up + tap - 1] + here,                              // this tap is this letter
                                               rows[row + tap - 1] + min(extra[tap - 1], here),         // one too many, or the letter doubled
                                               rows[up + tap] + missing)                                // no tap for it
                                if tap > 1, depth > 0, codes[tap - 1] == parent, codes[tap - 2] == key {
                                    cost = min(cost, rows[up - width + tap - 2] + swapped
                                               + match[(tap - 2) * k + column] + match[(tap - 1) * k + Int(parent)])
                                }
                                rows[row + tap] = cost
                                if cost < least { least = cost }
                            }
                            guard least <= bound else { continue }
                            let group = Int(Int32(bitPattern: number(tree.groupAt + child * 4)))
                            if group >= 0, rows[row + n] <= bound { found.append((group, rows[row + n])) }
                            walk(child, depth + 1, key)
                        }
                    }
                    walk(0, 0, SwipeTrie.noKey)
                }
            }
        }
        let worth = Autocorrector.commonnessWorth
        return words.data.withUnsafeBytes { raw in
            func rank(_ hit: (group: Int, cost: Float)) -> Double {
                Double(hit.cost) - worth * Double(raw[words.groupMaxFrequency + hit.group])
            }
            var near: [WordCandidate] = []
            for hit in found.map({ (hit: $0, rank: rank($0)) }).sorted(by: { $0.rank < $1.rank }).prefix(Self.closest) {
                for word in entries(hit.hit.group, raw) where !Self.isCrude(word) {
                    let cost = TouchAlignment.cost(of: word.text, typed: typed, keys: keys) - literal
                    guard cost <= most else { continue }
                    near.append(WordCandidate(text: word.text, languages: word.languages, commonness: Double(word.frequency), cost: cost))
                }
            }
            return Array(near.sorted {
                let a = $0.cost - worth * $0.commonness, b = $1.cost - worth * $1.commonness
                return a != b ? a < b : $0.text < $1.text
            }.prefix(limit))
        }
    }
}
