import Foundation

// Offline dictation (build 12): Parakeet runs on the iPhone itself, inside the keyboard, so nothing leaves
// the phone (Whisper did too until 2026-12-15). This file is the logic around a model, with the model itself
// coming in through `LocalTranscriber`, so the Mac tests it with fakes. The real model is in the LocalSpeech
// package (FluidAudio for Parakeet).
//
// Rules it keeps:
// - The mic opens only for a model whose files are on the iPhone and that this keyboard has loaded
//   before (`found` comes only then), so a missing or never-loaded model never turns the mic on.
// - The first load in a keyboard compiles the model for the Neural Engine: 11 and 20 s on an iPhone 17 Pro Max,
//   over two minutes on an iPhone Duo (with the keyboard put away part of that time). That
//   never happens inside a dictation: the tap starts it in the background and says so, and the next tap
//   after it finished dictates normally.
// - Silence and faint noise are never sent to the model: Parakeet wrote "Yeah." for 0.4 s of hiss on the
//   Mac. Those end as "No words heard".
// - Nothing is called back after `cancel()`.
// - A model is never let go under a dictation that loads or writes with it (`LoadingModel`'s uses).

/// One speech model that runs on the iPhone. Called from the main thread; `load` and `transcribe` may do
/// their work elsewhere but finish before they return.
public protocol LocalTranscriber: AnyObject {
    /// For the bar and the log: "Parakeet".
    var displayName: String { get }
    /// Names the model and its version, for the readiness record and the log ("parakeet-ultra").
    var modelID: String { get }
    /// Its files are on this iPhone: a quick look, no loading.
    var isInstalled: Bool { get }
    /// Loaded in this process right now.
    var isLoaded: Bool { get }
    /// A load is running in this process.
    var isLoading: Bool { get }
    /// A dictation or a first load is using it.
    var inUse: Bool { get }
    /// Names this install of the model for the readiness record: a model removed and downloaded again is
    /// compiled again, so it starts unprepared.
    var readinessID: String { get }
    /// Memory the model needs in the keyboard to load and run, in MB. Checked before loading.
    var memoryNeedMB: Double { get }
    /// True: it stays loaded for the next dictation. False: it's let go when its last use ends.
    var keepsLoaded: Bool { get }
    /// A dictation or a first load starts using it: it isn't let go until `endUse`.
    func beginUse()
    /// That use ended.
    func endUse()
    /// Loads it; returns at once when it's loaded already.
    func load() async throws
    /// 16 kHz mono samples to text, exactly as the model wrote it. `languages` is asked at each
    /// dictation (a model stays loaded between them): Parakeet has no language setting and can only be
    /// kept to Latin letters.
    func transcribe(_ samples: [Float], languages: DictationLanguages) async throws -> String
    /// Lets the model go (frees its memory): now when nobody uses it and no load runs, else when that ends.
    /// Safe to call when it isn't loaded.
    func unload()
    /// False: it loads in a moment even the first time (beta 31, Kirinki: nothing to compile for the Neural Engine), so a
    /// dictation may start with it right away.
    var needsFirstLoad: Bool { get }
    /// What the last transcription did besides writing, for the log: counts and times, never words (beta 31).
    var lastNote: String { get }
}

public extension LocalTranscriber {
    var needsFirstLoad: Bool { true }
    var lastNote: String { "" }
}

/// Which models this keyboard has loaded at least once, so their next load is quick. Kept in the keyboard's
/// own settings: the Neural Engine's compiled copy belongs to the keyboard, not to the Mic Test app.
public protocol LocalModelReadiness: AnyObject {
    func wasPrepared(_ modelID: String) -> Bool
    func markPrepared(_ modelID: String)
}

/// Readiness kept in a UserDefaults, under the model's readiness ID, with the app's build and iOS version as
/// the value (`build`): an app or iOS update may make iOS compile the model again, so those start unprepared.
public final class DefaultsReadiness: LocalModelReadiness {
    private let defaults: UserDefaults
    private let build: String
    /// Beta 43: the App Group's settings, where the app reads what the keyboard has ready (it only reads there, never decides).
    private let shared: UserDefaults?

    public init(defaults: UserDefaults, build: String, shared: UserDefaults? = nil) {
        self.defaults = defaults
        self.build = build
        self.shared = shared
    }

