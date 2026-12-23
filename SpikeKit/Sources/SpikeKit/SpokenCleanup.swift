import Foundation

/// A clean-up for ElevenLabs' text: leave out the "uh" / "eh" sounds, and when part of a sentence is said
/// again (starting over, or saying it all again to finish it), keep only the last time.
///
/// NOT USED BY THE KEYBOARD since build 24: ElevenLabs' text is typed as it comes. Kept here with its tests
/// in case it returns as a setting. Known to drop words that were meant: "Te amo, te amo mucho" → one "te
/// amo"; "Decile que que no, que no vamos" → "Decile que no vamos"; "De cierto, de cierto te digo" → one "de
/// cierto".
///
/// Build 21 also asked ElevenLabs for its own clean-up (`no_verbatim`), which rewrote casual words as formal
/// ones ("gonna" → "going to"); build 23 took that out.
///
/// The aim: only hesitation sounds and words said again right after go; slang and the punctuation stay as
/// ElevenLabs wrote them.
///
/// What counts as said again: the same words (2 or more, or one small word like "the" or "que") twice in a
/// row, with nothing but a comma, "…" or a dash between, and the sentence going on after the second time. So
/// "te amo, te amo." (it ends there), "I love you. I love you so much." (a full stop between) and three times
/// in a row (on purpose) all stay.
///
/// Last, small counts are written as digits (`SpokenNumbers.swift`).
public enum SpokenCleanup {
    public struct Result: Equatable {
        public let text: String
        /// What was left out, as counts only (for the log, which never holds words).
        public let hesitations: Int
        public let repeatedWords: Int
        /// Numbers now written as digits.
        public let numbers: Int

        public init(text: String, hesitations: Int, repeatedWords: Int, numbers: Int = 0) {
            self.text = text
            self.hesitations = hesitations
            self.repeatedWords = repeatedWords
            self.numbers = numbers
        }

        public var changed: Bool { hesitations > 0 || repeatedWords > 0 || numbers > 0 }
    }

    /// The longest stretch of words looked at for a repeat, and the most words looked at in all (a
    /// dictation is at most a few minutes: a few hundred words).
    static let longestRepeat = 12
    static let mostWords = 3_000

    /// `language`: what ElevenLabs heard ("es", "en"), for "ten" and "once".
    public static func clean(_ text: String, language: String? = nil) -> Result {
        var tokens: [Token] = []
        for piece in text.split(whereSeparator: { $0.isWhitespace }) {
            let token = Token(String(piece))
            // A dash or "…" on its own goes with the word before it ("go — I want"), keeping its space. An
            // emoji stays on its own.
            if token.core.isEmpty, !tokens.isEmpty,
               token.lead.unicodeScalars.allSatisfy({ CharacterSet.punctuationCharacters.contains($0) }) {
                tokens[tokens.count - 1].trail += " " + token.lead
            } else {
                tokens.append(token)
            }
        }
        guard !tokens.isEmpty, tokens.count <= mostWords else { return Result(text: text, hesitations: 0, repeatedWords: 0) }
        let hesitations = dropHesitations(&tokens)
        let repeated = dropRepeats(&tokens)
        let numbers = writeNumbers(&tokens, language: language)
        guard hesitations > 0 || repeated > 0 || numbers > 0 else {
            return Result(text: text, hesitations: 0, repeatedWords: 0)
        }
        return Result(text: tokens.map(\.text).joined(separator: " "), hesitations: hesitations,
                      repeatedWords: repeated, numbers: numbers)
    }

    // MARK: - Quotes around it all

    /// ElevenLabs' clean-up (`no_verbatim`, build 21 only) sometimes put a whole piece in quotes, as if
    /// quoting the speaker (in tests on the Mac, never word for word). Those two go; quotes inside it are
    /// the speaker's and stay. `nil` when the piece isn't wrapped like that.
    public static func unquoted(_ piece: String) -> String? {
        let quotes: Set<Character> = ["\"", "“", "”"]
        let leading = piece.prefix(while: { $0.isWhitespace })
        let trailing = String(piece.reversed().prefix(while: { $0.isWhitespace }).reversed())
        var inside = piece.dropFirst(leading.count).dropLast(trailing.count)
        guard let first = inside.first, first == "\"" || first == "“" else { return nil }
        inside = inside.dropFirst()
        // The end may come after the closing quote ("“See you”.").
        var end = ""
        if let last = inside.last, last == "." || last == "?" || last == "!" {
            end = String(last)
            inside = inside.dropLast()
        }
        guard let last = inside.last, last == "\"" || last == "”" else { return nil }
        inside = inside.dropLast()
        guard inside.contains(where: { $0.isLetter || $0.isNumber }), !inside.contains(where: { quotes.contains($0) }) else {
            return nil
        }
        // One end only: "\"See you.\"." → "See you."
        if let last = inside.last, ".?!…".contains(last) { end = "" }
        return leading + inside + end + trailing
    }

