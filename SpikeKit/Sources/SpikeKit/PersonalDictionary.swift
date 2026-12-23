import Foundation

// The personal dictionary (build 13):
// - typing AND dictation: typing never corrects its words away and offers them; dictation is told about
//   the ones marked for it;
// - bulk: a pasted list or a .txt/.csv file, in the app;
// - one at a time: in the app, and from the keyboard (the word before the cursor);
// - starter lists to begin with, without the entries marked "?".
// Kept in the App Group, outside `Library` (the folder with the logs). Logs hold counts only.

/// One word or short phrase.
public struct DictionaryEntry: Codable, Equatable, Sendable {
    public var text: String
    /// Dictation is told about it (ElevenLabs takes 100 at most, so not every word can be).
    public var forDictation: Bool
    public var added: Date

    public init(text: String, forDictation: Bool, added: Date) {
        self.text = text
        self.forDictation = forDictation
        self.added = added
    }
}

public struct PersonalDictionary: Equatable, Sendable {
    public private(set) var entries: [DictionaryEntry]
    /// Every entry's key, for quick duplicate checks (a bulk add of thousands stays fast).
    private var keys: Set<String> = []

    /// Most entries kept. Far above the starter lists (~690). Typing checks them at each keystroke through
    /// `OwnWords`, which rules most out by their letters before any is scored (measured at this size).
    public static let maxEntries = 5_000
    /// Longest entry: ElevenLabs' limit for one term.
    public static let maxCharacters = 50
    /// ElevenLabs' live dictation: at most 100 terms, 1,000 characters in all (its docs, 2026-12).
    public static let dictationLimit = 100
    public static let dictationCharacterLimit = 1_000

    public init(entries: [DictionaryEntry] = []) {
        self.entries = []
        for entry in entries {
            _ = insert(entry.text, forDictation: entry.forDictation, at: entry.added)
        }
    }

    public enum AddOutcome: Equatable, Sendable {
        case added
        case duplicate
        /// Empty, too long, or without a letter.
        case invalid
        case full
    }

    /// What a bulk add did, for the app's message and the log (counts only).
    public struct BulkOutcome: Equatable, Sendable {
        public var added = 0
        public var duplicates = 0
        public var invalid = 0
        public var full = 0
        /// Added, but not marked for dictation: over ElevenLabs' limit.
        public var overDictationLimit = 0

        public init() {}
    }

    // MARK: - Cleaning and comparing