    /// The build and iOS of whoever asks: the app and the keyboard inside it have the same ("43 · 27.3.0 24C64").
    public static func build(of bundle: Bundle = .main) -> String {
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        // Numbers only: `operatingSystemVersionString` is written in the language of whoever asks.
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var name = [CChar](repeating: 0, count: 64), size = name.count
        let osBuild = sysctlbyname("kern.osversion", &name, &size, nil, 0) == 0 ? String(cString: name) : "?"
        return "\(build) · \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) \(osBuild)"
    }

    private func key(_ modelID: String) -> String { "localModelPrepared.\(modelID)" }

    public func wasPrepared(_ modelID: String) -> Bool {
        guard defaults.string(forKey: key(modelID)) == build else { return false }
        // Full Access may have come after the first load: the app learns of it now.
        if let shared, shared.string(forKey: key(modelID)) != build { shared.set(build, forKey: key(modelID)) }
        return true
    }

    public func markPrepared(_ modelID: String) {
        defaults.set(build, forKey: key(modelID))
        shared?.set(build, forKey: key(modelID))
    }

    /// Forgets every model, so each one is prepared again before its next dictation.
    public func forgetAll() {
        for store in [defaults, shared].compactMap({ $0 }) {
            for key in store.dictionaryRepresentation().keys where key.hasPrefix("localModelPrepared.") {
                store.removeObject(forKey: key)
            }
        }
    }
}

/// Loads a model for the first time, outside any dictation. One model at a time, once per keyboard process.
public final class LocalModelPreparer {
    public enum State: Equatable {
        case idle
        case preparing(modelID: String)
    }

    public enum Outcome: Equatable {
        /// Its first load runs now (or already did).
        case started
        /// Another model's first load is running.
        case busy
        /// The keyboard hasn't the memory the model needs.
        case lowMemory
        case notInstalled
    }

    public private(set) var state = State.idle
    /// One line for the log when a first load ends: the model, how long it took, and how it ended.
    public var onLine: ((String) -> Void)?
    /// Something the settings panel shows changed (a first load started or ended).
    public var onChange: (() -> Void)?

    private let readiness: LocalModelReadiness
    private let availableMB: () -> Double?
    private let clock: DictationClock

    public init(readiness: LocalModelReadiness,
                availableMB: @escaping () -> Double? = { ProcessMetrics.availableBytes().map(ProcessMetrics.megabytes) },
                clock: DictationClock = MainQueueClock()) {
        self.readiness = readiness
        self.availableMB = availableMB
        self.clock = clock
    }

    public func isPreparing(_ modelID: String) -> Bool { state == .preparing(modelID: modelID) }

    /// Starts the first load of `model` unless one is already running. One at a time: two at once could run
    /// the keyboard out of memory. Not with less memory left than the model needs: a keyboard iOS kills
    /// while loading would try again at every tap.
    @discardableResult
    public func prepare(_ model: LocalTranscriber) -> Outcome {
        switch state {
        case .preparing(let id):
            return id == model.modelID ? .started : .busy
        case .idle:
            break
        }
        guard model.isInstalled else { return .notInstalled }
        if !model.isLoaded, !model.isLoading, let available = availableMB(), available < model.memoryNeedMB {
            return .lowMemory
        }
        let id = model.modelID
        let readinessID = model.readinessID
        state = .preparing(modelID: id)
        onChange?()
        let started = clock.now
        model.beginUse()
        Task { @MainActor [weak self] in
            var outcome = "ready"
            do {
                try await model.load()
            } catch {
                outcome = "failed (\(LocalDictationEngine.describe(error)))"
            }
            // Kept loaded only when the model stays loaded between dictations anyway (and wasn't let go).
            model.endUse()
            guard let self else { return }
            let seconds = self.clock.now - started
            if outcome == "ready" { self.readiness.markPrepared(readinessID) }
            self.state = .idle
            self.onLine?(String(format: "First load of %@: %@ · %.1f s", id, outcome, seconds))
            self.onChange?()
        }
        return .started
    }
}

/// A dictation with a model on the iPhone.
public final class LocalDictationEngine: DictationEngine {
    /// The loudest tenth of a second must be louder than this, or nothing is sent to the model.
    public static let speechGateDBFS = LevelSummary.voiceThresholdDBFS

    public private(set) var checks: [String] = []

