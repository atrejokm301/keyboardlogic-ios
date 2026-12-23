import UIKit
import SpikeKit

/// Build 34: the next-word starter file that ships with the keyboard, read once per keyboard process.
///
/// The file (`next-words.bin`, made on the Mac from Tatoeba's public sentences) is mapped, not copied
/// into memory, and checked once, off the main thread.
enum NextWords {
    private static let queue = DispatchQueue(label: "next-words", qos: .userInitiated)
    private static var loaded: NextWordTable?
    private static var waiting: [(NextWordTable?, String?) -> Void] = []
    private static var isLoading = false
    private static var failed = false

    /// Calls back on the main thread with the file (nil if it's missing or damaged) and, the first time
    /// only, a line for the log (counts and times only).
    static func load(_ done: @escaping (NextWordTable?, String?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if let loaded { return done(loaded, nil) }
        if failed { return done(nil, nil) }
        waiting.append(done)
        guard !isLoading else { return }
        isLoading = true
        queue.async {
            let began = CACurrentMediaTime()
            var table: NextWordTable?
            var note = "Next words: the file isn't in the keyboard"
            if let url = Bundle(for: SuggestionBarView.self).url(forResource: "next-words", withExtension: "bin") {
                if let data = try? Data(contentsOf: url, options: .alwaysMapped), let read = NextWordTable(data: data) {
                    table = read
                    note = "Next words: \(read.wordCount(in: .english)) English and \(read.wordCount(in: .spanish)) Spanish "
                        + "words read in " + String(format: "%.0f ms (%.1f MB file, mapped)",
                                                    (CACurrentMediaTime() - began) * 1000, Double(data.count) / 1_048_576)
                } else {
                    note = "Next words: the file couldn't be read"
                }
            }
            DispatchQueue.main.async {
                loaded = table
                failed = table == nil
                isLoading = false
                let callbacks = waiting
                waiting = []
                for (index, callback) in callbacks.enumerated() { callback(table, index == 0 ? note : nil) }
            }
        }
    }
}

/// Build 34: what the keyboard learned from typing, in `<App Group>/Dictionary/learned-words.plist`: beside
/// the personal dictionary, on this iPhone only. It is left out of iPhone backups, and it isn't in the
/// Library folder (the one with the logs). Only the keyboard reads and writes it.
enum LearnedWordsFile {
    private static let queue = DispatchQueue(label: "learned-words", qos: .utility)
    /// The simulator checks keep the file in a folder of their own.
    static var folderForChecks: URL?

    static func url() -> URL? {
        (folderForChecks ?? MicTestFolders.container()?.appendingPathComponent("Dictionary", isDirectory: true))?
            .appendingPathComponent("learned-words.plist")
    }

    /// A damaged file is moved here (the last one only) rather than lost, then learning starts again.
    private static func damagedURL(_ url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("learned-words-damaged.plist")
    }

    enum Loaded {
        /// What was read (empty when there's no file yet).
        case read(LearnedWords)
        /// The file couldn't be made sense of: it was moved aside and learning starts again.
        case damaged
        /// The file is there but couldn't be read now (or there's no shared folder): nothing is learned
        /// until it can be, so it's never replaced by a near-empty one.
        case notNow
    }

    /// Calls back on the main thread.
    static func load(_ done: @escaping (Loaded) -> Void) {
        guard let url = url() else { return DispatchQueue.main.async { done(.notNow) } }
        queue.async {
            let outcome: Loaded
            if !FileManager.default.fileExists(atPath: url.path) {
                outcome = .read(LearnedWords())
            } else if let data = try? Data(contentsOf: url) {
                if let read = try? PropertyListDecoder().decode(LearnedWords.self, from: data) {
                    outcome = .read(read)
                } else {
                    let aside = damagedURL(url)
                    try? FileManager.default.removeItem(at: aside)
                    try? FileManager.default.moveItem(at: url, to: aside)
                    outcome = .damaged
                }
            } else {
                outcome = .notNow
            }
            DispatchQueue.main.async { done(outcome) }
        }
    }

    /// Written whole, off the main thread, one save at a time.
    static func save(_ learned: LearnedWords) {
        guard let url = url() else { return }
        queue.async {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            guard let data = try? encoder.encode(learned) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.write(to: url, options: .atomic)) != nil else { return }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var marked = url
            try? marked.setResourceValues(values)
        }
    }

    /// "Forget everything": the file goes too, and any damaged copy.
    static func remove() {
        guard let url = url() else { return }
        queue.async {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: damagedURL(url))
        }
    }

    /// Calls back on the main thread once every save and removal asked for so far is done (for the checks).
    static func whenWritten(_ done: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: done) }
    }
}