    /// An entry as stored: Unicode-composed (an accent typed two ways is one word), spaces trimmed and
    /// collapsed, surrounding double quotes dropped. Nil when it's empty, too long, has no letter, or has
    /// a control character.
    public static func clean(_ raw: String) -> String? {
        let quotes = CharacterSet(charactersIn: "\"“”«»")
        let text = raw.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: quotes)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, text.count <= maxCharacters, text.contains(where: \.isLetter),
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return text
    }

    /// Two entries are the same word when they match ignoring capitals, never ignoring accents:
    /// "sabes" and "sabés" are different words.
    static func key(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }

    private func index(of raw: String) -> Int? {
        let wanted = Self.key(Self.clean(raw) ?? raw)
        guard keys.contains(wanted) else { return nil }
        return entries.firstIndex { Self.key($0.text) == wanted }
    }

    public func contains(_ raw: String) -> Bool {
        guard let text = Self.clean(raw) else { return false }
        return keys.contains(Self.key(text))
    }

    // MARK: - Changing it

    @discardableResult
    public mutating func add(_ raw: String, forDictation: Bool = false, at date: Date = Date()) -> AddOutcome {
        insert(raw, forDictation: forDictation, at: date).outcome
    }

    /// Adds one entry; `flagged` says whether it was marked for dictation.
    private mutating func insert(_ raw: String, forDictation: Bool, at date: Date) -> (outcome: AddOutcome, flagged: Bool) {
        guard let text = Self.clean(raw) else { return (.invalid, false) }
        let key = Self.key(text)
        guard !keys.contains(key) else { return (.duplicate, false) }
        guard entries.count < Self.maxEntries else { return (.full, false) }
        let flagged = forDictation && canMarkForDictation(text)
        entries.append(DictionaryEntry(text: text, forDictation: flagged, added: date))
        keys.insert(key)
        return (.added, flagged)
    }

    /// Adds many at once (a pasted list, a file, the starter lists). Duplicates, also within the list, are
    /// skipped.
    public mutating func addMany(_ items: [String], forDictation: Bool = false, at date: Date = Date()) -> BulkOutcome {
        var outcome = BulkOutcome()
        for item in items {
            let (result, flagged) = insert(item, forDictation: forDictation, at: date)
            switch result {
            case .added:
                outcome.added += 1
                if forDictation, !flagged { outcome.overDictationLimit += 1 }
            case .duplicate: outcome.duplicates += 1
            case .invalid: outcome.invalid += 1
            case .full: outcome.full += 1
            }
        }
        return outcome
    }

    @discardableResult
    public mutating func remove(_ raw: String) -> Bool {
        guard let index = index(of: raw) else { return false }
        keys.remove(Self.key(entries[index].text))
        entries.remove(at: index)
        return true
    }

    /// Changes an entry's text, keeping its dictation mark (when the new text still fits) and its date.
    @discardableResult
    public mutating func replace(_ old: String, with raw: String) -> AddOutcome {
        guard let index = index(of: old) else { return .invalid }
        guard let text = Self.clean(raw) else { return .invalid }
        if let other = self.index(of: text), other != index { return .duplicate }
        let flagged = entries[index].forDictation
        keys.remove(Self.key(entries[index].text))
        entries[index].text = text
        keys.insert(Self.key(text))
        if flagged, dictationCharacters > Self.dictationCharacterLimit { entries[index].forDictation = false }
        return .added
    }

    /// Marks an entry for dictation or not. False when it can't be marked: ElevenLabs' limit is reached.
    @discardableResult
    public mutating func setForDictation(_ raw: String, _ on: Bool) -> Bool {
        guard let index = index(of: raw) else { return false }
        if on, !entries[index].forDictation {
            guard canMarkForDictation(entries[index].text) else { return false }
        }
        entries[index].forDictation = on
        return true
    }

    // MARK: - What typing and dictation get

    /// The entries dictation is told about, in the order they were added.
    public var dictationWords: [String] { entries.filter(\.forDictation).map(\.text) }
    public var dictationCount: Int { entries.lazy.filter(\.forDictation).count }
    public var dictationCharacters: Int { entries.lazy.filter(\.forDictation).map(\.text.count).reduce(0, +) }

    public func canMarkForDictation(_ text: String) -> Bool {
        dictationCount < Self.dictationLimit && dictationCharacters + text.count <= Self.dictationCharacterLimit
    }

    /// Single words as they were written, offered while typing (a phrase can't be typed as one
    /// word).
    public var typingWords: [String] { entries.map(\.text).filter { !$0.contains(" ") } }

    /// Every word in it, lowercased (a phrase's words one by one), never corrected while typing.
    public var protectedWords: Set<String> {
        var words: Set<String> = []
        for entry in entries {
            for word in entry.text.split(separator: " ") { words.insert(Self.key(String(word))) }
        }
        return words
    }

    /// The last word before the cursor, for the keyboard's "add it" button: spaces and punctuation after
    /// it are skipped ("cipote, " → "cipote"). Nil when there's none.
    public static func lastWord(in textBefore: String?) -> String? {
        lastToken(in: textBefore)?.word
    }

    /// The word and the text before it.
    private static func lastToken(in textBefore: String?) -> (word: String, before: Substring)? {
        guard let textBefore else { return nil }
        // Spaces and punctuation are skipped, not numbers: after "a las 10 " there's no word to add.
        let isPart = { (character: Character) in Letters.isWordCharacter(character) || character.isNumber }
        guard let end = textBefore.lastIndex(where: isPart) else { return nil }
        let upToWord = textBefore[...end]
        let start = upToWord.lastIndex(where: { !isPart($0) }).map { textBefore.index(after: $0) } ?? textBefore.startIndex
        let token = String(textBefore[start...end])
        guard token.contains(where: \.isLetter), !token.contains(where: \.isNumber) else { return nil }
        return (token, textBefore[..<start])
    }

    /// What the keyboard's "add it" button would add: the last word before the cursor, except
    /// - with the cursor inside a word ("cipo|te"): nothing, never a fragment;
    /// - a word capitalised only because it starts the sentence ("Cipote va…"): in lowercase. A capital
    ///   kept in the dictionary would come back in mid-sentence; a name can be fixed in Mic Test.
    public static func wordToAdd(before textBefore: String?, after textAfter: String? = nil) -> String? {
        guard let token = lastToken(in: textBefore) else { return nil }
        let isPart = { (character: Character) in Letters.isWordCharacter(character) || character.isNumber }
        if let last = textBefore?.last, isPart(last), let next = textAfter?.first, isPart(next) { return nil }
        // Quote marks around the word aren't part of it ("dijo 'cipote'"); "pa'" keeps its own.
        var word = token.word
        let marks: Set<Character> = ["'", "’", "‘"]
        let openedBefore = token.before.last.map { marks.contains($0) || $0 == "\"" || $0 == "“" } == true
        if let first = word.first, marks.contains(first) {
            word.removeFirst()
            if let last = word.last, marks.contains(last) { word.removeLast() }
        } else if openedBefore, let last = word.last, marks.contains(last) {
            word.removeLast()
        }
        guard word.contains(where: \.isLetter) else { return nil }
        if let first = word.first, first.isUppercase, !word.dropFirst().contains(where: \.isUppercase),
           AutoCapitalization.shouldCapitalize(before: String(token.before), mode: .sentences) {
            return word.lowercased()
        }
        return word
    }

    // MARK: - Lists

    /// Whether `text(fromFile:)` had to guess: the file is neither UTF-16 with its mark nor UTF-8, so it
    /// was read as Windows text. An old Mac file read that way has wrong accents ("púchica" → "pœchica").
    public static func isGuessedText(_ data: Data) -> Bool {
        !(data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])) && String(data: data, encoding: .utf8) == nil
    }

    /// A picked file's text: UTF-16 with its byte-order mark (Excel's "Unicode Text"), else UTF-8, else
    /// Windows text (Excel's plain CSV). The mark itself is dropped. Nil when it's none of those.
    public static func text(fromFile data: Data) -> String? {
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard var text = utf16 ? String(data: data, encoding: .utf16)
                : String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    /// The entries in a pasted list or a file's text. One per line; commas, semicolons and tabs also
    /// separate (CSV). Skipped: empty lines, comment lines ("#", "## ", "> " as in the word lists), and
    /// entries ending in " ?" (marked unsure).
    public static func parseList(_ text: String) -> [String] {
        var items: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(">") { continue }
            for piece in trimmed.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\t" }) {
                let item = piece.trimmingCharacters(in: .whitespaces)
                if item.isEmpty || item.hasSuffix(" ?") { continue }
                items.append(item)
            }
        }
        return items
    }
}

