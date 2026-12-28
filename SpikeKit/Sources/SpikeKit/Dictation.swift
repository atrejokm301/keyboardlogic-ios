import Foundation

// Dictation (build 7): tap the mic, speak, tap done, and the text is typed. This file is the logic
// without the microphone and the speech engine. Those come in through `DictationRecorder` and
// `DictationEngine`, so the Mac can test everything here with fakes. Everything runs on the main thread.

/// One language per dictation: Apple's engine doesn't mix them.
public enum DictationLanguage: String, CaseIterable, Sendable {
    case spanish = "es-US"
    case english = "en-US"

    /// On the bar's pill.
    public var short: String { self == .spanish ? "ES" : "EN" }
    public var name: String { self == .spanish ? "Spanish" : "English" }
    public var other: DictationLanguage { self == .spanish ? .english : .spanish }
    /// As the engines name it: "es", "en".
    public var code: String { self == .spanish ? "es" : "en" }
}

/// Which languages dictation may write (build 15): English and Spanish, only one of them, or whatever is
/// heard. Kept in the keyboard's own settings; English and Spanish before any pick.
///
/// What each engine can do with it: ElevenLabs is held to the languages picked. Apple's engine hears one
/// language at a time anyway (the bar's ES/EN pill, fixed when one language is picked). Parakeet has no
/// language setting at all: see `LocalTranscriber.transcribe`.
public enum DictationLanguages: String, CaseIterable, Sendable {
    case both
    case english
    case spanish
    /// Whatever language the engine thinks it hears.
    case auto

    public static let key = "dictationLanguages"

    /// On the settings pills.
    public var title: String {
        switch self {
        case .both: return "EN + ES"
        case .english: return "English"
        case .spanish: return "Spanish"
        case .auto: return "Auto"
        }
    }

    /// For VoiceOver and the log.
    public var name: String {
        switch self {
        case .both: return "English and Spanish"
        case .english: return "English only"
        case .spanish: return "Spanish only"
        case .auto: return "any language"
        }
    }

    /// The languages dictation is held to; nil when any language goes.
    public var allowed: [DictationLanguage]? {
        switch self {
        case .both: return [.spanish, .english]
        case .english: return [.english]
        case .spanish: return [.spanish]
        case .auto: return nil
        }
    }

    /// The one language picked, if it is one.
    public var only: DictationLanguage? {
        allowed.flatMap { $0.count == 1 ? $0[0] : nil }
    }

    /// The bar's ES/EN pill may show this language (it never moves to one that was left out).
    public func allows(_ language: DictationLanguage) -> Bool {
        only.map { $0 == language } ?? true
    }

    /// The language a dictation starts in: the one picked; else the last one used; else Spanish.
    public func starting(saved: DictationLanguage?) -> DictationLanguage {
        only ?? saved ?? .spanish
    }

    public static func load(from defaults: UserDefaults) -> DictationLanguages {
        defaults.string(forKey: key).flatMap(DictationLanguages.init(rawValue:)) ?? .both
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.key)
    }
}

/// Why a dictation ended without text. `code` goes in the log and `message` on the bar. Neither ever
/// holds anything that was said.
public struct DictationFailure: Error, Equatable, Sendable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

/// The microphone. Audio arrives as 16 kHz mono samples, on the main thread.
public protocol DictationRecorder: AnyObject {
    func start(audio: @escaping ([Float]) -> Void, failed: @escaping (DictationFailure) -> Void)
    /// Mic off now. Nothing is called back after this. Safe to call more than once.
    func stop()
    /// The same, and `closed` once the mic really is closed (beta 45: WebKit takes a moment, and the keys stay silent till then).
    func stop(closed: @escaping () -> Void)
    /// What the mic said about itself once it opened, for the log: names and on/off only (build 11:
    /// which of iOS's voice processing it got, such as voice isolation).
    var startNote: String? { get }
}

extension DictationRecorder {
    public var startNote: String? { nil }
    public func stop(closed: @escaping () -> Void) {
        stop()
        closed()
    }
}

/// What the engine says once it's ready: names only, for the log.
public struct DictationEngineInfo: Equatable, Sendable {
    public var engine: String
    public var format: String

    public init(engine: String, format: String) {
        self.engine = engine
        self.format = format
    }
}