    private let model: LocalTranscriber
    /// The languages picked in the settings, as they were when this dictation began.
    private let languages: DictationLanguages
    private let readiness: LocalModelReadiness
    private let preparer: LocalModelPreparer
    private let availableMB: () -> Double?
    private let clock: DictationClock
    private var samples: [Float] = []
    private var started = false
    private var loaded = false
    private var cancelled = false
    private var finishing = false
    /// A transcription is running; a cancel lets its result go, and its use of the model ends with it.
    private var transcribing = false
    /// This dictation holds a use of the model (from before its load to after its last call).
    private var holdsUse = false

    public init(model: LocalTranscriber, languages: DictationLanguages = .auto,
                readiness: LocalModelReadiness, preparer: LocalModelPreparer,
                availableMB: @escaping () -> Double? = { ProcessMetrics.availableBytes().map(ProcessMetrics.megabytes) },
                clock: DictationClock = MainQueueClock()) {
        self.model = model
        self.languages = languages
        self.readiness = readiness
        self.preparer = preparer
        self.availableMB = availableMB
        self.clock = clock
    }

    public func start(language: DictationLanguage, found: @escaping () -> Void,
                      ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        guard !started, !cancelled else { return }
        started = true
        let name = model.displayName
        checks.append("engine \(model.modelID)")
        checks.append("languages \(languages.rawValue)")
        guard model.isInstalled else {
            checks.append("model files missing")
            // Removed in Mic Test while loaded (or loading) here: its memory goes too.
            if model.isLoaded || model.isLoading { model.unload() }
            ready(.failure(DictationFailure(code: "localNotInstalled",
                                            message: "\(name) isn't on this iPhone yet. Download it in the app, under Dictation.")))
            return
        }
        let wasLoaded = model.isLoaded
        guard wasLoaded || !model.needsFirstLoad || readiness.wasPrepared(model.readinessID) else {
            switch preparer.prepare(model) {
            case .started:
                checks.append("first load started")
                ready(.failure(DictationFailure(
                    code: "localFirstLoad",
                    message: "Getting \(name) ready on this iPhone. First time only: it can take a couple of minutes. The mic stays off until then.")))
            case .busy:
                checks.append("first load waits (another model is loading)")
                ready(.failure(DictationFailure(code: "localFirstLoad",
                                                message: "Another model is getting ready. Try \(name) again in a couple of minutes.")))
            case .lowMemory:
                checks.append("first load waits (low memory)")
                ready(.failure(DictationFailure(
                    code: "localLowMemory",
                    message: "Not enough memory in the keyboard to get \(name) ready right now. Pick another engine in the keyboard's settings for now.")))
            case .notInstalled:
                checks.append("model files missing")
                ready(.failure(DictationFailure(code: "localNotInstalled",
                                                message: "\(name) isn't on this iPhone yet. Download it in the app, under Dictation.")))
            }
            return
        }
        // A load already running (a first load, or a dictation just cancelled) is joined, not counted again.
        if !wasLoaded, !model.isLoading, let available = availableMB() {
            checks.append(String(format: "%.0f MB free before loading", available))
            guard available >= model.memoryNeedMB else {
                ready(.failure(DictationFailure(
                    code: "localLowMemory",
                    message: "Not enough memory in the keyboard for \(name) right now. Pick another engine in the keyboard's settings for now.")))
                return
            }
        }
        // The model is here and was loaded before: the mic opens now, while it loads.
        model.beginUse()
        holdsUse = true
        found()
        // The session can end inside `found` (a mic that fails at once): then nothing loads.
        guard !cancelled else {
            releaseUse()
            return
        }
        let loadStarted = clock.now
        let model = self.model
        Task { @MainActor [weak self] in
            var failure: Error?
            do {
                try await model.load()
            } catch {
                failure = error
            }
            guard let self else {
                model.endUse()
                return
            }
            guard !self.cancelled else {
                self.releaseUse()
                return
            }
            if let failure {
                self.checks.append("load failed: \(Self.describe(failure))")
                self.releaseUse()
                ready(.failure(DictationFailure(code: "localLoadFailed",
                                                message: "\(name) couldn't load. Try again, or pick another engine.")))
                return
            }
            self.loaded = true
            self.checks.append(wasLoaded ? "already loaded"
                               : "loaded in \(Self.milliseconds(self.clock.now - loadStarted)) ms")
            ready(.success(DictationEngineInfo(engine: name, format: "on this iPhone, 16 kHz")))
        }
    }

    public func append(_ samples: [Float]) {
        guard loaded, !cancelled, !finishing else { return }
        self.samples.append(contentsOf: samples)
    }

