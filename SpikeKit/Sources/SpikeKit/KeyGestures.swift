import Foundation

/// Build 32: the space bar held down moves the cursor, like Apple's keyboard (and Raycast's). The finger's
/// sideways travel turns into character steps. A keyboard can move the cursor only sideways, a character at a
/// time (`adjustTextPosition`): it can't see where the app wraps its lines, so there's no up and down.
/// One step is one character as Swift counts them (an emoji, even a family of them, is one): measured on the
/// iOS 27.2 simulator (`adjustTextPosition(byCharacterOffset: -1)` crossed 😀 and 👨‍👩‍👧 whole).
public struct CursorDrag: Equatable, Sendable {
    /// Finger travel for one character at a slow, careful pace (about a letter's width in a text field).
    public static let pointsPerCharacter = 9.0

    private var lastX: Double
    private var lastTime: TimeInterval
    /// Part of a character not moved yet: it carries over, so slow travel still moves.
    private var remainder = 0.0
    /// The finger's speed, smoothed over a few moves (single moves are a few milliseconds apart, too noisy).
    private var speed = 0.0

    public init(x: Double, time: TimeInterval) {
        lastX = x
        lastTime = time
    }

    /// Faster travel moves further per point, as on a trackpad: ×1 up to 150 pt/s, rising to ×2.5 at 900 pt/s.
    public static func gain(speed: Double) -> Double {
        let slow = 150.0, fast = 900.0
        guard speed > slow else { return 1 }
        return 1 + 1.5 * min(1, (speed - slow) / (fast - slow))
    }

    /// The finger is now at `x`: the whole characters to move the cursor (negative: to the left).
    public mutating func move(toX x: Double, at time: TimeInterval) -> Int {
        let dx = x - lastX
        let dt = max(time - lastTime, 0.004)
        lastX = x
        lastTime = time
        speed = 0.6 * speed + 0.4 * abs(dx) / dt
        // Turning back, the part of a character left over the other way is dropped, so the cursor answers
        // at once.
        if dx != 0, remainder != 0, (dx > 0) != (remainder > 0) { remainder = 0 }
        remainder += dx * Self.gain(speed: speed) / Self.pointsPerCharacter
        let steps = Int(remainder.rounded(.towardZero))
        remainder -= Double(steps)
        return steps
    }

    /// The cursor reached the end of the text: travel past it doesn't build up.
    public mutating func dropRemainder() {
        remainder = 0
    }

    /// Steps kept within the text the field shows on each side of the cursor (nil: the field doesn't say, so
    /// the move is left to it). The field's text is read again for every move: apps give a keyboard only part
    /// of a long text, and more of it once the cursor gets there. Nothing shown on a side may be the end of
    /// what the app shows (a paragraph's start), not of the text: one step is tried there, and a field
    /// ignores a step past its real end.
    public static func clamp(_ steps: Int, before: String?, after: String?) -> Int {
        if steps < 0, let before { return max(steps, before.isEmpty ? -1 : -before.count) }
        if steps > 0, let after { return min(steps, after.isEmpty ? 1 : after.count) }
        return steps
    }
}

/// Build 32: delete held and slid left takes whole words away, one per step; sliding back right puts them
/// back.
public enum WordDelete {
    /// How far the finger slides left before the first word goes, as a share of a key's pitch (at least 14 pt,
    /// so a finger rolling on the key doesn't start it).
    public static let startShare = 0.45
    /// Travel for each further word, as a share of a key's pitch.
    public static let stepShare = 0.8
    /// Back this far past a step's start before that step is undone, so a finger resting on a boundary
    /// doesn't flicker a word in and out.
    public static let hysteresis = 4.0

    /// Where `words` words have gone: the finger's distance left of where it landed.
    public static func boundary(_ words: Int, pitch: Double) -> Double {
        max(14, startShare * pitch) + Double(max(words - 1, 0)) * stepShare * pitch
    }

    /// The words to have taken away with the finger `slidLeft` points left of where it landed (negative: to its
    /// right), given the words taken now.
    public static func words(slidLeft dx: Double, pitch: Double, now current: Int) -> Int {
        var words = max(current, 0)
        while dx >= boundary(words + 1, pitch: pitch) { words += 1 }
        while words > 0, dx < boundary(words, pitch: pitch) - hysteresis { words -= 1 }
        return words
    }

    /// The text before the cursor after `edits` (nil when a delete reaches past what was known).
    public static func replay(_ edits: [TextEdit], on text: String) -> String? {
        var result = text
        for edit in edits {
            switch edit {
            case .insert(let inserted):
                result += inserted
            case .deleteBackward(let count):
                guard count >= 0, count <= result.count else { return nil }
                result.removeLast(count)
            }
        }
        return result
    }

    /// How many characters the last word before the cursor takes, as Option-Delete takes it on a Mac: the
    /// spaces and punctuation after the word go with it ("vive, " is one step), a line break is a step of its
    /// own, and emoji or other symbols go as one run.
    public static func lastWordLength(in text: String) -> Int {
        var index = text.endIndex
        var count = 0
        func previous() -> Character? { index > text.startIndex ? text[text.index(before: index)] : nil }
        func take() {
            index = text.index(before: index)
            count += 1
        }
        while let character = previous(), !character.isNewline, character.isWhitespace || character.isPunctuation { take() }
        guard let last = previous() else { return count }
        if last.isNewline { return count + 1 }
        let isWordish: (Character) -> Bool = { Letters.isWordCharacter($0) || $0.isNumber }
        let wordish = isWordish(last)
        while let character = previous() {
            let sameRun = wordish
                ? isWordish(character)
                : !isWordish(character) && !character.isWhitespace && !character.isPunctuation
            guard sameRun else { break }
            take()
        }
        return count
    }
}

