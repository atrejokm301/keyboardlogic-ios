import Foundation

// Swipe typing (build 14): the words a swipe can mean, stored for fast matching.
//
// A swipe is matched against the path each word traces over the keys (SHARK2, Kristensson and Zhai 2004).
// This file holds the words and their paths; `SwipeDecoder` does the matching. Nothing here comes from
// typing: the word list is fixed data shipped with the keyboard, plus the words of the personal
// dictionary.

/// A point on the letter keys, counted in keys: 1 across is from one key to the next, `SwipeKeys.rowPitch`
/// down is from one row to the next, and Q's centre is (0, 0). A word traces the same path at any
/// keyboard width.
public struct KeyPoint: Equatable, Sendable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

/// Where each letter's key is, in key units.
public struct SwipeKeys: Equatable, Sendable {
    public let letters: [Character]
    public let centres: [KeyPoint]
    private let codes: [Character: UInt8]

    public init(letters: [Character], centres: [KeyPoint]) {
        precondition(letters.count == centres.count && letters.count <= 64, "one centre per key, at most 64 keys")
        self.letters = letters
        self.centres = centres
        var codes: [Character: UInt8] = [:]
        for (index, letter) in letters.enumerated() { codes[letter] = UInt8(index) }
        self.codes = codes
    }

    /// What one row down counts as, in keys across. Fingers are surer of the row than of the key within it
    /// (in the public recordings a swipe's start is off by 0.16 of a row but 0.28 of a key, typically), so
    /// a row counts for more.
    public static let rowPitch: Float = 1.75

    /// Apple's letters page: ten keys, nine centred under them, seven centred under those.
    public static let qwerty: SwipeKeys = {
        var letters: [Character] = [], centres: [KeyPoint] = []
        let rows: [(String, Float)] = [("qwertyuiop", 0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
        for (row, (text, start)) in rows.enumerated() {
            for (index, letter) in text.enumerated() {
                letters.append(letter)
                centres.append(KeyPoint(x: start + Float(index), y: Float(row) * rowPitch))
            }
        }
        return SwipeKeys(letters: letters, centres: centres)
    }()

    /// The key a character is typed with: its own key if it has one (ñ on a Spanish layout), else the key
    /// of the letter without its accent or capital ("á" → a, "Ñ" → n). Nil for anything with no key.
    public func code(for character: Character) -> UInt8? {
        if let code = codes[character] { return code }
        if let lowered = String(character).lowercased().first, let code = codes[lowered] { return code }
        return codes[Letters.base(character)]
    }

    /// The keys a finger passes to swipe a word: one per letter, a doubled letter once ("ll" is one stop),
    /// apostrophes and hyphens skipped. Nil if a character has no key, or the whole word is on one key
    /// (that is a tap, not a swipe).
    public func path(for word: String) -> [UInt8]? {
        var path: [UInt8] = []
        for character in word {
            if Letters.isApostrophe(character) || character == "-" { continue }
            guard let code = code(for: character) else { return nil }
            if path.last != code { path.append(code) }
        }
        return path.count >= 2 && path.count <= 255 ? path : nil
    }

    /// How long a path over these keys is, in keys.
    func length(of path: [UInt8]) -> Float {
        var total: Float = 0
        for index in 1..<max(path.count, 1) {
            let a = centres[Int(path[index - 1])], b = centres[Int(path[index])]
            total += ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
        }
        return total
    }
}

/// Which list a word came from.
public struct SwipeLanguages: OptionSet, Equatable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let english = SwipeLanguages(rawValue: 1)
    public static let spanish = SwipeLanguages(rawValue: 2)
    /// A personal word (from the dictionary).
    public static let own = SwipeLanguages(rawValue: 4)
    /// A word the lists mark as possibly offensive (and that isn't plainly ordinary). It can be swiped,
    /// when the path clearly says it, but it is never put in the bar as "what else this could be".
    public static let flagged = SwipeLanguages(rawValue: 8)
}

/// One word a swipe can type.
public struct SwipeWord: Equatable, Sendable {
    public var text: String
    /// How common the word is, 0–255 on the Android word lists' scale: each step up is 1.15 times as common.
    public var frequency: UInt8
    public var languages: SwipeLanguages

    public init(_ text: String, frequency: UInt8, languages: SwipeLanguages) {
        self.text = text
        self.frequency = frequency
        self.languages = languages
    }
}

/// The words, grouped by the path they trace: "esta", "está" and "ésta" pass the same keys, and so do
/// "pero" and "perro", so each group is matched once and its words are told apart by how common they are.
/// Groups are filed by first and last key, since a swipe starts and ends near those.
///
/// It is one block of bytes: built on the Mac when the app is built and mapped from its file in the
/// keyboard (so it isn't counted as the keyboard's own memory), or built in memory for the personal
/// words.
public final class SwipeLexicon: @unchecked Sendable {
    static let magic: UInt32 = 0x4C50_5753   // "SWPL"
    static let version: UInt32 = 1

