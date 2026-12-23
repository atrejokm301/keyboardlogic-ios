import Foundation

// Build 34: guessing the next word. After a space the bar offers the three likeliest next words, from a
// starter file of word pairs (made on the Mac from public sentences) and from what was typed before on
// this iPhone (LearnedWords.swift). Nothing here reads or writes a file: the keyboard maps the starter
// file and hands it in.

/// How text is cut into words for next-word guesses. The same rules make the starter file on the Mac,
/// score it, read the text before the cursor and learn from it, so all four agree.
public enum NextWordText {
    public enum Token: Equatable, Sendable {
        /// Letters and apostrophes, as written (capitals kept).
        case word(String)
        /// A sentence ended (. ? ! … or a line break).
        case sentenceEnd
        /// Something that isn't a word (a number, a link, an email address, an emoji, a symbol): no word
        /// pair is counted across it.
        case gap
    }

    static let enders: Set<Character> = [".", "?", "!", "…"]
    /// Around a word without being part of it: quotes, brackets, Spanish opening marks, commas, dashes.
    static let soft: Set<Character> = ["\"", "“", "”", "„", "«", "»", "(", ")", "[", "]", "{", "}", "¿", "¡",
                                       ",", ";", ":", "*", "_", "–", "—", "-", "'", "‘", "’", "´", "`"]

    public static func tokens<S: StringProtocol>(in text: S) -> [Token] {
        var tokens: [Token] = []
        var chunk = ""
        func endSentence() {
            if let last = tokens.last, last == .sentenceEnd { return }
            tokens.append(.sentenceEnd)
        }
        func flush() {
            guard !chunk.isEmpty else { return }
            defer { chunk = "" }
            var core = Substring(chunk)
            var ends = false
            while let first = core.first, soft.contains(first) || enders.contains(first) { core = core.dropFirst() }
            while let last = core.last, soft.contains(last) || enders.contains(last) {
                if enders.contains(last) { ends = true }
                core = core.dropLast()
            }
            if !core.isEmpty {
                if core.allSatisfy({ $0.isLetter || Letters.isApostrophe($0) || $0 == "-" }) {
                    for part in core.split(separator: "-") {
                        var word = part
                        while let first = word.first, Letters.isApostrophe(first) { word = word.dropFirst() }
                        while let last = word.last, Letters.isApostrophe(last) { word = word.dropLast() }
                        if !word.isEmpty { tokens.append(.word(String(word).replacingOccurrences(of: "’", with: "'"))) }
                    }
                } else if tokens.last != .gap {
                    tokens.append(.gap)
                }
            }
            if ends { endSentence() }
        }
        for character in text {
            if character.isWhitespace {
                flush()
                if character.isNewline { endSentence() }
            } else {
                chunk.append(character)
            }
        }
        flush()
        return tokens
    }
}

/// Where the next word would go: the word or two before it.
public struct NextWordContext: Equatable, Sendable {
    /// Stands for the start of a sentence in the word pairs.
    public static let sentenceStart = "<s>"
    /// Stands for a name (a word written with a capital mid-sentence) in the starter file's pairs.
    public static let name = "<name>"

    /// The word right before the cursor, lowercased; `sentenceStart` at the start of a sentence; nil after
    /// something that isn't a word (no guesses from pairs then).
    public var previous: String?
    /// The word before that, lowercased (`sentenceStart` if `previous` begins a sentence).
    public var beforePrevious: String?
    /// The previous word has a capital in the middle of a sentence (a name, most likely, or "I").
    public var previousHasCapital: Bool

    public init(previous: String?, beforePrevious: String? = nil, previousHasCapital: Bool = false) {
        self.previous = previous
        self.beforePrevious = beforePrevious
        self.previousHasCapital = previousHasCapital
    }

