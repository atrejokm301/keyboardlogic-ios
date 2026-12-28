import Foundation

/// Beta 53: what kinds of things autocorrect changed while the keyboard was open, and how many of each the user put back. Counts
/// only, never a word: enough to see in the log which kind goes wrong.
public struct CorrectionCounts: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        /// Only accents, apostrophes or capitals.
        case marks
        case nearKey = "a key beside"
        case missing = "a letter missing"
        case extra = "a letter too many"
        case swapped = "two letters swapped"
        case space = "a missed space"
        /// From the table of common misspellings.
        case misspelled = "misspelled"
        /// One of the user's text replacements.
        case shortcut = "text shortcuts"
        /// Two slips or more, and stretched words.
        case more = "more than one slip"

        public static func of(_ typed: String, _ fixed: String, isShortcut: Bool = false) -> Kind {
            if isShortcut { return .shortcut }
            let a = KeyboardDictionary.plain(typed), b = KeyboardDictionary.plain(fixed)
            if a == b { return .marks }
            if CommonMisspellings.fixes[typed.lowercased()] != nil { return .misspelled }
            if fixed.contains(" ") { return .space }
            func without(_ index: Int, _ letters: [Character]) -> [Character] { Array(letters[..<index] + letters[(index + 1)...]) }
            if b.count == a.count + 1, b.indices.contains(where: { without($0, b) == a }) { return .missing }
            if a.count == b.count + 1, a.indices.contains(where: { without($0, a) == b }) { return .extra }
            guard a.count == b.count else { return .more }
            let differ = a.indices.filter { a[$0] != b[$0] }
            if differ.count == 1 { return .nearKey }
            return differ.count == 2 && differ[1] == differ[0] + 1 && a[differ[0]] == b[differ[1]] && a[differ[1]] == b[differ[0]] ? .swapped : .more
        }
    }

    public private(set) var made: [Kind: Int] = [:]
    public private(set) var undone: [Kind: Int] = [:]
    private var last: Kind?

    public init() {}

    public mutating func made(_ kind: Kind) {
        made[kind, default: 0] += 1
        last = kind
    }

    /// The user put the last one back.
    public mutating func undoneLast() {
        guard let last else { return }
        undone[last, default: 0] += 1
        self.last = nil
    }

    /// Nil when nothing was changed.
    public var line: String? {
        guard !made.isEmpty else { return nil }
        return Kind.allCases.compactMap { kind -> String? in
            guard let count = made[kind] else { return nil }
            return "\(kind.rawValue) \(count)" + (undone[kind].map { " (\($0) put back)" } ?? "")
        }.joined(separator: ", ")
    }
}