/// Speech to text. It answers on the main thread, at most once per call, and never after `cancel()`.
public protocol DictationEngine: AnyObject {
    /// Gets ready for `language`. It never asks for a permission or downloads a model: at most it claims for
    /// the keyboard a model the Mic Test app already has (iOS keeps each app's models apart). `found` comes as soon
    /// as it knows it can (its model is on the iPhone), before the slow part (loading the model); `ready`
    /// comes once it's loaded, or with the failure (then `found` may never have come).
    func start(language: DictationLanguage, found: @escaping () -> Void,
               ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void)
    /// 16 kHz mono samples, only after `ready` said yes.
    func append(_ samples: [Float])
    /// No more audio: the text.
    func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void)
    func cancel()
    /// What the engine checked along the way (yes/no, names, counts), for the log. Never what was said.
    var checks: [String] { get }
    /// Beta 37: said on the bar after its text is typed, when the text may be incomplete (Transcribe Live lost its connection
    /// in the middle and typed what it had). Nil for every other engine.
    var warning: String? { get }
}

extension DictationEngine {
    public var warning: String? { nil }
}

/// What one dictation needs from the keyboard: its microphone, and a new engine for each language tried.
public struct DictationParts {
    public var recorder: DictationRecorder
    public var makeEngine: () -> DictationEngine
    /// The engine hears Spanish and English at once (ElevenLabs), so the bar has no ES/EN pill.
    public var hearsBothLanguages: Bool
    /// Build 36 ("ElevenLabs+"): the engine that takes over, once, when the first one fails.
    public var fallback: DictationFallback?
    /// Beta 36: how long to wait for the text after done, from the seconds of audio heard (Gemini hears the whole recording
    /// only then, so a long one takes longer: `Gemini.textLimit`). Nil, as for every other engine: `DictationSession.textLimit`,
    /// or `textLimitWithBackup` with a fallback.
    public var textLimit: ((_ audioSeconds: Double) -> TimeInterval)?

    public init(recorder: DictationRecorder, makeEngine: @escaping () -> DictationEngine,
                hearsBothLanguages: Bool = false, fallback: DictationFallback? = nil,
                textLimit: ((_ audioSeconds: Double) -> TimeInterval)? = nil) {
        self.recorder = recorder
        self.makeEngine = makeEngine
        self.hearsBothLanguages = hearsBothLanguages
        self.fallback = fallback
        self.textLimit = textLimit
    }
}

/// An engine that takes over a dictation when the first engine fails (build 36: Parakeet on the iPhone when
/// ElevenLabs can't be reached, refuses, or never sends the text). It gets everything heard so far, so
/// nothing has to be said again, and it's used at most once per dictation.
public struct DictationFallback {
    /// For the log: "Parakeet".
    public var name: String
    /// The engine it backs up, for the log when that one failed before saying its name: "ElevenLabs".
    public var replacing: String
    public var makeEngine: () -> DictationEngine

    public init(name: String, replacing: String = "the first engine", makeEngine: @escaping () -> DictationEngine) {
        self.name = name
        self.replacing = replacing
        self.makeEngine = makeEngine
    }

    /// Failures another engine can't help with: nothing was said, or too little to write.
    public static let notHelped: Set<String> = ["cloudTooShort", "noWords", "cloud insufficient_audio_activity"]

    /// Failures that won't fix themselves (the key, the credits, the terms): the backup still writes the text,
    /// and the bar says why, so a dead key or empty account never hides behind it (build 36 review).
    public static func needsUser(_ code: String) -> Bool {
        code.hasPrefix("cloudKey") || code.contains("auth") || code.contains("quota") || code.contains("terms")
    }
}

public protocol DictationTimer: AnyObject {
    func cancel()
}

/// Time for a dictation: the real clock in the keyboard, a hand-turned one in the tests.
public protocol DictationClock: AnyObject {
    var now: TimeInterval { get }
    func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) -> DictationTimer
}

public final class MainQueueClock: DictationClock {
    public init() {}

    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) -> DictationTimer {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return WorkItemTimer(item)
    }

    private final class WorkItemTimer: DictationTimer {
        let item: DispatchWorkItem

        init(_ item: DispatchWorkItem) {
            self.item = item
        }

        func cancel() {
            item.cancel()
        }
    }
}

