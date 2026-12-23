import CoreML
import FluidAudio
import Foundation
import SpikeKit

// The offline model behind `LocalTranscriber` (SpikeKit), on SpikeKit's `LoadingModel` (uses, one load and
// one transcription at a time). It loads only from files already on the iPhone, never from the internet:
// `AsrModels.loadLocal` throws when a file is missing. Loading and writing run off the main thread; the
// answers come back to it. (Whisper was the second model until it was taken out.)

/// FluidAudio's manager, which writes the dictation, and the models it loaded, for the hints' second reading (beta 31).
public struct LoadedSpeech: Sendable {
    let manager: AsrManager
    let models: AsrModels
}

/// NVIDIA Parakeet Ultra through FluidAudio, on the Neural Engine. Kept loaded between dictations: on the
/// Mac it took ~45 MB of the process's memory (the Neural Engine's own memory isn't counted).
@MainActor
public final class ParakeetTranscriber: LoadingModel<LoadedSpeech>, @preconcurrency LocalTranscriber {
    public let displayName = LocalModel.parakeetUltra.displayName
    public let modelID = LocalModel.parakeetUltra.rawValue
    public let memoryNeedMB: Double = 60
    private let store: LocalModelStore
    /// Beta 31: the words it listens for, set before each dictation (none: exactly as before), and how it knows a real word,
    /// which a listed one doesn't replace as easily (until that's set, every word counts as real).
    public var hints = HintWords.none
    public var isRealWord: @Sendable (String) -> Bool = { _ in true }
    /// Beta 34: Kirinki's gentle clean-up (`GentleCleanup`) on its text too, with the app's Clean up switch.
    public var cleansUp = true
    public private(set) var lastNote = ""

    public init(store: LocalModelStore) {
        self.store = store
        super.init(keepsLoaded: true)
    }

    public var isInstalled: Bool { store.isInstalled(.parakeetUltra) }
    public var readinessID: String { Self.readinessID(in: store) }
    /// Beta 43: also for the app, which shows whether the keyboard has it ready.
    nonisolated public static func readinessID(in store: LocalModelStore) -> String {
        "\(LocalModel.parakeetUltra.rawValue)@\(store.installStamp(.parakeetUltra))"
    }

    nonisolated static func filesPresent(in folder: URL) -> Bool {
        AsrModels.modelsExist(at: folder, version: .ultra)
    }

    public func load() async throws {
        guard let folder = store.parakeetFolder else { throw LocalSpeechError.notInstalled }
        _ = try await load {
            let models = try AsrModels.loadLocal(from: folder, version: .ultra)
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            return LoadedSpeech(manager: manager, models: models)
        }
    }

    /// Parakeet has no language setting: it writes whatever language it thinks it hears, among the 25
    /// European ones it knows. All FluidAudio offers is a hint that keeps it to one alphabet ("a language
    /// hint constrains the decoder's script (Latin, Cyrillic, Greek), not the language"; Spanish and
    /// English decode the same). So with English and/or Spanish picked it is kept to Latin letters, which
    /// stops Cyrillic or Greek but not Portuguese or Italian words.
    nonisolated static func scriptHint(for languages: DictationLanguages) -> Language? {
        languages.allowed == nil ? nil : .spanish
    }

    public func transcribe(_ samples: [Float], languages: DictationLanguages) async throws -> String {
        guard let loaded else { throw LocalSpeechError.notLoaded }
        let audio = padded(samples)
        let hint = Self.scriptHint(for: languages)
        let hints = self.hints, isReal = isRealWord, cleansUp = self.cleansUp
        lastNote = ""
        let (text, note) = try await oneAtATime {
            var state = TdtDecoderState.make()
            let text = try await loaded.manager.transcribe(audio, decoderState: &state, language: hint).text
            let outcome = HintPass.run(text, samples: samples, words: hints, isReal: isReal, spanish: true) { try ParakeetHintModel(loaded.models, $0) }
            // Beta 34: off the main thread, as Kirinki's. Switched off, the log still counts what it would have left out: how
            // many sounds and stutters Parakeet writes (counts only).
            let clean = GentleCleanup.clean(outcome.text)
            return (cleansUp ? clean.text : outcome.text, outcome.note + (outcome.note.isEmpty ? "" : "; ")
                + (cleansUp ? "clean-up: " : "clean-up off, would leave out: ")
                + "\(clean.hesitations) uh/eh, \(clean.stutters) stutters, \(clean.takeBacks) take-backs")
        }
        lastNote = note
        return text
    }

