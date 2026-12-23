import Foundation
import Security

// Dictation in the cloud (build 9): ElevenLabs' live speech to text (Scribe v3 Live) over a WebSocket.
// The audio streams while the mic is on; at done the last bit goes with a "commit", and in a test on the
// Mac the final text came back 90–200 ms later. It hears Spanish, English and both mixed in one sentence,
// so the ES/EN pill has nothing to do for it.
//
// The ElevenLabs key is the user's own. It lives in the iPhone's Keychain (`CloudKey`), saved once in the
// app. Nothing here keeps or logs what was said: the log gets counts, times and codes only.

/// ElevenLabs' live speech to text, as the keyboard uses it.
public enum Scribe {
    public static let model = "scribe_v3_live"
    public static let engineName = "ElevenLabs Scribe v3 Live"
    public static let format = "16 kHz PCM, streamed"
    /// Audio goes in 100 ms messages. The keyboard's mic delivers about 21 ms at a time.
    public static let chunkSamples = 1_600
    /// What goes with the commit when no audio is left to send: 20 ms of silence. An empty commit was
    /// accepted on the Mac but answered slower (544 ms against 199 ms).
    public static let commitSilenceSamples = 320

    /// The ★ words for ElevenLabs (build 13): at most 100, 1,000 characters in all (its docs, 2026-12).
    /// They only help it spell what is said, for $0.05/h more.
    public static func keyterms(from words: [String]) -> [String] {
        var kept: [String] = []
        var characters = 0
        for word in words {
            let term = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, kept.count < PersonalDictionary.dictationLimit,
                  characters + term.count <= PersonalDictionary.dictationCharacterLimit else { continue }
            kept.append(term)
            characters += term.count
        }
        return kept
    }

    /// Whether a failure before the session may be down to the keyterms sent with the request.
    public enum KeytermBlame: Equatable, Sendable {
        /// ElevenLabs said the request was wrong: "invalid_request", close code 1008 (how it refused 130
        /// keyterms on 2026-12-07), or HTTP 400/422.
        case refused
        /// It ended some other way that a different request might not: worth one try without them.
        case maybe
        /// The key, the credits, a busy server, no internet, or no answer at all.
        case unrelated
    }

    public static func keytermBlame(for code: String) -> KeytermBlame {
        if code == "cloud invalid_request" || code == "cloudClosed 1008"
            || code == "cloudRefused http 400" || code == "cloudRefused http 422" { return .refused }
        if code.hasPrefix("cloudClosed") || code.hasPrefix("cloudRefused") || code.hasPrefix("cloud input")
            || code.hasPrefix("cloud invalid") || code == "cloud error" || code == "cloud problem" { return .maybe }
        return .unrelated
    }

    /// The connection. The key never goes in the address: it goes in a header (`URLSessionDictationSocket`).
    /// Keyterms go in it, one `keyterms` item each.
    ///
    /// The languages (build 15), as ElevenLabs documents them: `language_code` names the main language and
    /// each `secondary_languages` item one more, which "limit[s] language detection to a set of expected
    /// languages". With neither, it detects among every language it knows.
    /// `cleanup` (beta 7): ElevenLabs edits each committed piece with `TranscriptCleanup.prompt`.
    public static func url(keyterms: [String] = [], languages: DictationLanguages = .auto,
                           main: DictationLanguage = .spanish, cleanup: Bool = false) -> URL {
        var held: [URLQueryItem] = []
        if let allowed = languages.allowed {
            let first = allowed.contains(main) ? main : allowed[0]
            held.append(URLQueryItem(name: "language_code", value: first.code))
            held += allowed.filter { $0 != first }.map { URLQueryItem(name: "secondary_languages", value: $0.code) }
        }
        var parts = URLComponents()
        parts.scheme = "wss"
        parts.host = "api.elevenlabs.io"
        parts.path = "/v1/speech-to-text/realtime"
        parts.queryItems = [
            URLQueryItem(name: "model_id", value: model),
            URLQueryItem(name: "audio_format", value: "pcm_16000"),
            // The text is final when the keyboard says so (done), not when ElevenLabs hears a pause.
            URLQueryItem(name: "commit_strategy", value: "manual"),
            // Spanish and English in one sentence (not with one language picked: there is no other to follow).
            URLQueryItem(name: "multilang_mode", value: languages.only == nil ? "true" : "false"),
            URLQueryItem(name: "include_language_detection", value: "true"),
            // Word for word: no `no_verbatim`. Build 21 asked ElevenLabs for its own clean-up; it also rewrote
            // casual speech as formal ("gonna" → "going to", "wanna" → "want to", "or nah" → "or not"), so
            // build 23 took it out. Build 24 took out our own tidying after it too (`SpokenCleanup`): the text
            // is typed exactly as ElevenLabs writes it, as before build 21.
        ] + held + Self.keyterms(from: keyterms).map { URLQueryItem(name: "keyterms", value: $0) }
            + (cleanup ? [URLQueryItem(name: "transcript_edit", value: TranscriptCleanup.prompt)] : [])
        // URLComponents leaves "+" as it is, and a server reads that as a space ("C++" would arrive as "C  ").
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { preconditionFailure("the address is fixed") }
        return url
    }