    public func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {
        guard loaded, !cancelled, !finishing else { return }
        finishing = true
        let audio = samples
        samples = []
        let loudest = Self.loudestDBFS(audio)
        checks.append(String(format: "loudest %.0f dBFS", loudest))
        guard loudest > Self.speechGateDBFS else {
            checks.append("too quiet: not sent to the model")
            releaseUse()
            done(.success(""))
            return
        }
        transcribing = true
        let began = clock.now
        let model = self.model
        let languages = self.languages
        Task { @MainActor [weak self] in
            var written: Result<String, Error>
            do {
                written = .success(try await model.transcribe(audio, languages: languages))
            } catch {
                written = .failure(error)
            }
            guard let self else {
                model.endUse()
                return
            }
            self.transcribing = false
            self.releaseUse()
            let result: Result<String, DictationFailure>
            switch written {
            case .success(let text):
                result = .success(text)
            case .failure(let error):
                self.checks.append("transcription failed: \(Self.describe(error))")
                result = .failure(DictationFailure(code: "localFailed",
                                                   message: "\(model.displayName) couldn't write it. Try again."))
            }
            guard !self.cancelled else { return }
            self.checks.append("model ran \(Self.milliseconds(self.clock.now - began)) ms")
            if case .success = result, !model.lastNote.isEmpty { self.checks.append(model.lastNote) }
            done(result)
        }
    }

    public func cancel() {
        guard !cancelled else { return }
        cancelled = true
        samples = []
        // A running load or transcription ends this dictation's use when it ends (above); otherwise it ends now.
        if loaded, !transcribing { releaseUse() }
    }

    private func releaseUse() {
        guard holdsUse else { return }
        holdsUse = false
        model.endUse()
    }

    /// The loudest 100 ms of the audio, in dBFS. A last piece shorter than 100 ms joins the window before it,
    /// so a click at the very end isn't judged on its own.
    public static func loudestDBFS(_ samples: [Float]) -> Double {
        let window = DictationSession.sampleRate / 10
        var loudest = LevelSummary.floorDBFS
        var start = 0
        while start < samples.count {
            var end = min(samples.count, start + window)
            if samples.count - end < window { end = samples.count }
            var level = LevelAccumulator()
            level.add(samples[start..<end])
            loudest = max(loudest, LevelSummary.dbfs(level.rms))
            start = end
        }
        return loudest
    }

    /// An error's type and code, for the log: never its message, which could quote what was said.
    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(String(describing: type(of: error))) \(ns.code)"
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}

/// Which engine dictates (build 12), picked in the keyboard's settings. Kept in the keyboard's own settings.
public enum DictationChoice: String, CaseIterable, Sendable {
    /// Build 36: ElevenLabs, and Parakeet on the iPhone when there's no internet or ElevenLabs fails; Parakeet
    /// then gets everything heard so far. Its pill isn't "Auto": the languages row already has one.
    case auto
    case elevenLabs
    /// Beta 36: Gemini 3.5 Flash hears the whole recording when done is tapped, with the listening prompt (`Gemini`). No
    /// backup: a failure ends the dictation and the bar says why.
    case gemini
    /// Beta 37: Gemini Transcribe Live 1, streamed while the mic is on (`TranscribeLive`), with the Gemini key. No backup
    /// either.
    case transcribeLive
    case parakeet
    /// Beta 31: Kirinki-110M, a small English model that comes inside the keyboard.
    case kirinki
    case apple

    public static let key = "dictationEngine"

    /// The engines with a button in the keyboard and the app. Parakeet got its button back in beta 31, with Kirinki beside
    /// it; it's still ElevenLabs+'s backup when offline. Apple's engine stays for a missing ElevenLabs key. Gemini (beta
    /// 36) goes with the cloud's, and Transcribe Live (beta 37) beside it.
    public static let offered: [DictationChoice] = [.auto, .elevenLabs, .gemini, .transcribeLive, .parakeet, .kirinki]