    /// The context for a guess, or nil when the cursor isn't between words (it's right after a letter or
    /// a mark, with no space yet). An empty field is the start of a sentence.
    public static func before(_ text: String?) -> NextWordContext? {
        guard let text, let last = text.last else { return NextWordContext(previous: sentenceStart) }
        guard last.isWhitespace else { return nil }
        let tokens = NextWordText.tokens(in: text.suffix(160))
        guard let lastToken = tokens.last else { return NextWordContext(previous: sentenceStart) }
        switch lastToken {
        case .sentenceEnd:
            return NextWordContext(previous: sentenceStart)
        case .gap:
            return NextWordContext(previous: nil)
        case .word(let word):
            let before = tokens.dropLast().last
            switch before {
            case .word(let earlier)?:
                return NextWordContext(previous: word.lowercased(), beforePrevious: earlier.lowercased(),
                                       previousHasCapital: word.first?.isUppercase == true)
            case .gap?:
                return NextWordContext(previous: word.lowercased(), previousHasCapital: word.first?.isUppercase == true)
            case .sentenceEnd?, nil:
                return NextWordContext(previous: word.lowercased(), beforePrevious: sentenceStart)
            }
        }
    }
}

/// One language's part of the starter file, before it is written (the Mac tool and tests make these).
public struct NextWordSection: Sendable {
    public struct Word: Sendable {
        public var key: String
        /// It may be offered in the bar (names and flagged words are only ever context).
        public var predictable: Bool
        /// Shown with a first capital ("I", "Dios", "Monday").
        public var capitalized: Bool
        /// How common it is among all words of the language, 0…1.
        public var probability: Float
        /// Beta 20: only the followers past the bar's lists mention it (the bar's first `barPairs` and
        /// `barTriples` don't): swipes read it, the bar acts as if the file didn't know it.
        public var pastBar: Bool

        public init(key: String, predictable: Bool, capitalized: Bool = false, probability: Float, pastBar: Bool = false) {
            self.key = key
            self.predictable = predictable
            self.capitalized = capitalized
            self.probability = probability
            self.pastBar = pastBar
        }
    }

    public struct Follower: Sendable {
        public var key: String
        public var probability: Float
        public init(_ key: String, _ probability: Float) {
            self.key = key
            self.probability = probability
        }
    }

    public var language: WordLanguage
    public var words: [Word]
    /// After one word (or `sentenceStart`, `name`): the words that follow, best first.
    public var pairs: [String: [Follower]]
    /// After two words.
    public var triples: [TripleKey: [Follower]]
    /// The commonest words, for when nothing is known about the word before.
    public var fallback: [Follower]

    public struct TripleKey: Hashable, Sendable {
        public var first: String
        public var second: String
        public init(_ first: String, _ second: String) {
            self.first = first
            self.second = second
        }
    }

    public init(language: WordLanguage, words: [Word], pairs: [String: [Follower]],
                triples: [TripleKey: [Follower]] = [:], fallback: [Follower] = []) {
        self.language = language
        self.words = words
        self.pairs = pairs
        self.triples = triples
        self.fallback = fallback
    }
}

/// The starter file of word pairs, read in place (mapped, never copied whole into memory).
///
/// Layout (little-endian), per language section: word keys sorted by their UTF-8 bytes (so a word is
/// found by binary search), a flags byte and a frequency byte per word, then for each word the words
/// that follow it, then two-word contexts (sorted pairs of word numbers) and theirs, then the commonest
/// words. A follower is one 32-bit value: the word's number times 256 plus its probability as
/// -log2(p)×16 (so 0 is certain and 255 is about 1 in 60,000).
public final class NextWordTable: @unchecked Sendable {
    static let magic: UInt32 = 0x3157_584E   // "NXW1"

    struct Section {
        var language: WordLanguage
        var wordCount: Int
        var keyOffsets: Int
        var flags: Int
        var frequency: Int
        var pairStart: Int
        var pairEntries: Int
        var tripleCount: Int
        var tripleKeys: Int
        var tripleStart: Int
        var tripleEntries: Int
        var fallbackCount: Int
        var fallback: Int
        var blob: Int
        var blobSize: Int
    }

    let data: Data
    let sections: [Section]

    public var byteCount: Int { data.count }

