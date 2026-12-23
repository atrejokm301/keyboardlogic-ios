import Foundation

/// Beta 7: ElevenLabs' own editor (`transcript_edit`, experimental) cleans each committed piece with `prompt`. It
/// takes out hesitation sounds and the cut-off first try of a restarted phrase; every other word stays as said. A
/// switch in the app (Dictation › Clean up), on by default.
///
/// ElevenLabs' realtime docs (read 2026-12-11): the instruction goes once, on the connection's address (≤ 2,000
/// characters); for each `committed_transcript` it later sends `edited_transcript` {text, edited_text}, matched on
/// `text`, possibly out of order, or not at all if an edit couldn't be made; +30% cost, billed for at least 10 s per
/// commit. In tests on the Mac the edit came 0.26–0.7 s after the commit (once 1.15 s). With self-corrections in the
/// prompt it deleted only the cue word 4 times in 5 ("Compré dos 3 lb"), so corrections stay as said; a wider prompt
/// cut "o sea, no sé, pues, bueno", meant repeats and added accents.
///
/// `leftOut` is the keyboard's own check on every edit: only hesitation sounds and words that repeat the words right
/// next to them may go; nothing may be added, changed or moved. Otherwise the piece is typed as ElevenLabs heard it.
/// Even a taken edit only says which words go: `removing` cuts them out of the text as heard (ElevenLabs'
/// punctuation and capitals could change meaning, "Um, no. Lo voy a hacer." → "No lo voy a hacer."). A meant repeat
/// cut by the editor ("que ya, que ya voy") still passes: that one the check can't tell.
public enum TranscriptCleanup {
    /// `Prompts/elevenlabs-transcript-edit.txt`, word for word (a test keeps the two the same).
    public static let prompt = """
    Edit this dictated transcript. The speaker mixes English and Salvadoran Spanish; their slang and voseo are deliberate. You may delete only the two things below. Every other word stays exactly as written, in the same order. When unsure, delete nothing.

    1. Hesitation sounds, only the sound itself: uh, um, umm, eh, ehh, em, mm, ah, er, hmm. "Um, I guess, uh, it's fine" becomes "I guess, it's fine". These are words, keep every one of them: I think, I guess, you know, like, so, yeah, este, o sea, pues, va, bueno, mirá, fijate, verdad.

    2. Stumbles: the same words said twice in a row because the first try was cut off. Delete the cut-off copy. "I was, I was gonna call" becomes "I was gonna call"; "ya te, ya te mandé" becomes "ya te mandé". Delete a repeat only when its first copy is unfinished and the sentence could not end there. If the first copy is complete on its own, the repeat is emphasis: keep both. "Te amo, te amo", "Ya está, ya está", "que no, que no", "No, no, no", "De cierto, de cierto", "ja ja ja", "La La Land" stay.

    Everything else stays as spoken, including when the speaker corrects themselves: keep "no, perdón", "digo", "I mean", "wait, no" and the words around them.

    Never change, add, translate or reorder a word, add or remove an accent ("Fijate", "Dejame" stay), turn vos into tú, or formalize (gonna, wanna, nah stay). Never change numbers or Bible references, add quotation marks, or merge or split sentences.

    Keep punctuation and capitals, except where a deletion leaves them broken: capitalize the new first word, drop a dangling comma, keep ¿? and ¡! paired.
    """

    /// ElevenLabs' limit on the instruction.
    public static let promptLimit = 2_000

    /// How long the keyboard waits after the last commit for the edits before it types the text as heard.
    public static let waitLimit: TimeInterval = 1.5
    /// The wait also ends this long after done: well inside the dictation's own limit after done (6 s with
    /// ElevenLabs+'s backup, `DictationSession.textLimitWithBackup`), which would throw away text already in
    /// hand for the backup's (first review of beta 7).
    public static let doneLimit: TimeInterval = 4

    /// Sounds, not words: these may go anywhere (see `isHesitation` for when one is a word after all).
    static let hesitations: Set<String> = ["uh", "uhh", "um", "umm", "uhm", "eh", "ehh", "em", "mm", "mmm",
                                           "ah", "er", "hmm", "hm", "h"]
    /// Marks that end a sentence: a stumble never reaches across one, and a cut next to one keeps it.
    static let sentenceEnds: Set<Character> = [".", "?", "!", "\u{2026}"]
    /// Marks that open what follows them: they stay with the next word when the word before them goes.
    static let openers: Set<Character> = ["\u{00BF}", "\u{00A1}", "\"", "\u{201C}", "\u{2018}", "\u{00AB}", "("]

