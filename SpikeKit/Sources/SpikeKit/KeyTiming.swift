import Foundation

/// When a key acts: the moment the finger lands, or when it lifts.
///
/// Builds 4 and 5 acted on lift. `touch` is the default now, so the next key can follow at once;
/// `lift` stays as a setting to compare.
public enum KeyTiming: String, CaseIterable, Codable, Sendable {
    case touch, lift

    public static let standard: KeyTiming = .touch
    static let defaultsKey = "keyTiming"

    public var title: String {
        switch self {
        case .touch: return "On touch"
        case .lift: return "On lift"
        }
    }

    /// Whether a key of this kind acts the moment its finger lands:
    /// - shift and delete always do;
    /// - return never does: it acts when its finger lifts, or when the next key lands (any key still
    ///   held is finished then, so fast typing keeps its order); the globe is iOS's own button;
    /// - the hide key never does (beta 55): it puts the keyboard away when its own finger lifts, and the next
    ///   key landing (any but shift) cancels it instead, as the emoji key did in its place (build 11);
    /// - the emoji panel's ABC follows the 123/ABC keys' rule;
    /// - letters, digits, symbols, space and 123/ABC/#+= do with `touch`, except in password and code
    ///   fields: those hide their text, so a letter couldn't safely be swapped for the accent picked from
    ///   its hold menu, and keys there act on lift.
    public func actsOnTouch(_ kind: KeyKind, inPrivateField: Bool) -> Bool {
        switch kind {
        case .shift, .delete: return true
        case .returnKey, .globe, .hide: return false
        case .character, .space, .page: return self == .touch && !inPrivateField
        }
    }

    public static func load(from defaults: UserDefaults) -> KeyTiming {
        defaults.string(forKey: defaultsKey).flatMap(KeyTiming.init(rawValue:)) ?? .standard
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

/// What a key typed the moment its finger landed, and what the field should show right after it. The
/// letter can be taken back later, when an accent picked from the key's hold menu replaces it, but only
/// while the field shows exactly what the key left there. (Since build 10 iOS cancelling the touch
/// leaves it typed.)
public struct TypedOnTouch: Equatable, Sendable {
    /// What the key typed: a letter, digit, symbol or space.
    public let text: String
    /// The key's own edits, in order: usually one insert, but punctuation can apply a correction too.
    public let edits: [TextEdit]
    /// The last 40 characters before the cursor right after the key, worked out from the field before
    /// it and the key's own edits, never read back: a field that refused the letter doesn't match.
    public let fieldAfter: String
    /// The keyboard's edit count right after the key: any later edit, by any key, makes it stale.
    public let editCount: Int
    /// The text field it typed into (`documentIdentifier`).
    public let field: UUID?
    /// Build 32: the edits that take all of the key's own edits back (a space's double-space period or the
    /// correction it applied included), worked out from the field before the key; nil when the field didn't
    /// show the text a delete removed. Holds typed text: in memory only, never logged.
    public let undo: [TextEdit]?

    public init(text: String, before: String?, edits: [TextEdit], editCount: Int, field: UUID?) {
        var after = before ?? ""
        var undo: [TextEdit]? = []
        for edit in edits {
            switch edit {
            case .insert(let inserted):
                after += inserted
                undo?.append(.deleteBackward(inserted.count))
            case .deleteBackward(let count):
                let removed = min(max(count, 0), after.count)
                if removed < count { undo = nil } else { undo?.append(.insert(String(after.suffix(removed)))) }
                after.removeLast(removed)
            }
        }
        self.text = text
        self.edits = edits
        fieldAfter = String(after.suffix(ComposingSession.undoContext))
        self.editCount = editCount
        self.field = field
        self.undo = undo.map { Array($0.reversed()) }
    }

    /// Nothing typed or deleted since, the same field, and the text before the cursor ends exactly as
    /// right after the key (a refused letter, a moved cursor or a field that hides its text all fail).
    public func stillShows(textBefore: String?, editCount: Int, field: UUID?) -> Bool {
        guard editCount == self.editCount, field == self.field, !text.isEmpty, fieldAfter.hasSuffix(text) else {
            return false
        }
        return textBefore.map { String($0.suffix(ComposingSession.undoContext)) } == fieldAfter
    }

    /// The key only inserted what it typed (no correction came with it). The log's count of letters
    /// the field showed at once reads it. (Until build 10 a cancelled touch took back only this kind.)
    public var isPlainInsert: Bool { edits == [.insert(text)] }
}
