import Foundation

/// One change to make in the text field.
public enum TextEdit: Equatable, Sendable {
    case deleteBackward(Int)
    case insert(String)
}

/// The word being typed and what was done to the last one, so delete can undo a correction. The
/// typing view reports each key; this type says what to change in the text field.
///
/// The text field is the truth: before deleting anything to replace a word, the text before the cursor
/// must end with exactly that word, or nothing is replaced. Everything here lives in memory only and is
/// cleared when the keyboard closes.
public struct ComposingSession {
    /// The letters of the word being typed, with where each finger came down.
    public private(set) var letters: [TypedLetter] = []
    /// Words (lowercased) put back after a correction, in this keyboard session.
    public private(set) var rejected: Set<String> = []
    private var lastCorrection: LastCorrection?
    /// The word a swipe just typed (build 14). It only counts while the field still shows it
    /// (`swipeShowing`), so it never needs clearing for safety; it's cleared where it's clearly over.
    public private(set) var swiped: SwipedWord?
    /// Beta 20: swiped words deleted right after they went in, and where.
    public private(set) var deletedSwipes = DeletedSwipes()

    private struct LastCorrection {
        var original: [TypedLetter]
        let replacement: String
        let separator: String
        /// The end of the text before the cursor right after the correction. Undo needs exactly this, so
        /// a cursor moved to another spot that happens to end the same way ("I ") can't trigger it.
        let after: String

        var inserted: String { replacement + separator }

        func stillShows(in textBefore: String?) -> Bool {
            textBefore.map { String($0.suffix(ComposingSession.undoContext)) } == after
        }
    }

    /// How much of the text before the cursor must match for undo.
    public static let undoContext = 40

    public init() {}

    public var word: String { letters.map(\.text).joined() }

    /// True right after an autocorrection, until anything but delete happens.
    public var canUndoCorrection: Bool { lastCorrection != nil }

    /// Before handling a key: if the text before the cursor no longer ends with the word (the cursor
    /// moved, another field, or something else changed the text), the word is taken from the text field
    /// instead, without finger positions.
    public mutating func sync(textBefore: String?) {
        if let last = lastCorrection, letters.isEmpty, last.stillShows(in: textBefore) { return }
        lastCorrection = nil
        // The whole word before the cursor, not just its end: after "bathe", typed letters "the" are stale.
        if !letters.isEmpty, WordRules.trailingWord(in: textBefore) == word { return }
        letters = WordRules.trailingWord(in: textBefore).map { TypedLetter(String($0), origin: .unknown) }
    }

    /// The text field changed by itself (the cursor moved, another field): the chance to undo the last
    /// correction ends unless the field still shows it exactly as it was made.
    public mutating func fieldChanged(textBefore: String?) {
        if let last = lastCorrection, !last.stillShows(in: textBefore) { lastCorrection = nil }
    }

    /// The keys moved under a half-typed word (the iPhone Duo opened or closed, or the phone turned): each
    /// tap is carried to where it would be on the new keys, so the word is still read by how near each
    /// tap was to its letter. Left where they were, the taps would be judged against keys that are now
    /// somewhere else, and a good word could look like a slip.
    public mutating func keysMoved(from old: LetterKeys, to new: LetterKeys) {
        func moved(_ letter: TypedLetter) -> TypedLetter {
            guard case .touch(let point) = letter.origin else { return letter }
            guard let character = letter.text.first, let point = old.point(point, typed: character, on: new) else {
                return TypedLetter(letter.text, origin: .unknown)
            }
            return TypedLetter(letter.text, origin: .touch(point))
        }
        letters = letters.map(moved)
        // The word a correction replaced comes back with its taps if delete undoes it.
        if var last = lastCorrection {
            last.original = last.original.map(moved)
            lastCorrection = last
        }
    }

    /// A letter or apostrophe the keyboard just inserted.
    public mutating func typed(_ letter: TypedLetter) {
        letters.append(letter)
        lastCorrection = nil
    }

    /// A swipe typed a whole word. No word is being typed by taps any more, and nothing is left to undo
    /// from before.
    public mutating func swipeTyped(_ word: SwipedWord) {
        letters = []
        lastCorrection = nil
        swiped = word
    }

    /// The swiped word, if the field still shows it right before the cursor and nothing has been typed
    /// or deleted since. Then: the bar offers its other readings, delete removes it whole, and a letter
    /// tapped next starts a new word after a space.
    public func swipeShowing(textBefore: String?, editCount: Int, field: UUID?) -> SwipedWord? {
        guard let swiped, swiped.stillShows(textBefore: textBefore, editCount: editCount, field: field) else {
            return nil
        }
        return swiped
    }

    /// The swiped word is done with: something else was typed, or it was taken away.
    public mutating func swipeOver() {
        swiped = nil
    }

    /// Beta 20: delete took the swiped word away at once (the edit is the caller's; `editCount` is the
    /// count after it). The swipe right after, at that spot, won't give it first. True if the deleted word
    /// was itself a second try there.
    @discardableResult
    public mutating func swipeDeleted(_ word: SwipedWord, editCount: Int) -> Bool {
        swiped = nil
        letters = []
        lastCorrection = nil
        return deletedSwipes.add(word, editCount: editCount)
    }