    /// 16-bit little-endian PCM, as ElevenLabs takes it.
    public static func pcm16(_ samples: ArraySlice<Float>) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = sample.isNaN ? 0 : max(-1, min(1, sample))
            let value = Int16((clamped * 32767).rounded())
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        return data
    }

    /// One audio message. `commit` asks for the final text of everything sent so far. `keytermLibrary`
    /// (build 27, `KeytermLibrary`) may only go in a session's first message: ElevenLabs refuses it in any other.
    public static func audioMessage(_ samples: ArraySlice<Float>, commit: Bool, keytermLibrary: [String] = []) -> String {
        let audio = pcm16(samples).base64EncodedString()
        // Built by hand: base64 has nothing that needs escaping in JSON.
        func plain() -> String {
            "{\"message_type\":\"input_audio_chunk\",\"audio_base_64\":\"\(audio)\",\"commit\":\(commit),\"sample_rate\":16000}"
        }
        guard !keytermLibrary.isEmpty else { return plain() }
        let object: [String: Any] = ["message_type": "input_audio_chunk", "audio_base_64": audio, "commit": commit,
                                     "sample_rate": 16000, "keyterm_library": keytermLibrary]
        // Strings, numbers and an array of strings: this can't fail; if it ever did, the audio still goes.
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return plain()
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// ElevenLabs' answers to a keyterm library it won't take: `input_error` (a term over 50 characters,
    /// seen on the Mac 2026-12-10), and, by its docs, a request or a message it can't use.
    static let libraryRefusals: Set<String> = ["cloud input_error", "cloud invalid_request", "cloud chunk_size_exceeded"]

    /// Problems that say nothing about the keyterm library (the key, the credits, the load, the audio):
    /// after the library they're neither its refusal nor "no answer". Any other problem is (build 27 review).
    static let notAboutTheLibrary: Set<String> = Set([
        "auth_error", "quota_exceeded", "rate_limited", "commit_throttled", "queue_overflow", "resource_exhausted",
        "unaccepted_terms", "session_time_limit_exceeded", "insufficient_audio_activity",
    ].map { "cloud " + $0 })

    /// The quotation marks ElevenLabs puts around words (it quotes English words in Spanish: un "call back").
    /// Only the marks go, every word stays as written: " “ ” „ ‟ « » ＂. Apostrophes (' ’) are never touched
    /// (don't, it's). Only the spot a mark leaves is tidied, nothing else in the text: one space where there
    /// was one or where two words would touch (un"call → un call), none before closing punctuation or after
    /// opening punctuation (back". → back. · ¿"Qué → ¿Qué), none where the mark sat between a word and ' or -
    /// (the "boss"'s → the boss's).
    public static func withoutQuotes(_ text: String) -> (text: String, dropped: Int) {
        let marks: Set<Character> = ["\"", "\u{201C}", "\u{201D}", "\u{201E}", "\u{201F}", "\u{00AB}", "\u{00BB}", "\u{FF02}"]
        let input = Array(text)
        guard input.contains(where: marks.contains) else { return (text, 0) }
        func isSpace(_ character: Character) -> Bool { character.isWhitespace && !character.isNewline }
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        var out: [Character] = []
        var dropped = 0
        var index = 0
        while index < input.count {
            guard marks.contains(input[index]) else {
                out.append(input[index])
                index += 1
                continue
            }
            // The mark, with the spaces on both sides and any marks right after it (" " counts as one spot).
            var spaced = false
            while let last = out.last, isSpace(last) { out.removeLast(); spaced = true }
            while index < input.count, marks.contains(input[index]) || isSpace(input[index]) {
                if marks.contains(input[index]) { dropped += 1 } else { spaced = true }
                index += 1
            }
            guard let left = out.last, index < input.count, !left.isNewline, !input[index].isNewline else { continue }
            let right = input[index]
            if DictationText.closing.contains(right) || DictationText.opening.contains(left) { continue }
            if spaced || (isWord(left) && isWord(right)) { out.append(" ") }
        }
        return (String(out), dropped)
    }

    /// What a message from ElevenLabs means. Only `committed` and `edited` carry words; nothing else keeps any.
    public enum Event: Equatable {
        /// Beta 7: ElevenLabs' edit of a committed piece (`TranscriptCleanup`): the piece as committed, and edited.
        case edited(text: String, edited: String)
        case started
        /// Words so far, while the mic is on. Only whether there were any is kept.
        case partial(hasWords: Bool)
        /// The final text of what was committed, and the language ElevenLabs heard ("es", "en").
        /// `timestamped`: it came as `committed_transcript_with_timestamps`, the twin of a plain
        /// `committed_transcript` with the same text (see `CloudDictationEngine.received`).
        case committed(text: String, language: String?, timestamped: Bool = false)
        case problem(DictationFailure)
        case other
    }

    public static func parse(_ message: String) -> Event {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any],
              let type = object["message_type"] as? String else { return .other }
        switch type {
        case "session_started":
            return .started
        case "partial_transcript":
            let text = object["text"] as? String ?? ""
            return .partial(hasWords: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case "committed_transcript", "committed_transcript_with_timestamps":
            let language = (object["language_code"] as? String).flatMap(safeCode).map { String($0.prefix(8)) }
            return .committed(text: object["text"] as? String ?? "", language: language,
                              timestamped: type == "committed_transcript_with_timestamps")
        case "edited_transcript":
            guard let text = object["text"] as? String, let edited = object["edited_text"] as? String else { return .other }
            return .edited(text: text, edited: edited)
        default:
            return isProblem(type) ? .problem(failure(forType: type)) : .other
        }
    }

    /// ElevenLabs' problem messages (from its realtime docs, 2026-12): these, and any type ending in
    /// "_error" or "_exceeded". Anything else is ignored, so a new kind of notice never ends a dictation.
    static let problemTypes: Set<String> = [
        "error", "auth_error", "quota_exceeded", "rate_limited", "commit_throttled", "queue_overflow",
        "resource_exhausted", "unaccepted_terms", "session_time_limit_exceeded", "insufficient_audio_activity",
        "chunk_size_exceeded", "input_error", "transcriber_error",
        // How it refuses a request it doesn't like, just before closing with code 1008 (seen 2026-12-07
        // with 130 keyterms, 30 over its limit).
        "invalid_request",
    ]

    static func isProblem(_ type: String) -> Bool {
        let type = type.lowercased()
        return problemTypes.contains(type) || type.hasSuffix("_error") || type.hasSuffix("_exceeded")
    }

    /// The failure for a problem message. Only its type (a fixed name such as "auth_error") goes in the
    /// code; the server's own words are never kept.
    public static func failure(forType type: String) -> DictationFailure {
        let name = type.lowercased()
        let code = "cloud " + (safeCode(type) ?? "problem")
        if name.contains("auth") {
            return DictationFailure(code: code, message: "ElevenLabs didn't accept the key. Check it in the app, under Account.")
        }
        if name.contains("quota") {
            return DictationFailure(code: code, message: "Your ElevenLabs credits ran out.")
        }
        if name.contains("rate_limit") || name.contains("throttl") || name.contains("queue") || name.contains("exhausted") {
            return DictationFailure(code: code, message: "ElevenLabs is busy. Try again in a moment.")
        }
        if name.contains("terms") {
            return DictationFailure(code: code, message: "ElevenLabs wants its terms accepted on its website first.")
        }
        if name.contains("time_limit") {
            return DictationFailure(code: code, message: "That dictation was too long for ElevenLabs.")
        }
        if name.contains("insufficient") {
            return DictationFailure(code: code, message: "No words heard. Try again.")
        }
        return DictationFailure(code: code, message: "ElevenLabs had a problem. Try again.")
    }

    /// Why the connection ended before ElevenLabs said it was ready.
    public static func failure(before end: DictationSocketEnd) -> DictationFailure {
        switch end.httpStatus {
        case 401?, 403?:
            return DictationFailure(code: "cloudKey http \(end.httpStatus ?? 0)",
                                    message: "ElevenLabs didn't accept the key. Check it in the app, under Account.")
        case 429?:
            return DictationFailure(code: "cloudBusy http 429", message: "ElevenLabs is busy. Try again in a moment.")
        case let status?:
            return DictationFailure(code: "cloudRefused http \(status)", message: "ElevenLabs had a problem. Try again.")
        case nil where end.closeCode != nil:
            return DictationFailure(code: "cloudClosed \(end.closeCode ?? 0)", message: "ElevenLabs closed the connection. Try again.")
        case nil:
            return DictationFailure(code: "cloudOffline" + (end.errorCode.map { " \($0)" } ?? ""),
                                    message: "Couldn't reach ElevenLabs. Check the internet and try again.")
        }
    }

    /// A name from the server made safe for the log: lowercase letters, digits and _ only, short.
    static func safeCode(_ text: String) -> String? {
        let kept = String(text.lowercased().unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
            .map(Character.init).prefix(40))
        return kept.isEmpty ? nil : kept
    }
}