    /// How many words each language has (context words included).
    public func wordCount(in language: WordLanguage) -> Int {
        sections.first { $0.language == language }?.wordCount ?? 0
    }

    // MARK: Writing

    static func quantize(_ probability: Float) -> UInt8 {
        guard probability > 0 else { return 255 }
        return UInt8(clamping: Int((-log2(Double(min(1, probability))) * 16).rounded()))
    }

    static func probability(_ quantized: UInt8) -> Float {
        Float(exp2(-Double(quantized) / 16))
    }

    static func unigramByte(_ probability: Float) -> UInt8 {
        guard probability > 0 else { return 255 }
        return UInt8(clamping: Int((-log2(Double(min(1, probability))) * 8).rounded()))
    }

    public static func serialize(_ sections: [NextWordSection]) -> Data {
        var data = Data()
        func put32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func pad() { while data.count % 4 != 0 { data.append(0) } }

        put32(magic)
        put32(1)
        put32(UInt32(sections.count))
        let tableAt = data.count
        for _ in sections { put32(0); put32(0); put32(0) }

        var placed: [(code: UInt32, offset: Int, size: Int)] = []
        for section in sections {
            pad()
            let start = data.count
            // Every key that appears anywhere gets a number.
            var keys = Set(section.words.map(\.key))
            for (context, followers) in section.pairs {
                keys.insert(context)
                for follower in followers { keys.insert(follower.key) }
            }
            for (context, followers) in section.triples {
                keys.insert(context.first)
                keys.insert(context.second)
                for follower in followers { keys.insert(follower.key) }
            }
            for follower in section.fallback { keys.insert(follower.key) }
            let sorted = keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
            var number: [String: Int] = [:]
            for (index, key) in sorted.enumerated() { number[key] = index }
            var info: [String: NextWordSection.Word] = [:]
            for word in section.words { info[word.key] = word }

            func entry(_ follower: NextWordSection.Follower) -> UInt32 {
                UInt32(number[follower.key]!) << 8 | UInt32(quantize(follower.probability))
            }
            let tripleKeys = section.triples.keys.map { (UInt64(number[$0.first]!) << 32 | UInt64(number[$0.second]!), $0) }
                .sorted { $0.0 < $1.0 }
            let pairEntryCount = section.pairs.values.reduce(0) { $0 + $1.count }
            let tripleEntryCount = section.triples.values.reduce(0) { $0 + $1.count }
            var blob = Data()
            var offsets: [UInt32] = []
            for key in sorted {
                offsets.append(UInt32(blob.count))
                blob.append(contentsOf: Array(key.utf8))
            }
            offsets.append(UInt32(blob.count))

            put32(UInt32(sorted.count))
            put32(UInt32(pairEntryCount))
            put32(UInt32(tripleKeys.count))
            put32(UInt32(tripleEntryCount))
            put32(UInt32(section.fallback.count))
            put32(UInt32(blob.count))
            for offset in offsets { put32(offset) }
            for key in sorted {
                let word = info[key]
                var flags: UInt8 = 0
                if word?.predictable == true { flags |= 1 }
                if word?.capitalized == true { flags |= 2 }
                if word?.pastBar == true { flags |= 4 }
                data.append(flags)
            }
            pad()
            for key in sorted { data.append(unigramByte(info[key]?.probability ?? 0)) }
            pad()
            var running: UInt32 = 0
            for key in sorted {
                put32(running)
                running += UInt32(section.pairs[key]?.count ?? 0)
            }
            put32(running)
            for key in sorted { for follower in section.pairs[key] ?? [] { put32(entry(follower)) } }
            for (packed, _) in tripleKeys { put64(packed) }
            running = 0
            for (_, key) in tripleKeys {
                put32(running)
                running += UInt32(section.triples[key]?.count ?? 0)
            }
            put32(running)
            for (_, key) in tripleKeys { for follower in section.triples[key] ?? [] { put32(entry(follower)) } }
            for follower in section.fallback { put32(entry(follower)) }
            data.append(blob)
            pad()
            let code: UInt32 = section.language == .english ? 1 : 2
            placed.append((code, start, data.count - start))
        }
        for (index, section) in placed.enumerated() {
            let at = tableAt + index * 12
            func set(_ value: UInt32, _ offset: Int) {
                withUnsafeBytes(of: value.littleEndian) { data.replaceSubrange(offset..<offset + 4, with: $0) }
            }
            set(section.code, at)
            set(UInt32(section.offset), at + 4)
            set(UInt32(section.size), at + 8)
        }
        return data
    }

