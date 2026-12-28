import QuartzCore
import SpikeKit
import SwipeNet

/// Beta 21: what FUTO Swipe needs, read once per keyboard process, off the main thread: its network
/// (`futo-swipe.pte`, FUTO's own int8 export, with its licence in `futo-swipe-LICENSE.txt`). The tree of the word list's paths
/// is the dictionary's (beta 53, `KeyboardWords`; made on the Mac from swipe-words.bin): without it, or if
/// the network won't load, the classic reader reads swipes; the log says which.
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

    /// Calls back on the main thread with the parts for the dictionary's words (nil if the network is missing or won't load) and,
    /// the first time only, a line for the log (times only).
    static func load(for dictionary: KeyboardDictionary, _ done: @escaping (Parts?, String?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if let loaded, loaded.words === dictionary.words { return done(loaded, nil) }
        if failed { return done(nil, nil) }
        waiting.append(done)
        guard !isLoading else { return }
        isLoading = true
        queue.async {
            let began = CACurrentMediaTime()
            var parts: Parts?
            var note: String
            do {
                guard let model = Bundle(for: SwipeTrailView.self).path(forResource: "futo-swipe", ofType: "pte") else { throw Problem.missing }
                let network = try SwipeNetwork(modelAt: model, keys: dictionary.words.keys)
                parts = Parts(network: network, trie: dictionary.tree, words: dictionary.words)
                note = "Neural swipe: network read in " + String(format: "%.0f ms", (CACurrentMediaTime() - began) * 1000)
            } catch Problem.missing {
                note = "Neural swipe: the network isn't in the keyboard; the classic reader reads swipes"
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

    private enum Problem: Error { case missing }
}
