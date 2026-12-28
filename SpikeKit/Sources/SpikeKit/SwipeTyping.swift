import CoreGraphics
import Foundation

// Swipe typing (build 14): the keyboard's side of it, kept here so it can be tested on the Mac.
// Nothing in this file is logged or saved: a path is a word.

/// Turns points on the keyboard into the decoder's key units, at any keyboard width.
public struct SwipeFrame: Equatable, Sendable {
    /// The centre of the Q key, and the distance from one key to the next, across and down.
    let origin: CGPoint
    let pitch: CGSize
    /// Build 29, split keys: the room between the halves, and on each row the two keys beside it (the left
    /// half's inner key and the right half's: t|y, g|h, v|b, the two space bars). Empty when whole.
    let splitGap: CGFloat
    let rooms: [Int: (left: CGRect, right: CGRect)]
    /// How far beside a key a tap still types it (`KeyboardMetrics.splitReach`).
    let reach: CGFloat
    /// Where each row's band ends, as `KeyboardLayout.key(at:)` splits them.
    let rowEnds: [CGFloat]

    /// Nil if the letters aren't laid out (another page).
    public init?(layout: KeyboardLayout) {
        guard layout.page == .letters, let q = layout.key(id: "q") else { return nil }
        let m = layout.metrics
        guard m.pitch > 0, m.keyHeight + m.rowGap > 0 else { return nil }
        origin = CGPoint(x: q.frame.midX, y: q.frame.midY)
        pitch = CGSize(width: m.pitch, height: m.keyHeight + m.rowGap)
        splitGap = m.splitGap
        var rooms: [Int: (left: CGRect, right: CGRect)] = [:]
        if m.isSplit {
            for row in 0..<4 {
                let keys = layout.keys.filter { $0.row == row }
                // The widest gap in the row is the room between the halves.
                if let (left, right) = zip(keys, keys.dropFirst()).max(by: {
                    $0.1.frame.minX - $0.0.frame.maxX < $1.1.frame.minX - $1.0.frame.maxX
                }) {
                    rooms[row] = (left.frame, right.frame)
                }
            }
        }
        self.rooms = rooms
        reach = m.splitReach
        rowEnds = (0..<3).map { m.rowTop($0) + m.keyHeight + m.rowGap / 2 }
    }

    public static func == (a: SwipeFrame, b: SwipeFrame) -> Bool {
        a.origin == b.origin && a.pitch == b.pitch && a.splitGap == b.splitGap && a.rowEnds == b.rowEnds && a.reach == b.reach
            && a.rooms.count == b.rooms.count
            && a.rooms.allSatisfy { row, room in b.rooms[row].map { $0 == room } ?? false }
    }

    public func keyPoint(_ point: CGPoint) -> KeyPoint {
        KeyPoint(x: Float((whole(point) - origin.x) / pitch.width),
                 y: Float((point.y - origin.y) / pitch.height) * SwipeKeys.rowPitch)
    }

    /// Build 29: where a point on split keys would be on the whole keyboard, so the decoder's keys (one
    /// key apart, no gap) still fit. Each key's centre lands exactly where it is on the whole keyboard, and
    /// the right half moves back by the room between the halves. On the point's own row, everything a tap
    /// would type as the inner key (its outer half and the `reach` beside it) is drawn in to within a
    /// quarter key of that key's centre, and the rest of the room shrinks to what lies between those two
    /// spots: a finger that lands or stops beside t is read as at t, never as at y across the room (the
    /// build 29 review: "to" came out "yo"). Never goes backwards. Whole keys: unchanged.
    func whole(_ point: CGPoint) -> CGFloat {
        let x = point.x
        guard splitGap > 0 else { return x }
        let row = rowEnds.firstIndex { point.y < $0 } ?? 3
        guard let room = rooms[row] else { return x }
        // Physical spots, then where they go on the whole keyboard.
        let a = room.left.midX, leftReach = room.left.maxX + reach
        let b = room.right.midX, rightReach = room.right.minX - reach
        guard rightReach > leftReach else { return x <= a ? x : max(x - splitGap, a) }
        let wholeB = b - splitGap
        let snapLeft = a + room.left.width / 4, snapRight = wholeB - room.right.width / 4
        func along(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
            start + (x - from) / (to - from) * (end - start)
        }
        if x <= a { return x }
        if x >= b { return x - splitGap }
        if x <= leftReach { return along(x, a, leftReach, a, snapLeft) }
        if x >= rightReach { return along(x, rightReach, b, snapRight, wholeB) }
        return along(x, leftReach, rightReach, snapLeft, snapRight)
    }
}