    public override func release(_ model: LoadedSpeech) {
        Task { await model.manager.cleanup() }
    }
}

/// FluidAudio refuses under 0.3 s; a short "sí" is padded with silence.
private func padded(_ samples: [Float]) -> [Float] {
    let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: 16_000)
    return samples.count >= minimum ? samples : samples + [Float](repeating: 0, count: minimum - samples.count)
}

/// Kirinki-110M (beta 31): Feanor Labs' small English model for keyboards, on FluidAudio's 110M path. Its files come
/// inside the keyboard (Tools/get-kirinki.sh), so there's nothing to download.
///
/// It runs on the processor, not the Neural Engine: on an M5 Mac's Neural Engine its first part gives wrong numbers and
/// every dictation came out empty, in its makers' own script too. One 15 s window at a time: FluidAudio's four at once
/// took 164–198 MB on the Mac against the keyboard's ~177.
@MainActor
public final class KirinkiTranscriber: LoadingModel<KirinkiTranscriber.Loaded>, @preconcurrency LocalTranscriber {
    public struct Loaded: Sendable {
        let speech: LoadedSpeech
        let last: KirinkiLastLayer
    }

    public let displayName = "Kirinki"
    public let modelID = "kirinki-110m"
    public let memoryNeedMB: Double = 80
    /// Nothing to compile for the Neural Engine: it loads in a blink, even the first time.
    public let needsFirstLoad = false
    private let folder: URL?
    public var hints = HintWords.none
    public var isRealWord: @Sendable (String) -> Bool = { _ in true }
    /// Its gentle clean-up (`GentleCleanup`), with the app's Clean up switch.
    public var cleansUp = true
    public private(set) var lastNote = ""

    public init(folder: URL?) {
        self.folder = folder
        super.init(keepsLoaded: true)
    }

    nonisolated static let lastLayerFile = "kirinki-joint.bin"
    nonisolated static let files = ["Preprocessor.mlmodelc", "Decoder.mlmodelc", "JointDecision.mlmodelc", "parakeet_vocab.json", lastLayerFile]

    public var isInstalled: Bool {
        guard let folder else { return false }
        return Self.files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }
    public var readinessID: String { modelID }

    public func load() async throws {
        guard let folder, isInstalled else { throw LocalSpeechError.notInstalled }
        _ = try await load {
            let processor = MLModelConfiguration()
            processor.computeUnits = .cpuOnly
            let models = try AsrModels.loadLocal(from: folder, version: .tdtCtc110m, configuration: processor)
            let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1))
            try await manager.loadModels(models)
            return Loaded(speech: LoadedSpeech(manager: manager, models: models),
                          last: try KirinkiLastLayer(folder.appendingPathComponent(Self.lastLayerFile)))
        }
    }

    /// It only knows English, whatever the languages setting says.
    public func transcribe(_ samples: [Float], languages: DictationLanguages) async throws -> String {
        guard let loaded else { throw LocalSpeechError.notLoaded }
        let audio = padded(samples)
        let hints = self.hints, isReal = isRealWord, cleansUp = self.cleansUp
        lastNote = ""
        let (text, note) = try await oneAtATime {
            var state = TdtDecoderState.make(decoderLayers: AsrModelVersion.tdtCtc110m.decoderLayers)
            let text = try await loaded.speech.manager.transcribe(audio, decoderState: &state).text
            let outcome = HintPass.run(text, samples: samples, words: hints, isReal: isReal) {
                try KirinkiHintModel(loaded.speech.models, loaded.last, $0)
            }
            guard cleansUp else { return (outcome.text, outcome.note) }
            let clean = GentleCleanup.clean(outcome.text)
            return (clean.text, outcome.note + (outcome.note.isEmpty ? "" : "; ")
                + "clean-up: \(clean.hesitations) uh, \(clean.stutters) stutters, \(clean.takeBacks) take-backs")
        }
        lastNote = note
        return text
    }

    public override func release(_ model: Loaded) {
        Task { await model.speech.manager.cleanup() }
    }
}

public enum LocalSpeechError: Error {
    case notInstalled
    case notLoaded
}