    // MARK: - Hesitations

    /// "uh", "um", "eh", "em" and their longer spellings ("uhh", "ummm", "ehm"…). Not "ah"/"oh"/"mm"/"hmm",
    /// which can mean something, nor "uh-huh"/"mm-hmm" (yes). With a "?" or "!" it's a word ("¿eh?", "eh!").
    static func isHesitation(_ token: Token, before: Token?, after: Token? = nil) -> Bool {
        let word = token.key
        guard !word.isEmpty, !token.trail.contains(where: { $0 == "?" || $0 == "!" }),
              !token.lead.contains(where: { $0 == "'" || $0 == "’" }) else { return false }
        // In quotes it's talked about, not said: "The word “uh” is a filler."
        if token.lead.contains(where: { "\"“‘«".contains($0) }), token.trail.contains(where: { "\"”’»".contains($0) }) {
            return false
        }
        if token.core.count >= 2, token.core.allSatisfy({ $0.isUppercase }) { return false }
        let runs = letterRuns(word)
        let letters = String(runs.map(\.letter))
        let lastCount = runs.last?.count ?? 0
        switch letters {
        case "uh" where token.trail.isEmpty && after?.key == "oh":
            return false  // "uh oh"
        case "eh" where (token.endsSentence || after == nil) && before.map({ !$0.endsSentence }) == true:
            return false  // "Cuídate, eh." / "Está bueno eh" — a Salvadoran tag at the end, like "¿eh?"
        case "uh", "uhm", "um", "eh", "ehm", "erm", "ahm":
            return true
        case "em" where lastCount >= 2:
            return true   // "emm"
        case "em":
            // Also English ("get em") and a name ("Hey, Em,"): only when set off the way ElevenLabs writes a
            // hesitation — small after a comma ("que, em, …"), or starting a sentence with a comma or "…"
            // after it ("Em, vamos").
            guard let before, !before.endsSentence else { return token.trail.contains(",") || token.trailsOff }
            return before.trail.hasSuffix(",") && token.core.first?.isLowercase == true
        default:
            return false
        }
    }

    /// "uhhm" → u×1, h×2, m×1. Letters a–z only; anything else makes it no hesitation.
    static func letterRuns(_ word: String) -> [(letter: Character, count: Int)] {
        var runs: [(letter: Character, count: Int)] = []
        for character in word {
            guard character.isASCII, character.isLetter else { return [] }
            if runs.last?.letter == character { runs[runs.count - 1].count += 1 } else { runs.append((character, 1)) }
        }
        return runs
    }

    static func dropHesitations(_ tokens: inout [Token]) -> Int {
        var kept: [Token] = []
        var dropped = 0
        /// What opened before a dropped hesitation ("¿", "(", a quote), for the next word.
        var carriedLead = ""
        /// The dropped hesitation started a sentence with a capital: so does the next word.
        var carriedCapital = false
        var droppedLast = false
        for (index, token) in tokens.enumerated() {
            droppedLast = false
            if isHesitation(token, before: kept.last, after: index + 1 < tokens.count ? tokens[index + 1] : nil) {
                dropped += 1
                droppedLast = true
                let startsSentence = kept.last.map(\.endsSentence) ?? true
                if startsSentence, token.core.first?.isUppercase == true { carriedCapital = true }
                // A bracket or quote that opens or closes on it stays with the words around it ("(I think,
                // uh)" → "(I think)"); one wrapped around it alone ("(uh)") goes with it.
                let opens = token.lead.filter { openers.contains($0) }
                let closes = token.trail.filter { closers.contains($0) }
                if opens.isEmpty || closes.isEmpty {
                    carriedLead += opens
                    if !closes.isEmpty, !kept.isEmpty { kept[kept.count - 1].close(with: closes) }
                }
                // Its end of sentence stays: "okay, uh." → "okay."
                if let end = token.sentenceEnd, !kept.isEmpty {
                    kept[kept.count - 1].setSentenceEnd(end)
                }
                continue
            }
            var token = token
            if !carriedLead.isEmpty { token.lead = carriedLead + token.lead }
            if carriedCapital { token.capitalize() }
            carriedLead = ""
            carriedCapital = false
            kept.append(token)
        }
        // A hesitation at the very end leaves no comma behind: "the store, uh" → "the store".
        if droppedLast, !kept.isEmpty {
            while let mark = kept[kept.count - 1].trail.last, mark == "," || mark == ";" || mark == ":" {
                kept[kept.count - 1].trail.removeLast()
            }
        }
        tokens = kept
        return dropped
    }