/// How a connection ended, as far as it's known. Numbers only: the server's words are never kept.
public struct DictationSocketEnd: Equatable, Sendable {
    /// The HTTP status when the connection was refused (401: the key).
    public var httpStatus: Int?
    /// The WebSocket close code, when the server closed it.
    public var closeCode: Int?
    /// The system's error code, when there was one, and where it's from ("URL", "POSIX"…).
    public var errorCode: Int?
    public var errorDomain: String?

    public init(httpStatus: Int? = nil, closeCode: Int? = nil, errorCode: Int? = nil, errorDomain: String? = nil) {
        self.httpStatus = httpStatus
        self.closeCode = closeCode
        self.errorCode = errorCode
        self.errorDomain = errorDomain
    }

    /// From what the system says when a connection ends: numbers and a short domain name only.
    public static func from(httpStatus: Int?, closeCode: Int?, error: Error?) -> DictationSocketEnd {
        let error = error.map { $0 as NSError }
        let domain = error.map { $0.domain.replacingOccurrences(of: "NS", with: "").replacingOccurrences(of: "ErrorDomain", with: "") }
        return DictationSocketEnd(httpStatus: httpStatus == 101 ? nil : httpStatus, closeCode: closeCode,
                                  errorCode: error?.code, errorDomain: domain.flatMap(Scribe.safeCode))
    }

    var line: String {
        var parts: [String] = []
        if let httpStatus { parts.append("HTTP \(httpStatus)") }
        if let closeCode { parts.append("close code \(closeCode)") }
        if let errorCode { parts.append("error \(errorCode)" + (errorDomain.map { " (\($0))" } ?? "")) }
        return parts.isEmpty ? "no reason given" : parts.joined(separator: ", ")
    }
}

/// Whether the ★ words go along with the next ElevenLabs dictation (build 13). They only help it spell, so
/// a dictation must never depend on them:
/// - ElevenLabs refuses a request with them → that dictation goes on without (the engine's retry), and so
///   does every later one in this keyboard process.
/// - No answer at all while they were sent (a slow network does that too: one of 12 test requests on
///   2026-12-07, with keyterms that worked a minute later) → the next dictation goes without; twice in a
///   row, and they stay off for this process. Kept in memory only: a new keyboard process tries them again.
public struct KeytermPolicy: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case started, refused, noAnswer
    }

    public private(set) var refused = false
    /// Connections in a row that carried keyterms and got no answer.
    public private(set) var noAnswers = 0
    public private(set) var skipNext = false
    public static let noAnswerLimit = 2

    public init() {}

    /// Off for the rest of this process.
    public var isOff: Bool { refused || noAnswers >= Self.noAnswerLimit }

    /// Whether this dictation sends them. Ask once per dictation that has any: it uses up a skipped turn.
    public mutating func takeTurn() -> Bool {
        if isOff { return false }
        if skipNext {
            skipNext = false
            return false
        }
        return true
    }

    /// What a connection that carried them came to.
    public mutating func note(_ outcome: Outcome) {
        switch outcome {
        case .started: noAnswers = 0
        case .refused: refused = true
        case .noAnswer:
            noAnswers += 1
            skipNext = true
        }
    }

    /// For the log: a few words, never a keyterm.
    public var summary: String {
        if refused { return "off (ElevenLabs refused them)" }
        if noAnswers >= Self.noAnswerLimit { return "off (no answer \(noAnswers) times with them)" }
        return skipNext ? "skipped once (no answer with them last time)" : "on"
    }
}

