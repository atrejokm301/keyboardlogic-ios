import XCTest
@testable import SpikeKit

/// Beta 21: the swipe files the keyboard ships (Keyboard/swipe-words.bin and the tree FUTO Swipe searches,
/// Keyboard/swipe-trie.bin) against the lists they were made from: every word of the Salvadoran and Bible
/// lists can be swiped, and the order chosen for words that trace one swipe holds.
final class SwipeWordFileTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let lexicon: SwipeLexicon? = (try? Data(contentsOf: root.appendingPathComponent("Keyboard/swipe-words.bin"),
                                                   options: .alwaysMapped)).flatMap { SwipeLexicon(data: $0) }
    static let byText: [String: SwipeWord] = Dictionary((lexicon?.allWords ?? []).map { ($0.text, $0) },
                                                        uniquingKeysWith: { first, _ in first })
    static let byPath: [[UInt8]: [SwipeWord]] = {
        guard let lexicon else { return [:] }
        return Dictionary(grouping: lexicon.allWords.filter { lexicon.keys.path(for: $0.text) != nil },
                          by: { lexicon.keys.path(for: $0.text)! })
    }()

    func text(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The words of a list (`word` or `word N` a line, `#` notes).
    func listWords(_ path: String) throws -> [String] {
        try text(path).split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { $0.split(separator: " ").first.map(String.init) }
    }

    func folded(_ word: String) -> String {
        word.lowercased().folding(options: .diacriticInsensitive, locale: nil)
    }

    func hasWrittenAccent(_ word: String) -> Bool {
        word.contains { "áéíóúÁÉÍÓÚ".contains($0) }
    }

    func test_theFilesAreThere_andTheTreeFitsTheWords() throws {
        let lexicon = try XCTUnwrap(Self.lexicon, "Keyboard/swipe-words.bin is missing or damaged")
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Keyboard/swipe-trie.bin"), options: .alwaysMapped)
        let trie = try XCTUnwrap(SwipeTrie(data: data), "Keyboard/swipe-trie.bin is damaged")
        XCTAssertTrue(trie.matches(lexicon), "swipe-trie.bin was made from another swipe-words.bin")
        XCTAssertGreaterThan(lexicon.wordCount, 250_000)
    }

    /// Every single word of the lists, as the app reads them ("?" entries out), with its capitals and
    /// accents, Spanish, and never flagged (a flagged word is never offered in the bar).
    func test_everyWordOfTheLists_canBeSwiped() throws {
        var missing: [String] = [], flagged: [String] = [], notSpanish: [String] = []
        var count = 0
        for list in ["WordLists/salvadoreno.txt", "WordLists/biblia.txt"] {
            for word in PersonalDictionary.parseList(try text(list)) where !word.contains(" ") {
                count += 1
                guard let found = Self.byText[word] else { missing.append(word); continue }
                if found.languages.contains(.flagged) { flagged.append(word) }
                if !found.languages.contains(.spanish) { notSpanish.append(word) }
            }
        }
        XCTAssertGreaterThan(count, 500)
        XCTAssertEqual(missing, [], "not in swipe-words.bin")
        XCTAssertEqual(flagged, [], "flagged in swipe-words.bin")
        XCTAssertEqual(notSpanish, [])
    }

    /// Every vos form and its tú spelling on one swipe: the spelling without a written accent comes first
    /// (sabes before sabés, hace before hacé, fijate before fíjate, llamame before llámame).
    func test_vosForms_theSpellingWithoutAnAccentComesFirst() throws {
        let lexicon = try XCTUnwrap(Self.lexicon)
        var pairs = 0
        var wrong: [String] = []
        for vos in try listWords("SpikeKit/Tests/Data/spanish-vos-forms.txt") {
            let word = try XCTUnwrap(Self.byText[vos], vos)
            let path = try XCTUnwrap(lexicon.keys.path(for: vos))
            for twin in Self.byPath[path] ?? [] where twin.text != vos && twin.languages.contains(.spanish)
                && folded(twin.text) == folded(vos) && hasWrittenAccent(twin.text) != hasWrittenAccent(vos) {
                pairs += 1
                let plain = hasWrittenAccent(vos) ? twin : word, accented = hasWrittenAccent(vos) ? word : twin
                if plain.frequency <= accented.frequency { wrong.append("\(plain.text) \(plain.frequency) ≤ \(accented.text) \(accented.frequency)") }
            }
        }
        XCTAssertGreaterThan(pairs, 30)
        XCTAssertEqual(wrong, [])
        XCTAssertGreaterThan(Self.byText["sabes"]!.frequency, Self.byText["sabés"]!.frequency)
        XCTAssertGreaterThan(Self.byText["fijate"]!.frequency, Self.byText["fíjate"]!.frequency)
        XCTAssertEqual(Self.byText["tenés"]?.frequency, 150, "a vos form with no tú twin counts as a chat word")
    }

    /// The capitals listed in Data/spanish-capitals.txt stay behind their everyday lowercase word (salmos
    /// before Salmos); book and place names whose lowercase twin is only the name come first (Galilea,
    /// Efesios).
    func test_capitals_listedOnesStayBehind_namesComeFirst() throws {
        for capital in try listWords("SpikeKit/Tests/Data/spanish-capitals.txt") {
            let word = try XCTUnwrap(Self.byText[capital], capital)
            let lower = try XCTUnwrap(Self.byText[capital.lowercased()], capital.lowercased())
            XCTAssertLessThan(word.frequency, lower.frequency, capital)
        }
        for (capital, lower) in [("Galilea", "galilea"), ("Efesios", "efesios"), ("Génesis", "génesis"), ("Mejicanos", "mejicanos")] {
            XCTAssertGreaterThan(Self.byText[capital]!.frequency, Self.byText[lower]!.frequency, capital)
        }
        for (capital, lower) in [("Números", "números"), ("Hechos", "hechos"), ("Reyes", "reyes")] {
            XCTAssertLessThan(Self.byText[capital]!.frequency, Self.byText[lower]!.frequency, capital)
        }
    }
}
