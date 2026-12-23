import Foundation
import LocalSpeech
import SpikeKit

/// The keyboard's offline models: Parakeet (build 12), loaded only from the files Mic Test downloaded, and Kirinki
/// (beta 31), which comes inside the keyboard; never from the internet. One of each per keyboard process. They stay
/// loaded between dictations (Parakeet ~45 MB on the Mac, Kirinki ~10), and are let go when the emoji panel opens (its
/// pictures can take +118 MB) or when the keyboard itself runs low on memory. Picking one lets the other go.
@MainActor
final class LocalEngines {
    static let shared = LocalEngines()

    /// Below this much memory left, a memory warning lets the models go. iOS also warns when the whole
    /// phone is short (one came with 121 MB left), and then they stay.
    static let lowMemoryMB: Double = 80

    let readiness: DefaultsReadiness
    let preparer: LocalModelPreparer
    /// A line for the keyboard's log (set by the controller).
    var note: ((String) -> Void)?
    /// The settings panel's note may have changed (a first load started or ended).
    var onChange: (() -> Void)?

    private var parakeet: ParakeetTranscriber?
    private var kirinki: KirinkiTranscriber?
    /// Beta 31: the ★ words, every word in the personal dictionary, and the app's Clean up switch, as of the dictation about to
    /// start (set by the controller). Beta 34: the switch counts for Parakeet too, also as ElevenLabs+'s backup.
    var starred: [String] = []
    var ownWords: Set<String> = []
    var cleansUp = true
    /// The keyboard's word list (the swipe one, shared), to tell a real word from a misheard one. Nil until it's read: then every
    /// word counts as real.
    private var lexicon: SwipeLexicon?
    /// The lists ElevenLabs gets as its keyterm library, for Parakeet's hints (set by the controller, read once).
    var library: () -> [String] = { [] }
    /// The words each engine listens for, made at its first dictation and again when the ★ words change.
    private var hints: [DictationChoice: (starred: [String], words: HintWords)] = [:]
    /// Picked while another model's first load ran: its own first load starts when that one ends.
    private var queued: DictationChoice?

    private init() {
        // An app or iOS update may make iOS compile the models again, so either one starts them unprepared.
        // Beta 43: what's ready is said in the App Group too, for the app's "Ready to dictate".
        readiness = DefaultsReadiness(defaults: .standard, build: DefaultsReadiness.build(),
                                      shared: UserDefaults(suiteName: MicTestIDs.appGroup))
        preparer = LocalModelPreparer(readiness: readiness)
        // With the memory (build 18): a new build makes Parakeet load for the first time again, and that
        // load's peak shows in "at the most so far".
        preparer.onLine = { [weak self] line in self?.note?(line + TypingKeyboardView.memoryNote()) }
        preparer.onChange = { [weak self] in self?.preparerChanged() }
    }

    private func preparerChanged() {
        onChange?()
        if preparer.state == .idle, let next = queued {
            queued = nil
            picked(next)
        }
    }

    /// The model for an on-device choice, or nil (Apple's or ElevenLabs, or no access to the shared folder).
    func model(_ choice: DictationChoice) -> LocalTranscriber? {
        switch choice {
        case .parakeet:
            guard let store = LocalModelStore.shared() else { return nil }
            if parakeet == nil { parakeet = ParakeetTranscriber(store: store) }
            return parakeet
        case .kirinki:
            if kirinki == nil {
                kirinki = KirinkiTranscriber(folder: Bundle(for: LocalEngines.self).url(forResource: "Kirinki", withExtension: nil))
            }
            return kirinki
        case .elevenLabs, .apple, .auto, .gemini, .transcribeLive:
            return nil
        }
    }

    func engine(for model: LocalTranscriber, languages: DictationLanguages) -> LocalDictationEngine {
        if lexicon == nil { SwipeWords.load { [weak self] words, _ in self?.setLexicon(words) } }
        if model === parakeet {
            parakeet?.hints = words(for: .parakeet)
            parakeet?.cleansUp = cleansUp
        } else if model === kirinki {
            kirinki?.hints = words(for: .kirinki)
            kirinki?.cleansUp = cleansUp
        }
        shareRealWords()
        return LocalDictationEngine(model: model, languages: languages, readiness: readiness, preparer: preparer)
    }

    private func setLexicon(_ words: SwipeLexicon?) {
        lexicon = words
        // It's read in the first moments of the first dictation, long before that one is written.
        shareRealWords()
    }

    private func shareRealWords() {
        guard let lexicon else { return }
        let own = ownWords
        let isReal: @Sendable (String) -> Bool = { word in
            let word = word.lowercased()
            // `languages`, not `frequency`: that one hides words flagged as offensive, which are real all the same.
            return own.contains(word) || lexicon.languages(of: word) != nil
        }
        parakeet?.isRealWord = isReal
        kirinki?.isRealWord = isReal
    }