    // MARK: - Words said again

    /// Small words that are never said twice in a row on purpose ("the the", "que que", "I, I think"). Not
    /// "my" ("my, my, what a…"), "yo" ("yo, yo"), "para" ("¡para, para!"), "no", "sí".
    static let smallWords: Set<String> = [
        "the", "a", "an", "to", "of", "and", "i", "for", "at", "we", "it",
        "el", "la", "los", "las", "un", "una", "de", "del", "que", "y", "en", "con", "por", "lo", "le", "se", "me", "te",
    ]

    /// The small words that don't end a clause, so a comma after the first one is still a stutter ("I, I
    /// think", "que, que no"). Not "to", "of", "for", "at", "it", "me", which do ("I don't want to, to be
    /// honest", "Try it, it works!", "you and me, me and you").
    static let clauseOpeners: Set<String> = smallWords.subtracting(["to", "of", "for", "at", "it", "me"])
    /// Before these, "I" and "we" end a clause too ("So do I, I love it", "more than we, we…").
    static let inverters: Set<String> = [
        "do", "does", "did", "am", "is", "are", "was", "were", "have", "has", "had", "can", "could", "will",
        "would", "should", "shall", "may", "might", "must", "than", "as",
    ]

    private static func dropRepeats(_ tokens: inout [Token]) -> Int {
        var dropped = 0
        var start = 0
        while start < tokens.count {
            guard let length = repeatLength(in: tokens, at: start) else {
                start += 1
                continue
            }
            // The first time goes; the second keeps its place. What opened the first time ("¿", "(") opens
            // the second if it has nothing, and a sentence that started with a capital still does.
            let first = tokens[start]
            var second = tokens[start + length]
            if second.lead.isEmpty { second.lead = first.lead }
            let startsSentence = start == 0 || tokens[start - 1].endsSentence
            if startsSentence, first.core.first?.isUppercase == true { second.capitalize() }
            tokens[start + length] = second
            tokens.removeSubrange(start..<(start + length))
            dropped += length
            // A repeat may follow another ("I want, I want to go"): look again from just before.
            start = max(0, start - longestRepeat)
        }
        return dropped
    }