/// One finger's path over the letters, from the moment it lands. It becomes a swipe once the finger
/// has clearly left its key; until then, and for ever if it never does, it is a tap and the keyboard
/// does exactly what it always did.
public struct SwipeTrack: Equatable, Sendable {
    /// How far from where it landed the finger must get: 0.9 of the way to the next key's centre
    /// (a row down counts the same as a key across). A tap's own wobble is a fraction of that.
    public static let startDistance: Float = 0.9
    /// Points closer together than this (in keys) are not kept: a resting finger adds nothing.
    static let spacing: Float = 0.04
    /// More points than any real word needs; past it the oldest half is thinned.
    static let mostPoints = 1200

    public private(set) var points: [KeyPoint]
    /// Beta 21: every point the finger was at, with when (seconds), for the neural decoder, which reads
    /// how the finger moved in time: not thinned by distance (a pause shows as time between two points),
    /// only past `mostPoints` as `points` are.
    public private(set) var timed: [TimedKeyPoint]
    public private(set) var isSwipe = false
    /// The finger turned out not to be swiping (another finger landed, or the key opened its accents).
    public private(set) var isOver = false

    /// `time` in seconds (the touch's timestamp); negative when not known.
    public init(start: KeyPoint, time: Double = -1) {
        points = [start]
        timed = [TimedKeyPoint(start, time: time)]
    }

    /// The finger moved. True the one time it becomes a swipe.
    public mutating func add(_ point: KeyPoint, time: Double = -1) -> Bool {
        guard !isOver, let last = points.last, point.x.isFinite, point.y.isFinite else { return false }
        timed.append(TimedKeyPoint(point, time: time))
        if timed.count > Self.mostPoints {
            let half = timed.count / 2
            timed = stride(from: 0, to: half, by: 2).map { timed[$0] } + timed[half...]
        }
        if hypotf(point.x - last.x, point.y - last.y) >= Self.spacing {
            points.append(point)
            if points.count > Self.mostPoints {
                // Every second point of the older half goes.
                let half = points.count / 2
                points = stride(from: 0, to: half, by: 2).map { points[$0] } + points[half...]
            }
        }
        guard !isSwipe else { return false }
        let start = points[0]
        let across = point.x - start.x, down = (point.y - start.y) / SwipeKeys.rowPitch
        guard hypotf(across, down) >= Self.startDistance else { return false }
        isSwipe = true
        return true
    }

    /// From now on this finger is not a swipe, whatever it does.
    public mutating func end() {
        isOver = true
        isSwipe = false
    }
}

/// How a swiped word goes into the text.
public enum SwipeText {
    /// The word with the capitals the keyboard was set to when the finger landed: none, the first
    /// letter (shift, or the start of a sentence), or all of them (caps lock). A word that has its own
    /// capital ("I", "Monday", "iPhone") keeps it.
    public static func cased(_ word: String, capital: Bool, allCapitals: Bool) -> String {
        if allCapitals { return word.uppercased() }
        guard capital, let first = word.first else { return word }
        return String(first).uppercased() + word.dropFirst()
    }

    /// What the text before the cursor becomes after these edits, worked out and not read back.
    public static func text(_ before: String, after edits: [TextEdit]) -> String {
        var text = before
        for edit in edits {
            switch edit {
            case .deleteBackward(let count): text.removeLast(min(count, text.count))
            case .insert(let inserted): text += inserted
            }
        }
        return text
    }

    /// A swiped word after `before` needs a space first: after another word, a number, or punctuation
    /// that closes something. Not at the start, after a space or a new line, or after a mark that
    /// opens something ("(", "¿", an opening quote) or joins ("-", "/", "@", "#", an apostrophe).
    public static func needsSpace(before: String?) -> Bool {
        guard let last = before?.last else { return false }
        if last.isWhitespace || last.isNewline { return false }
        return !"([{¿¡\"'“‘«-/\\@#_".contains(last)
    }
}