/// How a dictation ended.
public struct DictationEnd: Equatable {
    /// What to type; nil when there's nothing to type.
    public var text: String?
    /// What to show on the bar when it failed.
    public var failure: DictationFailure?
    public var report: DictationReport
    /// Build 36: the backup wrote the text, but the first engine failed in a way only the user can fix (its
    /// message).
    public var notice: String? = nil
    /// Beta 37: the engine's `warning`, shown after its text is typed.
    public var warning: String? = nil
}

/// One dictation, from the mic tap to the text.
///
/// The engine starts first, and the mic opens as soon as the engine has found its model, so a missing
/// model never turns the mic on (no orange dot, no paused music). The mic opening and the model loading
/// then overlap; audio that arrives before the engine is ready waits in memory and is handed over once it is. Switching language starts a new engine and hands it everything heard
/// so far, so nothing has to be said again. Done turns the mic off and asks the engine for the text.
public final class DictationSession {
    public enum Phase: Equatable, Sendable {
        /// The mic is opening; nothing heard yet.
        case starting
        /// Audio is coming in.
        case listening
        /// The mic is off; waiting for the text.
        case finishing
        case ended
    }

    /// The engine hasn't found its model this long after the tap (or a language switch): it's stuck.
    public static let modelCheckLimit: TimeInterval = 5
    /// No audio this long after the mic was asked to open: the mic didn't start.
    public static let noAudioLimit: TimeInterval = 6
    /// No text this long after done: the engine is stuck.
    public static let textLimit: TimeInterval = 15
    /// The same, for an engine with a backup behind it (build 36): ElevenLabs answers in 0.1–0.3 s, so after
    /// this long the backup starts instead of waiting 15 s first.
    public static let textLimitWithBackup: TimeInterval = 6
    /// The longest dictation. At this length it finishes as if done was tapped.
    public static let longest: TimeInterval = 60
    public static let sampleRate = 16_000

    public private(set) var phase: Phase = .starting
    public private(set) var language: DictationLanguage
    /// How loud the latest audio was, from 0 (quiet) to 1 (loud), for the bar.
    public private(set) var level: Double = 0
    /// Something the bar shows changed: the phase, the language or the level (at most 10 times a second).
    public var onChange: (() -> Void)?
    /// Called once, when the dictation is over. With nobody listening then (the keyboard is closed for a moment because the
    /// phone is being turned), the end waits here for whoever listens next.
    public var onEnd: ((DictationEnd) -> Void)? { didSet { tellTheEnd() } }
    private var untoldEnd: DictationEnd?

    private let recorder: DictationRecorder
    private var makeEngine: () -> DictationEngine
    /// Taken (set to nil) when it takes over.
    private var fallback: DictationFallback?
    /// `DictationParts.textLimit`, for the first engine only: dropped when a fallback takes over.
    private var textLimitFor: ((Double) -> TimeInterval)?
    private let clock: DictationClock
    private var engine: DictationEngine?
    /// Counts engines, so a late answer from one that a language switch replaced is ignored.
    private var engineNumber = 0
    private var engineInfo: DictationEngineInfo?
    private var samples: [Float] = []
    /// How many of `samples` the current engine has been given.
    private var handedOver = 0
    /// Done was tapped before the engine was ready: it's asked for the text once it is.
    private var textWanted = false
    private var micOpened = false
    private var timer: DictationTimer?
    private var tappedAt: TimeInterval = 0
    private var doneAt: TimeInterval?
    private var levelShownAt: TimeInterval?
    private var report: DictationReport
    /// See `DictationEnd.notice`.
    private var notice: String?
    /// See `DictationEnd.warning`.
    private var warning: String?

    public init(language: DictationLanguage, parts: DictationParts, clock: DictationClock = MainQueueClock()) {
        self.language = language
        recorder = parts.recorder
        makeEngine = parts.makeEngine
        fallback = parts.fallback
        textLimitFor = parts.textLimit
        self.clock = clock
        report = DictationReport(language: language)
    }

    /// The mic was tapped.
    public func start() {
        guard phase == .starting, engine == nil else { return }
        tappedAt = clock.now
        waitForTheModelCheck()
        startEngine()
    }