/// Build 32: the counts of one keyboard showing: how often, never what text or where the finger went.
public struct GestureCounts: Equatable, Sendable {
    /// Times the space bar became the cursor pad; moves sent to the field and the characters they crossed.
    public var cursorPads = 0
    public var cursorMoves = 0
    public var cursorCharacters = 0
    /// Moves whose new place the keyboard's copy of the field showed at once (it read a text before them).
    public var cursorChecked = 0
    public var cursorShownAtOnce = 0
    /// Held spaces that stayed typed: the field had changed since (another edit, another field).
    public var cursorSpacesKept = 0
    /// Beta 51: taps on the space bar slower than the user's hold time: the cursor pad had opened, and the space was typed all
    /// the same.
    public var cursorTaps = 0
    /// Fingers that landed while the cursor pad was on (they type nothing).
    public var cursorOtherFingers = 0
    /// Cursor pads ended because iOS no longer had their finger down (its lift never reached the keys).
    public var cursorLostEnds = 0
    /// Delete slides, the words they took and put back, and words the keyboard's copy showed gone at once.
    public var slides = 0
    public var wordsTaken = 0
    public var wordsPutBack = 0
    public var slideChecked = 0
    public var slideShownAtOnce = 0
    /// Slide moves that took no word because the keyboard's copy of the field didn't show the last one gone yet.
    public var slideWaited = 0

    public init() {}

    public var line: String? {
        guard cursorPads + slides > 0 else { return nil }
        var parts: [String] = []
        if cursorPads > 0 {
            parts.append("space-bar cursor \(cursorPads)×: \(cursorMoves) moves, \(cursorCharacters) characters, "
                         + "\(cursorShownAtOnce) of \(cursorChecked) moves showed in the field at once"
                         + (cursorSpacesKept > 0 ? ", \(cursorSpacesKept) held spaces stayed typed" : "")
                         + (cursorTaps > 0 ? ", \(cursorTaps) were slow taps that typed their space" : "")
                         + (cursorOtherFingers > 0 ? ", \(cursorOtherFingers) other fingers typed nothing" : "")
                         + (cursorLostEnds > 0 ? ", \(cursorLostEnds) ended with no lift seen" : ""))
        }
        if slides > 0 {
            parts.append("delete slides \(slides)×: \(wordsTaken) words taken, \(wordsPutBack) put back, "
                         + "\(slideShownAtOnce) of \(slideChecked) words showed gone at once"
                         + (slideWaited > 0 ? ", \(slideWaited) moves waited for the field" : ""))
        }
        return "Key gestures (counts only): " + parts.joined(separator: "; ")
    }
}

/// Build 33: how delete's slide looks.
public enum DeleteSlideLook: String, CaseIterable, Sendable {
    /// A see-through red pill over the keys it passes, from the finger to the red key (build 32).
    case tint
    /// A code diff: a red hairline round the keys, the words above as a deleted line (`−2  vive, amén.`).
    case diff
    /// A terminal: a neon hairline round the keys, `rm vive, amén.` above with a blinking block cursor.
    case terminal
    /// A HUD: a ruler with a tick where each word goes, a ring filling toward the next word round the count.
    case hud
    /// Vim: the keys highlighted and underlined like a visual selection, a statusline (`DEL  d2b  …`).
    case vim
    /// A stack: each word pushed on a stack of frames above the key; sliding back pops them.
    case stack
    /// A design tool's redline: the keys selected with round handles, named by the words, the slide measured.
    case redline
    /// A hex dump: viewfinder corners round the keys, the bytes taken in hex.
    case hex
    /// Python: square brackets round the keys, `del words[-2:]  # vive, amén.`
    case code
    /// A Mac power user's: each key outlined, the shortcut (⌥⌫) times the words.
    case keycaps
    /// A command line's progress: steps marked on the band, a spinner and a bar filling toward the next word.
    case progress
    /// LEDs: the band a strip of red LEDs, the count on a dot-matrix display.
    case led
    /// A circuit board: a trace lit from the finger to the key, a via per word, the words on a chip.
    case circuit
    /// A CRT: scanlines and glow over the keys, the words in capitals on a flickering phosphor screen.
    case crt

    public var title: String {
        switch self {
        case .tint: return "See-through"
        case .diff: return "Diff"
        case .terminal: return "Terminal"
        case .hud: return "HUD"
        case .vim: return "Vim"
        case .stack: return "Stack"
        case .redline: return "Redline"
        case .hex: return "Hex"
        case .code: return "Code"
        case .keycaps: return "Keycaps"
        case .progress: return "Progress"
        case .led: return "LED"
        case .circuit: return "Circuit"
        case .crt: return "CRT"
        }
    }

    /// How far toward taking the next word a slide is, 0–1, given the words taken (`WordDelete` steps).
    public static func progress(slidLeft dx: Double, words: Int, pitch: Double) -> Double {
        let from = words == 0 ? 0 : WordDelete.boundary(words, pitch: pitch)
        let to = WordDelete.boundary(words + 1, pitch: pitch)
        return min(1, max(0, (dx - from) / (to - from)))
    }
}