    public let keys: SwipeKeys
    public let groupCount: Int
    public let wordCount: Int
    let data: Data
    let keyCount: Int
    // Byte offsets of each part.
    let bucketStart: Int, groupKeyOffset: Int, groupFirstWord: Int, groupLength: Int, groupMaxFrequency: Int
    let wordTextOffset: Int, wordFrequency: Int, wordFlags: Int, keyBlob: Int, textBlob: Int
    let keyBytes: Int, textBytes: Int

    /// The words as one block. Words that can't be swiped (a character with no key, or all on one key) are
    /// left out; a word given twice is kept once, with its lists combined and the higher frequency.
    public static func serialize(_ words: [SwipeWord], keys: SwipeKeys = .qwerty) -> Data {
        struct Group {
            var path: [UInt8]
            var words: [SwipeWord]
        }
        var byPath: [[UInt8]: Int] = [:]
        var groups: [Group] = []
        var seen: [String: (group: Int, index: Int)] = [:]
        for word in words where !word.text.isEmpty && word.text.utf8.count <= 255 {
            guard let path = keys.path(for: word.text) else { continue }
            if let at = seen[word.text] {
                var merged = groups[at.group].words[at.index]
                merged.frequency = max(merged.frequency, word.frequency)
                merged.languages.formUnion(word.languages)
                groups[at.group].words[at.index] = merged
                continue
            }
            let index: Int
            if let known = byPath[path] {
                index = known
            } else {
                index = groups.count
                byPath[path] = index
                groups.append(Group(path: path, words: []))
            }
            seen[word.text] = (index, groups[index].words.count)
            groups[index].words.append(word)
        }
        let k = keys.letters.count
        func bucket(_ group: Group) -> Int { Int(group.path[0]) * k + Int(group.path[group.path.count - 1]) }
        func top(_ group: Group) -> UInt8 { group.words.map(\.frequency).max() ?? 0 }
        // A fixed order, so the same words always give the same bytes.
        groups = groups.map { group in
            var group = group
            group.words.sort { $0.frequency != $1.frequency ? $0.frequency > $1.frequency : $0.text < $1.text }
            return group
        }
        groups.sort {
            let a = bucket($0), b = bucket($1)
            if a != b { return a < b }
            let fa = top($0), fb = top($1)
            if fa != fb { return fa > fb }
            return $0.path.lexicographicallyPrecedes($1.path)
        }

        var bucketStart = [UInt32](repeating: 0, count: k * k + 1)
        var groupKeyOffset: [UInt32] = [], groupFirstWord: [UInt32] = [], groupLength: [Float] = []
        var groupMaxFrequency: [UInt8] = [], wordTextOffset: [UInt32] = [], wordFrequency: [UInt8] = []
        var wordFlags: [UInt8] = [], keyBlob: [UInt8] = [], textBlob: [UInt8] = []
        for (index, group) in groups.enumerated() {
            bucketStart[bucket(group) + 1] = UInt32(index + 1)
            groupKeyOffset.append(UInt32(keyBlob.count))
            groupFirstWord.append(UInt32(wordFrequency.count))
            groupLength.append(keys.length(of: group.path))
            groupMaxFrequency.append(top(group))
            keyBlob.append(contentsOf: group.path)
            for word in group.words {
                wordTextOffset.append(UInt32(textBlob.count))
                wordFrequency.append(word.frequency)
                wordFlags.append(word.languages.rawValue)
                textBlob.append(contentsOf: Array(word.text.utf8))
            }
        }
        groupKeyOffset.append(UInt32(keyBlob.count))
        groupFirstWord.append(UInt32(wordFrequency.count))
        wordTextOffset.append(UInt32(textBlob.count))
        // Empty buckets start where the one before ended.
        for index in 1..<bucketStart.count where bucketStart[index] < bucketStart[index - 1] {
            bucketStart[index] = bucketStart[index - 1]
        }

        var data = Data()
        func put(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put(_ values: [UInt32]) { values.forEach(put) }
        func put(_ bytes: [UInt8]) {
            data.append(contentsOf: bytes)
            while data.count % 4 != 0 { data.append(0) }
        }
        put([magic, version, UInt32(k), UInt32(groups.count), UInt32(wordFrequency.count),
             UInt32(keyBlob.count), UInt32(textBlob.count), 0])
        for (letter, centre) in zip(keys.letters, keys.centres) {
            put(letter.unicodeScalars.first?.value ?? 0)
            put(centre.x.bitPattern)
            put(centre.y.bitPattern)
        }
        put(bucketStart)
        put(groupKeyOffset)
        put(groupFirstWord)
        put(groupLength.map(\.bitPattern))
        put(groupMaxFrequency)
        put(wordTextOffset)
        put(wordFrequency)
        put(wordFlags)
        put(keyBlob)
        put(textBlob)
        return data
    }

    /// Built in memory (the personal words, tests).
    public convenience init(words: [SwipeWord], keys: SwipeKeys = .qwerty) {
        self.init(data: Self.serialize(words, keys: keys))!
    }

    /// From a block made by `serialize`. Nil if it isn't one, or any part of it points outside the block:
    /// after this check, matching reads it without checking again.
    public init?(data: Data) {
        func padded(_ count: Int) -> Int { (count + 3) / 4 * 4 }
        guard data.count >= 32 else { return nil }
        let header: [UInt32] = data.withUnsafeBytes { raw in
            (0..<8).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
        }
        guard header[0] == Self.magic, header[1] == Self.version else { return nil }
        let k = Int(header[2]), g = Int(header[3]), w = Int(header[4])
        let keyBytes = Int(header[5]), textBytes = Int(header[6])
        guard k >= 2, k <= 64, g <= 4_000_000, w <= 4_000_000, keyBytes <= 64_000_000, textBytes <= 64_000_000 else {
            return nil
        }
        var offset = 32
        let keyTable = offset
        offset += k * 12
        let bucketStartAt = offset
        offset += (k * k + 1) * 4
        let groupKeyOffsetAt = offset
        offset += (g + 1) * 4
        let groupFirstWordAt = offset
        offset += (g + 1) * 4
        let groupLengthAt = offset
        offset += g * 4
        let groupMaxFrequencyAt = offset
        offset += padded(g)
        let wordTextOffsetAt = offset
        offset += (w + 1) * 4
        let wordFrequencyAt = offset
        offset += padded(w)
        let wordFlagsAt = offset
        offset += padded(w)
        let keyBlobAt = offset
        offset += padded(keyBytes)
        let textBlobAt = offset
        offset += padded(textBytes)
        guard data.count == offset else { return nil }

        var letters: [Character] = [], centres: [KeyPoint] = []
        var sound = true
        data.withUnsafeBytes { raw in
            func word(_ at: Int) -> UInt32 { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
            for index in 0..<k {
                guard let scalar = Unicode.Scalar(word(keyTable + index * 12)) else {
                    sound = false
                    return
                }
                letters.append(Character(scalar))
                centres.append(KeyPoint(x: Float(bitPattern: word(keyTable + index * 12 + 4)),
                                        y: Float(bitPattern: word(keyTable + index * 12 + 8))))
            }
            /// Each list of offsets rises and ends exactly at the size of what it points into.
            func rises(_ start: Int, count: Int, to limit: Int) -> Bool {
                var last: UInt32 = 0
                for index in 0..<count {
                    let value = word(start + index * 4)
                    if value < last { return false }
                    last = value
                }
                return Int(last) == limit
            }
            sound = rises(bucketStartAt, count: k * k + 1, to: g)
                && rises(groupKeyOffsetAt, count: g + 1, to: keyBytes)
                && rises(groupFirstWordAt, count: g + 1, to: w)
                && rises(wordTextOffsetAt, count: w + 1, to: textBytes)
            guard sound else { return }
            // Every group has two keys or more and at most 255, every key exists, and each group is filed
            // under its own first and last key.
            for bucket in 0..<(k * k) {
                for group in Int(word(bucketStartAt + bucket * 4))..<Int(word(bucketStartAt + bucket * 4 + 4)) {
                    let from = Int(word(groupKeyOffsetAt + group * 4)), to = Int(word(groupKeyOffsetAt + group * 4 + 4))
                    guard to - from >= 2, to - from <= 255,
                          Int(raw[keyBlobAt + from]) == bucket / k, Int(raw[keyBlobAt + to - 1]) == bucket % k else {
                        sound = false
                        return
                    }
                }
            }
            for index in 0..<keyBytes where Int(raw[keyBlobAt + index]) >= k {
                sound = false
                return
            }
            // Each group's "commonest word" is what the decoder stops early on: it has to be true.
            for group in 0..<g {
                let from = Int(word(groupFirstWordAt + group * 4)), to = Int(word(groupFirstWordAt + group * 4 + 4))
                var top: UInt8 = 0
                for index in from..<to { top = max(top, raw[wordFrequencyAt + index]) }
                guard raw[groupMaxFrequencyAt + group] == top else {
                    sound = false
                    return
                }
            }
        }
        guard sound, Set(letters).count == k else { return nil }
        bucketStart = bucketStartAt
        groupKeyOffset = groupKeyOffsetAt
        groupFirstWord = groupFirstWordAt
        groupLength = groupLengthAt
        groupMaxFrequency = groupMaxFrequencyAt
        wordTextOffset = wordTextOffsetAt
        wordFrequency = wordFrequencyAt
        wordFlags = wordFlagsAt
        keyBlob = keyBlobAt
        textBlob = textBlobAt
        self.data = data
        keys = SwipeKeys(letters: letters, centres: centres)
        keyCount = k
        groupCount = g
        wordCount = w
        self.keyBytes = keyBytes
        self.textBytes = textBytes
    }

    /// Every word, in the block's order (tests and measurements only).
    public var allWords: [SwipeWord] {
        data.withUnsafeBytes { raw in
            (0..<wordCount).map { index in
                SwipeWord(text(of: index, in: raw), frequency: raw[wordFrequency + index],
                          languages: SwipeLanguages(rawValue: raw[wordFlags + index]))
            }
        }
    }

    /// Which lists a word is in, whatever its capitals; nil if it isn't here (or can't be swiped: a
    /// one-letter word has no path). Used to tell which language is being written.
    public func languages(of word: String) -> SwipeLanguages? {
        guard let path = keys.path(for: word) else { return nil }
        let lowered = word.lowercased()
        return data.withUnsafeBytes { raw -> SwipeLanguages? in
            func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
            let bucket = Int(path[0]) * keyCount + Int(path[path.count - 1])
            var found: SwipeLanguages?
            for group in word32(bucketStart + bucket * 4)..<word32(bucketStart + bucket * 4 + 4) {
                let from = word32(groupKeyOffset + group * 4), to = word32(groupKeyOffset + group * 4 + 4)
                guard to - from == path.count, (0..<path.count).allSatisfy({ raw[keyBlob + from + $0] == path[$0] }) else {
                    continue
                }
                for index in word32(groupFirstWord + group * 4)..<word32(groupFirstWord + group * 4 + 4)
                where text(of: index, in: raw).lowercased() == lowered {
                    found = (found ?? []).union(SwipeLanguages(rawValue: raw[wordFlags + index]))
                }
                break   // one group per path
            }
            return found
        }
    }

    /// Whether the list has `word` or the same letters with other accents ("telefono": "teléfono"). Beta 50.
    public func hasSpelling(of word: String) -> Bool {
        guard let path = keys.path(for: word) else { return false }
        let letters = word.lowercased().map(Letters.base)
        return data.withUnsafeBytes { raw -> Bool in
            func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
            let bucket = Int(path[0]) * keyCount + Int(path[path.count - 1])
            for group in word32(bucketStart + bucket * 4)..<word32(bucketStart + bucket * 4 + 4) {
                let from = word32(groupKeyOffset + group * 4), to = word32(groupKeyOffset + group * 4 + 4)
                guard to - from == path.count, (0..<path.count).allSatisfy({ raw[keyBlob + from + $0] == path[$0] }) else { continue }
                // One group per path.
                return (word32(groupFirstWord + group * 4)..<word32(groupFirstWord + group * 4 + 4)).contains {
                    text(of: $0, in: raw).lowercased().map(Letters.base) == letters
                }
            }
            return false
        }
    }

    /// How common a word is (0–255, as `SwipeWord.frequency`), whatever its capitals: its commonest entry.
    /// Nil if it isn't here (or can't be swiped), and nil if any of its entries is flagged as possibly
    /// offensive, so the corrector never favours one (autocorrect step 2, 2026-12-14). Read from the mapped
    /// block, like `languages(of:)`: nothing is copied into memory.
    public func frequency(of word: String) -> UInt8? {
        guard let path = keys.path(for: word) else { return nil }
        let lowered = word.lowercased()
        return data.withUnsafeBytes { raw -> UInt8? in
            func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
            let bucket = Int(path[0]) * keyCount + Int(path[path.count - 1])
            var found: UInt8?
            for group in word32(bucketStart + bucket * 4)..<word32(bucketStart + bucket * 4 + 4) {
                let from = word32(groupKeyOffset + group * 4), to = word32(groupKeyOffset + group * 4 + 4)
                guard to - from == path.count, (0..<path.count).allSatisfy({ raw[keyBlob + from + $0] == path[$0] }) else {
                    continue
                }
                for index in word32(groupFirstWord + group * 4)..<word32(groupFirstWord + group * 4 + 4)
                where text(of: index, in: raw).lowercased() == lowered {
                    if SwipeLanguages(rawValue: raw[wordFlags + index]).contains(.flagged) { return nil }
                    found = max(found ?? 0, raw[wordFrequency + index])
                }
                break   // one group per path
            }
            return found
        }
    }

    func text(of word: Int, in raw: UnsafeRawBufferPointer) -> String {
        let from = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: wordTextOffset + word * 4, as: UInt32.self)))
        let to = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: wordTextOffset + word * 4 + 4, as: UInt32.self)))
        return String(decoding: UnsafeRawBufferPointer(rebasing: raw[(textBlob + from)..<(textBlob + to)]), as: UTF8.self)
    }
}