/// Which language is being written, from the words before the cursor. (Beta 50: swipes use `SwipeLean` instead; this yes or
/// no stays for comparing with it.)
public enum SwipeContext {
    /// How many words back are looked at.
    static let reach = 5

    /// English or Spanish if the last few words say so, nil if they don't (no words yet, or as many
    /// of one as of the other). A word found in only one language's list counts for it, and so does
    /// anything Spanish spelling alone shows (an accent, ñ, ¿ or ¡). Words in both lists, names and
    /// personal words say nothing.
    public static func language(before text: String?, languagesOf: (String) -> SwipeLanguages?) -> SwipeLanguages? {
        guard let text, !text.isEmpty else { return nil }
        // Only the end of the text matters, and it keeps this quick in a long message.
        let tail = text.suffix(120)
        var english = 0, spanish = 0
        var words: [Substring] = []
        var marks = false
        for piece in tail.split(whereSeparator: { !Letters.isWordCharacter($0) }).suffix(reach) {
            words.append(piece)
        }
        if var from = words.first?.startIndex {
            // The mark that opens the first of them stands right before it.
            if from > tail.startIndex { from = tail.index(before: from) }
            marks = tail[from...].contains { "¿¡".contains($0) }
        }
        for word in words {
            if word.contains(where: { "áéíóúüñÁÉÍÓÚÜÑ".contains($0) }) {
                spanish += 1
                continue
            }
            guard let languages = languagesOf(String(word)), !languages.contains(.own) else { continue }
            let isEnglish = languages.contains(.english), isSpanish = languages.contains(.spanish)
            if isEnglish, !isSpanish { english += 1 }
            if isSpanish, !isEnglish { spanish += 1 }
        }
        if marks { spanish += 1 }
        if english > spanish { return .english }
        if spanish > english { return .spanish }
        return nil
    }
}

/// The word a swipe just typed, while the text field still shows it right before the cursor: the bar
/// offers the other words the swipe could have meant, and delete takes the whole word away.
public struct SwipedWord: Equatable, Sendable {
    /// The word as it was put in the field.
    public let word: String
    /// The other words the swipe may have meant, best first, cased like `word`.
    public let alternatives: [String]
    /// The last 40 characters before the cursor right after the word went in.
    let fieldAfter: String
    /// Beta 20: the last 40 characters before the word (its space in): where it was swiped.
    let spot: String
    /// Beta 20: words already turned down at this spot, lowercased: deleted right after a swipe there
    /// (`DeletedSwipes`), or swapped away from in the bar.
    public let heldBack: Set<String>
    /// Beta 20: swiped right after a swipe here was deleted (words were held back): a second try.
    public let secondTry: Bool
    /// Beta 35: the words before changed which word this is (for the counts only).
    public let byContext: Bool
    /// Beta 50: which lists it's in (for the counts only).
    public let languages: SwipeLanguages
    /// Beta 56: swiped with both thumbs (for the counts only).
    public let byThumbs: Bool
    let editCount: Int
    let field: UUID?

    /// `before` is the text before the cursor just before `word` is inserted (any space already in).
    public init(word: String, alternatives: [String], before: String?, editCount: Int, field: UUID?,
                heldBack: Set<String> = [], secondTry: Bool = false, byContext: Bool = false, languages: SwipeLanguages = [],
                byThumbs: Bool = false) {
        self.word = word
        self.byThumbs = byThumbs
        self.languages = languages
        self.alternatives = alternatives
        fieldAfter = String(((before ?? "") + word).suffix(ComposingSession.undoContext))
        spot = String((before ?? "").suffix(ComposingSession.undoContext))
        self.heldBack = heldBack
        self.secondTry = secondTry
        self.byContext = byContext
        self.editCount = editCount
        self.field = field
    }

    /// Nothing typed or deleted since, the same field, and the text before the cursor still ends with
    /// what the swipe left (a refused word, a moved cursor or a field that hides its text all fail).
    public func stillShows(textBefore: String?, editCount: Int, field: UUID?) -> Bool {
        guard editCount == self.editCount, field == self.field, !word.isEmpty else { return false }
        return textBefore.map { String($0.suffix(ComposingSession.undoContext)) } == fieldAfter
    }
}

