import CoreGraphics
import Foundation

/// The tap test: fixed sentences of lowercase letters and spaces, so every tap aims at one key with
/// no shift or accent menu. Nothing typed for real is ever recorded, and the test never types into
/// the app.
public struct PhraseTest {
    public static let defaultPhrases = [
        "the quick brown fox jumps over the lazy dog",
        "el veloz murcielago hindu comia feliz cardillo y kiwi",
        "pack my box with five dozen liquor jugs",
        "quiero que me escribas pronto cuando llegues a casa",
    ]

    public let phrases: [[Character]]
    public private(set) var phraseIndex = 0
    public private(set) var position = 0

    public init(phrases: [String] = PhraseTest.defaultPhrases) {
        self.phrases = phrases.filter { !$0.isEmpty }.map(Array.init)
    }

    public var isFinished: Bool { phraseIndex >= phrases.count }

    /// The key the next tap should hit: a letter, or "space".
    public var expectedKeyID: String? {
        guard !isFinished else { return nil }
        let character = phrases[phraseIndex][position]
        return character == " " ? "space" : String(character)
    }

    /// Moves to the next character; returns true when that finished a phrase.
    @discardableResult
    public mutating func advance() -> Bool {
        guard !isFinished else { return false }
        position += 1
        guard position >= phrases[phraseIndex].count else { return false }
        phraseIndex += 1
        position = 0
        return true
    }

    /// The current phrase split around the next character, for the bar.
    public var progress: (done: String, next: String, rest: String)? {
        guard !isFinished else { return nil }
        let phrase = phrases[phraseIndex]
        return (String(phrase[..<position]), String(phrase[position]), String(phrase[(position + 1)...]))
    }

    public var counterText: String { "\(min(phraseIndex + 1, phrases.count))/\(phrases.count)" }
}

/// One run of the tap test: the phrases, the taps so far, and the rules that protect real typing
/// (somebody typing for real with the test left on by mistake).
/// - Five misses in a row look like real typing: the run stops.
/// - Finished or not, a run keeps only its taps up to its last three hits in a row, because whatever
///   follows could be real typing. Real typing hits the expected key by chance only about one tap in
///   fifteen, so three chance hits in a row are very unlikely.
/// - A tap more than one and a half keys from the expected key's centre wasn't aimed at it and is never
///   saved.
///
/// Known limit: real typing in the middle of a run, followed by more test taps, can leave a few lone
/// letters that landed close to the expected keys.
public struct TapTestSession {
    public static let missesInARowToStop = 5
    public static let hitsInARowToTrust = 3
    /// A run that ends early is saved only with at least this many taps left.
    public static let minimumTapsToSave = 10

    public enum Outcome: Equatable, Sendable { case next, finished, stoppedForRealTyping }

    public private(set) var phrase: PhraseTest
    public private(set) var records: [TapRecord] = []
    public let startedAt: Date
    private var missesInARow = 0

    public init(phrases: [String] = PhraseTest.defaultPhrases, startedAt: Date) {
        phrase = PhraseTest(phrases: phrases)
        self.startedAt = startedAt
    }

    public var expectedKeyID: String? { phrase.expectedKeyID }

    /// Records a tap (touch-down point and the key under it, nil for the bar) against the key the
    /// phrase expects next. Nil when the run is over or the layout has no such key.
    public mutating func record(hit: LaidOutKey?, point: CGPoint, in layout: KeyboardLayout) -> Outcome? {
        guard let expectedID = phrase.expectedKeyID, var expected = layout.key(id: expectedID) else { return nil }
        // Build 29: split keys have a space bar in each half; the one hit (or the nearer one) was aimed at.
        if expected.kind == .space {
            if let hit, hit.kind == .space {
                expected = hit
            } else if let nearer = layout.keys.filter({ $0.kind == .space }).min(by: {
                KeyboardLayout.horizontalDistance(point.x, $0.frame) < KeyboardLayout.horizontalDistance(point.x, $1.frame)
            }) {
                expected = nearer
            }
        }
        let tap = TapRecord(expected: expected, hit: hit, point: point,
                            gapRow: hit == nil && layout.isBetweenHalves(point) ? layout.row(at: point.y) : nil)
        records.append(tap)
        missesInARow = tap.isMiss ? missesInARow + 1 : 0
        if missesInARow >= Self.missesInARowToStop {
            dropUntrustedTail()
            missesInARow = 0
            return .stoppedForRealTyping
        }
        phrase.advance()
        return phrase.isFinished ? .finished : .next
    }

    /// What to save when the run ends: the taps up to its last three hits in a row, without wild taps.
    /// A run that ended early is saved only if at least 10 taps remain. Nil means save nothing.
    public mutating func recordsToSave(completed: Bool) -> [TapRecord]? {
        dropUntrustedTail()
        let aimed = records.filter { !$0.isWild }
        guard !aimed.isEmpty, completed || aimed.count >= Self.minimumTapsToSave else { return nil }
        return aimed
    }

    /// Drops every tap after the last three hits in a row (all of them if there never were three).
    private mutating func dropUntrustedTail() {
        var hitsInARow = 0
        var trusted = 0
        for (index, tap) in records.enumerated() {
            hitsInARow = tap.isMiss ? 0 : hitsInARow + 1
            if hitsInARow >= Self.hitsInARowToTrust { trusted = index + 1 }
        }
        records.removeLast(records.count - trusted)
    }
}

/// One tap of the test. Points and frames are in the typing view's coordinates.
public struct TapRecord: Codable, Equatable {
    public let expected: String
    /// The key under the touch-down point; nil if the finger landed on the bar.
    public let hit: String?
    public let x: Double
    public let y: Double
    public let keyX: Double
    public let keyY: Double
    public let keyWidth: Double
    public let keyHeight: Double
    public let expectedRow: Int
    public let hitRow: Int?

