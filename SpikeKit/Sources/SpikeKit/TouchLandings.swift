import Foundation

/// Touches iOS handed the keyboard on its keys' area, followed until the keys' code gets them, to count
/// the ones that never do and the ones held back first. Pure bookkeeping on ids and times, so it's tested
/// on the Mac; the typing screen feeds it from a gesture recognizer that sees every touch land
/// (`TouchWitness`). Counts and iOS's class names only: never where a touch was, or which key.
public struct TouchLandings<ID: Hashable> {
    public struct Counts: Equatable, Sendable {
        public var landed = 0
        /// Reached the keys only after something held them back first.
        public var late = 0
        /// Never reached the keys.
        public var lost = 0
        /// Of those: iOS cancelled them, or their end was never seen.
        public var lostCancelled = 0
        public var lostEndUnseen = 0
        /// iOS's recognizers (class names) that had recognized something while a lost touch waited, and
        /// for how many lost touches. A hint, not proof.
        public var recognizedMeanwhile: [String: Int] = [:]

        public init() {}

        /// For the keyboard's touch line.
        public var line: String {
            var text = "\(lost) of \(landed) landings never reached the keys"
            var parts: [String] = []
            if lostCancelled > 0 { parts.append("\(lostCancelled) cancelled") }
            if lostEndUnseen > 0 { parts.append("\(lostEndUnseen) with no end seen") }
            if !parts.isEmpty { text += " (" + parts.joined(separator: ", ") + ")" }
            if !recognizedMeanwhile.isEmpty {
                text += ", while these had recognized: " + recognizedMeanwhile.sorted { $0.key < $1.key }
                    .map { "\($0.key) \($0.value)×" }.joined(separator: ", ")
            }
            if late > 0 { text += "; \(late) reached them late" }
            return text
        }
    }

    private struct Waiting {
        var held = false
        var endedAt: TimeInterval?
        var cancelled = false
        var recognized: Set<String> = []
    }

    /// How long after its end a touch may still reach the keys (iOS hands over a held-back touch right
    /// after its lift).
    public static var grace: TimeInterval { 0.5 }

    private var waiting: [ID: Waiting] = [:]
    public private(set) var counts = Counts()

    public init() {}

    public func isWaiting(_ id: ID) -> Bool {
        waiting[id] != nil
    }

    /// A touch landed on the keys' area. One still waiting under the same id belongs to a touch that's
    /// gone (iOS can give a new touch a finished one's id), so that one never reached the keys.
    public mutating func landed(_ id: ID, at time: TimeInterval) {
        countEnded(before: time - Self.grace)
        if let old = waiting.removeValue(forKey: id) { lose(old) }
        waiting[id] = Waiting()
        counts.landed += 1
    }

    /// The keys' code got the touch.
    public mutating func reachedKeys(_ id: ID) {
        guard let entry = waiting.removeValue(forKey: id) else { return }
        if entry.held { counts.late += 1 }
    }

    /// Looked at once UIKit finished handing out the landing: still waiting means something is holding
    /// it back (or took it). `recognized`: iOS's recognizers that had recognized something by then.
    public mutating func lookedAfterLanding(_ id: ID, recognized: [String]) {
        guard waiting[id] != nil else { return }
        waiting[id]?.held = true
        waiting[id]?.recognized.formUnion(recognized)
    }

    public mutating func ended(_ id: ID, at time: TimeInterval, cancelled: Bool, recognized: [String]) {
        guard waiting[id] != nil else { return }
        waiting[id]?.endedAt = time
        waiting[id]?.cancelled = cancelled
        waiting[id]?.recognized.formUnion(recognized)
    }

    /// The keyboard is closing: every touch still waiting is lost, ended or not.
    public mutating func close() {
        for entry in waiting.values { lose(entry) }
        waiting = [:]
    }

    /// Everything forgotten, the counts too (they've been reported).
    public mutating func reset() {
        waiting = [:]
        counts = Counts()
    }

    private mutating func countEnded(before time: TimeInterval) {
        for (id, entry) in waiting {
            guard let ended = entry.endedAt, ended < time else { continue }
            waiting.removeValue(forKey: id)
            lose(entry)
        }
    }

    private mutating func lose(_ entry: Waiting) {
        counts.lost += 1
        if entry.cancelled { counts.lostCancelled += 1 }
        if entry.endedAt == nil { counts.lostEndUnseen += 1 }
        for name in entry.recognized { counts.recognizedMeanwhile[name, default: 0] += 1 }
    }
}
