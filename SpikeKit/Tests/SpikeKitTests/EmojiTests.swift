import XCTest
@testable import SpikeKit

final class EmojiCatalogTests: XCTestCase {
    private var all: [String] { EmojiCategory.allCases.flatMap(EmojiCatalog.emoji(in:)) }

    func test_categories_inApplesOrder() {
        XCTAssertEqual(EmojiCategory.allCases.map(\.title),
                       ["Smileys & People", "Animals & Nature", "Food & Drink", "Activity", "Travel & Places",
                        "Objects", "Symbols", "Flags"])
        XCTAssertTrue(EmojiCategory.allCases.allSatisfy { !EmojiCatalog.emoji(in: $0).isEmpty })
    }

    /// Unicode 16.0's fully-qualified emoji, without skin-tone variants or components: 1,906.
    func test_everyEmoji_once_andEachIsOneCharacter() {
        XCTAssertEqual(all.count, 1906)
        XCTAssertEqual(Set(all).count, all.count, "an emoji in two places")
        let notOne = all.filter { $0.count != 1 }
        XCTAssertTrue(notOne.isEmpty, "more than one character: \(notOne.prefix(5))")
    }

    func test_noSkinTonesOrComponents() {
        let tones = 0x1F3FB...0x1F3FF
        XCTAssertFalse(all.contains { $0.unicodeScalars.contains { tones.contains(Int($0.value)) } })
        XCTAssertFalse(all.contains("🦰"), "hair components are left out")
    }

    func test_filedLikeApple() {
        func category(of emoji: String) -> EmojiCategory? {
            EmojiCategory.allCases.first { EmojiCatalog.emoji(in: $0).contains(emoji) }
        }
        XCTAssertEqual(EmojiCatalog.emoji(in: .smileysAndPeople).first, "😀")
        XCTAssertEqual(category(of: "🙏"), .smileysAndPeople)
        XCTAssertEqual(category(of: "👕"), .smileysAndPeople, "clothing ends Smileys & People")
        XCTAssertEqual(category(of: "❤️"), .symbols, "hearts open Symbols")
        XCTAssertEqual(EmojiCatalog.emoji(in: .symbols).first, "💌")
        XCTAssertEqual(category(of: "✝️"), .symbols)
        XCTAssertEqual(category(of: "📖"), .objects)
        XCTAssertEqual(category(of: "🫓"), .foodAndDrink)
        XCTAssertEqual(category(of: "⚽"), .activity)
        XCTAssertEqual(category(of: "🇸🇻"), .flags)
        XCTAssertEqual(category(of: "🫩"), .smileysAndPeople, "Unicode 16.0 is in")
    }
}

final class EmojiRecentsTests: XCTestCase {
    func test_use_movesToTheFront_once() {
        var recents = EmojiRecents()
        recents.use("😀")
        recents.use("🙏")
        recents.use("😀")
        XCTAssertEqual(recents.items, ["😀", "🙏"])
        recents.use("")
        XCTAssertEqual(recents.items, ["😀", "🙏"])
    }

    func test_keepsTheLast30() {
        var recents = EmojiRecents()
        let many = Array(EmojiCatalog.emoji(in: .animalsAndNature).prefix(35))
        many.forEach { recents.use($0) }
        XCTAssertEqual(recents.items.count, EmojiRecents.limit)
        XCTAssertEqual(recents.items.first, many.last)
        XCTAssertFalse(recents.items.contains(many[0]))
    }

    func test_savedAndLoaded_andCleared() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SpikeKitTests-\(UUID().uuidString)"))
        XCTAssertEqual(EmojiRecents.load(from: defaults).items, [])
        var recents = EmojiRecents()
        recents.use("🙏")
        recents.use("🇸🇻")
        recents.save(to: defaults)
        XCTAssertEqual(EmojiRecents.load(from: defaults).items, ["🇸🇻", "🙏"])
        EmojiRecents.clear(in: defaults)
        XCTAssertEqual(EmojiRecents.load(from: defaults).items, [])
    }

    func test_load_dropsDuplicatesAndEmpties_andCapsTheList() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SpikeKitTests-\(UUID().uuidString)"))
        defaults.set(["😀", "", "😀", "🙏"] + Array(repeating: "x", count: 3)
                     + EmojiCatalog.emoji(in: .flags).prefix(40), forKey: "emojiRecents")
        let loaded = EmojiRecents.load(from: defaults).items
        XCTAssertEqual(Array(loaded.prefix(3)), ["😀", "🙏", "x"])
        XCTAssertEqual(loaded.count, EmojiRecents.limit)
    }
}
