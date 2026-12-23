import Foundation

// Transcribe Live (beta 37): Gemini Transcribe Live 1 over Google's Live API WebSocket, streaming while the mic is on, as
// ElevenLabs does. Word for word ("VERBATIM"; "SMART" turned a formal "Fíjate"/"Mira" into vos and cut "es que, este", so never),
// with the ★ words first and then the Salvadoran and Bible lists as its custom vocabulary, up to 1,000 terms.
//
// How a dictation goes: the connection opens at the tap and the setup goes first; the mic opens once Google says the setup is
// complete (so no key, a refused key or no internet never turns the mic on). Audio goes in 100 ms pieces from then on. At done the
// rest goes, then "audioStreamEnd". Google sends finished pieces of text ("finals", in order) and unfinished ones ("interim", never
// typed: the bar shows no words). When the text is complete (round 1 measured it on 273 clips):
// - a final arrives with "generationComplete" 0.09–0.65 s after done when there was still talking at done; nothing after the
//   completion ever brought more text: so the first completion after done ends it;
// - when the talking stopped before done, Google already finished the text (and said so) before done, and nothing comes after it
//   (46 of 273; 13 of 14 with silence after the speech, as a real mic gives): `quietAfterDone` ends it;
// - an unfinished piece open at done waits for its final at most `longestAfterDone`; then the finals in hand are typed.
//
// A piece counts as unfinished (its final is still owed) while: an interim came after the last final; or Google said speech started
// (voice activity START) with no END or final after it; or the last second before done was loud (over the gate) with no final
// since. A connection lost in the middle types the finals in hand at done, and the bar says the end may be missing.
//
// The same loudness gate as Gemini and Parakeet: under it nothing is typed (the audio has gone already, as with ElevenLabs). Typed:
// with Clean up on, `GentleCleanup`; off, exactly as written. No backup and no second try: a failure ends the dictation and the bar
// says why.
//
// The key goes in the `x-goog-api-key` header (as Google's own SDK opens this socket), never in the address or the log; nor do an
// error's description or a close reason. The log gets counts, times and codes only.

/// Gemini Transcribe Live 1, as the keyboard uses it.
public enum TranscribeLive {
    public static let model = "models/gemini-transcribe-live-1"
    public static let engineName = "Gemini Transcribe Live 1"
    public static let format = "16 kHz PCM, streamed"
    /// Google's limit on the custom vocabulary (its docs: up to 1,000 terms, "best ≤100").
    public static let vocabularyLimit = 1_000
    /// Audio goes in pieces of 100 ms, as round 1 sent it.
    public static let chunkSamples = 1_600
    /// No "setup complete" this long after the tap: the internet is too slow or gone (as ElevenLabs' 4 s). Round 1: 0.33 s
    /// typical, 2.6 s at the most.
    public static let connectLimit: TimeInterval = 4
    /// After done, with no unfinished piece open, the text is complete if nothing more comes this long after done (round 1: when
    /// anything came after done, it came 0.09–0.65 s after it).
    public static let quietAfterDone: TimeInterval = 0.8
    /// After done, an unfinished piece waits this long at most for its final; then the finals in hand are typed.
    public static let longestAfterDone: TimeInterval = 3
    /// Speech (over the gate) this close to done, with no final since, is a piece whose final is still owed.
    public static let loudTail: TimeInterval = 1

    public static let endpoint = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!

    /// The connection's request: the key in the `x-goog-api-key` header, nothing in the address.
    public static func request(key: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// The custom vocabulary: the ★ words first, then the keyboard's keyterm library (already kept to its rules:
    /// `KeytermLibrary`), each once (capitals and spacing aside), on one line, at most 50 characters, 1,000 in all. `starred` is
    /// how many of the ★ words made it (for the log: never which).
    public static func vocabulary(starred: [String], library: [String]) -> (terms: [String], starred: Int) {
        var terms: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) -> Bool {
            let term = raw.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard terms.count < vocabularyLimit, !term.isEmpty, term.unicodeScalars.count <= KeytermLibrary.characterLimit,
                  seen.insert(KeytermLibrary.key(term)).inserted else { return false }
            terms.append(term)
            return true
        }
        let kept = starred.filter(add).count
        library.forEach { _ = add($0) }
        return (terms, kept)
    }