/// A WebSocket, as the cloud engine needs it: the real one in the keyboard, a pretend one in the tests.
/// Everything is called back on the main thread.
public protocol DictationSocket: AnyObject {
    /// Connects. `received` gets each message; `closed` comes once, when the connection ends any way
    /// other than `close()`.
    func open(received: @escaping (String) -> Void, closed: @escaping (DictationSocketEnd) -> Void)
    func send(_ message: String)
    /// Ends the connection. Nothing is called back after this. Safe to call more than once.
    func close()
}

/// Speech to text with ElevenLabs. Ready once ElevenLabs says its session started: that proves the key
/// and the internet, so (as with Apple's engine) a dictation that can't work never turns the mic on.
public final class CloudDictationEngine: DictationEngine {
    /// No session this long after the tap: the internet is too slow or gone. Under the dictation's own
    /// 5 s limit, so this message (which names ElevenLabs) is the one shown.
    public static let connectLimit: TimeInterval = 4
    /// How close a commit's twin comes after it (3 ms when it was measured). Later than this, the same
    /// words are a commit of their own (build 35 review: a twin may never end a dictation's wait by mistake).
    public static let twinWindow: TimeInterval = 1

    public private(set) var checks: [String] = []
    /// What became of a connection that carried keyterms (build 13), for the keyboard's `KeytermPolicy`.
    /// Never called for an engine made without `withoutKeyterms`.
    public var onKeyterms: ((KeytermPolicy.Outcome) -> Void)?
    /// What became of the keyterm library (build 27), once it's known, at most once per engine:
    /// - `.started`: ElevenLabs answered the audio with text.
    /// - `.refused`: it answered with one of `Scribe.libraryRefusals` within `libraryBlameWindow` of the library.
    /// - `.noAnswer`: no text came and the connection ended some other way (a close, another problem, a
    ///   refusal later than the window, or no text after done until the keyboard gave up). Problems in
    ///   `Scribe.notAboutTheLibrary`, and a dictation stopped by the keyboard while it listens, say nothing.
    /// Never called for an engine made without a library. See `KeytermLibraryGate`.
    public var onLibrary: ((KeytermPolicy.Outcome) -> Void)?
    /// How soon after the library a refusal is put down to it: ElevenLabs refused a bad one 0.17 s after it
    /// on the Mac (2026-12-10). A refusal later than this, still before any text, counts as no answer.
    public static let libraryBlameWindow: TimeInterval = 3

    private enum State {
        case idle, connecting, streaming, finishing, over
    }

    private var socket: DictationSocket
    /// A connection without the keyterms, for one more try inside the same tap when ElevenLabs refuses the
    /// first before its session starts. Nil when the first carries none, and once it's used.
    private var withoutKeyterms: (() -> DictationSocket)?
    private var withoutLanguages: (() -> DictationSocket)?
    /// A connection with keyterms and held languages was refused: which of the two it was shows only
    /// when the retry without keyterms gets its session (then it was the keyterms).
    private var keytermsSuspected = false
    private let sentKeyterms: Bool
    /// Goes with the first audio message, whichever connection it goes on (retries come before any audio).
    private let keytermLibrary: [String]
    /// Sent, and ElevenLabs hasn't said yet whether it took it.
    private var libraryUnanswered = false
    private var librarySentAt: TimeInterval = 0
    private var found: (() -> Void)?
    private let clock: DictationClock
    private var state = State.idle
    private var ready: ((Result<DictationEngineInfo, DictationFailure>) -> Void)?
    private var done: ((Result<String, DictationFailure>) -> Void)?
    private var timer: DictationTimer?
    /// Audio not sent yet: under 100 ms of it.
    private var pending: [Float] = []
    /// A problem after the session started. The engine can only say so when asked for the text.
    private var problem: DictationFailure?
    private var texts: [String] = []
    /// The latest committed message (its text trimmed), to know its twin when it comes.
    private var lastCommitted: (text: String, timestamped: Bool, at: TimeInterval)?
    /// Twins skipped: counted for the log only.
    private var twinsSkipped = 0
    private var language: String?
    private var openedAt: TimeInterval = 0
    private var firstAudioAt: TimeInterval?
    private var firstWordsAt: TimeInterval?
    private var commitAt: TimeInterval?
    private var messages = 0
    private var samplesSent = 0
    private var partials = 0
    /// Beta 7: the connection asked ElevenLabs to edit each piece (`TranscriptCleanup`). Off once the engine
    /// moves to `withoutLanguages`, which connects without it.
    private var cleanup: Bool
    /// ElevenLabs' edits, under their piece's text as `piece(_:)` writes it.
    private var edits: [String: String] = [:]
    /// The last commit is in and the engine waits for the edits (at most `TranscriptCleanup.waitLimit`).
    private var editsWaitAt: TimeInterval?

