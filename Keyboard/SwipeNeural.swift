import QuartzCore
import SpikeKit
import SwipeNet

/// Beta 21: what FUTO Swipe needs, read once per keyboard process, off the main thread: its network
/// (`futo-swipe.pte`, FUTO's own int8 export, with its licence in `futo-swipe-LICENSE.txt`) and the tree
/// of the word list's paths (`swipe-trie.bin`, made on the Mac from swipe-words.bin and mapped, not
/// copied). A tree missing, damaged or made from another list (its path checksum) leaves the classic
/// reader reading swipes; the log says which.
enum SwipeNeural {
    /// The parts, used on the main thread only (the network isn't safe on two at once).
    final class Parts {
        let network: SwipeNetwork
        let trie: SwipeTrie
        let words: SwipeLexicon

        init(network: SwipeNetwork, trie: SwipeTrie, words: SwipeLexicon) {
            self.network = network
            self.trie = trie
            self.words = words
        }
    }

    private static let queue = DispatchQueue(label: "swipe-neural", qos: .userInitiated)
    private static var loaded: Parts?
    private static var waiting: [(Parts?, String?) -> Void] = []
    private static var isLoading = false
    private static var failed = false

    /// The parts when they're already read (nil while loading, or if they couldn't be).
    static var ready: Parts? { loaded }

    /// Calls back on the main thread with the parts for `words` (nil if a file is missing or damaged, or
    /// the network won't load) and, the first time only, a line for the log (counts and times only).
    static func load(for words: SwipeLexicon, _ done: @escaping (Parts?, String?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if let loaded, loaded.words === words { return done(loaded, nil) }
        if failed { return done(nil, nil) }
        waiting.append(done)
        guard !isLoading else { return }
        isLoading = true
        queue.async {
            let began = CACurrentMediaTime()
            var parts: Parts?
            var note: String
            let bundle = Bundle(for: SwipeTrailView.self)
            do {
                guard let model = bundle.path(forResource: "futo-swipe", ofType: "pte") else {
                    throw Problem.missing("the network")
                }
                guard let url = bundle.url(forResource: "swipe-trie", withExtension: "bin") else {
                    throw Problem.missing("the word tree")
                }
                // The tree first: it's quicker, and without it the network is no use. Never built here
                // instead: the whole list's tree would take tens of MB of the keyboard's memory.
                guard let data = try? Data(contentsOf: url, options: .alwaysMapped), let tree = SwipeTrie(data: data) else {
                    throw Problem.tree("is damaged")
                }
                guard tree.matches(words) else { throw Problem.tree("was made from another word list") }
                let treeMs = (CACurrentMediaTime() - began) * 1000
                let network = try SwipeNetwork(modelAt: model, keys: words.keys)
                let allMs = (CACurrentMediaTime() - began) * 1000
                parts = Parts(network: network, trie: tree, words: words)
                note = "Neural swipe: network read in " + String(format: "%.0f ms", allMs - treeMs)
                    + ", word tree (\(tree.nodeCount) nodes) mapped, checked in " + String(format: "%.0f ms", treeMs)
                    + ", " + String(format: "%.0f ms in all", allMs)
            } catch Problem.missing(let what) {
                note = "Neural swipe: \(what) isn't in the keyboard; the classic reader reads swipes"
            } catch Problem.tree(let what) {
                note = "Neural swipe: the word tree \(what); the classic reader reads swipes"
            } catch {
                note = "Neural swipe: the network didn't load; the classic reader reads swipes"
            }
            DispatchQueue.main.async {
                loaded = parts
                failed = parts == nil
                isLoading = false
                let callbacks = waiting
                waiting = []
                for (index, callback) in callbacks.enumerated() { callback(parts, index == 0 ? note : nil) }
            }
        }
    }

    private enum Problem: Error {
        case missing(String)
        case tree(String)
    }
}