    private func waitForTheModelCheck() {
        timer?.cancel()
        timer = clock.after(Self.modelCheckLimit) { [weak self] in
            self?.engineFailed(DictationFailure(code: "engineSilent", message: "Apple's speech engine didn't answer. Try again."))
        }
    }

    /// Once, when the first engine has found its model. The mic's own time limit starts now.
    private func openMic() {
        guard !micOpened, phase == .starting else { return }
        micOpened = true
        report.modelFoundMilliseconds = Self.milliseconds(clock.now - tappedAt)
        timer?.cancel()
        timer = clock.after(Self.noAudioLimit) { [weak self] in
            self?.end(failure: DictationFailure(code: "noAudio", message: "The microphone didn't start. Try again."))
        }
        recorder.start(audio: { [weak self] in self?.heard($0) },
                       failed: { [weak self] in self?.micStopped($0) })
    }

    /// Done was tapped: the mic goes off and the engine writes the text. Before any audio, it's a cancel.
    public func finish() {
        switch phase {
        case .starting:
            cancel(reason: "done before any audio")
        case .listening:
            phase = .finishing
            doneAt = clock.now
            recorder.stop()
            timer?.cancel()
            waitForText()
            onChange?()
            if engineInfo != nil { askForText() } else { textWanted = true }
        case .finishing, .ended:
            break
        }
    }

    private func waitForText() {
        timer?.cancel()
        let audioSeconds = Double(samples.count) / Double(Self.sampleRate)
        let limit = textLimitFor?(audioSeconds) ?? (fallback == nil ? Self.textLimit : Self.textLimitWithBackup)
        timer = clock.after(limit) { [weak self] in
            self?.engineFailed(DictationFailure(code: "textTimeout", message: "No text came back. Try again."))
        }
    }

    /// The engine failed (or never sent the text). With a fallback still unused, it takes over with
    /// everything heard so far; otherwise the dictation ends with the failure.
    private func engineFailed(_ failure: DictationFailure) {
        guard phase != .ended else { return }
        guard let fallback, !DictationFallback.notHelped.contains(failure.code) else { return end(failure: failure) }
        self.fallback = nil
        textLimitFor = nil
        // Cancelled first, so its own last lines (audio sent, "stopped by the keyboard") are in its checks.
        engine?.cancel()
        let checks = engine?.checks ?? []
        report.notes.append("\(engineInfo?.engine ?? fallback.replacing) failed (\(failure.code)): \(fallback.name) took over"
                            + (checks.isEmpty ? "" : " · its checks: " + checks.joined(separator: "; ")))
        if DictationFallback.needsUser(failure.code) { notice = failure.message }
        makeEngine = fallback.makeEngine
        // As a language switch does: before the mic opened, the new engine gets the whole time for its model
        // check; after done, the whole time for the text, which it's asked for once it's ready.
        if !micOpened { waitForTheModelCheck() }
        if phase == .finishing {
            textWanted = true
            waitForText()
        }
        startEngine()
    }

    /// Ends without typing anything: cancel was tapped, the keyboard closed, or another field took over. Also once the
    /// text is written, as long as nobody was told.
    public func cancel(reason: String) {
        let outcome = "cancelled (\(reason))"
        if var untold = untoldEnd {
            untold.text = nil
            untold.failure = nil
            untold.notice = nil
            untold.warning = nil
            untold.report.outcome = outcome
            untoldEnd = untold
        }
        end(outcome: outcome)
    }

    /// The language pill was tapped: a new engine for the other language gets everything heard so far.
    public func switchLanguage() {
        guard phase == .starting || phase == .listening else { return }
        language = language.other
        report.language = language
        report.languageSwitches += 1
        engine?.cancel()
        // Before the mic opened, the new engine gets the whole time for its own model check.
        if !micOpened { waitForTheModelCheck() }
        startEngine()
        if phase != .ended { onChange?() }
    }

    private func startEngine() {
        engineNumber += 1
        let number = engineNumber
        engineInfo = nil
        handedOver = 0
        let engine = makeEngine()
        self.engine = engine
        engine.start(language: language, found: { [weak self] in
            guard let self, number == self.engineNumber, self.phase != .ended else { return }
            self.openMic()
        }, ready: { [weak self] result in
            guard let self, number == self.engineNumber, self.phase != .ended else { return }
            switch result {
            case .success(let info):
                self.engineInfo = info
                self.handOver()
                if self.textWanted { self.askForText() }
            case .failure(let failure):
                self.engineFailed(failure)
            }
        })
    }

