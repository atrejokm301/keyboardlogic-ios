import Foundation

/// Accented letters shown when a key is held, the Spanish ones first (á, é, í, ó, ú); ñ is on n, ¿ on ?, ¡ on !.
/// Where they stand beside a key's symbol: `HoldSymbols.menu`.
public enum AccentVariants {
    private static let table: [String: [String]] = [
        "a": ["á", "à", "ä", "â", "ã", "å"],
        "e": ["é", "è", "ë", "ê"],
        "i": ["í", "ì", "ï", "î"],
        "o": ["ó", "ò", "ö", "ô", "õ"],
        "u": ["ú", "ü", "ù", "û"],
        "n": ["ñ"],
        "c": ["ç"],
        "?": ["¿"],
        "!": ["¡"],
    ]

    public static func variants(for keyID: String, uppercase: Bool) -> [String] {
        let list = table[keyID] ?? []
        return uppercase ? list.map { $0.uppercased() } : list
    }
}

/// Beta 24: every letter key offers a symbol when held, Gboard's map (the top row holds the digits 1–0), and shows it
/// faintly in its corner. Below the top row, keys with accents keep their Spanish letters first: holding a or n and letting
/// go without moving types á or ñ, the symbol one short slide away. Beta 51: on the top row the number comes first, é, ú, í
/// and ó right after it. Beta 52: m has all ten, in two rows (`KeyboardLayout.variantCells`), the period over the key: `: -
/// / & !` above, `¿ ? . , ;` below.
public enum HoldSymbols {
    static let table: [String: [String]] = [
        "q": ["1"], "w": ["2"], "e": ["3"], "r": ["4"], "t": ["5"],
        "y": ["6"], "u": ["7"], "i": ["8"], "o": ["9"], "p": ["0"],
        "a": ["@"], "s": ["#"], "d": ["$"], "f": ["_"], "g": ["&"],
        "h": ["-"], "j": ["+"], "k": ["("], "l": [")"],
        "z": ["*"], "x": ["\""], "c": ["'"], "v": [":"], "b": [";"],
        "n": ["!", "¡"], "m": [".", ",", ";", "?", "¿", ":", "-", "/", "&", "!"],
    ]

    /// Spanish letters stay ahead of a key's symbol.
    private static let spanish: Set<String> = ["á", "é", "í", "ó", "ú", "ü", "ñ"]

    private static let numberRow: Set<String> = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]

    /// The symbol drawn in the key's corner, nil for keys without one: what holding it gives. (A period alone is a speck that
    /// says nothing: m shows two more of its marks.)
    public static func hint(for keyID: String) -> String? { keyID == "m" ? ".,?" : table[keyID]?.first }

    /// What holding the key offers, in order: `[0]` is typed when the finger lets go without moving.
    /// On the top row its number, then its accents. Elsewhere its Spanish letters, then its symbols, then its other
    /// accents: so a key without a Spanish letter gives the symbol in its corner too (c: ' then ç). Letters come in the
    /// case asked for; symbols are never uppercased.
    public static func menu(for keyID: String, uppercase: Bool) -> [String] {
        let accents = AccentVariants.variants(for: keyID, uppercase: false)
        let symbols = table[keyID] ?? []
        let lead = accents.prefix { spanish.contains($0) }.count
        let cased = uppercase ? accents.map { $0.uppercased() } : accents
        if numberRow.contains(keyID) { return symbols + cased }
        return Array(cased.prefix(lead)) + symbols + Array(cased.dropFirst(lead))
    }
}

/// The shift key, as on Apple's keyboard:
/// - one tap gives one capital;
/// - a quick double tap locks caps (also when automatic capitals had already turned shift on);
/// - holding shift while typing capitalises every letter.
public struct ShiftState: Equatable {
    public enum Mode: Equatable, Sendable { case off, once, locked }

    public static let doubleTapWindow: TimeInterval = 0.35

    public private(set) var mode: Mode = .off
    /// Shift is held down: everything typed meanwhile is a capital.
    public private(set) var isHeld = false
    private var lastPress: Date?
    private var typedWhileHeld = false
    /// The user pressed shift since the last edit: automatic capitals leave their choice alone.
    private var userChose = false

    public init() {}

    public var isUppercase: Bool { isHeld || mode != .off }

    /// Shift goes down. A second press within 0.35 s locks caps; otherwise off ↔ one capital.
    /// A press on caps lock turns it off.
    public mutating func press(at now: Date) {
        let quick = lastPress.map { abs(now.timeIntervalSince($0)) <= Self.doubleTapWindow } ?? false
        let before = mode
        switch mode {
        case .off: mode = quick ? .locked : .once
        case .once: mode = quick ? .locked : .off
        case .locked: mode = .off
        }
        // Locking or unlocking ends a double tap: the next press starts over.
        lastPress = before == .locked || mode == .locked ? nil : now
        isHeld = true
        typedWhileHeld = false
        userChose = true
    }

    /// Shift comes up. If letters were typed while it was held, it worked like a held key: off again.
    public mutating func release() {
        isHeld = false
        if typedWhileHeld && mode != .locked {
            mode = .off
        }
    }

    /// A letter was typed: a one-time capital is used up (unless shift is held); caps lock stays.
    /// A press after a letter starts a new double tap.
    public mutating func didType() {
        userChose = false
        lastPress = nil
        if isHeld {
            typedWhileHeld = true
        } else if mode == .once {
            mode = .off
        }
    }

    /// Space, return, delete, or a character on the 123 pages: automatic capitals decide again.
    public mutating func didEdit() {
        userChose = false
        lastPress = nil
    }

    /// Automatic capitals (start of a sentence) never override caps lock, a held shift, or a shift
    /// the user pressed since the last edit.
    public mutating func setAutomatic(_ capitalize: Bool) {
        guard mode != .locked, !isHeld, !userChose else { return }
        mode = capitalize ? .once : .off
    }
}

/// How the text field wants capitals, mirrored from UIKit so the rules can be tested on the Mac.
public enum AutoCapMode: Sendable {
    case off, words, sentences, allCharacters
}

public enum AutoCapitalization {
    /// Opening marks that don't end a sentence's start: "¿Qué", "¡Hola", "(Sí".
    private static let openers: Set<Character> = ["¿", "¡", "\"", "“", "'", "‘", "(", "["]

    /// Whether the next letter should be a capital, given the text before the cursor.
    public static func shouldCapitalize(before: String?, mode: AutoCapMode) -> Bool {
        switch mode {
        case .off:
            return false
        case .allCharacters:
            return true
        case .words, .sentences:
            var text = Substring(before ?? "")
            while let last = text.last, openers.contains(last) { text = text.dropLast() }
            guard let last = text.last else { return true }
            guard last.isWhitespace else { return false }
            if mode == .words { return true }
            while let end = text.last, end.isWhitespace, !end.isNewline { text = text.dropLast() }
            guard let end = text.last else { return true }
            return end.isNewline || ".!?…".contains(end)
        }
    }
}

/// Apple's shortcut: two quick spaces after a word type ". ".
public enum DoubleSpacePeriod {
    public static let window: TimeInterval = 0.6

    /// `before` is the text before the cursor when the second space is tapped (it ends with the first).
    public static func applies(before: String?, lastSpaceAt: Date?, now: Date) -> Bool {
        guard let before, let lastSpaceAt, abs(now.timeIntervalSince(lastSpaceAt)) <= window,
              before.hasSuffix(" "),
              let previous = before.dropLast().last else { return false }
        return previous.isLetter || previous.isNumber || "\"'”’)".contains(previous)
    }
}