    /// - Parameter withoutKeyterms: when `socket`'s address carries keyterms, makes the same connection
    ///   without them.
    /// - Parameter withoutLanguages: when the addresses hold dictation to languages (build 15), makes the
    ///   connection without that and without keyterms. Should ElevenLabs ever refuse the language
    ///   settings, the same tap goes on unheld (and the log says so) instead of ending without text.
    /// - Parameter keytermLibrary: `KeytermLibrary.terms`, sent once, in the first audio message.
    /// - Parameter cleanup: the sockets' addresses ask for ElevenLabs' edits (`Scribe.url(cleanup:)`): after the
    ///   last commit the engine waits for them, briefly, and cleans each piece as `TranscriptCleanup` allows.
    ///   `withoutLanguages` must then connect without it: should ElevenLabs ever refuse the clean-up, that last
    ///   try is the one that gets through.
    public init(socket: DictationSocket, withoutKeyterms: (() -> DictationSocket)? = nil,
                withoutLanguages: (() -> DictationSocket)? = nil, keytermLibrary: [String] = [],
                cleanup: Bool = false, clock: DictationClock = MainQueueClock()) {
        self.socket = socket
        self.withoutKeyterms = withoutKeyterms
        self.withoutLanguages = withoutLanguages
        sentKeyterms = withoutKeyterms != nil
        self.keytermLibrary = keytermLibrary
        self.cleanup = cleanup
        self.clock = clock
    }

    deinit {
        timer?.cancel()
        if state != .over { socket.close() }
    }

    public func start(language: DictationLanguage, found: @escaping () -> Void,
                      ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        guard state == .idle else { return }
        state = .connecting
        self.ready = ready
        self.found = found
        openedAt = clock.now
        timer = clock.after(Self.connectLimit) { [weak self] in
            self?.failToStart(DictationFailure(code: "cloudNoAnswer",
                                               message: "ElevenLabs didn't answer. Check the internet and try again."))
        }
        open(socket)
    }

    /// Connects `socket`. Its news counts only while it is the engine's connection: after a retry, nothing
    /// the first connection still says is heard.
    private func open(_ socket: DictationSocket) {
        socket.open(received: { [weak self, weak socket] message in
            guard let self, let socket, self.socket === socket else { return }
            self.received(message)
        }, closed: { [weak self, weak socket] end in
            guard let self, let socket, self.socket === socket else { return }
            self.closed(end)
        })
    }

    public func append(_ samples: [Float]) {
        guard state == .streaming, problem == nil, !samples.isEmpty else { return }
        if firstAudioAt == nil { firstAudioAt = clock.now }
        pending.append(contentsOf: samples)
        var start = 0
        while pending.count - start >= Scribe.chunkSamples {
            send(pending[start..<(start + Scribe.chunkSamples)], commit: false)
            start += Scribe.chunkSamples
        }
        if start > 0 { pending.removeFirst(start) }
    }

    public func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {
        // After cancel (or the end), nothing more is said.
        if state == .over { return }
        guard state == .streaming else {
            return done(.failure(DictationFailure(code: "cloudNotReady", message: "ElevenLabs wasn't ready.")))
        }
        if let problem {
            stop()
            return done(.failure(problem))
        }
        // ✓ tapped before even 0.1 s of audio: no word fits, so nothing is sent to be written. On a real
        // iPhone in build 9 such a commit, the session's only one, got "commit_throttled" (documented as
        // too many commits in a short time), which read as "busy". Settled here as no words.
        if samplesSent + pending.count < Scribe.chunkSamples {
            checks.append("done before 0.1 s of audio: nothing sent to be written")
            stop()
            return done(.failure(DictationFailure(code: "cloudTooShort", message: "No words heard. Try again.")))
        }
        state = .finishing
        self.done = done
        let tail = pending.isEmpty ? [Float](repeating: 0, count: Scribe.commitSilenceSamples) : pending
        pending = []
        commitAt = clock.now
        send(tail[...], commit: true)
    }

    public func cancel() {
        guard state != .over else { return }
        // Stopped while waiting for the text after done: the keyboard gave up on it (`textLimit`).
        if state == .finishing { libraryAnswered(.noAnswer) }
        checks.append("stopped by the keyboard")
        stop()
    }