    /// How many words at `start` are said again right after, if they count as a repeat (see the type's notes).
    private static func repeatLength(in tokens: [Token], at start: Int) -> Int? {
        let most = min(longestRepeat, (tokens.count - start) / 2)
        guard most >= 1 else { return nil }
        for length in stride(from: most, through: 1, by: -1) {
            let first = start..<(start + length)
            let second = (start + length)..<(start + 2 * length)
            guard zip(first, second).allSatisfy({ tokens[$0].key == tokens[$1].key && !tokens[$0].key.isEmpty }) else { continue }
            if length == 1 {
                guard smallWords.contains(tokens[start].key) else { continue }
                // With a comma after the first, it has to be one that starts a clause.
                if !tokens[start].trail.isEmpty {
                    guard clauseOpeners.contains(tokens[start].key) else { continue }
                    if start > 0, inverters.contains(tokens[start - 1].key) { continue }
                }
            }
            // A capital away from a sentence start is another word ("Plan A, a cheaper one").
            let startsSentence = start == 0 || tokens[start - 1].endsSentence
            if !startsSentence, tokens[start].core != tokens[start + length].core { continue }
            // Digits read out ("1 2, 1 2 3 4") are never a start-over.
            if first.allSatisfy({ !tokens[$0].key.contains(where: { $0.isLetter }) || isNumberWord(tokens[$0].key) }) { continue }
            // Nothing but a comma, "…" or a dash between the two, and no sentence ends inside either.
            guard first.allSatisfy({ !tokens[$0].endsSentence }),
                  second.dropLast().allSatisfy({ !tokens[$0].endsSentence }) else { continue }
            // The sentence goes on after the second time: "te amo, te amo." is meant.
            let lastOfSecond = tokens[second.upperBound - 1]
            guard !lastOfSecond.endsSentence, !lastOfSecond.trailsOff, second.upperBound < tokens.count else { continue }
            // A restart breaks only between the two times: no mark inside either, none after the second.
            guard first.dropLast().allSatisfy({ tokens[$0].trail.isEmpty }), second.allSatisfy({ tokens[$0].trail.isEmpty }) else { continue }
            // Three times in a row is on purpose, however it lines up ("te amo, te amo, te amo mucho" also
            // holds "amo, te" twice): how far do the words keep repeating every `length` words?
            var left = start
            while left > 0, tokens[left - 1].key == tokens[left - 1 + length].key { left -= 1 }
            var right = second.upperBound
            while right < tokens.count, tokens[right].key == tokens[right - length].key { right += 1 }
            if right - left >= 3 * length { continue }
            return length
        }
        return nil
    }

    /// What opens and closes around words: brackets and quotes (not the apostrophe, which is also in words).
    static let openers: Set<Character> = ["(", "[", "{", "“", "‘", "«", "\"", "¿", "¡"]
    static let closers: Set<Character> = [")", "]", "}", "”", "’", "»", "\""]

    // MARK: - A word with its punctuation

    struct Token: Equatable {
        /// What comes before the word ("¿", "(", "“"), the word, and what comes after (",", "...", "?").
        var lead: String
        var core: String
        var trail: String

        init(_ raw: String) {
            let characters = Array(raw)
            guard let first = characters.firstIndex(where: { $0.isLetter || $0.isNumber }),
                  let last = characters.lastIndex(where: { $0.isLetter || $0.isNumber }) else {
                lead = raw
                core = ""
                trail = ""
                return
            }
            lead = String(characters[..<first])
            core = String(characters[first...last])
            trail = String(characters[(last + 1)...])
        }

        var text: String { lead + core + trail }
        /// The word as compared: small letters, accents kept ("que" isn't "qué").
        var key: String { core.lowercased() }
        /// It ends a sentence: ".", "?" or "!" (not "…" or "...", where a sentence trails off).
        var endsSentence: Bool {
            trail.contains("?") || trail.contains("!") || (trail.contains(".") && !trailsOff)
        }

        var trailsOff: Bool { trail.contains("…") || trail.contains("..") }
        /// The end of sentence a dropped hesitation carries ("uh." → "."), if any.
        var sentenceEnd: String? {
            if trailsOff { return trail.contains("…") ? "…" : "..." }
            if trail.contains(".") { return "." }
            return nil
        }

        /// The word before a dropped "uh." takes its end of sentence, in place of a comma.
        mutating func setSentenceEnd(_ end: String) {
            guard !endsSentence, !trailsOff else { return }
            // A comma at the end, or just inside closing quotes ("fine,”" → "fine.”"), becomes the end; with
            // no comma it goes after them ("(I think) uh." → "(I think).").
            let closing = String(trail.reversed().prefix(while: { SpokenCleanup.closers.contains($0) }).reversed())
            var rest = String(trail.dropLast(closing.count))
            guard let mark = rest.last, mark == "," || mark == ";" || mark == ":" else {
                trail += end
                return
            }
            while let last = rest.last, last == "," || last == ";" || last == ":" { rest.removeLast() }
            trail = rest + end + closing
        }

        /// A bracket or quote that closed on a dropped hesitation closes here instead: "think," → "think)".
        mutating func close(with marks: String) {
            while let last = trail.last, last == "," || last == ";" || last == ":" { trail.removeLast() }
            trail += marks
        }

        mutating func capitalize() {
            guard let first = core.first, first.isLowercase, !core.dropFirst().contains(where: { $0.isUppercase }) else { return }
            core = first.uppercased() + core.dropFirst()
        }
    }
}