/// The dictionary as typing uses it, worked out once per change (off the main thread in the keyboard), so
/// nothing about a word is worked out again at each keystroke.
public struct OwnWords: Equatable, Sendable {
    public struct Word: Equatable, Sendable {
        /// As it was written.
        public let text: String
        let lower: String
        /// Without capitals or accents, for matching what was typed.
        let folded: String
        let count: Int
        /// Which letters it has, one bit each (`OwnWords.letterBits`).
        let letters: UInt32
        let hasHyphen: Bool
        /// A capital first and no other: a name, a book of the Bible, or a word saved with its
        /// sentence-start capital.
        let onlyFirstCapital: Bool
    }

    /// The single words (a phrase can't be typed as one word).
    public let words: [Word]
    /// Every word in the dictionary, lowercased (a phrase's words one by one): never corrected.
    public let protected: Set<String>
    /// The single words, lowercased: the ones the bar counts as personal (a phrase's "te" is an everyday
    /// word).
    public let single: Set<String>

    public static let none = OwnWords(PersonalDictionary())

    public init(_ dictionary: PersonalDictionary) {
        protected = dictionary.protectedWords
        words = dictionary.typingWords.map { text in
            let folded = Autocorrector.fold(text)
            return Word(text: text, lower: text.lowercased(), folded: folded, count: text.count,
                        letters: Self.letterBits(folded), hasHyphen: text.contains("-"),
                        onlyFirstCapital: text.first?.isUppercase == true && !text.dropFirst().contains(where: \.isUppercase))
        }
        single = Set(words.map(\.lower))
    }

