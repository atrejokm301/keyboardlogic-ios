import QuartzCore
import SpikeKit
import UIKit

/// Beta 53: the keyboard's own dictionary (`KeyboardDictionary`), in the place of Apple's UITextChecker, read once per keyboard
/// process and off the main thread: the word list (`SwipeWords`), the tree of its words (`swipe-trie.bin`) and the words it only
/// recognises (`known-words.txt`). All are mapped, not copied. The neural swipe reader searches the same tree.
///
/// Without the list or its tree there is no autocorrect (the user's own words and text replacements still work), and the classic
/// reader reads swipes. Without the known words, names and shorthand are easier to change; the log says which.
enum KeyboardWords {
    private static let queue = DispatchQueue(label: "keyboard-words", qos: .userInitiated)
    private static var loaded: KeyboardDictionary?
    private static var waiting: [(KeyboardDictionary?, String?) -> Void] = []
    private static var isLoading = false
    private static var failed = false

    /// Calls back on the main thread with the dictionary (nil if a file is missing or damaged) and, the first time only, a line
    /// for the log (counts and times only).
    static func load(_ done: @escaping (KeyboardDictionary?, String?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if let loaded { return done(loaded, nil) }
        if failed { return done(nil, nil) }
        waiting.append(done)
        guard !isLoading else { return }
        isLoading = true
        SwipeWords.load { words, wordsNote in
            queue.async {
                let began = CACurrentMediaTime()
                let (dictionary, told) = words.map(make) ?? (nil, "no word list")
                let note = (wordsNote.map { $0 + "; " } ?? "") + (dictionary == nil ? "Autocorrect is off: \(told)"
                    : "Autocorrect: the keyboard's own dictionary, \(told), " + String(format: "%.0f ms", (CACurrentMediaTime() - began) * 1000))
                DispatchQueue.main.async {
                    loaded = dictionary
                    failed = dictionary == nil
                    isLoading = false
                    let callbacks = waiting
                    waiting = []
                    for (index, callback) in callbacks.enumerated() { callback(dictionary, index == 0 ? note : nil) }
                }
            }
        }
    }

    private static func make(_ words: SwipeLexicon) -> (KeyboardDictionary?, String) {
        let bundle = Bundle(for: SwipeTrailView.self)
        func read(_ name: String, _ type: String) -> Data? {
            bundle.url(forResource: name, withExtension: type).flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
        }
        // Never built here instead: the whole list's tree would take tens of MB of the keyboard's memory.
        guard let data = read("swipe-trie", "bin") else { return (nil, "the word tree isn't in the keyboard") }
        guard let tree = SwipeTrie(data: data) else { return (nil, "the word tree is damaged") }
        guard tree.matches(words) else { return (nil, "the word tree was made from another word list") }
        let known = read("known-words", "txt").flatMap(KnownWords.init(data:))
        guard let dictionary = KeyboardDictionary(words: words, tree: tree, known: known) else { return (nil, "the word tree doesn't fit the list") }
        return (dictionary, "\(words.wordCount) words in a tree of \(tree.nodeCount), "
            + (known.map { "\($0.count) more it only recognises" } ?? "none it only recognises (known-words.txt is missing or damaged)"))
    }
}
