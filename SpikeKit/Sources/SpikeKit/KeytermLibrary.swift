import Foundation

/// ElevenLabs' keyterm library (build 27): the Salvadoran and Bible word lists (`WordLists/salvadoreno.txt` and
/// `biblia.txt`), sent once per dictation as `keyterm_library` in the first audio message. Scribe v3 Live only.
/// They help ElevenLabs spell what is said ("Dejame" came back as said, not "Déjame"); nothing is rewritten.
/// The ★ words still go as `keyterms` in the address, as before.
///
/// ElevenLabs' limits (its keyterm-prompting guide, read 2026-12-10): up to 10,000 terms, 50 characters each, 2
/// MB in all, none empty. Past any of them it answers `input_error` and closes the connection (seen on the Mac
/// with one 60-character term: 0.17 s after the first audio), and that dictation is lost. So they're kept here,
/// before anything is sent.
public struct KeytermLibrary: Equatable, Sendable {
    public static let termLimit = 10_000
    public static let characterLimit = 50
    public static let byteLimit = 2_000_000
    /// Single words this short or shorter are left out ("va", "vos", "nel" could pull English toward
    /// Spanish).
    public static let shortWord = 3

    public let terms: [String]
    /// What was left out, counted (for the log; never the words).
    public let leftOutShort: Int
    public let leftOutListed: Int
    public let leftOutTooLong: Int
    public let leftOutOverLimit: Int
    public let duplicates: Int

    public static let empty = KeytermLibrary(terms: [], leftOutShort: 0, leftOutListed: 0, leftOutTooLong: 0,
                                             leftOutOverLimit: 0, duplicates: 0)

    /// - Parameter lists: the word lists' text, in order (entries marked "?" are left out by the parser).
    /// - Parameter skip: `keyterm-skip.txt`'s text: entries to leave out, matched without regard to capitals.
    public static func build(lists: [String], skip: String) -> KeytermLibrary {
        let skipped = Set(PersonalDictionary.parseList(skip).map(key))
        var terms: [String] = []
        var seen = Set<String>()
        var short = 0, listed = 0, tooLong = 0, overLimit = 0, duplicates = 0
        // The JSON array's brackets; each term adds its quotes, its comma and its UTF-8.
        var bytes = 2
        for raw in lists.flatMap(PersonalDictionary.parseList) {
            let term = raw.precomposedStringWithCanonicalMapping
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !term.isEmpty else { continue }
            let termKey = key(term)
            if seen.contains(termKey) { duplicates += 1; continue }
            seen.insert(termKey)
            if !term.contains(" "), term.count <= shortWord { short += 1; continue }
            if skipped.contains(termKey) { listed += 1; continue }
            // Counted in Unicode scalars: never more than its characters, so never over its limit.
            if term.unicodeScalars.count > characterLimit { tooLong += 1; continue }
            // Every printable character of these lists goes into JSON as itself; a quote or a backslash
            // would take two bytes, so count those twice.
            let escaped: Int = term.unicodeScalars.filter { $0 == "\"" || $0 == "\\" }.count
            let size: Int = term.utf8.count + escaped + 3
            if terms.count >= termLimit || bytes + size > byteLimit { overLimit += 1; continue }
            terms.append(term)
            bytes += size
        }
        return KeytermLibrary(terms: terms, leftOutShort: short, leftOutListed: listed, leftOutTooLong: tooLong,
                              leftOutOverLimit: overLimit, duplicates: duplicates)
    }

    /// Capitals don't matter; accents do ("Jesus" is not "Jesús").
    static func key(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// The same list gives the same value in every process and on every build (unlike `hashValue`): a
    /// refused library is remembered by it, and a changed list is tried again.
    public var fingerprint: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in terms.joined(separator: "\n").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return "\(terms.count)-" + String(hash, radix: 16)
    }

    /// For the log: counts only.
    public var summary: String {
        var parts = ["\(terms.count) words"]
        let out = leftOutShort + leftOutListed + leftOutTooLong + leftOutOverLimit
        if out > 0 {
            var why: [String] = []
            if leftOutShort > 0 { why.append("\(leftOutShort) short") }
            if leftOutListed > 0 { why.append("\(leftOutListed) on the skip list") }
            if leftOutTooLong > 0 { why.append("\(leftOutTooLong) over \(Self.characterLimit) characters") }
            if leftOutOverLimit > 0 { why.append("\(leftOutOverLimit) past ElevenLabs' limits") }
            parts.append("\(out) left out (" + why.joined(separator: ", ") + ")")
        }
        return parts.joined(separator: ", ")
    }
}

/// Whether the keyterm library goes with the next ElevenLabs dictation (build 27). Like the ★ words
/// (`KeytermPolicy`), it only helps ElevenLabs spell, so a dictation never depends on it:
/// - ElevenLabs refuses it → off for this list in this build, across keyboard processes (kept in
///   `defaults`). A new build, or a changed list, tries it again.
/// - No answer while it went (see `CloudDictationEngine.onLibrary`) → the next dictation goes without;
///   twice in a row and it's off for this process (memory only).
public final class KeytermLibraryGate {
    public static let refusedKey = "keytermLibraryRefused"
    public let library: KeytermLibrary
    private let defaults: UserDefaults
    /// This list in this build: what a refusal is kept as.
    private let mark: String
    private var memory = KeytermPolicy()

    public init(library: KeytermLibrary, build: String, defaults: UserDefaults) {
        self.library = library
        self.defaults = defaults
        mark = library.fingerprint + "@" + build
    }

    /// Refused in an earlier dictation of this build, in this process or another.
    public var isRefused: Bool { defaults.string(forKey: Self.refusedKey) == mark || memory.refused }

    /// This dictation's library (empty when it goes without) and a few words for the log, counts only.
    /// Ask once per ElevenLabs dictation: it uses up a skipped turn.
    public func takeTurn() -> (terms: [String], note: String) {
        if library.terms.isEmpty { return ([], "none in this build") }
        if isRefused { return ([], "off (ElevenLabs refused this list)") }
        if memory.isOff { return ([], "off (no answer \(memory.noAnswers) times with it)") }
        return memory.takeTurn() ? (library.terms, library.summary) : ([], "skipped once (no answer with it last time)")
    }

    /// What a dictation that carried it came to.
    public func note(_ outcome: KeytermPolicy.Outcome) {
        if outcome == .refused { defaults.set(mark, forKey: Self.refusedKey) }
        memory.note(outcome)
    }

    /// For the log after an outcome: a few words, never a word from the lists.
    public var summary: String {
        if library.terms.isEmpty { return "none in this build" }
        if isRefused { return "off (ElevenLabs refused this list)" }
        if memory.isOff { return "off (no answer \(memory.noAnswers) times with it)" }
        return memory.skipNext ? "the next dictation goes without" : "on"
    }
}