    private func heard(_ chunk: [Float]) {
        guard phase == .starting || phase == .listening, !chunk.isEmpty else { return }
        let now = clock.now
        var changed = false
        if phase == .starting {
            phase = .listening
            report.firstAudioMilliseconds = Self.milliseconds(now - tappedAt)
            timer?.cancel()
            timer = nil
            changed = true
        }
        samples.append(contentsOf: chunk)
        if levelShownAt.map({ now - $0 >= 0.1 }) ?? true {
            levelShownAt = now
            level = DictationText.level(of: chunk)
            changed = true
        }
        handOver()
        if changed { onChange?() }
        if samples.count >= Int(Self.longest) * Self.sampleRate, phase == .listening {
            report.reachedLongest = true
            finish()
        }
    }

    private func handOver() {
        guard let engine, engineInfo != nil, handedOver < samples.count else { return }
        engine.append(Array(samples[handedOver...]))
        handedOver = samples.count
    }

    private func askForText() {
        textWanted = false
        guard let engine else { return }
        let number = engineNumber
        engine.finish { [weak self] result in
            guard let self, number == self.engineNumber, self.phase == .finishing else { return }
            switch result {
            case .success(let text):
                self.report.textMilliseconds = self.doneAt.map { Self.milliseconds(self.clock.now - $0) }
                self.warning = self.engine?.warning
                let trimmed = DictationText.typeable(text).trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    self.end(failure: DictationFailure(code: "noWords", message: "No words heard. Try again."))
                } else {
                    self.end(text: trimmed)
                }
            case .failure(let failure):
                self.engineFailed(failure)
            }
        }
    }

    /// The mic stopped by itself (a call, Siri, WebKit gave up). After audio, what was heard is still written.
    private func micStopped(_ failure: DictationFailure) {
        switch phase {
        case .starting:
            end(failure: failure)
        case .listening:
            report.notes.append("the mic stopped by itself (\(failure.code))")
            finish()
        case .finishing, .ended:
            break
        }
    }

    private func end(text: String? = nil, failure: DictationFailure? = nil, outcome: String? = nil) {
        guard phase != .ended else { return }
        phase = .ended
        timer?.cancel()
        timer = nil
        if let note = recorder.startNote { report.notes.append(note) }
        recorder.stop()
        // An engine that wrote the text is done; any other is stopped.
        if text == nil { engine?.cancel() }
        report.engine = engineInfo?.engine
        report.format = engineInfo?.format
        report.checks = engine?.checks ?? []
        engine = nil
        report.audioSeconds = Double(samples.count) / Double(Self.sampleRate)
        if let sound = SoundSummary(samples: samples, sampleRate: Self.sampleRate) { report.notes.append(sound.note) }
        samples = []
        if let text {
            report.characters = text.count
            report.words = text.split(whereSeparator: \.isWhitespace).count
        }
        report.outcome = outcome ?? failure.map { "failed: \($0.code)" } ?? "typed"
        onChange = nil
        untoldEnd = DictationEnd(text: text, failure: failure, report: report, notice: notice, warning: text == nil ? nil : warning)
        tellTheEnd()
    }

    private func tellTheEnd() {
        guard let end = untoldEnd, let tell = onEnd else { return }
        untoldEnd = nil
        onEnd = nil
        tell(end)
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}

/// One line in the keyboard's log per dictation: timings, sizes and checks, never what was said.
public struct DictationReport: Equatable, Sendable {
    public var language: DictationLanguage
    public var engine: String?
    public var format: String?
    public var checks: [String] = []
    public var notes: [String] = []
    /// From the tap to the engine having found its model (when the mic was asked to open).
    public var modelFoundMilliseconds: Int?
    public var firstAudioMilliseconds: Int?
    public var audioSeconds: Double = 0
    /// From done to the text.
    public var textMilliseconds: Int?
    public var characters = 0
    public var words = 0
    public var languageSwitches = 0
    public var reachedLongest = false
    public var outcome = ""

    public init(language: DictationLanguage) {
        self.language = language
    }