/// Beta 20: a swiped word deleted right after it went in, and where. Swiped again the same way, the path
/// would give the same word back, and the delete just said it's wrong: the swipe right after the delete,
/// at that very spot (the same field, the same text before it, nothing typed since but the letter the
/// swiping finger typed as it landed), doesn't give it first. Not taken out: with nothing else near its
/// path it's still given (the bar's places go to the other words first). A second try deleted too holds
/// back both. Memory only, gone with the keyboard; the word typed instead is learned like any other.
public struct DeletedSwipes: Equatable, Sendable {
    /// The deleted words, lowercased.
    public private(set) var words: Set<String> = []
    /// What the bar offered beside them, lowercased (for the counts: was the wanted word there?).
    public private(set) var offered: Set<String> = []
    private var spot = ""
    private var field: UUID?
    private var editCount = 0

    public init() {}

    /// Delete took `swiped` away at once; `editCount` is the keyboard's count of its edits after the
    /// delete. True if that word was itself a second try (`SwipedWord.secondTry`). Words it held back,
    /// and a word swapped away from in the bar, stay held back with it.
    @discardableResult
    public mutating func add(_ swiped: SwipedWord, editCount: Int) -> Bool {
        let again = swiped.secondTry
        words = swiped.heldBack.union([swiped.word.lowercased()])
        offered = Set(swiped.alternatives.map { $0.lowercased() }).union(again ? offered : []).subtracting(words)
        spot = swiped.spot
        field = swiped.field
        self.editCount = editCount
        return again
    }

    /// The words not to give first for a swipe whose word will follow `before` (the text before the
    /// cursor once the swipe's space is in; nil, as iOS may give for an empty field, counts as empty, as
    /// it does in `SwipedWord`) in `field`, `editCount` being the keyboard's count now: none anywhere
    /// else, or once anything else was typed.
    public func demoted(before: String?, field: UUID?, editCount: Int) -> Set<String> {
        guard !words.isEmpty, field == self.field, editCount >= self.editCount, editCount - self.editCount <= 1,
              (before ?? "").suffix(ComposingSession.undoContext) == spot else { return [] }
        return words
    }
}

/// The counts of one keyboard showing: how many, never which words or where the finger went.
public struct SwipeCounts: Equatable, Sendable {
    /// Fingers that left their key far enough to count as swiping.
    public private(set) var started = 0
    /// Beta 46: how long after its finger landed each of them did: under 60, 100 and 150 ms, and later. That's how far the
    /// swipe's sound comes behind its letter's.
    public private(set) var startedWithin = [0, 0, 0, 0]
    static let startLimits = [0.06, 0.1, 0.15]
    /// Swipes that typed a word.
    public var typed = 0
    /// Swipes no word fitted: the keyboard did what a tap would have.
    public var unread = 0
    /// Swipes given up because another finger landed.
    public var interrupted = 0
    /// Swiped words deleted right after (the whole word, with one press of delete).
    public var deleted = 0
    /// Swiped words swapped for another word from the bar.
    public var swapped = 0
    /// Swipes whose first letter, typed when the finger landed, couldn't be taken back safely.
    public var letterStayed = 0
    /// Swipes of at most two keys' length that typed a word (the ones a sloppy tap could cause).
    public var short = 0
    /// The longest a swipe took to read, in milliseconds.
    public var slowestMilliseconds = 0.0
    /// Beta 20: swipes whose first word the words before them changed.
    public var changedByContext = 0
    /// Beta 20: swipes at the spot a swiped word had just been deleted from (`DeletedSwipes`), how many
    /// of them typed a word the bar had offered beside the deleted one, and swiped words deleted at a
    /// spot where one had been deleted already.
    public var again = 0
    public var againOffered = 0
    public var deletedAgain = 0
    /// Beta 21, with FUTO Swipe picked: swipes its network read (each counted whether it then typed a word
    /// or not), swipes the classic reader read because FUTO Swipe wasn't ready (still loading, or it
    /// couldn't load), and swipes the classic reader read because the network gave nothing back.
    public var byNetwork = 0
    public var networkNotReady = 0
    public var networkFailed = 0
    /// Beta 35: how much of the typed word the finger traced (all of it; at least the setting's share; less, typed as
    /// the reader's own best), words the words before picked that were turned down right after (deleted, or swapped in
    /// the bar), and swipes where the words before wanted only words that weren't traced enough, so the line's own word
    /// was typed.
    public var tracedAll = 0
    public var tracedEnough = 0
    public var tracedLess = 0
    public var contextDeleted = 0
    public var heldToLine = 0
    /// Beta 50: the words typed, and those turned down right after (deleted, or swapped in the bar), by the list they're in:
    /// Spanish only, English only, both or the user's own. And words typed that only the user's own typing knows
    /// (`SwipeHabits.words`).
    public private(set) var typedBy = [0, 0, 0]
    public private(set) var turnedDownBy = [0, 0, 0]
    public var onlyHis = 0
    /// Beta 56: words begun with both thumbs, those that typed a word, the strokes in them and how many were taps, and those
    /// turned down right after (deleted, or swapped in the bar).
    public var thumbWords = 0
    public var thumbTyped = 0
    public var thumbStrokes = 0
    public var thumbTaps = 0
    public var thumbTurnedDown = 0