    /// One bit for each letter a–z a folded word has, and one more for anything else. Two words within
    /// two slips of each other differ in at most two bits each way, so most of a long list is ruled out
    /// with two ANDs before any tap is scored.
    static func letterBits(_ folded: String) -> UInt32 {
        var bits: UInt32 = 0
        for scalar in folded.unicodeScalars {
            let value = scalar.value
            bits |= (97...122).contains(value) ? 1 << (value - 97) : 1 << 26
        }
        return bits
    }
}

/// The dictionary as read from its file, with what typing needs already worked out from it. The keyboard
/// makes one off the main thread at each change, so opening it never waits on a long list.
public struct LoadedDictionary: Sendable {
    public let dictionary: PersonalDictionary
    public let own: OwnWords

    public init(_ dictionary: PersonalDictionary) {
        self.dictionary = dictionary
        own = OwnWords(dictionary)
    }
}

/// The dictionary's file, shared by Mic Test and the keyboard: `<App Group>/Dictionary/words.json`.
/// Both may change it, so each change re-reads the file under a file coordinator and writes it whole,
/// atomically. A file that can't be read counts as empty, and is set aside (never overwritten) before the
/// next change, so a list can't be lost to one bad write.
public final class DictionaryStore {
    public let url: URL
    /// Files above this are not read (5,000 entries take well under 1 MB).
    static let maxBytes = 4 * 1_048_576

    public init(folder: URL) {
        url = folder.appendingPathComponent("words.json")
    }

    /// The store in the App Group, or nil without access to it (a keyboard without Full Access).
    public static func shared() -> DictionaryStore? {
        MicTestFolders.container().map { DictionaryStore(folder: $0.appendingPathComponent("Dictionary", isDirectory: true)) }
    }

    private struct File: Codable {
        var version = 1
        var entries: [DictionaryEntry]
    }

    /// The dictionary now (empty when there's no file or it can't be read).
    public func load() -> PersonalDictionary {
        var result = PersonalDictionary()
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { url in
            result = read(at: url) ?? PersonalDictionary()
        }
        return result
    }

    /// Whether there is a file that can't be read (it counts as empty, and the next change sets it aside).
    public func isUnreadable() -> Bool {
        var unreadable = false
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { url in
            unreadable = FileManager.default.fileExists(atPath: url.path) && read(at: url) == nil
        }
        return unreadable
    }

    /// How many unreadable files were set aside (`words.unreadable-<time>.json`, beside the file). They are
    /// kept: a list in one of them isn't lost, only out of use.
    public func setAsideCount() -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        return names.filter { $0.hasPrefix(Self.setAsidePrefix) }.count
    }

    static let setAsidePrefix = "words.unreadable-"

    /// When the file last changed, to notice a change made by the other side (Mic Test or the keyboard).
    public func modificationDate() -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Reads the file fresh, applies `change`, and writes it, all under one coordinated write.
    @discardableResult
    public func update<T>(_ change: (inout PersonalDictionary) -> T) throws -> T {
        var result: T?
        var thrown: Error?
        var failure: NSError?
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &failure) { url in
            do {
                var dictionary: PersonalDictionary
                if FileManager.default.fileExists(atPath: url.path) {
                    if let read = read(at: url) {
                        dictionary = read
                    } else {
                        try setAside(url)
                        dictionary = PersonalDictionary()
                    }
                } else {
                    dictionary = PersonalDictionary()
                }
                result = change(&dictionary)
                let data = try JSONEncoder.dictionary.encode(File(entries: dictionary.entries))
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                thrown = error
            }
        }
        if let failure { throw failure }
        if let thrown { throw thrown }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    private func read(at url: URL) -> PersonalDictionary? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize,
              size <= Self.maxBytes,
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder.dictionary.decode(File.self, from: data) else { return nil }
        return PersonalDictionary(entries: file.entries)
    }

    private func setAside(_ url: URL) throws {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingLastPathComponent().appendingPathComponent("\(Self.setAsidePrefix)\(stamp).json")
        try FileManager.default.moveItem(at: url, to: aside)
    }
}

private extension JSONEncoder {
    static var dictionary: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var dictionary: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
