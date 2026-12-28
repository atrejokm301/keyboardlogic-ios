import Foundation
import XCTest
@testable import SpikeKit

/// Beta 53: autocorrect is tested on the very files the keyboard ships (Keyboard/swipe-words.bin, its tree, known-words.txt and
/// the starter file of word pairs), and on small dictionaries made for one test.
enum RealWords {
    private static func file(_ name: String) -> Data? {
        try? Data(contentsOf: SwipeWordFileTests.root.appendingPathComponent("Keyboard/" + name), options: .alwaysMapped)
    }

    static let known: KnownWords? = file("known-words.txt").flatMap(KnownWords.init(data:))
    static let nextWords: NextWordTable? = file("next-words.bin").flatMap { NextWordTable(data: $0) }
    static let dictionary: KeyboardDictionary? = SwipeWordFileTests.lexicon.flatMap { words in
        file("swipe-trie.bin").flatMap { SwipeTrie(data: $0) }.flatMap { KeyboardDictionary(words: words, tree: $0, known: known) }
    }

    /// The corrector as the keyboard sets it up.
    static func corrector(_ keys: LetterKeys, level: CorrectionLevel = .standard, lexicon: UserLexicon = UserLexicon()) -> Autocorrector {
        Autocorrector(dictionary: dictionary, keys: keys, lexicon: lexicon, level: level, nextWords: nextWords)
    }

    /// A dictionary of just these words.
    static func small(english: [String: UInt8] = [:], spanish: [String: UInt8] = [:], known: String? = nil) -> KeyboardDictionary {
        KeyboardDictionary(words: SwipeLexicon(words: english.map { SwipeWord($0.key, frequency: $0.value, languages: .english) }
                                               + spanish.map { SwipeWord($0.key, frequency: $0.value, languages: .spanish) }),
                           known: known.flatMap { KnownWords(data: Data($0.utf8)) })
    }
}

/// Fingers on the keys of one keyboard.
struct TestFingers {
    let layout: KeyboardLayout
    let keys: LetterKeys

    init(width: CGFloat = 440) {
        let metrics = KeyboardMetrics.forSize(.two, width: width, compactHeight: false)
        layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)
        keys = LetterKeys(metrics: metrics)
    }

    /// Taps on the centre of each letter's key, like a careful typist; accents and apostrophes are picked, not tapped.
    func taps(_ word: String) -> [TypedLetter] {
        word.map { character in
            guard !Letters.hasAccent(character), let key = layout.key(id: String(Letters.base(character))) else {
                return TypedLetter(String(character), origin: .exact)
            }
            return TypedLetter(String(character), origin: .touch(CGPoint(x: key.frame.midX, y: key.frame.midY)))
        }
    }
}