    /// `gapRow` (build 29): the tap landed in the room between split keys' halves, on this row's band. It
    /// hit no key, but it is a miss on that row (sideways on the expected one), not one onto the bar.
    public init(expected: LaidOutKey, hit: LaidOutKey?, point: CGPoint, gapRow: Int? = nil) {
        // Build 29: both halves' space bars are "space".
        func name(_ key: LaidOutKey) -> String { key.kind == .space ? "space" : key.id }
        self.expected = name(expected)
        self.hit = hit.map(name)
        x = Double(point.x)
        y = Double(point.y)
        keyX = Double(expected.frame.minX)
        keyY = Double(expected.frame.minY)
        keyWidth = Double(expected.frame.width)
        keyHeight = Double(expected.frame.height)
        expectedRow = expected.row
        hitRow = hit?.row ?? gapRow
    }

    /// Distance from the expected key's centre, in key widths (+ = right of centre).
    public var dx: Double { (x - (keyX + keyWidth / 2)) / keyWidth }
    /// Distance from the expected key's centre, in key heights (+ = below centre).
    public var dy: Double { (y - (keyY + keyHeight / 2)) / keyHeight }
    public var isMiss: Bool { hit != expected }
    /// More than one and a half keys from the expected key's centre: not aimed at it.
    public var isWild: Bool { abs(dx) > 1.5 || abs(dy) > 1.5 }
    /// A miss into another row (or the bar): taller keys help with these.
    public var isUpDownMiss: Bool { isMiss && hitRow != expectedRow }
}

public struct TapTestSummary: Codable, Equatable {
    public let taps: Int
    public let misses: Int
    public let upDownMisses: Int
    public let sidewaysMisses: Int
    /// Average offsets over letter taps; the space bar is left out because its width hides sideways error.
    public let meanDX: Double
    public let meanDY: Double
    public let keySize: Int
    public let keyHeight: Double

    public init(records: [TapRecord], keySize: Int, keyHeight: Double) {
        taps = records.count
        misses = records.filter(\.isMiss).count
        upDownMisses = records.filter(\.isUpDownMiss).count
        sidewaysMisses = misses - upDownMisses
        let letters = records.filter { $0.expected != "space" }
        meanDX = letters.isEmpty ? 0 : letters.map(\.dx).reduce(0, +) / Double(letters.count)
        meanDY = letters.isEmpty ? 0 : letters.map(\.dy).reduce(0, +) / Double(letters.count)
        self.keySize = keySize
        self.keyHeight = keyHeight
    }

    public var line: String {
        let size = "Tap test, key size \(keySize) (\(Int(keyHeight.rounded())) pt keys)"
        guard taps > 0 else { return size + ": no taps" }
        let vertical = Self.percent(meanDY).map { "\($0)% of a key too \(meanDY > 0 ? "low" : "high")" } ?? "dead centre up and down"
        let sideways = Self.percent(meanDX).map { "\($0)% too far \(meanDX > 0 ? "right" : "left")" } ?? "dead centre sideways"
        return "\(size): \(taps) taps, \(misses) missed (\(upDownMisses) up/down, \(sidewaysMisses) sideways). "
            + "On average taps land \(vertical) and \(sideways)."
    }

    /// The short version for the keyboard's bar (the full line goes to the report).
    public var barLine: String {
        guard taps > 0 else { return "Size \(keySize): no taps" }
        let vertical = Self.percent(meanDY).map { "\($0)% \(meanDY > 0 ? "low" : "high")" } ?? "centred up/down"
        let sideways = Self.percent(meanDX).map { "\($0)% \(meanDX > 0 ? "right" : "left")" } ?? "centred sideways"
        return "Size \(keySize): \(misses) of \(taps) taps missed (\(upDownMisses) up/down). Taps land \(vertical), \(sideways)."
    }

    /// Whole percent of a key, or nil when it rounds to zero.
    private static func percent(_ value: Double) -> Int? {
        let percent = Int((abs(value) * 100).rounded())
        return percent == 0 ? nil : percent
    }
}

/// Everything about one tap test, saved as JSON next to the logs. Real geometry: the key frames as
/// laid out and every touch-down point, in the same coordinates.
public struct TapTestFile: Codable, Equatable {
    public var build: String
    public var startedAt: Date
    public var finishedAt: Date
    public var completed: Bool
    public var viewWidth: Double
    public var keyFrames: [String: [Double]]
    public var summary: TapTestSummary
    public var records: [TapRecord]

    public init(build: String, startedAt: Date, finishedAt: Date, completed: Bool,
                layout: KeyboardLayout, summary: TapTestSummary, records: [TapRecord]) {
        self.build = build
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.completed = completed
        viewWidth = Double(layout.metrics.width)
        keyFrames = Dictionary(layout.keys.map { key in
            (key.id, [key.frame.minX, key.frame.minY, key.frame.width, key.frame.height].map(Double.init))
        }, uniquingKeysWith: { first, _ in first })
        self.summary = summary
        self.records = records
    }

    /// Writes `tap-test-<time>-<random>.json` into `folder` and never overwrites another file.
    /// The folder stays out of iCloud backups, like the logs.
    @discardableResult
    public func save(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        EventLog.excludeFromBackup(folder)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = folder.appendingPathComponent(
            "tap-test-\(formatter.string(from: finishedAt))-\(UUID().uuidString.prefix(4)).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .withoutOverwriting)
        return url
    }
}
