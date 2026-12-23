import Foundation
import Speech
import SpikeKit

/// iOS keeps each app's speech models apart, and the keyboard counts as its own app: models the Mic Test
/// app has show here as "supported, not installed" until the keyboard claims them (seen on a real
/// iPhone). This claims one language's model as its own task, so a cancelled dictation or its time limit
/// can't cut it short. A claim that worked, or that sent an installation request, stands for the keyboard
/// process; one that stopped short of that is tried again on the next tap (Mic Test may have been opened
/// in between):
/// 1. reserve the language for the keyboard (a claim, not a download);
/// 2. if the model still isn't installed here: an installation request, but only on a real iPhone and
///   only for a model Mic Test has installed and reserved. Its files are then on the iPhone already, so
///   the request only registers them for the keyboard and nothing downloads. Each step leaves a short
///   note: names, yes/no, times, sizes and error numbers. The notes go into the dictation's log line, and
///   the claim also logs its own line when it ends (the dictation may have given up by then).
@available(iOS 27, *)
@MainActor
final class KeyboardSpeechModels {
    struct Claim: Sendable {
        let notes: [String]
        let installed: Bool
        /// An installation request went out: never sent twice in a process, even if it didn't work.
        var sentRequest = false
    }

    static let shared = KeyboardSpeechModels()
    private let once = OncePerKey<DictationLanguage, Claim>(keep: { $0.installed || $0.sentRequest })

    func claim(_ language: DictationLanguage) async -> [String] {
        await once.run(language) { await Self.claimNow(language) }.notes
    }

    /// What Mic Test last saw of the models, from the App Group (nil without one).
    nonisolated static func appNote() -> SpeechModelNote? {
        MicTestFolders.container().flatMap { SharedState.inContainer($0).speechModels() }
    }

    private static func claimNow(_ language: DictationLanguage) async -> Claim {
        let started = Date()
        let claim = await steps(language, started: started)
        log(language, claim.notes, started: started)
        return claim
    }

    private static func log(_ language: DictationLanguage, _ notes: [String], started: Date) {
        EventLog.appGroup(LogFiles.keyboard, maxBytes: LogFiles.keyboardCap)?.append(
            "Speech model claim \(language.rawValue): " + notes.joined(separator: "; ")
            + String(format: " · %.0f ms", Date().timeIntervalSince(started) * 1000))
    }

    private static func steps(_ language: DictationLanguage, started: Date) async -> Claim {
        let locale = Locale(identifier: language.rawValue)
        var notes: [String] = []
        do {
            let isNew = try await AssetInventory.reserve(locale: locale)
            notes.append("claimed for the keyboard: " + (isNew ? "now" : "had it"))
        } catch {
            notes.append("claim failed " + AppleSpeechEngine.code(error))
        }
        // The kind Mic Test downloads, and the one the engine tries first.
        let kind: SpeechModelNote.Kind = SpeechTranscriber.isAvailable ? .speech : .dictation
        let module: any SpeechModule = kind == .speech
            ? SpeechTranscriber(locale: locale, preset: .transcription)
            : DictationTranscriber(locale: locale, preset: .shortDictation)
        var status = await AssetInventory.status(forModules: [module])
        notes.append("then \(kind.rawValue) " + AppleSpeechEngine.describe(status))
        guard status != .installed else { return Claim(notes: notes, installed: true) }
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        let decision = ModelRegistration.decide(language.rawValue, kind: kind, note: appNote(),
                                                isSimulator: isSimulator, now: Date())
        if case .skipped(let why) = decision {
            notes.append("register skipped (\(why))")
            return Claim(notes: notes, installed: false)
        }
        let start = Date()
        var sentRequest = false
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                // Its size says whether anything would download (the model's files should be here already).
                notes.append("request size \(request.progress.totalUnitCount)")
                // Logged before it runs too: if iOS ends the keyboard during a long one, this line stays.
                log(language, notes + ["registering…"], started: started)
                sentRequest = true
                try await request.downloadAndInstall()
                notes.append(String(format: "registered in %.0f ms", Date().timeIntervalSince(start) * 1000))
            } else {
                notes.append("register: nothing to do")
            }
        } catch {
            notes.append("register failed " + AppleSpeechEngine.code(error))
        }
        status = await AssetInventory.status(forModules: [module])
        notes.append("then " + AppleSpeechEngine.describe(status))
        return Claim(notes: notes, installed: status == .installed, sentRequest: sentRequest)
    }
}