    private func received(_ message: String) {
        switch Scribe.parse(message) {
        case .started:
            guard state == .connecting else { return }
            state = .streaming
            timer?.cancel()
            timer = nil
            checks.append("ElevenLabs session in \(milliseconds(since: openedAt)) ms")
            // The connection that started is the first one, with its keyterms, unless the retry took over.
            if sentKeyterms, withoutKeyterms != nil { onKeyterms?(.started) }
            if keytermsSuspected {
                keytermsSuspected = false
                onKeyterms?(.refused)
            }
            let ready = self.ready
            self.ready = nil
            let found = self.found
            self.found = nil
            found?()
            // Opening the mic may have ended the dictation (the mic couldn't start): then nothing more is said.
            guard state == .streaming else { return }
            ready?(.success(DictationEngineInfo(engine: Scribe.engineName, format: Scribe.format)))
        case .partial(let hasWords):
            partials += 1
            if hasWords, firstWordsAt == nil { firstWordsAt = clock.now }
            libraryAnswered(.started)
        case .committed(let text, let language, let timestamped):
            libraryAnswered(.started)
            if let language { self.language = language }
            // Each commit can come twice, as `committed_transcript` and `committed_transcript_with_timestamps`
            // with the same text (we ask for the language heard, which comes with the timings). Seen on
            // 2026-12-11: in a 52 s clip ElevenLabs committed by itself 35 s in, sent that piece both ways, and
            // the keyboard typed it twice. The second of such a pair is skipped; the commit done asks for ends
            // the dictation at its first message anyway. The same words said again come as a new pair, and a
            // twin only counts within `twinWindow` of its partner. Spaces don't count in the comparison.
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let compared = trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let now = clock.now
            // While the clean-up waits, the dictation is over: the same text again can only be a twin, however
            // late (first review of beta 7: a 1–1.5 s stall would otherwise type the last piece twice).
            if let last = lastCommitted, last.timestamped != timestamped, last.text == compared,
               now - last.at <= Self.twinWindow || editsWaitAt != nil {
                lastCommitted = nil
                twinsSkipped += 1
                return
            }
            lastCommitted = (compared, timestamped, now)
            if !trimmed.isEmpty { texts.append(text) }
            // Exactly as ElevenLabs wrote it (build 24): no word is left out or rewritten here; only
            // quotation marks go (build 37, `Scribe.withoutQuotes`).
            if state == .finishing {
                if cleanup, !texts.isEmpty { waitForEdits() } else { completeWith(texts) }
            }
        case .edited(let text, let edited):
            guard cleanup, state == .streaming || state == .finishing else { return }
            edits[Self.piece(text)] = edited
            if editsWaitAt != nil, texts.allSatisfy({ edits[Self.piece($0)] != nil }) { finishCleanup() }
        case .problem(let failure):
            libraryHeard(failure)
            switch state {
            case .connecting: failToStart(failure)
            case .streaming: noteProblem(failure)
            // The text is in; only the edits are missing: typed as heard.
            case .finishing where editsWaitAt != nil: finishCleanup()
            case .finishing: complete(.failure(failure))
            case .idle, .over: break
            }
        case .other:
            break
        }
    }

    private func closed(_ end: DictationSocketEnd) {
        switch state {
        case .connecting:
            checks.append("connection ended before the session: \(end.line)")
            failToStart(Scribe.failure(before: end))
        case .streaming:
            checks.append("connection ended while listening: \(end.line)")
            libraryAnswered(.noAnswer)
            noteProblem(DictationFailure(code: "cloudClosed", message: "ElevenLabs closed the connection. Try again."))
        case .finishing where editsWaitAt != nil:
            checks.append("connection ended while waiting for the clean-up: \(end.line)")
            finishCleanup()
        case .finishing:
            checks.append("connection ended before the text: \(end.line)")
            libraryAnswered(.noAnswer)
            complete(.failure(problem ?? DictationFailure(code: "cloudClosed",
                                                          message: "ElevenLabs closed the connection. Try again.")))
        case .idle, .over:
            break
        }
    }

    /// Something went wrong while the mic was on: no more audio is sent, and done reports it.
    private func noteProblem(_ failure: DictationFailure) {
        guard problem == nil else { return }
        problem = failure
        pending = []
        checks.append("problem while listening: \(failure.code)")
    }

    private func failToStart(_ failure: DictationFailure) {
        guard state == .connecting else { return }
        if failure.code == "cloudNoAnswer" { checks.append("no ElevenLabs session after \(Int(Self.connectLimit)) s") }
        // The first connection carried keyterms and never got a session: was it them?
        if sentKeyterms, let retry = withoutKeyterms {
            let blame = Scribe.keytermBlame(for: failure.code)
            if blame == .refused {
                // With languages held too, the refusal may be about those: see `keytermsSuspected`.
                if withoutLanguages == nil { onKeyterms?(.refused) } else { keytermsSuspected = true }
            }
            if failure.code == "cloudNoAnswer" { onKeyterms?(.noAnswer) }
            if blame != .unrelated {
                // One more try in the same tap, without them, inside the same 4 s (a refusal comes at once:
                // 0.16 s when measured). The dictation goes on as if nothing happened.
                withoutKeyterms = nil
                checks.append("no session with keyterms (\(failure.code)): trying once without")
                socket.close()
                socket = retry()
                open(socket)
                return
            }
        }
        // The try without keyterms (languages still held) ended, but not by a refusal: so the first
        // refusal wasn't about the languages. It is held against the keyterms, as build 14 did at once.
        if keytermsSuspected, Scribe.keytermBlame(for: failure.code) != .refused {
            keytermsSuspected = false
            onKeyterms?(.refused)
        }
        // Refused with the languages held (and without keyterms, or after the try without them): once
        // more in the same tap, unheld. The keyterms weren't shown to be at fault. With the clean-up on, an
        // error ElevenLabs sends about the request (an input error) gets this try too (beta 9); not a closed
        // connection, the key or the credits, which a try without the clean-up can't fix.
        let blame = Scribe.keytermBlame(for: failure.code)
        let aboutTheRequest = failure.code.hasPrefix("cloud input") || failure.code.hasPrefix("cloud invalid")
        if let retry = withoutLanguages, blame == .refused || (cleanup && aboutTheRequest) {
            withoutLanguages = nil
            withoutKeyterms = nil
            keytermsSuspected = false
            if cleanup {
                // That connection goes without the clean-up too (the keyboard's `unheld`).
                cleanup = false
                checks.append("no session (\(failure.code)), maybe the clean-up: trying once without it and any language hold")
            } else {
                checks.append("no session with the languages held (\(failure.code)): trying once without")
            }
            socket.close()
            socket = retry()
            open(socket)
            return
        }
        // Taken before stop(), which lets go of it.
        let ready = self.ready
        self.ready = nil
        stop()
        ready?(.failure(failure))
    }