    /// Something that isn't part of a word and isn't a separator for autocorrect (a digit, a symbol, a
    /// double-space period): the word ends as typed.
    public mutating func endWord() {
        letters = []
        lastCorrection = nil
    }

    /// Space, return or punctuation. `correction` is what the word should become (the suggestion bar's
    /// correction). Returns the edits: the separator, after the word is replaced if the text field
    /// shows the word right before the cursor. The separator is inserted on its own, so a return still
    /// reaches a search or address field as a plain return.
    public mutating func separator(_ text: String, correction: String?, textBefore: String?) -> [TextEdit] {
        let word = self.word
        let original = letters
        letters = []
        lastCorrection = nil
        guard let correction, let textBefore, !word.isEmpty, correction != word,
              WordRules.trailingWord(in: textBefore) == word else {
            return [.insert(text)]
        }
        let after = String(textBefore.dropLast(word.count)) + correction + text
        lastCorrection = LastCorrection(original: original, replacement: correction, separator: text,
                                        after: String(after.suffix(Self.undoContext)))
        return [.deleteBackward(word.count), .insert(correction), .insert(text)]
    }

    /// The delete key. Right after a correction, the first delete (not a repeat while held) puts the
    /// typed word back, and that word isn't corrected again this session. Otherwise one character goes.
    public mutating func delete(isRepeat: Bool, textBefore: String?) -> [TextEdit] {
        if let last = lastCorrection, !isRepeat, last.stillShows(in: textBefore) {
            lastCorrection = nil
            letters = last.original
            rejected.insert(word.lowercased())
            return [.deleteBackward(last.inserted.count), .insert(word)]
        }
        lastCorrection = nil
        if !letters.isEmpty { letters.removeLast() }
        return [.deleteBackward(1)]
    }

    /// A suggestion was tapped: it replaces the word, followed by a space. Tapping the typed word itself
    /// (`keepsTypedWord`) just adds the space and keeps that word from being corrected. Nothing is
    /// replaced if the text field doesn't show the word right before the cursor.
    public mutating func pick(_ suggestion: String, keepsTypedWord: Bool, textBefore: String?) -> [TextEdit] {
        let word = self.word
        letters = []
        lastCorrection = nil
        if keepsTypedWord {
            if !word.isEmpty { rejected.insert(word.lowercased()) }
            return [.insert(" ")]
        }
        if word.isEmpty { return [.insert(suggestion + " ")] }
        guard WordRules.trailingWord(in: textBefore) == word else { return [] }
        return [.deleteBackward(word.count), .insert(suggestion + " ")]
    }

    /// Keys type the moment a finger lands (`KeyTiming.touch`). If that finger then picks an accent from
    /// the key's hold menu, what the key typed is taken back first. Nothing
    /// is taken back unless the field still shows exactly what the key left (`TypedOnTouch.stillShows`):
    /// no edit since, the same field, and the last 40 characters before the cursor unchanged.
    public mutating func takeBack(_ typed: TypedOnTouch, editCount: Int, field: UUID?,
                                  textBefore: String?) -> [TextEdit] {
        guard typed.stillShows(textBefore: textBefore, editCount: editCount, field: field) else { return [] }
        if letters.last?.text == typed.text { letters.removeLast() }
        lastCorrection = nil
        return [.deleteBackward(typed.text.count)]
    }

    /// Beta 56: `takeBack` for the letters several fingers typed one right after another before they turned out to be swiping
    /// one word together, oldest first. All of them or none: only while the field shows exactly what the last one left, each one
    /// was typed right after the one before it, and none but the first did more than type its letter.
    public mutating func takeBack(_ typed: [TypedOnTouch], editCount: Int, field: UUID?, textBefore: String?) -> [TextEdit] {
        guard let last = typed.last else { return [] }
        for (before, after) in zip(typed, typed.dropFirst()) {
            guard after.isPlainInsert, after.editCount == before.editCount + 1, after.field == before.field else { return [] }
        }
        guard last.stillShows(textBefore: textBefore, editCount: editCount, field: field) else { return [] }
        for one in typed.reversed() where letters.last?.text == one.text { letters.removeLast() }
        lastCorrection = nil
        return [.deleteBackward(typed.reduce(0) { $0 + $1.text.count })]
    }

    /// Build 32: everything a key did when it landed, taken back: the space bar held down for the cursor
    /// types no space, as on Apple's keyboard (which types it only on the lift), so its double-space period
    /// or the correction it applied goes too. Only while the field shows exactly what the key left; the word
    /// ends here, as the cursor is about to move.
    public mutating func takeBackAll(_ typed: TypedOnTouch, editCount: Int, field: UUID?,
                                     textBefore: String?) -> [TextEdit] {
        guard let undo = typed.undo, typed.stillShows(textBefore: textBefore, editCount: editCount, field: field) else {
            return []
        }
        letters = []
        lastCorrection = nil
        swiped = nil
        return undo
    }

    /// The keyboard is closing: forget everything.
    public mutating func clear() {
        letters = []
        lastCorrection = nil
        rejected = []
        swiped = nil
        deletedSwipes = DeletedSwipes()
    }
}
