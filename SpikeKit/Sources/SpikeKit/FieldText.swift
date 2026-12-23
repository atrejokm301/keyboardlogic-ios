/// The text around the cursor as the keyboard last read it, and what it becomes as the keyboard types. Used only while iOS
/// is replacing its own copy (the keyboard's `TextFieldGate`), when that copy mustn't be touched.
///
/// The same rules as iOS's copy: typing takes the place of a selection and lands before the cursor, and delete takes the
/// selection or else one character. In memory only, never logged.
public struct FieldText: Equatable, Sendable {
    public var before: String?
    public var after: String?
    public var selected: String?

    public init(before: String? = nil, after: String? = nil, selected: String? = nil) {
        self.before = before
        self.after = after
        self.selected = selected
    }

    public mutating func insert(_ text: String) {
        selected = nil
        before = (before ?? "") + text
    }

    public mutating func deleteBackward() {
        if selected?.isEmpty == false {
            selected = nil
        } else if before?.isEmpty == false {
            before?.removeLast()
        }
    }

    /// The cursor moved by this many characters (negative: to the left), as far as the text known here goes.
    public mutating func move(by offset: Int) {
        selected = nil
        if offset < 0, let text = before {
            let moved = text.suffix(-offset)
            before = String(text.dropLast(moved.count))
            after = moved + (after ?? "")
        } else if offset > 0, let text = after {
            let moved = text.prefix(offset)
            after = String(text.dropFirst(moved.count))
            before = (before ?? "") + moved
        }
    }
}
