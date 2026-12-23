import Foundation

/// The emoji panel's "Frequently used": the emoji picked last, newest first, like Apple's. Kept in the
/// keyboard's settings on this iPhone only; never logged or sent.
public struct EmojiRecents: Equatable, Sendable {
    public static let limit = 30
    static let defaultsKey = "emojiRecents"

    public private(set) var items: [String]

    public init(items: [String] = []) {
        var seen: Set<String> = []
        self.items = Array(items.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Self.limit))
    }

    /// An emoji was picked: it moves to the front.
    public mutating func use(_ emoji: String) {
        guard !emoji.isEmpty else { return }
        items.removeAll { $0 == emoji }
        items.insert(emoji, at: 0)
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
    }

    public static func load(from defaults: UserDefaults) -> EmojiRecents {
        EmojiRecents(items: defaults.stringArray(forKey: defaultsKey) ?? [])
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(items, forKey: Self.defaultsKey)
    }

    /// Forgets every emoji (the keyboard's settings can offer this).
    public static func clear(in defaults: UserDefaults) {
        defaults.removeObject(forKey: defaultsKey)
    }
}
