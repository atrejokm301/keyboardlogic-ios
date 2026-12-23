import Foundation

/// What the app last saw of Apple's speech models, kept in the App Group for the keyboard.
///
/// iOS keeps each app's models apart, and the keyboard counts as its own app: on a real iPhone the app
/// saw Spanish and English installed and reserved while the keyboard, at the same time, saw them
/// "supported, not installed". So the keyboard claims a model for itself. It may go as far as an
/// installation request only for a model the app has installed and reserved: its files are then on the
/// iPhone already, so nothing downloads.
public struct SpeechModelNote: Codable, Equatable {
    public enum Kind: String, Codable {
        case speech = "SpeechTranscriber"
        case dictation = "DictationTranscriber"
    }

    /// Languages (BCP-47, like "es-US") whose SpeechTranscriber model the app saw installed.
    public var speech: [String]
    /// The same for DictationTranscriber.
    public var dictation: [String]
    /// The languages the app has reserved.
    public var reserved: [String]
    /// When the app looked. It looks every time it comes to the screen.
    public var seen: Date

    /// Older than this, the note isn't trusted: the keyboard then sends no installation request.
    public static let maxAge: TimeInterval = 7 * 24 * 3600

    public init(speech: [String], dictation: [String], reserved: [String], seen: Date) {
        self.speech = speech
        self.dictation = dictation
        self.reserved = reserved
        self.seen = seen
    }

    /// Recent enough to act on.
    public func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince(seen) <= Self.maxAge
    }

    /// The app has this kind of model for `language` installed, and keeps it (reserved).
    public func has(_ language: String, _ kind: Kind) -> Bool {
        reserved.contains(language) && (kind == .speech ? speech : dictation).contains(language)
    }

    /// The app has some model for `language`.
    public func hasAny(_ language: String) -> Bool {
        has(language, .speech) || has(language, .dictation)
    }
}

/// May the keyboard send an installation request for a model? Only on a real iPhone, and only for a
/// model the app has installed and reserved, as of a recent look; otherwise why not, for the log.
public enum ModelRegistration {
    public enum Decision: Equatable {
        case allowed
        case skipped(String)
    }

    public static func decide(_ language: String, kind: SpeechModelNote.Kind, note: SpeechModelNote?,
                              isSimulator: Bool, now: Date) -> Decision {
        if isSimulator { return .skipped("simulator") }
        guard let note else { return .skipped("no note from Mic Test") }
        guard note.isFresh(at: now) else { return .skipped("Mic Test's note is old") }
        guard note.has(language, kind) else { return .skipped("Mic Test hasn't it") }
        return .allowed
    }
}

extension SharedState {
    static let speechModelsName = "speech-models.json"

    public func writeSpeechModels(_ note: SpeechModelNote) throws {
        let data = try JSONEncoder().encode(note)
        try write(String(decoding: data, as: UTF8.self), to: Self.speechModelsName)
    }

    public func speechModels() -> SpeechModelNote? {
        read(Self.speechModelsName).flatMap { try? JSONDecoder().decode(SpeechModelNote.self, from: Data($0.utf8)) }
    }
}

/// Work that runs once per key and whose result then stands for the life of the process, if `keep` says
/// so; otherwise the next call runs it again. Callers during a run always share it. The work is its own
/// task: a caller being cancelled never stops it (that caller still waits for it, then drops the result),
/// so a slow run always gets to finish and later callers get its result.
@MainActor
public final class OncePerKey<Key: Hashable, Value: Sendable> {
    private var tasks: [Key: Task<Value, Never>] = [:]
    private let keep: (Value) -> Bool

    public init(keep: @escaping (Value) -> Bool = { _ in true }) {
        self.keep = keep
    }

    public func run(_ key: Key, _ work: @escaping @MainActor () async -> Value) async -> Value {
        if let task = tasks[key] { return await task.value }
        // The task can only start once this code yields, so it's in `tasks` before it ends.
        let task = Task { @MainActor [weak self] in
            let value = await work()
            if let self, !self.keep(value) { self.tasks[key] = nil }
            return value
        }
        tasks[key] = task
        return await task.value
    }
}