    public init() {}

    private static func place(_ languages: SwipeLanguages) -> Int {
        let spanish = languages.contains(.spanish), english = languages.contains(.english)
        return spanish == english ? 2 : spanish ? 0 : 1
    }

    public mutating func typed(_ languages: SwipeLanguages) { typedBy[Self.place(languages)] += 1 }
    public mutating func turnedDown(_ languages: SwipeLanguages) { turnedDownBy[Self.place(languages)] += 1 }

    /// A finger counts as swiping from now on, `wait` seconds after it landed.
    public mutating func start(after wait: TimeInterval) {
        started += 1
        startedWithin[Self.startLimits.firstIndex { wait < $0 } ?? Self.startLimits.count] += 1
    }

    public var line: String? {
        guard started > 0 || thumbWords > 0 else { return nil }
        return "\(started) swipes: \(typed) typed a word (\(short) of them two keys or shorter), "
            + "\(unread) fitted no word, \(interrupted) ended by another finger, \(deleted) deleted right after, "
            + "\(swapped) swapped from the bar, \(letterStayed) left their first letter as typed; "
            + "\(changedByContext) changed by the words before; \(again) swiped again where one was just deleted "
            + "(\(againOffered) of them a word the bar had offered), \(deletedAgain) deleted again; "
            + "\(byNetwork) read by the neural reader, \(networkNotReady) by the classic reader while the neural one wasn't ready, "
            + "\(networkFailed) when its network failed; "
            + "traced: \(tracedAll) all, \(tracedEnough) enough, \(tracedLess) less; \(contextDeleted) of those the words before "
            + "changed turned down (deleted or swapped), \(heldToLine) kept to the line (the words before wanted a word traced too little); "
            + String(format: "slowest read %.1f ms", slowestMilliseconds)
            + "; began under 60 ms after the finger landed: \(startedWithin[0]), under 100: \(startedWithin[1]), under 150: "
            + "\(startedWithin[2]), later: \(startedWithin[3])"
            + "; turned down of typed: Spanish \(turnedDownBy[0]) of \(typedBy[0]), English \(turnedDownBy[1]) of \(typedBy[1]), "
            + "in both \(turnedDownBy[2]) of \(typedBy[2]); \(onlyHis) learned words no list has"
            + "; with both thumbs: \(thumbWords) words, \(thumbTyped) typed, \(thumbTurnedDown) turned down, \(thumbStrokes) strokes "
            + "(\(thumbTaps) of them taps)"
    }
}

extension SwipeLexicon {
    /// The user's own words as a list a swipe can type. Each counts as an everyday word (no more: where one of
    /// the user's words traces the same path as a commoner one, the commoner one is typed and the user's is
    /// offered in the bar). Phrases and anything with a character that has no key are left out. Beta 50:
    /// `habits`: words no list has that the user writes (`SwipeHabits.words`), each as common as the user makes
    /// it.
    public static func own(_ words: some Sequence<String>, habits: [SwipeWord] = [], keys: SwipeKeys = .qwerty) -> SwipeLexicon {
        // Accents as one character each ("é", not "e" and a mark), as the keys type them: the word then
        // counts, and deletes, as it looks.
        SwipeLexicon(words: words.map {
            SwipeWord($0.precomposedStringWithCanonicalMapping, frequency: ownFrequency, languages: .own)
        } + habits, keys: keys)
    }

    /// Where the personal words sit on the word lists' 0–255 scale: with "chivo" (90) and "vos"
    /// (98).
    public static let ownFrequency: UInt8 = 100
}