    /// Beta 42: where this engine runs, in one line under its button in the keyboard, so both choices of the Dictation page show
    /// at once. The app's Dictation tab says the rest. `ready`: the engine on this iPhone was set up once already.
    public func line(keySaved: Bool = true, ready: Bool = true) -> String {
        switch self {
        case .auto:
            return keySaved ? "ElevenLabs in the cloud; offline, Parakeet on this iPhone."
                : "No ElevenLabs key yet, so Parakeet on this iPhone dictates."
        case .elevenLabs:
            return keySaved ? "In the cloud, Spanish and English mixed. Needs the internet."
                : "No key yet, so Apple's engine dictates. Add yours in the app."
        case .gemini:
            return keySaved ? "In the cloud, written when you tap done. No backup offline."
                : "No key yet, so Gemini can't dictate. Add yours in the app."
        case .transcribeLive:
            return keySaved ? "In the cloud, written while you talk. No backup offline."
                : "No Gemini key yet, so it can't dictate. Add yours in the app."
        case .parakeet:
            return "On this iPhone: nothing leaves it. " + (ready ? "Spanish and English." : "Gets ready at your first tap.")
        case .kirinki:
            return "On this iPhone: nothing leaves it. English only."
        case .apple:
            return "On this iPhone: Apple's engine, one language at a time."
        }
    }

    /// Saved picks of engines taken out of the keyboard, and what they load as: Whisper (2026-12-15) becomes
    /// ElevenLabs+, as Apple did when it lost its button.
    static let retired: [String: DictationChoice] = ["whisper": .auto]

    /// A pick with no button (Apple) becomes ElevenLabs+, so the keyboard is never on an engine that can't be seen or
    /// picked again.
    public var withButton: DictationChoice { Self.offered.contains(self) ? self : .auto }

    /// On the settings pills.
    public var title: String {
        switch self {
        case .auto: return "ElevenLabs+"
        case .elevenLabs: return "ElevenLabs"
        case .gemini: return "Gemini"
        case .transcribeLive: return "Transcribe Live"
        case .parakeet: return "Parakeet"
        case .kirinki: return "Kirinki"
        case .apple: return "Apple"
        }
    }

    /// Beta 37: Gemini and Transcribe Live both use the Gemini key (`GeminiKey`).
    public var usesGeminiKey: Bool { self == .gemini || self == .transcribeLive }

    /// Nothing leaves the iPhone.
    public var isOnDevice: Bool {
        switch self {
        case .auto, .elevenLabs, .gemini, .transcribeLive: return false
        case .parakeet, .kirinki, .apple: return true
        }
    }

    /// What was picked; before any pick, ElevenLabs (which falls back to Apple's engine without a key), as
    /// builds 9–11 did.
    public static func load(from defaults: UserDefaults) -> DictationChoice {
        guard let raw = defaults.string(forKey: key) else { return .elevenLabs }
        return DictationChoice(rawValue: raw) ?? retired[raw] ?? .elevenLabs
    }

    /// The pick to save in place of what is saved, when what is saved has no button (Apple), is an
    /// engine taken out (Whisper) or is unknown; nil when it can stay (or nothing was picked yet).
    public static func replacement(in defaults: UserDefaults) -> DictationChoice? {
        guard let raw = defaults.string(forKey: key) else { return nil }
        let wanted = load(from: defaults).withButton
        return raw == wanted.rawValue ? nil : wanted
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.key)
    }
}

extension DictationLanguages {
    /// The line under the languages pills in the settings: what the engine picked does with them. It
    /// says plainly what Parakeet can't do.
    public func note(for engine: DictationChoice) -> String {
        let names = allowed?.map(\.name) ?? []
        switch engine {
        case .parakeet:
            return allowed == nil
                ? "Parakeet writes whatever language it hears."
                : "Parakeet has no language setting: it's only kept to Latin letters, so it can still write another language. ElevenLabs can be held."
        case .kirinki:
            return allows(.english)
                ? "Kirinki only writes English."
                : "Kirinki only writes English, whatever is picked here. For Spanish, pick another engine."
        case .apple:
            return only.map { "Apple's engine always hears \($0.name)." }
                ?? "Apple's engine hears one language at a time: ES/EN on the bar."
        case .elevenLabs:
            switch names.count {
            case 0: return "\(engine.title) writes whatever language it hears."
            case 1: return "\(engine.title) is held to \(names[0])."
            default: return "\(engine.title) picks between \(names.sorted().joined(separator: " and ")) only."
            }
        case .auto:
            return note(for: .elevenLabs) + " Offline, Parakeet takes over: " + (allowed == nil
                ? "it writes whatever language it hears."
                : "it has no language setting.")
        case .gemini, .transcribeLive:
            // Nothing in their requests holds them to a language: Gemini's prompt expects Spanish and English, and
            // Transcribe Live is set up with no language codes (the setting that was measured).
            return allowed == nil
                ? "\(engine.title) writes whatever language it hears."
                : "\(engine.title) isn't held to a language: it writes each word in the language you said it."
        }
    }
}