    /// Built in memory (tests and the Mac tool).
    public convenience init(sections: [NextWordSection]) {
        self.init(data: Self.serialize(sections))!
    }

    // MARK: Reading

    /// From a block made by `serialize`. Nil if it isn't one, or any part of it points outside the block:
    /// after this check, lookups read it without checking again.
    public init?(data: Data) {
        func word32(_ at: Int) -> Int? {
            guard at >= 0, at + 4 <= data.count else { return nil }
            return data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        }
        guard data.count >= 12, word32(0) == Int(Self.magic), word32(4) == 1, let count = word32(8), count <= 4 else { return nil }
        var sections: [Section] = []
        for index in 0..<count {
            guard let code = word32(12 + index * 12), let offset = word32(16 + index * 12), let size = word32(20 + index * 12),
                  offset + size <= data.count, code == 1 || code == 2,
                  let words = word32(offset), let pairEntries = word32(offset + 4), let triples = word32(offset + 8),
                  let tripleEntries = word32(offset + 12), let fallbackCount = word32(offset + 16),
                  let blobSize = word32(offset + 20), words < 1 << 24 else { return nil }
            func padded(_ value: Int) -> Int { (value + 3) / 4 * 4 }
            var at = offset + 24
            let keyOffsets = at; at += (words + 1) * 4
            let flags = at; at += padded(words)
            let frequency = at; at += padded(words)
            let pairStart = at; at += (words + 1) * 4
            let pairEntryAt = at; at += pairEntries * 4
            let tripleKeys = at; at += triples * 8
            let tripleStart = at; at += (triples + 1) * 4
            let tripleEntryAt = at; at += tripleEntries * 4
            let fallback = at; at += fallbackCount * 4
            let blob = at; at += blobSize
            guard at <= offset + size else { return nil }
            let section = Section(language: code == 1 ? .english : .spanish, wordCount: words, keyOffsets: keyOffsets,
                                  flags: flags, frequency: frequency, pairStart: pairStart, pairEntries: pairEntryAt,
                                  tripleCount: triples, tripleKeys: tripleKeys, tripleStart: tripleStart,
                                  tripleEntries: tripleEntryAt, fallbackCount: fallbackCount, fallback: fallback,
                                  blob: blob, blobSize: blobSize)
            // Every offset, start and word number must stay inside its part.
            guard let lastKey = word32(keyOffsets + words * 4), lastKey == blobSize,
                  let pairsEnd = word32(pairStart + words * 4), pairsEnd == pairEntries,
                  let triplesEnd = word32(tripleStart + triples * 4), triplesEnd == tripleEntries else { return nil }
            let valid: Bool = data.withUnsafeBytes { raw in
                func read(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
                var previous = 0
                for index in 0...words {
                    let value = read(keyOffsets + index * 4)
                    if value < previous || value > blobSize { return false }
                    previous = value
                }
                previous = 0
                for index in 0...words {
                    let value = read(pairStart + index * 4)
                    if value < previous || value > pairEntries { return false }
                    previous = value
                }
                previous = 0
                for index in 0...triples {
                    let value = read(tripleStart + index * 4)
                    if value < previous || value > tripleEntries { return false }
                    previous = value
                }
                for index in 0..<(pairEntries + tripleEntries + fallbackCount) {
                    let at = index < pairEntries ? pairEntryAt + index * 4
                        : index < pairEntries + tripleEntries ? tripleEntryAt + (index - pairEntries) * 4
                        : fallback + (index - pairEntries - tripleEntries) * 4
                    if read(at) >> 8 >= words { return false }
                }
                for index in 0..<triples {
                    let packed = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: tripleKeys + index * 8, as: UInt64.self))
                    if packed >> 32 >= UInt64(words) || packed & 0xFFFF_FFFF >= UInt64(words) { return false }
                }
                return true
            }
            guard valid else { return nil }
            sections.append(section)
        }
        self.data = data
        self.sections = sections
    }

    private func section(_ language: WordLanguage) -> Section? {
        sections.first { $0.language == language }
    }

    private func read32(_ raw: UnsafeRawBufferPointer, _ at: Int) -> Int {
        Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
    }

    /// The word's number, or nil if the language has no such key (lowercased).
    private func number(of key: String, in section: Section, _ raw: UnsafeRawBufferPointer) -> Int? {
        let wanted = Array(key.utf8)
        var low = 0, high = section.wordCount - 1
        while low <= high {
            let middle = (low + high) / 2
            let from = read32(raw, section.keyOffsets + middle * 4), to = read32(raw, section.keyOffsets + middle * 4 + 4)
            let order = compare(wanted, raw, section.blob + from, to - from)
            if order == 0 { return middle }
            if order < 0 { high = middle - 1 } else { low = middle + 1 }
        }
        return nil
    }

    private func compare(_ wanted: [UInt8], _ raw: UnsafeRawBufferPointer, _ at: Int, _ length: Int) -> Int {
        let shared = min(wanted.count, length)
        for index in 0..<shared {
            let a = wanted[index], b = raw[at + index]
            if a != b { return a < b ? -1 : 1 }
        }
        return wanted.count == length ? 0 : (wanted.count < length ? -1 : 1)
    }

    private func key(_ number: Int, in section: Section, _ raw: UnsafeRawBufferPointer) -> String {
        let from = read32(raw, section.keyOffsets + number * 4), to = read32(raw, section.keyOffsets + number * 4 + 4)
        return String(decoding: UnsafeRawBufferPointer(rebasing: raw[(section.blob + from)..<(section.blob + to)]), as: UTF8.self)
    }

    /// A word the file has, as the bar would show it.
    public struct Guess: Equatable, Sendable {
        public var key: String
        /// Its usual spelling: "I", "Dios", "Monday" keep a capital.
        public var display: String
        public var probability: Float
    }

    private func followers(_ start: Int, _ end: Int, at entries: Int, in section: Section,
                           _ raw: UnsafeRawBufferPointer) -> [Guess] {
        var result: [Guess] = []
        for index in start..<end {
            let value = read32(raw, entries + index * 4)
            let number = value >> 8
            let flags = raw[section.flags + number]
            guard flags & 1 != 0 else { continue }
            let key = key(number, in: section, raw)
            let display = flags & 2 != 0 ? key.prefix(1).uppercased() + key.dropFirst() : key
            result.append(Guess(key: key, display: display, probability: Self.probability(UInt8(value & 0xFF))))
        }
        return result
    }

    /// The words that follow `previous` (a lowercased word, `sentenceStart` or `name`), best first: the
    /// first `limit` of them (beta 20: the file keeps hundreds for swipes, the bar wants a few).
    public func followers(of previous: String, in language: WordLanguage, limit: Int = .max) -> [Guess] {
        guard let section = section(language), limit > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            guard let number = number(of: previous, in: section, raw) else { return [] }
            let start = read32(raw, section.pairStart + number * 4), end = read32(raw, section.pairStart + number * 4 + 4)
            return followers(start, start + min(end - start, limit), at: section.pairEntries, in: section, raw)
        }
    }

    /// The words that follow the two words `first second`, best first (empty when the file has no such
    /// pair as a context): the first `limit` of them.
    public func followers(of first: String, _ second: String, in language: WordLanguage, limit: Int = .max) -> [Guess] {
        guard let section = section(language), section.tripleCount > 0, limit > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            guard let a = number(of: first, in: section, raw), let b = number(of: second, in: section, raw) else { return [] }
            let wanted = UInt64(a) << 32 | UInt64(b)
            var low = 0, high = section.tripleCount - 1
            while low <= high {
                let middle = (low + high) / 2
                let packed = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: section.tripleKeys + middle * 8, as: UInt64.self))
                if packed == wanted {
                    let start = read32(raw, section.tripleStart + middle * 4), end = read32(raw, section.tripleStart + middle * 4 + 4)
                    return followers(start, start + min(end - start, limit), at: section.tripleEntries, in: section, raw)
                }
                if packed < wanted { low = middle + 1 } else { high = middle - 1 }
            }
            return []
        }
    }

    /// The commonest words of the language, best first.
    public func fallback(in language: WordLanguage) -> [Guess] {
        guard let section = section(language) else { return [] }
        return data.withUnsafeBytes { raw in
            followers(0, section.fallbackCount, at: section.fallback, in: section, raw)
        }
    }

    /// What the file knows of a lowercased word: nil if nothing.
    public struct Known: Equatable, Sendable {
        public var predictable: Bool
        public var capitalized: Bool
        public var probability: Float
        /// Beta 20: known only through the followers past the bar's lists (`NextWordSection.Word.pastBar`).
        public var pastBar = false
    }

    public func known(_ key: String, in language: WordLanguage) -> Known? {
        guard let section = section(language) else { return nil }
        return data.withUnsafeBytes { raw in
            guard let number = number(of: key, in: section, raw) else { return nil }
            let flags = raw[section.flags + number]
            return Known(predictable: flags & 1 != 0, capitalized: flags & 2 != 0,
                         probability: Float(exp2(-Double(raw[section.frequency + number]) / 8)), pastBar: flags & 4 != 0)
        }
    }

    /// Beta 20: what the bar may know of a word: as `known`, but not a word only the followers past the
    /// bar's lists mention. The bigger file then reads to the bar as the file before it did ("cobra" or
    /// "uno" known in English too would lose the bar its lean to Spanish after them).
    public func knownToBar(_ key: String, in language: WordLanguage) -> Known? {
        guard let word = known(key, in: language), !word.pastBar else { return nil }
        return word
    }
}