    /// The first message: the model, text out, and the transcription settings (any language, word for word, the vocabulary).
    public static func setupMessage(vocabulary: [String]) -> String {
        var transcription: [String: Any] = ["languageCodes": [String](), "mode": "VERBATIM"]
        if !vocabulary.isEmpty { transcription["customVocabulary"] = vocabulary }
        let object: [String: Any] = ["setup": ["model": model, "generationConfig": ["responseModalities": ["TEXT"]],
                                               "inputAudioTranscription": transcription]]
        // Strings and arrays of strings: this can't fail.
        return (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// One piece of audio: 16-bit PCM, base64 (nothing in it needs escaping in JSON).
    public static func audioMessage(_ samples: ArraySlice<Float>) -> String {
        #"{"realtimeInput":{"audio":{"data":""# + Scribe.pcm16(samples).base64EncodedString() + #"","mimeType":"audio/pcm;rate=16000"}}}"#
    }

    /// Sent at done: no more audio.
    public static let streamEnd = #"{"realtimeInput":{"audioStreamEnd":true}}"#

    /// What a message from Google says. One message can say several things.
    public enum Event: Equatable {
        case setupComplete
        /// Unfinished text: only whether it has words is kept.
        case interim(hasWords: Bool)
        /// A finished piece of text, to append, and the language Google heard ("es", "en").
        case final(text: String, language: String?)
        /// generationComplete or turnComplete.
        case complete
        /// Google heard speech start or stop: its type, made safe for the log.
        case voiceActivity(String)
        /// The server will close soon.
        case goAway
        /// An error object: its code and status only.
        case problem(DictationFailure)
        case other
    }

    public static func parse(_ message: String) -> [Event] {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any] else { return [.other] }
        var events: [Event] = []
        if object["setupComplete"] != nil { events.append(.setupComplete) }
        if let content = object["serverContent"] as? [String: Any] {
            if let interim = content["interimInputTranscription"] as? [String: Any] {
                let text = interim["text"] as? String ?? ""
                events.append(.interim(hasWords: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            if let final = content["inputTranscription"] as? [String: Any], let text = final["text"] as? String {
                let language = (final["languageCode"] as? String).flatMap(Scribe.safeCode).map { String($0.prefix(8)) }
                events.append(.final(text: text, language: language))
            }
            if content["generationComplete"] as? Bool == true || content["turnComplete"] as? Bool == true { events.append(.complete) }
        }
        if let activity = object["voiceActivity"] as? [String: Any] {
            events.append(.voiceActivity((activity["type"] as? String).flatMap(Scribe.safeCode) ?? "unknown"))
        }
        if object["goAway"] != nil { events.append(.goAway) }
        if let error = object["error"] as? [String: Any] {
            let code = (error["code"] as? Int).map { " \($0)" } ?? ""
            let status = (error["status"] as? String).flatMap(Scribe.safeCode).map { " \($0)" } ?? ""
            events.append(.problem(DictationFailure(code: "cloudRefused transcribe error" + code + status,
                                                    message: "Transcribe Live had a problem. Try again.")))
        }
        return events.isEmpty ? [.other] : events
    }

    /// On the bar after typing what came before a lost connection.
    public static let endMayBeMissing = "Transcribe Live lost the connection: the end of what you said may be missing."

    public static let offline = DictationFailure(code: "cloudOffline transcribe at the tap",
                                                 message: "No internet: Transcribe Live needs it. Try again when you're online.")

    static let keyRefused = "Google didn't accept the Gemini key. Check it in the app, under Account."

    /// Why the connection ended before the setup was complete: numbers only (a close reason could quote the address).
    public static func failure(before end: DictationSocketEnd) -> DictationFailure {
        switch (end.httpStatus, end.closeCode) {
        case (401?, _), (403?, _):
            return DictationFailure(code: "cloudKey transcribe http \(end.httpStatus ?? 0)", message: keyRefused)
        case (429?, _):
            return DictationFailure(code: "cloudBusy transcribe http 429", message: "Transcribe Live is busy. Try again in a moment.")
        case (let status?, _):
            return DictationFailure(code: "cloudRefused transcribe http \(status)", message: "Transcribe Live had a problem. Try again.")
        case (nil, let close?):
            return closedFailure(close)
        case (nil, nil):
            return DictationFailure(code: "cloudOffline transcribe" + (end.errorCode.map { " \($0)" } ?? ""),
                                    message: "Couldn't reach Transcribe Live. Check the internet and try again.")
        }
    }

    /// A close code: 1007 a request Google can't use, 1008 a refused one (the key, or the rules), 1011 its own trouble or
    /// its quota (its docs; the reason text, which says which, is never read).
    static func closedFailure(_ close: Int) -> DictationFailure {
        switch close {
        case 1008:
            return DictationFailure(code: "cloudKey transcribe closed 1008", message: keyRefused)
        case 1011:
            return DictationFailure(code: "cloudBusy transcribe closed 1011",
                                    message: "Transcribe Live had a problem or its quota ran out. Try again in a moment.")
        default:
            return DictationFailure(code: "cloudClosed transcribe \(close)", message: "Transcribe Live closed the connection. Try again.")
        }
    }

    /// What's typed for the finals: joined in order (a space where two pieces meet without one), and with Clean up on, the
    /// keyboard's own remove-only clean-up. The note is for the log (counts only).
    public static func typed(_ finals: [String], cleansUp: Bool) -> (text: String, note: String) {
        let text = finals.reduce("") { DictationText.join($0, $1) }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleansUp else { return (text, "clean-up off") }
        let clean = GentleCleanup.clean(text)
        return (clean.text, "keyboard clean-up: \(clean.hesitations) uh/eh, \(clean.stutters) stutters, \(clean.takeBacks) take-backs")
    }
}

/// A dictation with Transcribe Live: one connection per tap, ready once Google says the setup is complete.
public final class TranscribeLiveDictationEngine: DictationEngine {
    public private(set) var checks: [String] = []

    private enum State {
        case idle, connecting, streaming, finishing, over
    }

    private let key: Result<String, DictationFailure>
    private let vocabulary: [String]
    private let starred: Int
    private let cleansUp: Bool
    private let isOffline: () -> Bool
    private let makeSocket: (URLRequest) -> DictationSocket
    private let clock: DictationClock
    private var socket: DictationSocket?
    private var state = State.idle
    private var found: (() -> Void)?
    private var ready: ((Result<DictationEngineInfo, DictationFailure>) -> Void)?
    private var done: ((Result<String, DictationFailure>) -> Void)?
    private var timer: DictationTimer?
    private var quietTimer: DictationTimer?
    /// The loudest 100 ms sent so far, for the gate at done (review of beta 37: no need to keep the audio itself).
    private var loudest = LevelSummary.floorDBFS
    /// The last piece sent, so a short tail at done is judged with it (as `LocalDictationEngine.loudestDBFS` does).
    private var lastPiece: ArraySlice<Float> = []
    /// When the last piece over the gate went, and when the last final came: speech since the last final is still owed one.
    private var loudAt: TimeInterval?
    private var finalAt: TimeInterval?
    /// Google said speech started and hasn't said it ended (or sent its final) since.
    private var speaking = false
    /// At done: the last second was loud with no final since; cleared by the next final.
    private var tailOwed = false
    public private(set) var warning: String?
    private var pending: [Float] = []
    private var samplesSent = 0
    private var messages = 0
    /// A problem while the mic is on: said at done.
    private var problem: DictationFailure?
    private var finals: [String] = []
    /// An interim with words came after the last final: a piece is still unfinished.
    private var open = false
    private var interims = 0
    private var completions = 0
    private var voiceActivity: [String: Int] = [:]
    private var language: String?
    private var closeCode: Int?
    private var openedAt: TimeInterval = 0
    private var doneAt: TimeInterval?

    /// - Parameter key: the Gemini key, or why there's none (`GeminiKey.forDictation`).
    /// - Parameter vocabulary: `TranscribeLive.vocabulary(...)`; `starred` of them are the ★ words (for the log).
    /// - Parameter makeSocket: the connection for a request (`URLSessionDictationSocket(request:)`).
    public init(key: Result<String, DictationFailure>, vocabulary: [String] = [], starred: Int = 0, cleansUp: Bool = true,
                isOffline: @escaping () -> Bool = { false },
                makeSocket: @escaping (URLRequest) -> DictationSocket = { URLSessionDictationSocket(request: $0) },
                clock: DictationClock = MainQueueClock()) {
        self.key = key
        self.vocabulary = vocabulary
        self.starred = starred
        self.cleansUp = cleansUp
        self.isOffline = isOffline
        self.makeSocket = makeSocket
        self.clock = clock
    }

    deinit {
        timer?.cancel()
        quietTimer?.cancel()
        if state != .over { socket?.close() }
    }

    public func start(language: DictationLanguage, found: @escaping () -> Void,
                      ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        guard state == .idle else { return }
        checks.append("engine \(TranscribeLive.model.replacingOccurrences(of: "models/", with: ""))")
        let key: String
        switch self.key {
        case .failure(let failure):
            state = .over
            checks.append("no key (\(failure.code))")
            return ready(.failure(failure))
        case .success(let saved):
            key = saved
        }
        if isOffline() {
            state = .over
            checks.append("offline at the tap: not connected")
            return ready(.failure(TranscribeLive.offline))
        }
        state = .connecting
        self.found = found
        self.ready = ready
        openedAt = clock.now
        checks.append("vocabulary \(vocabulary.count) terms (\(starred) ★), clean-up \(cleansUp ? "on" : "off")")
        timer = clock.after(TranscribeLive.connectLimit) { [weak self] in
            self?.failToStart(DictationFailure(code: "cloudNoAnswer transcribe",
                                               message: "Transcribe Live didn't answer. Check the internet and try again."))
        }
        let socket = makeSocket(TranscribeLive.request(key: key))
        self.socket = socket
        socket.open(received: { [weak self] message in self?.received(message) },
                    closed: { [weak self] end in self?.closed(end) })
        socket.send(TranscribeLive.setupMessage(vocabulary: vocabulary))
    }

    public func append(_ samples: [Float]) {
        guard state == .streaming, problem == nil, !samples.isEmpty else { return }
        pending.append(contentsOf: samples)
        var start = 0
        while pending.count - start >= TranscribeLive.chunkSamples {
            send(pending[start..<(start + TranscribeLive.chunkSamples)])
            start += TranscribeLive.chunkSamples
        }
        if start > 0 { pending.removeFirst(start) }
    }

    public func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {
        if state == .over { return }
        guard state == .streaming else {
            return done(.failure(DictationFailure(code: "cloudNotReady transcribe", message: "Transcribe Live wasn't ready.")))
        }
        if let problem {
            // What was finished before the connection went is typed; the bar says the end may be missing (review of beta 37).
            guard !finals.isEmpty else {
                stop()
                return done(.failure(problem))
            }
            state = .finishing
            self.done = done
            doneAt = clock.now
            warning = TranscribeLive.endMayBeMissing
            return complete(how: "the connection was lost while listening (\(problem.code)); the finals in hand")
        }
        // The tail too: with the piece before it when it's short, as the gate's own measure does.
        if !pending.isEmpty {
            measure(pending.count < TranscribeLive.chunkSamples ? lastPiece + pending[...] : pending[...])
        }
        checks.append(String(format: "loudest %.0f dBFS", loudest))
        // As for Gemini and Parakeet: nothing that quiet is typed (it has been sent already).
        guard loudest > LocalDictationEngine.speechGateDBFS else {
            checks.append("too quiet: nothing typed")
            stop()
            return done(.success(""))
        }
        state = .finishing
        self.done = done
        if !pending.isEmpty { send(pending[...]) }
        pending = []
        socket?.send(TranscribeLive.streamEnd)
        let now = clock.now
        doneAt = now
        if let loudAt, now - loudAt <= TranscribeLive.loudTail, finalAt.map({ $0 < loudAt }) ?? true { tailOwed = true }
        if owed { checks.append("at done a final was owed (" + [open ? "interim" : nil, speaking ? "voice activity" : nil,
                                                                  tailOwed ? "loud last second" : nil].compactMap { $0 }.joined(separator: ", ") + ")") }
        timer?.cancel()
        timer = clock.after(TranscribeLive.longestAfterDone) { [weak self] in
            self?.complete(how: String(format: "the longest wait, %.0f s", TranscribeLive.longestAfterDone))
        }
        waitQuietly()
    }

    /// A final is still owed: an interim newer than the last final, speech Google hasn't closed, or a loud last second.
    private var owed: Bool { open || speaking || tailOwed }

    /// After done: with no final owed, the text is complete once nothing has come for `quietAfterDone`. Started at done and
    /// again at each final after it.
    private func waitQuietly() {
        quietTimer?.cancel()
        quietTimer = clock.after(TranscribeLive.quietAfterDone) { [weak self] in
            guard let self, !self.owed else { return }
            self.complete(how: "nothing more for \(Int(TranscribeLive.quietAfterDone * 1000)) ms")
        }
    }

    public func cancel() {
        guard state != .over else { return }
        if state == .finishing { checks.append("stopped by the keyboard before the text") }
        stop()
    }

    private func received(_ message: String) {
        for event in TranscribeLive.parse(message) {
            guard state != .over else { return }
            switch event {
            case .setupComplete:
                guard state == .connecting else { continue }
                state = .streaming
                timer?.cancel()
                timer = nil
                checks.append("Transcribe Live session in \(milliseconds(since: openedAt)) ms")
                let found = self.found, ready = self.ready
                self.found = nil
                self.ready = nil
                found?()
                // Opening the mic may have ended the dictation (the mic couldn't start): then nothing more is said.
                guard state == .streaming else { return }
                ready?(.success(DictationEngineInfo(engine: TranscribeLive.engineName, format: TranscribeLive.format)))
            case .interim(let hasWords):
                interims += 1
                if hasWords { open = true }
            case .final(let text, let language):
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { finals.append(text) }
                if let language { self.language = language }
                finalAt = clock.now
                open = false
                speaking = false
                if state == .finishing {
                    tailOwed = false
                    waitQuietly()
                }
            case .complete:
                completions += 1
                // A completion after done ends it, unless a final is still owed.
                if state == .finishing, !owed { complete(how: "completed") }
            case .voiceActivity(let type):
                voiceActivity[type, default: 0] += 1
                if type.hasSuffix("start") { speaking = true }
                if type.hasSuffix("end") {
                    speaking = false
                    if state == .finishing, !owed { waitQuietly() }
                }
            case .goAway:
                checks.append("Google said it will close soon")
            case .problem(let failure):
                switch state {
                case .connecting: failToStart(failure)
                case .streaming: noteProblem(failure)
                case .finishing:
                    if finals.isEmpty { fail(failure) } else { complete(how: "after a problem (\(failure.code))") }
                case .idle, .over: break
                }
            case .other:
                break
            }
        }
    }

    private func closed(_ end: DictationSocketEnd) {
        closeCode = end.closeCode
        switch state {
        case .connecting:
            failToStart(TranscribeLive.failure(before: end))
        case .streaming:
            noteProblem(end.closeCode.map(TranscribeLive.closedFailure)
                        ?? DictationFailure(code: "cloudClosed transcribe", message: "Transcribe Live closed the connection. Try again."))
        case .finishing:
            // The finals in hand are the text; with none, it failed.
            if finals.isEmpty {
                fail(end.closeCode.map(TranscribeLive.closedFailure)
                     ?? DictationFailure(code: "cloudClosed transcribe", message: "Transcribe Live closed the connection. Try again."))
            } else {
                complete(how: "connection closed")
            }
        case .idle, .over:
            break
        }
    }

    private func noteProblem(_ failure: DictationFailure) {
        guard problem == nil else { return }
        problem = failure
        pending = []
        checks.append("problem while listening: \(failure.code)")
    }

    private func failToStart(_ failure: DictationFailure) {
        guard state == .connecting else { return }
        checks.append("no session: \(failure.code)")
        let ready = self.ready
        stop()
        ready?(.failure(failure))
    }

    private func complete(how: String) {
        guard state == .finishing else { return }
        let typed = TranscribeLive.typed(finals, cleansUp: cleansUp)
        let heard = finals.reduce("") { DictationText.join($0, $1) }.split(whereSeparator: \.isWhitespace).count
        checks.append("text \(milliseconds(since: doneAt ?? clock.now)) ms after done (\(how)), \(heard) words heard"
                      + (owed ? ", a final still owed was left out" : "") + ", " + typed.note)
        let done = self.done
        stop()
        done?(.success(typed.text))
    }

    private func fail(_ failure: DictationFailure) {
        guard state == .finishing else { return }
        checks.append("no text: \(failure.code)")
        let done = self.done
        stop()
        done?(.failure(failure))
    }

    private func send(_ samples: ArraySlice<Float>) {
        messages += 1
        samplesSent += samples.count
        if samples.count == TranscribeLive.chunkSamples {
            measure(samples)
            lastPiece = samples
        }
        socket?.send(TranscribeLive.audioMessage(samples))
    }

    /// One piece's loudness, for the gate and for the loud last second.
    private func measure(_ piece: ArraySlice<Float>) {
        var level = LevelAccumulator()
        level.add(piece)
        let dbfs = LevelSummary.dbfs(level.rms)
        loudest = max(loudest, dbfs)
        if dbfs > LocalDictationEngine.speechGateDBFS { loudAt = clock.now }
    }

    /// The end, whichever way: the connection closes and nothing more is sent or called back.
    private func stop() {
        guard state != .over else { return }
        state = .over
        timer?.cancel()
        timer = nil
        quietTimer?.cancel()
        quietTimer = nil
        socket?.close()
        lastPiece = []
        pending = []
        found = nil
        ready = nil
        done = nil
        if messages > 0 {
            checks.append(String(format: "%.1f s of audio sent in %d messages", Double(samplesSent) / Double(DictationSession.sampleRate), messages))
        }
        checks.append("\(finals.count) finals, \(interims) interims, \(completions) completions")
        if !voiceActivity.isEmpty {
            checks.append("voice activity: " + voiceActivity.keys.sorted().map { "\($0) \(voiceActivity[$0] ?? 0)" }.joined(separator: ", "))
        }
        if let language { checks.append("language heard: \(language)") }
        if let closeCode { checks.append("closed by Google: \(closeCode)") }
    }

    private func milliseconds(since start: TimeInterval) -> Int {
        Int(((clock.now - start) * 1000).rounded())
    }
}