    /// One word of a text: where it is (in `Character`s), as written and lowercased, and its sentence's number.
    struct Token {
        let start: Int, end: Int
        let text: String
        let lower: String
        let sentence: Int
        /// Alone between ¿ and ? or ¡ and ! ("Ya voy, ¿eh?"): a tag the speaker meant, not a sound (beta 9).
        var asked = false
        var isNumber: Bool { lower.allSatisfy(\.isNumber) }
    }

    static func tokens(_ characters: [Character]) -> [Token] {
        var tokens: [Token] = []
        var sentence = 0
        var start: Int?
        func close(at end: Int) {
            guard let from = start else { return }
            let text = String(characters[from..<end])
            tokens.append(Token(start: from, end: end, text: text, lower: text.lowercased(), sentence: sentence))
            start = nil
        }
        for (index, character) in characters.enumerated() {
            if character.isLetter || character.isNumber || character == "'" || character == "\u{2019}" {
                if start == nil { start = index }
            } else {
                close(at: index)
                if sentenceEnds.contains(character) { sentence += 1 }
            }
        }
        close(at: characters.count)
        for index in tokens.indices {
            let token = tokens[index]
            let before = token.start > 0 ? characters[token.start - 1] : nil
            let after = token.end < characters.count ? characters[token.end] : nil
            tokens[index].asked = (before == "\u{00BF}" && after == "?") || (before == "\u{00A1}" && after == "!")
        }
        return tokens
    }

    /// The words of a text, lowercased, without punctuation. Accents stay: "fijate" and "fíjate" differ.
    public static func words(_ text: String) -> [String] {
        tokens(Array(text)).map { $0.lower.replacingOccurrences(of: "\u{2019}", with: "'") }
    }

    /// A hesitation sound, unless it's a word here: written in capitals ("ER"), a unit after a number ("35 mm"),
    /// or an "h" that isn't the tail of an "eh" ("Eh, h, este" — not "con h").
    static func isHesitation(_ tokens: [Token], _ index: Int) -> Bool {
        let token = tokens[index]
        guard hesitations.contains(token.lower), !token.asked else { return false }
        if token.text.count > 1, token.text == token.text.uppercased() { return false }
        // A unit after a number ("35 mm", "5 h"); other sounds after a number go ("Juan 3:16, eh, dice").
        if index > 0, tokens[index - 1].isNumber, ["mm", "h"].contains(token.lower) { return false }
        if token.lower == "h" { return index > 0 && ["eh", "ehh"].contains(tokens[index - 1].lower) }
        return true
    }

    /// Which of `original`'s words `edited` leaves out, if it only leaves out what the prompt allows: its words
    /// are `original`'s, in order, with some left out; each one left out is a hesitation sound, or part of a run
    /// that is one or more copies of the words right after it or right before it, in the same sentence and with
    /// no number in it (a stumble: "I I I think", "ella me, ella me dijo"). Nil when the edit does anything else.
    /// Matched from the end, so of two copies the first (the cut-off try) is the one left out.
    static func leftOut(_ heard: [Token], edited: String) -> Set<Int>? {
        if case .leftOut(let gone) = judge(heard, edited: edited) { return gone }
        return nil
    }

    /// What the check makes of an edit (beta 34: the log says why one was refused, in counts, so the prompt can be tuned to
    /// what ElevenLabs' editor really does).
    enum Verdict: Equatable {
        case leftOut(Set<Int>)
        /// A word added, changed (an accent, a number written out, vos made tú) or moved.
        case changedAWord
        /// A word cut that is neither a sound nor part of a stumble ("o sea", a meant repeat across a sentence).
        case cutAWord
    }