/// Picks the bar's next-word guesses: the starter file's pairs, with the learned pairs on top.
public enum NextWordGuesser {
    /// How sure the language guess makes us: the other language keeps a little say (the two get
    /// mixed).
    static let languageShare: Float = 0.85
    /// Two-word contexts count this much against the one-word context when both are known.
    static let tripleShare: Float = 0.85
    /// The commonest words come in only this weakly, when the word before is unknown.
    static let fallbackShare: Float = 0.2
    /// The learned pairs take over as a word is used more: after `previous` was typed n times they
    /// count n / (n + this) of the guess.
    static let learnedPull: Float = 4
    /// Beta 20: the starter file keeps up to 400 words after each word (and 100 after each pair) for
    /// swipes; the bar reads only the commonest, as many as the file kept before (its guesses unchanged).
    public static let barPairs = 6
    public static let barTriples = 4

    /// Up to `count` guesses, best first, as the bar should show them (before any capital for a sentence
    /// start). `language` is which language the last few words lean to (nil: both alike).
    public static func guesses(for context: NextWordContext, language: WordLanguage?, table: NextWordTable?,
                               learned: LearnedWords?, day: Int, count: Int = 3) -> [String] {
        var scores: [String: Float] = [:]
        var displays: [String: String] = [:]

        // The starter file, both languages, weighted by which one is being written.
        if let table, let previous = context.previous {
            var weights: [(WordLanguage, Float)] = []
            for candidate in WordLanguage.allCases {
                var weight: Float = language == nil ? 0.5 : (candidate == language ? languageShare : 1 - languageShare)
                if previous != NextWordContext.sentenceStart, table.knownToBar(previous, in: candidate) == nil { weight *= 0.1 }
                // The word before that says something too ("voy a": "a" is both, "voy" only Spanish).
                if let first = context.beforePrevious, first != NextWordContext.sentenceStart,
                   table.knownToBar(first, in: candidate) == nil { weight *= 0.3 }
                weights.append((candidate, weight))
            }
            let total = weights.reduce(0) { $0 + $1.1 }
            let knownSomewhere = previous == NextWordContext.sentenceStart
                || WordLanguage.allCases.contains { table.knownToBar(previous, in: $0) != nil }
            for (candidate, weight) in weights where total > 0 {
                let share = weight / total
                for guess in starter(context, previous: previous, in: candidate, table: table,
                                     knownSomewhere: knownSomewhere) {
                    scores[guess.key, default: 0] += share * guess.probability
                    if displays[guess.key] == nil { displays[guess.key] = guess.display }
                }
            }
        }

        // The learned pairs.
        if let learned, let previous = context.previous {
            let mine = learned.followers(of: previous, day: day)
            if mine.total > 0 {
                let pull = mine.total / (mine.total + learnedPull)
                for key in scores.keys { scores[key]! *= 1 - pull }
                for (key, score) in mine.followers {
                    scores[key, default: 0] += pull * score / mine.total
                    if let display = learned.display(of: key) { displays[key] = display }
                }
            }
        }

        if let learned { for key in learned.forgotten { scores[key] = nil } }
        if let previous = context.previous { scores[previous] = nil }   // never "the the"
        let best = scores.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(count)
        return best.map { displays[$0.key] ?? $0.key }
    }