    /// The pieces joined, without quotation marks (build 37), as the dictation's text.
    private func completeWith(_ pieces: [String]) {
        let joined = pieces.reduce("") { DictationText.join($0, $1) }
        let (text, dropped) = Scribe.withoutQuotes(joined)
        if dropped > 0 { checks.append("\(dropped) quotation mark\(dropped == 1 ? "" : "s") left out") }
        complete(.success(text))
    }

    /// The last commit is in: wait for ElevenLabs' edits, at most `TranscriptCleanup.waitLimit`, and never past
    /// `TranscriptCleanup.doneLimit` after done.
    private func waitForEdits() {
        if editsWaitAt == nil {
            editsWaitAt = clock.now
            let sinceDone = commitAt.map { clock.now - $0 } ?? 0
            let wait = min(TranscriptCleanup.waitLimit, TranscriptCleanup.doneLimit - sinceDone)
            guard wait > 0 else { return finishCleanup() }
            timer?.cancel()
            timer = clock.after(wait) { [weak self] in self?.finishCleanup() }
        }
        if texts.allSatisfy({ edits[Self.piece($0)] != nil }) { finishCleanup() }
    }

    /// Each piece as edited, where the edit came back and `TranscriptCleanup` takes it; the rest as heard.
    private func finishCleanup() {
        guard state == .finishing, let waitAt = editsWaitAt else { return }
        var tally = TranscriptCleanup.Tally()
        let pieces = texts.map { TranscriptCleanup.choose(original: $0, edited: edits[Self.piece($0)], tally: &tally) }
        // An edit that matched no piece tells a mismatch from a slow edit, for "not back in time" (beta 9).
        let wanted = Set(texts.map(Self.piece))
        let unmatched = edits.keys.filter { !wanted.contains($0) }.count
        checks.append(tally.line + (unmatched > 0 ? ", \(unmatched) edit\(unmatched == 1 ? "" : "s") matched no piece" : "")
                      + ", waited \(milliseconds(since: waitAt)) ms")
        completeWith(pieces)
    }

    /// A piece as edits are matched on it: its words (`TranscriptCleanup.words`), so that spaces, punctuation and
    /// capitals in ElevenLabs' copy of the text don't matter (beta 9).
    private static func piece(_ text: String) -> String {
        TranscriptCleanup.words(text).joined(separator: " ")
    }

    private func complete(_ result: Result<String, DictationFailure>) {
        guard state == .finishing else { return }
        if let commitAt { checks.append("text \(milliseconds(since: commitAt)) ms after the commit") }
        if twinsSkipped > 0 { checks.append("\(twinsSkipped) repeated commit\(twinsSkipped == 1 ? "" : "s") skipped") }
        // Taken before stop(), which lets go of it.
        let done = self.done
        self.done = nil
        stop()
        done?(result)
    }

    private func send(_ samples: ArraySlice<Float>, commit: Bool) {
        let library = messages == 0 ? keytermLibrary : []
        messages += 1
        samplesSent += samples.count
        socket.send(Scribe.audioMessage(samples, commit: commit, keytermLibrary: library))
        if !library.isEmpty {
            libraryUnanswered = true
            librarySentAt = clock.now
            checks.append("keyterm library sent (\(library.count) words)")
        }
    }

    /// A problem while the library is unanswered: see `onLibrary`.
    private func libraryHeard(_ failure: DictationFailure) {
        guard libraryUnanswered else { return }
        if Scribe.libraryRefusals.contains(failure.code), clock.now - librarySentAt <= Self.libraryBlameWindow {
            checks.append("ElevenLabs refused the keyterm library (\(failure.code))")
            libraryAnswered(.refused)
        } else if Scribe.notAboutTheLibrary.contains(failure.code) {
            libraryUnanswered = false
        } else {
            libraryAnswered(.noAnswer)
        }
    }

    /// What became of the library, told once.
    private func libraryAnswered(_ outcome: KeytermPolicy.Outcome) {
        guard libraryUnanswered else { return }
        libraryUnanswered = false
        if outcome == .noAnswer { checks.append("no text after the keyterm library") }
        onLibrary?(outcome)
    }

    /// The end, whichever way: the connection closes and nothing more is sent or called back.
    private func stop() {
        guard state != .over else { return }
        state = .over
        timer?.cancel()
        timer = nil
        socket.close()
        pending = []
        ready = nil
        done = nil
        found = nil
        withoutKeyterms = nil
        withoutLanguages = nil
        if messages > 0 {
            checks.append(String(format: "%.1f s of audio sent in %d messages",
                                 Double(samplesSent) / Double(DictationSession.sampleRate), messages))
        }
        if let firstAudioAt, let firstWordsAt {
            checks.append("first words \(Self.milliseconds(firstWordsAt - firstAudioAt)) ms after the first audio")
        }
        if partials > 0 { checks.append("\(partials) partial texts") }
        if let language { checks.append("language heard: \(language)") }
    }

    private func milliseconds(since start: TimeInterval) -> Int {
        Self.milliseconds(clock.now - start)
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}

/// The real WebSocket, with URLSession. The key goes in the `xi-api-key` header and nowhere else. Its
/// own short-lived session keeps nothing on disk (no cookies, no cache).
public final class URLSessionDictationSocket: DictationSocket {
    static let quietLimit: TimeInterval = 120
    private let request: URLRequest
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var onMessage: ((String) -> Void)?
    private var onClosed: ((DictationSocketEnd) -> Void)?

    public init(url: URL, key: String) {
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        // How long it may go without hearing from ElevenLabs before the system gives up: past the longest
        // dictation (60 s) and its wait for the text (15 s). Connecting has its own 4 s limit in the engine.
        request.timeoutInterval = Self.quietLimit
        self.request = request
    }