    /// Beta 31: what an engine listens for.
    private func words(for choice: DictationChoice) -> HintWords {
        if let made = hints[choice], made.starred == starred { return made.words }
        let words: HintWords
        switch choice {
        case .parakeet: words = DictationHints.parakeet(library: library(), starred: starred)
        case .kirinki: words = DictationHints.kirinki(casual: Self.list("ingles-casual"), names: Self.list("biblia-ingles"), starred: starred)
        case .elevenLabs, .apple, .auto, .gemini, .transcribeLive: words = .none
        }
        hints[choice] = (starred, words)
        return words
    }

    private static func list(_ name: String) -> [String] {
        Bundle(for: LocalEngines.self).url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(PersonalDictionary.parseList) ?? []
    }

    /// Loaded, or loaded before on this build and iOS (so a load now is quick): it can take over a dictation.
    /// A model that was never prepared refuses to load during one (`localFirstLoad`).
    func isReady(_ choice: DictationChoice) -> Bool {
        guard let model = model(choice), model.isInstalled else { return false }
        return model.isLoaded || !model.needsFirstLoad || readiness.wasPrepared(model.readinessID)
    }

    /// Picked in the settings: an installed model this keyboard never loaded starts its first load now,
    /// so it's ready by the time the mic is tapped.
    func picked(_ choice: DictationChoice) {
        queued = nil
        guard let model = model(choice), model.isInstalled, !model.isLoaded, model.needsFirstLoad,
              !readiness.wasPrepared(model.readinessID) else { return }
        if preparer.prepare(model) == .busy { queued = choice }
    }

    /// For the settings panel, under the engine pills.
    func status(_ choice: DictationChoice, fullAccess: Bool, cloudKeySaved: Bool) -> String {
        switch choice {
        case .elevenLabs, .gemini, .transcribeLive:
            // Gemini (beta 36) and Transcribe Live (beta 37) have no backup.
            return choice.line(keySaved: cloudKeySaved)
        case .auto:
            let cloud = cloudKeySaved ? "ElevenLabs in the cloud" : "No ElevenLabs key saved (add one in the app, under Account)"
            guard fullAccess, let model = model(.parakeet) else {
                return cloud + "; no backup: Parakeet needs Full Access (Settings › \(KeyboardSettingsView.appName) › Keyboards)."
            }
            guard model.isInstalled else {
                return cloud + "; no backup yet: download Parakeet in the app, under Dictation (about \(LocalModel.parakeetUltra.downloadMB) MB)."
            }
            if preparer.isPreparing(model.modelID) {
                return cloud + "; getting Parakeet ready as the backup (first time only: it can take a couple of minutes)…"
            }
            guard isReady(.parakeet) else {
                return cloud + "; Parakeet (the backup) isn't ready on this build yet: it gets ready the next time the keyboard opens."
            }
            return choice.line(keySaved: cloudKeySaved)
        case .apple:
            return "On this iPhone: Apple's engine, one language at a time (ES/EN on the bar)."
        case .parakeet:
            guard fullAccess else { return "Needs Full Access (Settings › \(KeyboardSettingsView.appName) › Keyboards)." }
            guard let model = model(choice) else { return "The shared folder can't be reached." }
            let name = model.displayName
            if !model.isInstalled {
                return "\(name) isn't on this iPhone yet: download it in the app, under Dictation (about \(LocalModel.parakeetUltra.downloadMB) MB)."
            }
            if preparer.isPreparing(model.modelID) {
                return "Getting \(name) ready on this iPhone (first time only: it can take a couple of minutes)…"
            }
            let ready = model.isLoaded || readiness.wasPrepared(model.readinessID)
            return choice.line(ready: ready)
        case .kirinki:
            guard fullAccess else { return "Needs Full Access (Settings › \(KeyboardSettingsView.appName) › Keyboards)." }
            guard model(choice)?.isInstalled == true else { return "Kirinki's files are missing from this build." }
            return choice.line()
        }
    }

    /// Lets every model go (but `except`), loading ones too: now, or when the dictation or first load using
    /// it ends. Returns the names, for the log.
    @discardableResult
    func unloadAll(except kept: DictationChoice? = nil) -> [String] {
        var names: [String] = []
        let models: [(DictationChoice, LocalTranscriber?)] = [(.parakeet, parakeet), (.kirinki, kirinki)]
        for case let (choice, model?) in models where choice != kept && (model.isLoaded || model.isLoading) {
            names.append(model.inUse || model.isLoading ? "\(model.displayName) (when its use ends)" : model.displayName)
            model.unload()
        }
        if let queued, queued != kept { self.queued = nil }
        return names
    }

    /// iOS warned about memory: the models go only if the keyboard itself is low.
    func memoryWarning() {
        guard let left = ProcessMetrics.availableBytes().map(ProcessMetrics.megabytes) else { return }
        guard left < Self.lowMemoryMB else { return }
        let names = unloadAll()
        if !names.isEmpty {
            note?(String(format: "Memory warning with %.0f MB left: let go of %@", left, names.joined(separator: ", ")))
        }
    }
}