    /// Which language the last few words lean to, by which language's starter file has each word (quick:
    /// no spelling dictionary is asked). Nil when they lean neither way.
    public static func language(of text: String?, table: NextWordTable?, lookBack: Int = 6) -> WordLanguage? {
        guard let text, let table else { return nil }
        let words = NextWordText.tokens(in: text.suffix(200)).compactMap { token -> String? in
            if case .word(let word) = token, word.count >= 2 { return word.lowercased() }
            return nil
        }.suffix(lookBack)
        var english = 0, spanish = 0
        for word in words {
            let isEnglish = table.knownToBar(word, in: .english) != nil, isSpanish = table.knownToBar(word, in: .spanish) != nil
            if isEnglish && !isSpanish { english += 1 } else if isSpanish && !isEnglish { spanish += 1 }
        }
        if english == spanish { return nil }
        return english > spanish ? .english : .spanish
    }

    /// One language's guesses from the starter file: two-word context blended with one-word, or the
    /// commonest words when the word before is known here without pairs, or known in neither language
    /// (a word only the other language knows says nothing about this one: "with Tom" gets no "la").
    static func starter(_ context: NextWordContext, previous: String, in language: WordLanguage,
                        table: NextWordTable, knownSomewhere: Bool) -> [NextWordTable.Guess] {
        var key = previous
        if context.previousHasCapital, previous != NextWordContext.sentenceStart {
            // A capital mid-sentence: the word itself if the file knows it as a word ("I", "Dios", a
            // word typed with a capital for emphasis), else a name.
            if table.knownToBar(previous, in: language)?.predictable != true { key = NextWordContext.name }
        }
        let pairs = table.followers(of: key, in: language, limit: barPairs)
        var triples: [NextWordTable.Guess] = []
        if let first = context.beforePrevious, key == previous {
            triples = table.followers(of: first, previous, in: language, limit: barTriples)
        }
        if triples.isEmpty {
            if pairs.isEmpty {
                let knownHere = previous == NextWordContext.sentenceStart || table.knownToBar(previous, in: language) != nil
                guard knownHere || !knownSomewhere else { return [] }
                return table.fallback(in: language).map {
                    NextWordTable.Guess(key: $0.key, display: $0.display, probability: $0.probability * fallbackShare)
                }
            }
            return pairs
        }
        var blended: [String: NextWordTable.Guess] = [:]
        for guess in pairs {
            blended[guess.key] = NextWordTable.Guess(key: guess.key, display: guess.display,
                                                      probability: (1 - tripleShare) * guess.probability)
        }
        for guess in triples {
            var entry = blended[guess.key] ?? NextWordTable.Guess(key: guess.key, display: guess.display, probability: 0)
            entry.probability += tripleShare * guess.probability
            blended[guess.key] = entry
        }
        return Array(blended.values)
    }
}