    static func judge(_ heard: [Token], edited: String) -> Verdict {
        let wanted = words(edited)
        let lowers = heard.map { $0.lower.replacingOccurrences(of: "\u{2019}", with: "'") }
        var kept = [Bool](repeating: false, count: heard.count)
        var index = heard.count - 1
        for word in wanted.reversed() {
            while index >= 0, lowers[index] != word { index -= 1 }
            guard index >= 0 else { return .changedAWord }
            kept[index] = true
            index -= 1
        }
        // Hesitation sounds may go anywhere; the rest is judged without them.
        let core = heard.indices.filter { !isHesitation(heard, $0) }
        let coreTokens = core.map { heard[$0] }
        var start = 0
        while start < core.count {
            guard !kept[core[start]] else { start += 1; continue }
            var end = start
            while end < core.count, !kept[core[end]] { end += 1 }
            guard isStumble(coreTokens, start, end) else { return .cutAWord }
            start = end
        }
        return .leftOut(Set(heard.indices.filter { !kept[$0] }))
    }

    /// `words[start..<end]` is one or more copies of the words right after it or right before it, all in one
    /// sentence, with no number among them.
    private static func isStumble(_ words: [Token], _ start: Int, _ end: Int) -> Bool {
        let run = Array(words[start..<end])
        guard !run.contains(where: \.isNumber) else { return false }
        let lowers = words.map(\.lower)
        for length in 1...run.count where run.count % length == 0 {
            let unit = Array(lowers[start..<(start + length)])
            guard stride(from: start, to: end, by: length).allSatisfy({ Array(lowers[$0..<($0 + length)]) == unit })
            else { continue }
            let sentence = run[0].sentence
            if end + length <= words.count, Array(lowers[end..<(end + length)]) == unit,
               words[start..<(end + length)].allSatisfy({ $0.sentence == sentence }) { return true }
            if start - length >= 0, Array(lowers[(start - length)..<start]) == unit,
               words[(start - length)..<end].allSatisfy({ $0.sentence == sentence }) { return true }
        }
        return false
    }

    /// Whether the edit only leaves out what the prompt allows (see `leftOut`).
    public static func accepted(original: String, edited: String) -> Bool {
        leftOut(tokens(Array(original)), edited: edited) != nil
    }

    /// `original` without the words at `indices`, tidied only next to each cut: ElevenLabs' own string says
    /// which words go and nothing else (its punctuation, capitals and number formats are never taken).
    /// - A cut followed by a word of the same sentence takes the cut words and what follows them, up to that
    ///   word (keeping a ¿ ¡ or opening quote that belongs to it): "later, um, once" → "later, once".
    /// - A cut that ends a sentence (or the text) takes what comes before it instead, so the sentence keeps its
    ///   own end: "Ya voy, eh." → "Ya voy.".
    /// - A sentence that is only cut words goes whole, with its own ¿ ¡ and end mark; the sentence before keeps
    ///   its own ("¿Vas a venir? Eh." → "¿Vas a venir?"). A run of cut words never crosses a sentence end.
    /// - Anything glued to a kept word stays with it ($20, C++, @juan, ¿, quotes): a cut takes only spaces and
    ///   , ; : – — (second review of beta 8).
    /// - A cut at the start of a sentence hands its capital to the next word: "Uh, chica" → "Chica".
    static func removing(_ indices: Set<Int>, from text: String) -> String {
        let characters = Array(text)
        let heard = tokens(characters)
        func isGlue(_ c: Character) -> Bool { c.isWhitespace || [",", ";", ":", "\u{2014}", "\u{2013}"].contains(c) }
        var cuts: [Range<Int>] = []
        var capitals: Set<Int> = []
        // Only a plain lowercase word takes the capital: "iPhone" and "eBay" stay as they are (beta 9).
        func plain(_ n: Int) -> Bool { heard[n].text.dropFirst().allSatisfy { !$0.isUppercase } }
        var first = 0
        while first < heard.count {
            guard indices.contains(first) else { first += 1; continue }
            var last = first
            // A run never crosses a sentence end (fix 2).
            while last + 1 < heard.count, indices.contains(last + 1), heard[last + 1].sentence == heard[first].sentence { last += 1 }
            let next = last + 1 < heard.count ? last + 1 : nil
            let endsSentence = next.map { heard[$0].sentence != heard[last].sentence } ?? true
            let startsSentence = first == 0 || heard[first - 1].sentence != heard[first].sentence
            // The next word keeps whatever is glued to its front (¿ ¡ quotes $ @ # +).
            func nextFront(_ n: Int) -> Int {
                var cut = heard[n].start
                while cut > heard[last].end, !isGlue(characters[cut - 1]), !sentenceEnds.contains(characters[cut - 1]) { cut -= 1 }
                return cut
            }
            if !endsSentence, let next {
                cuts.append(heard[first].start..<nextFront(next))
                if startsSentence, heard[first].text.first?.isUppercase == true, plain(next) { capitals.insert(heard[next].start) }
            } else if startsSentence {
                // A whole sentence of cut words: it goes with its own end, the sentence before keeps its own (fix 1).
                var from = first == 0 ? 0 : heard[first - 1].end
                if first > 0 {
                    var i = heard[first].start
                    while i > from, !sentenceEnds.contains(characters[i - 1]) { i -= 1 }
                    from = i
                    if next != nil { while from < heard[first].start, characters[from].isWhitespace { from += 1 } }
                }
                if let next {
                    cuts.append(from..<nextFront(next))
                    if heard[first].text.first?.isUppercase == true, plain(next) { capitals.insert(heard[next].start) }
                } else {
                    cuts.append(from..<characters.count)
                }
            } else {
                // Ends its sentence: the sentence keeps its own end; the word before keeps what is glued to it.
                var from = heard[first - 1].end
                while from < heard[first].start, !isGlue(characters[from]), !sentenceEnds.contains(characters[from]) { from += 1 }
                cuts.append(from..<heard[last].end)
            }
            first = last + 1
        }
        var out = ""
        var cutIndex = 0
        var index = 0
        while index < characters.count {
            if cutIndex < cuts.count, index == cuts[cutIndex].lowerBound {
                index = cuts[cutIndex].upperBound
                cutIndex += 1
                continue
            }
            let character = characters[index]
            out += capitals.contains(index) ? character.uppercased() : String(character)
            index += 1
        }
        return out
    }