    public var line: String {
        var parts = ["Dictation \(language.rawValue): \(outcome)"]
        parts.append("engine " + (engine ?? "not ready") + (format.map { " (\($0))" } ?? ""))
        if let modelFoundMilliseconds { parts.append("model found \(modelFoundMilliseconds) ms after the tap") }
        parts.append("first audio " + (firstAudioMilliseconds.map { "\($0) ms after the tap" } ?? "none"))
        parts.append(String(format: "%.1f s of audio", audioSeconds))
        if let textMilliseconds { parts.append("text \(textMilliseconds) ms after done") }
        if characters > 0 { parts.append("\(characters) characters, \(words) words") }
        if languageSwitches > 0 { parts.append("language switched \(languageSwitches)×") }
        if reachedLongest { parts.append("stopped at \(Int(DictationSession.longest)) s") }
        parts += notes
        if !checks.isEmpty { parts.append("checks: " + checks.joined(separator: "; ")) }
        return parts.joined(separator: " · ")
    }
}

public enum DictationText {
    /// Punctuation that sticks to the word before it.
    static let closing: Set<Character> = [",", ".", ";", ":", "!", "?", ")", "]", "}", "…"]
    /// Characters a dictation can follow with no space. Straight quotes can open or close: see `opens`.
    static let opening: Set<Character> = ["(", "[", "{", "¿", "¡", "“", "‘", "«", "/"]

    /// What can be typed of an engine's text. Line breaks and tabs become spaces: a line break reaches the
    /// app as Return, which can send a message or run a command. Control characters and text-direction
    /// marks are dropped: they could make the text look different from what it is. Runs of spaces become
    /// one. Nothing else changes, so the words stay exactly as written.
    public static func typeable(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var lastWasSpace = false
        for scalar in text.unicodeScalars {
            if scalar == " " || scalar == "\t" || CharacterSet.newlines.contains(scalar) {
                if !lastWasSpace { result.append(" ") }
                lastWasSpace = true
            } else if scalar.properties.generalCategory == .control || directionMarks.contains(scalar.value) {
                continue
            } else {
                result.append(scalar)
                lastWasSpace = false
            }
        }
        return String(result)
    }

    /// Left-to-right and right-to-left marks, embeddings, overrides and isolates.
    static let directionMarks: Set<UInt32> = [0x200E, 0x200F, 0x061C, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                                               0x2066, 0x2067, 0x2068, 0x2069]

    /// Joins two pieces of the engine's text with one space where they meet without one.
    public static func join(_ text: String, _ piece: String) -> String {
        guard let last = text.last, let first = piece.first else { return text + piece }
        if last.isWhitespace || first.isWhitespace || closing.contains(first) { return text + piece }
        return text + " " + piece
    }

    /// What to type for dictated `text` with `before` and `after` around the cursor: a space first if it
    /// would otherwise stick to the word before it, and one after unless the text after the cursor already
    /// starts with a space or closing punctuation. With that last space the next word typed starts fresh,
    /// so autocorrect never reaches back into what was dictated.
    public static func insertion(_ text: String, before: String?, after: String? = nil) -> String {
        var result = text
        if let first = text.first, let before, let last = before.last,
           !last.isWhitespace, !closing.contains(first), !opens(before) {
            result = " " + result
        }
        let spaceFollows = after?.first.map { $0.isWhitespace || closing.contains($0) } ?? false
        if let end = result.last, !end.isWhitespace, !spaceFollows { result += " " }
        return result
    }

    /// The text before the cursor ends with something that opens: a bracket, ¿, ¡, a curly opening quote,
    /// or a straight quote at the start or after a space (after a word, a straight quote closes).
    static func opens(_ before: String) -> Bool {
        guard let last = before.last else { return false }
        if opening.contains(last) { return true }
        guard last == "\"" || last == "'" else { return false }
        guard let previous = before.dropLast().last else { return true }
        return previous.isWhitespace || opening.contains(previous)
    }

    /// The level bars' height for some audio: its loudness from -55 dBFS (a quiet room) to -15 dBFS
    /// (talking close to the phone), as 0 to 1.
    public static func level(of samples: [Float]) -> Double {
        var accumulator = LevelAccumulator()
        accumulator.add(samples)
        let dbfs = LevelSummary.dbfs(accumulator.rms)
        return min(1, max(0, (dbfs + 55) / 40))
    }
}