    /// Beta 37: a connection whose request the caller made whole, with nothing added (no `xi-api-key`): Google's Live API
    /// (Transcribe Live), with its own key header.
    public init(request: URLRequest) {
        var request = request
        request.timeoutInterval = Self.quietLimit
        self.request = request
    }

    /// The request it will open, for the tests (its headers).
    var requestForChecks: URLRequest { request }

    deinit {
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }

    public func open(received: @escaping (String) -> Void, closed: @escaping (DictationSocketEnd) -> Void) {
        guard session == nil else { return }
        #if targetEnvironment(simulator)
        // The simulator never reaches ElevenLabs: the connection ends at once, as if there were no internet
        // (unless close() came first: then, as always, nothing is called back).
        onClosed = closed
        DispatchQueue.main.async { [weak self] in
            guard let self, let closed = self.onClosed else { return }
            self.onClosed = nil
            closed(DictationSocketEnd())
        }
        return
        #else
        onMessage = received
        onClosed = closed
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = Self.quietLimit
        let session = URLSession(configuration: configuration)
        let task = session.webSocketTask(with: request)
        // The key goes to ElevenLabs' own address only, never on to where a redirect points.
        task.delegate = NoRedirects()
        self.session = session
        self.task = task
        task.resume()
        listen(task)
        #endif
    }

    public func send(_ message: String) {
        guard let task else { return }
        task.send(.string(message)) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async {
                guard let self, self.task === task else { return }
                self.ended(task, error: error)
            }
        }
    }

    public func close() {
        onMessage = nil
        onClosed = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func listen(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.task === task else { return }
                switch result {
                case .success(.string(let text)):
                    self.onMessage?(text)
                case .success(.data(let data)):
                    self.onMessage?(String(decoding: data, as: UTF8.self))
                case .success:
                    break
                case .failure(let error):
                    return self.ended(task, error: error)
                }
                // The message may have ended it all (close() was called).
                if self.task === task { self.listen(task) }
            }
        }
    }

    private func ended(_ task: URLSessionWebSocketTask, error: Error) {
        let end = DictationSocketEnd.from(httpStatus: (task.response as? HTTPURLResponse)?.statusCode,
                                          closeCode: task.closeCode == .invalid ? nil : task.closeCode.rawValue,
                                          error: error)
        let closed = onClosed
        close()
        closed?(end)
    }
}

/// Refuses every redirect, so the request (and the key in its header) goes nowhere but where it was sent.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The ElevenLabs key in the iPhone's Keychain, where the app saves it and its keyboard reads it. They
/// share it through their App Group, which iOS also counts as a Keychain group: no other app can read it.
/// It stays on this iPhone (no iCloud Keychain, no backup to another device). iOS keeps it even if the app
/// is deleted: "Remove the key" in the app first.
public enum CloudKey {
    public static let service = "kb-dictation-elevenlabs"
    public static let account = "elevenlabs"

    public enum Shape: Equatable {
        /// The key, without the spaces and line breaks pasting can add.
        case key(String)
        case problem(String)
    }

    /// Does this look like an ElevenLabs key? It never says anything about the text beyond its length.
    public static func check(_ text: String) -> Shape {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .problem("Paste the key first.") }
        guard key.hasPrefix("sk_") else {
            return .problem("That isn't an ElevenLabs key: those start with sk_. (Not your iPhone's passcode or a password.)")
        }
        guard (40...128).contains(key.count) else {
            return .problem("That's \(key.count) characters: an ElevenLabs key is about 51. Copy it again.")
        }
        guard key.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-") }) else {
            return .problem("That has characters a key never has (spaces or symbols). Copy it again.")
        }
        return .key(key)
    }

    /// For the screen and the log: the prefix and the length, never the key.
    public static func describe(_ key: String) -> String {
        "sk_…, \(key.count) characters"
    }

    public enum Read: Equatable {
        case key(String)
        case none
        /// The Keychain said no (its status number), or what's saved isn't a key.
        case failed(String)
    }

    public static func read(accessGroup: String) -> Read {
        #if targetEnvironment(simulator)
        return .none   // The simulator never keeps or reads a key.
        #else
        var query = baseQuery(accessGroup: accessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return .none }
        guard status == errSecSuccess, let data = result as? Data else { return .failed("Keychain status \(status)") }
        guard case .key(let key) = check(String(decoding: data, as: UTF8.self)) else {
            return .failed("what's saved isn't a key")
        }
        return .key(key)
        #endif
    }

    /// Saves `key` in place of any saved one. Returns the Keychain's status (0 is fine).
    @discardableResult
    public static func save(_ key: String, accessGroup: String) -> OSStatus {
        #if targetEnvironment(simulator)
        return errSecUnimplemented   // The simulator never keeps a key.
        #else
        _ = remove(accessGroup: accessGroup)
        return SecItemAdd(newItem(key, accessGroup: accessGroup) as CFDictionary, nil)
        #endif
    }

    /// The saved item: readable only while the iPhone is unlocked (the keyboard is used only then; locked,
    /// the read fails and dictation falls back to Apple's engine), and only on this iPhone.
    static func newItem(_ key: String, accessGroup: String) -> [String: Any] {
        var item = baseQuery(accessGroup: accessGroup)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return item
    }

    /// Deletes the saved key. Returns the Keychain's status (0, or "not found" when there was none).
    @discardableResult
    public static func remove(accessGroup: String) -> OSStatus {
        SecItemDelete(baseQuery(accessGroup: accessGroup) as CFDictionary)
    }

    /// The item: a password for this service and account, in the shared group, never synced.
    static func baseQuery(accessGroup: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrSynchronizable as String: false,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