    /// What became of one dictation's pieces, for the log (counts only).
    struct Tally {
        var cleaned = 0, unchanged = 0, refused = 0, missing = 0, wordsLeftOut = 0
        /// Why the refused ones were (beta 34): `refusedChanged` + `refusedCut` = `refused`.
        var refusedChanged = 0, refusedCut = 0
        /// Hesitation sounds in the text as heard (beta 9): 0 with fillers said means ElevenLabs didn't write them.
        var soundsHeard = 0

        var line: String {
            let pieces = cleaned + unchanged + refused + missing
            return "clean-up: \(cleaned) of \(pieces) piece\(pieces == 1 ? "" : "s") cleaned (\(wordsLeftOut) word\(wordsLeftOut == 1 ? "" : "s") left out, \(soundsHeard) sound\(soundsHeard == 1 ? "" : "s") heard)"
                + (unchanged > 0 ? ", \(unchanged) needed nothing" : "")
                + (refused > 0 ? ", \(refused) refused by the check (" + [
                    refusedChanged > 0 ? "\(refusedChanged) changed or added a word" : nil,
                    refusedCut > 0 ? "\(refusedCut) cut a word that's no sound or stumble" : nil,
                ].compactMap { $0 }.joined(separator: ", ") + ")" : "")
                + (missing > 0 ? ", \(missing) not back in time" : "")
        }
    }

    /// The piece to type: as heard without the words the edit leaves out, when the check takes the edit; else
    /// as heard.
    static func choose(original: String, edited: String?, tally: inout Tally) -> String {
        let heard = tokens(Array(original))
        tally.soundsHeard += heard.indices.filter { isHesitation(heard, $0) }.count
        guard let edited else {
            tally.missing += 1
            return original
        }
        let gone: Set<Int>
        switch judge(heard, edited: edited) {
        case .leftOut(let words):
            gone = words
        case .changedAWord:
            tally.refused += 1
            tally.refusedChanged += 1
            return original
        case .cutAWord:
            tally.refused += 1
            tally.refusedCut += 1
            return original
        }
        // Nothing left out (punctuation only), or nothing left at all: typed as heard.
        guard !gone.isEmpty, gone.count < heard.count else {
            tally.unchanged += 1
            return original
        }
        tally.cleaned += 1
        tally.wordsLeftOut += gone.count
        return removing(gone, from: original)
    }
}
