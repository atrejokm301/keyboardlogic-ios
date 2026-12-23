import AVFoundation
import Speech
import SpikeKit

enum AppleSpeech {
    /// Apple's on-device engine where this iPhone can run it (iOS 27: it needs AnalyzerInputConverter). `hints`:
    /// the ★ words (build 13), so it spells them right; it only hears them better, never adds them.
    static func makeEngine(hints: [String] = []) -> DictationEngine {
        if #available(iOS 27, *) { return AppleSpeechEngine(hints: hints) }
        return UnavailableEngine(failure: DictationFailure(code: "needsIOS27", message: "Dictation needs iOS 27."))
    }
}

/// Apple's speech to text, on the iPhone. SpeechTranscriber when its model for the language is installed,
/// otherwise DictationTranscriber (the models behind Apple's own dictation). It never asks for a permission
/// or downloads a model: the Mic Test app does those. Because iOS keeps each app's models apart, it claims
/// for the keyboard a model Mic Test has (`KeyboardSpeechModels`). Each check is noted for the log as a
/// name or a yes/no, never what was said.
@available(iOS 27, *)
final class AppleSpeechEngine: DictationEngine {
    private(set) var checks: [String] = []
    private let hints: [String]

    init(hints: [String] = []) {
        self.hints = hints
    }
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var converter: AnalyzerInputConverter?
    private var collector: Task<String, Error>?
    private var startTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var cancelled = false
    private var convertFailed = false
    /// The audio as it comes from the recorder.
    private let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                             sampleRate: Double(DictationSession.sampleRate),
                                             channels: 1, interleaved: false)

    func start(language: DictationLanguage, found: @escaping () -> Void,
               ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.prepare(language, found: found)
            guard !self.cancelled else { return }
            ready(result)
        }
    }

    @MainActor
    private func prepare(_ language: DictationLanguage, found: () -> Void) async -> Result<DictationEngineInfo, DictationFailure> {
        let locale = Locale(identifier: language.rawValue)
        checks.append("speech permission " + Self.describe(SFSpeechRecognizer.authorizationStatus()))
        // 1. The engine whose model for this language is installed for the keyboard.
        var pick = await installedModule(locale, language, noting: true)
        // 1b. None: iOS keeps each app's models apart and the keyboard counts as its own app, so it claims
        //     the model Mic Test has (once per keyboard process), then looks again.
        if pick == nil, !cancelled {
            checks.append(contentsOf: await KeyboardSpeechModels.shared.claim(language))
            if cancelled { return .failure(Self.cancelledFailure) }
            pick = await installedModule(locale, language, noting: false)
        }
        if cancelled { return .failure(Self.cancelledFailure) }
        guard let pick else {
            // Logged here too: with the model missing, it tells "never claimed" from "claimed, still missing".
            await noteReservation(language)
            return .failure(Self.missingModel(language))
        }
        let module = pick.module, name = pick.name
        // 2. The audio format it wants. A nil here is what the simulator gave (named, so the log says so).
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            return .failure(DictationFailure(code: "noFormat", message: "Apple's speech engine gave no audio format."))
        }
        checks.append("format " + Self.describe(format))
        guard sourceFormat != nil else {
            return .failure(DictationFailure(code: "noSourceFormat", message: "Dictation couldn't set up its audio."))
        }
        if cancelled { return .failure(Self.cancelledFailure) }
        // 3. The model is here: the mic opens now, while the model loads.
        found()
        await noteReservation(language)
        if cancelled { return .failure(Self.cancelledFailure) }
        // 4. Results are read from the start; then the analyzer is loaded and started. They're kept in
        //    properties from here on, so `cancel()` stops them at once, even mid-load.
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let analyzer = SpeechAnalyzer(modules: [module])
        self.analyzer = analyzer
        self.input = input
        collector = Self.collect(module)
        do {
            let loadStart = Date()
            try await analyzer.prepareToAnalyze(in: format)
            if cancelled { return .failure(Self.cancelledFailure) }
            checks.append(String(format: "model loaded in %.0f ms", Date().timeIntervalSince(loadStart) * 1000))
            if !hints.isEmpty {
                // The ★ words. A refusal only costs the hints, never the dictation.
                let context = AnalysisContext()
                context.contextualStrings[.general] = hints
                do {
                    try await analyzer.setContext(context)
                    checks.append("\(hints.count) word hints")
                } catch {
                    checks.append("word hints refused: " + Self.code(error))
                }
                if cancelled { return .failure(Self.cancelledFailure) }
            }
            try await analyzer.start(inputSequence: stream)
        } catch {
            if cancelled { return .failure(Self.cancelledFailure) }
            tearDown()
            return .failure(DictationFailure(code: "startFailed " + Self.code(error),
                                             message: "Apple's speech engine didn't start. Try again."))
        }
        if cancelled { return .failure(Self.cancelledFailure) }
        converter = AnalyzerInputConverter(analyzerFormat: format)
        return .success(DictationEngineInfo(engine: name, format: Self.describe(format)))
    }

    /// The first of SpeechTranscriber and DictationTranscriber whose model for `language` is installed for
    /// the keyboard; with `noting`, each one's status goes in the log.
    @MainActor
    private func installedModule(_ locale: Locale, _ language: DictationLanguage,
                                 noting: Bool) async -> (module: any SpeechModule, name: String)? {
        if SpeechTranscriber.isAvailable {
            let speech = SpeechTranscriber(locale: locale, preset: .transcription)
            let status = await AssetInventory.status(forModules: [speech])
            if noting { checks.append("SpeechTranscriber \(language.rawValue) \(Self.describe(status))") }
            if status == .installed { return (speech, "SpeechTranscriber") }
        } else if noting {
            checks.append("SpeechTranscriber not available on this iPhone")
        }
        let dictation = DictationTranscriber(locale: locale, preset: .shortDictation)
        let status = await AssetInventory.status(forModules: [dictation])
        if noting { checks.append("DictationTranscriber \(language.rawValue) \(Self.describe(status))") }
        return status == .installed ? (dictation, "DictationTranscriber") : nil
    }

    /// Why there's no model, in words that point the right way: to the app only when the app hasn't it.
    private static func missingModel(_ language: DictationLanguage) -> DictationFailure {
        let note = KeyboardSpeechModels.appNote()
        let appHasIt = note.map { $0.isFresh(at: Date()) && $0.hasAny(language.rawValue) } ?? false
        return DictationFailure(code: "notInstalled", message: appHasIt
            ? "The keyboard can't use \(language.name) yet, though \(KeyboardSettingsView.appName) has it."
            : "No \(language.name) speech model on this iPhone: get it in the app: Dictation › Apple speech.")
    }

    /// Whether this keyboard has `language` reserved (each app has its own reservations).
    @MainActor
    private func noteReservation(_ language: DictationLanguage) async {
        let reserved = await AssetInventory.reservedLocales.contains { $0.identifier(.bcp47) == language.rawValue }
        checks.append("\(language.rawValue) reserved by the keyboard: \(reserved ? "yes" : "no")")
    }

    func append(_ samples: [Float]) {
        guard !cancelled, !convertFailed, !samples.isEmpty, let converter, let input, let sourceFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        do {
            for item in try converter.convert(buffer, at: nil) { input.yield(item) }
        } catch {
            convertFailed = true
            checks.append("audio conversion failed " + Self.code(error))
        }
    }

    func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {
        guard let analyzer, let input, let converter, let collector else {
            return done(.failure(DictationFailure(code: "notStarted", message: "Apple's speech engine wasn't ready.")))
        }
        finishTask = Task { @MainActor [weak self] in
            do {
                for item in try converter.flush() { input.yield(item) }
                input.finish()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                let text = try await collector.value
                guard let self, !self.cancelled else { return }
                done(.success(text))
            } catch {
                guard let self, !self.cancelled else { return }
                done(.failure(DictationFailure(code: "finishFailed " + Self.code(error),
                                               message: "Apple's speech engine stopped. Try again.")))
            }
        }
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        startTask?.cancel()
        finishTask?.cancel()
        tearDown()
    }

    /// Stops the analyzer, its input and the result reader, whatever they're doing (even loading).
    private func tearDown() {
        collector?.cancel()
        collector = nil
        input?.finish()
        input = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        converter = nil
    }

    /// Reads the module's final results as they come and joins them.
    private static func collect(_ module: any SpeechModule) -> Task<String, Error> {
        if let speech = module as? SpeechTranscriber {
            return Task {
                var text = ""
                for try await result in speech.results where result.isFinal {
                    text = DictationText.join(text, String(result.text.characters))
                }
                return text
            }
        }
        if let dictation = module as? DictationTranscriber {
            return Task {
                var text = ""
                for try await result in dictation.results where result.isFinal {
                    text = DictationText.join(text, String(result.text.characters))
                }
                return text
            }
        }
        return Task { "" }
    }

    private static let cancelledFailure = DictationFailure(code: "cancelled", message: "Cancelled.")

    static func describe(_ status: AssetInventory.Status) -> String {
        switch status {
        case .installed: return "installed"
        case .downloading: return "downloading"
        case .supported: return "supported, not installed"
        case .unsupported: return "unsupported"
        @unknown default: return "unknown"
        }
    }

    private static func describe(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not asked"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .authorized: return "allowed"
        @unknown default: return "unknown"
        }
    }

    private static func describe(_ format: AVAudioFormat) -> String {
        let kind: String
        switch format.commonFormat {
        case .pcmFormatInt16: kind = "int16"
        case .pcmFormatInt32: kind = "int32"
        case .pcmFormatFloat32: kind = "float32"
        case .pcmFormatFloat64: kind = "float64"
        default: kind = "other"
        }
        return "\(Int(format.sampleRate)) Hz \(kind) \(format.channelCount) ch"
    }

    /// An error's domain and number: never its text, which could in principle quote something.
    static func code(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}

/// Where Apple's engine can't run: it says why the moment it's asked.
final class UnavailableEngine: DictationEngine {
    private let failure: DictationFailure
    private(set) var checks: [String] = []

    init(failure: DictationFailure) {
        self.failure = failure
    }

    func start(language: DictationLanguage, found: @escaping () -> Void,
               ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        ready(.failure(failure))
    }

    func append(_ samples: [Float]) {}
    func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {}
    func cancel() {}
}
