import Foundation

// Beta 50: which language a swipe is in, as a leaning and not a yes or no. Until now each of the last five words had one vote
// if only one language's list had it. "yo", "te", "no", "me" are in both, and a new message has no word before it at all, so
// short Spanish texts were read with no language known about half the time, and English won ("yo" → "to"). Now every word
// counts by how much commoner it is in one language than in the other, nearer words more, and a new message starts leaning to
// the language of the one before it.
//
// A leaning is natural-log odds: above 0 Spanish, below 0 English. That one number is all that's kept once the keyboard closes.

public enum SwipeLean {
    /// How many words back are looked at.
    static let reach = 8
    /// What's left of the leaning after each further word.
    static let fade: Float = 0.75
    /// The most one word counts, and the most they all do.
    static let mostWord: Float = 3
    static let most: Float = 6
    /// A word only one list has, when the everyday sentences (`NextWordTable`) hardly know it: said less than `rare`, and in
    /// one language only ("dime" was in their English as a coin, and in both lists).
    static let listed: Float = 2
    static let rare: Float = 1e-5
    /// Under every word's chance in either language: a word seen a few times in the other one still says something.
    static let floor: Float = 2e-6
    /// The most the message before counts for a new one. Measured at 2 (331 short texts, made swipes): staying in one
    /// language gains 0.4 points, and changing it with every single message loses 1.3; at 1 that loses 0.4.
    public static let carried: Float = 1.5
    /// Below this the words before say too little to weigh one language's pairs over the other's.
    public static let clear: Float = 0.7

    /// The leaning of the words before the cursor, from `start` (what the message began with).
    public static func lean(before text: String?, start: Float = 0, table: NextWordTable?,
                            languagesOf: (String) -> SwipeLanguages?) -> Float {
        var odds = max(-most, min(most, start.isFinite ? start : 0))
        guard let text, !text.isEmpty else { return odds }
        // Only the end of the text matters, and it keeps this quick in a long message.
        let tail = text.suffix(160)
        let words = tail.split(whereSeparator: { !Letters.isWordCharacter($0) }).suffix(reach)
        for word in words { odds = max(-most, min(most, odds * fade + ofWord(String(word), table: table, languagesOf: languagesOf))) }
        // ¿ and ¡ are Spanish; the one that opens the first word stands right before it.
        var from = words.first?.startIndex ?? tail.startIndex
        if from > tail.startIndex { from = tail.index(before: from) }
        if tail[from...].contains(where: { "¿¡".contains($0) }) { odds = min(most, odds + listed) }
        return odds
    }

    static func ofWord(_ word: String, table: NextWordTable?, languagesOf: (String) -> SwipeLanguages?) -> Float {
        let lowered = word.lowercased().replacingOccurrences(of: "’", with: "'")
        if lowered.contains(where: { "áéíóúüñ".contains($0) }) { return mostWord }
        let spanish = table?.known(lowered, in: .spanish)?.probability, english = table?.known(lowered, in: .english)?.probability
        if spanish == nil || english == nil, max(spanish ?? 0, english ?? 0) < rare {
            guard let languages = languagesOf(lowered), !languages.contains(.own) else { return 0 }
            let isSpanish = languages.contains(.spanish), isEnglish = languages.contains(.english)
            return isSpanish == isEnglish ? 0 : isSpanish ? listed : -listed
        }
        return max(-mostWord, min(mostWord, logf((spanish ?? 0) + floor) - logf((english ?? 0) + floor)))
    }

    /// The language a leaning says, if it says one.
    public static func language(_ lean: Float) -> SwipeLanguages? {
        lean > 0 ? .spanish : lean < 0 ? .english : nil
    }
}

/// What the last message leaned to, for the start of the next one. A message ends when its field empties (the user sent it),
/// when another field begins or when the keyboard closes, and then all of it counts, its last word too, typed, tapped or
/// dictated: many texts are only a few words. One the user deletes themselves never was: a wrong "to" must not make the next
/// "yo" English.
public struct SwipeLeanMemory: Equatable, Sendable {
    /// After the last message that ended: the number to keep.
    public private(set) var now: Float
    /// What the message being written began with.
    private var start: Float
    /// The end of what's before the cursor, in memory only and gone when the message ends.
    private var text = ""
    /// Characters the keyboard deleted since `text` last changed.
    private var deletes = 0
    private var field: UUID?
    private var heard = false

    /// `saved`: `now` from the last time a keyboard closed.
    public init(saved: Float = 0) {
        now = saved.isFinite ? max(-SwipeLean.most, min(SwipeLean.most, saved)) : 0
        start = max(-SwipeLean.carried, min(SwipeLean.carried, now))
    }

    /// The leaning for a word that follows `text` in the message being written.
    public func lean(before text: String?, table: NextWordTable?, languagesOf: (String) -> SwipeLanguages?) -> Float {
        SwipeLean.lean(before: text, start: start, table: table, languagesOf: languagesOf)
    }

    /// The keyboard deleted a character.
    public mutating func deletedOne() { deletes += 1 }

    /// The field changed: `text` is before the cursor now (nil: the field doesn't say), and `isEmpty` when nothing is after it either.
    public mutating func saw(_ text: String?, isEmpty: Bool, field: UUID?, table: NextWordTable?,
                             languagesOf: (String) -> SwipeLanguages?) {
        if field != self.field {
            end(table: table, languagesOf: languagesOf)
            self.field = field
        }
        if isEmpty {
            // Emptied by the user's own deletes, or by the app: sent.
            if deletes < self.text.count { end(table: table, languagesOf: languagesOf) }
            self.text = ""
            deletes = 0
        } else if let text, !text.isEmpty {      // (nothing before the cursor but something after it: the user only moved it)
            let tail = String(text.suffix(160))
            // (iOS may say a delete late, with the text as it was: then the deletes still count.)
            if tail != self.text { deletes = 0 }
            self.text = tail
        }
    }

    /// The message ended as it stands.
    public mutating func end(table: NextWordTable?, languagesOf: (String) -> SwipeLanguages?) {
        guard text.contains(where: Letters.isWordCharacter) else { return }
        now = SwipeLean.lean(before: text, start: start, table: table, languagesOf: languagesOf)
        start = max(-SwipeLean.carried, min(SwipeLean.carried, now))
        text = ""
        deletes = 0
        heard = true
    }

    /// The number to keep if anything was written since the keyboard opened, else nil (another keyboard may have kept a newer one).
    public var toKeep: Float? { heard ? now : nil }
}
