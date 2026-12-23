import AVFoundation
import LocalSpeech
import Speech
import SpikeKit
import SwiftUI

/// The redesign beta: four tabs on iOS's own tab bar, each a plain grouped form with its main controls up top
/// and the rest folded away.
enum AppTab: String {
    case dictation, words, keyboard, account
}

struct RootView: View {
    @ObservedObject var session: AppMicSession
    @SceneStorage("tab") private var tab: AppTab = .dictation
    @StateObject private var settings = SharedSettings()
    @StateObject private var setup = SetupStatus()
    @StateObject private var speech = AppleSpeech()
    @StateObject private var downloader = LocalModelDownloader.forApp()
    @Environment(\.scenePhase) private var phase
    /// Counts the times the looks were asked for from the Dictation tab: each one starts the Keyboard tab over, at its top (it
    /// may have been left scrolled down, or on Hot keys).
    @State private var looksAsked = 0
    /// Beta 26: the app a hot key couldn't open through Mic Test (the keyboard can't say so once it's put away).
    @State private var hotKeyFailure: String?

    var body: some View {
        TabView(selection: $tab) {
            Tab("Dictation", systemImage: "waveform", value: .dictation) {
                DictationTab(settings: settings, setup: setup, speech: speech, downloader: downloader, tab: $tab) {
                    UserDefaults.standard.set(LookKind.dictation.rawValue, forKey: LookKind.store)
                    looksAsked += 1
                    tab = .keyboard
                }
            }
            Tab("Words", systemImage: "text.book.closed.fill", value: .words) {
                WordsTab(settings: settings)
            }
            Tab("Keyboard", systemImage: "keyboard.fill", value: .keyboard) {
                KeyboardTab(settings: settings).id(looksAsked)
            }
            Tab("Account", systemImage: "person.crop.circle.fill", value: .account) {
                AccountTab(session: session, setup: setup)
            }
            // Only when the engine picked needs its key (as the Dictation tab's own note); Parakeet and Kirinki don't.
            .badge(setup.needsKey(for: settings.engine.wrappedValue) ? 1 : 0)
        }
        .tint(Theme.accent)
        .keepsTypingInSight()
        .onOpenURL { url in
            // Any app can open the link: log its shape, not its (possibly long) text.
            session.record("Opened by the link \(url.scheme ?? "?")://\(url.host ?? "") "
                           + "(query: \(url.query?.count ?? 0) characters)")
            guard url.scheme == MicTestIDs.urlScheme else { return }
            switch url.host {
            // Any app can open this link. It only turns the mic on (orange dot) for at most 5 minutes;
            // nothing is recorded unless the keyboard writes a request ID first.
            case "start": session.start(reason: "opened by the keyboard")
            // The keyboard's "Open KeyboardLogic": the settings that aren't in the keyboard.
            case "keyboard": tab = .keyboard
            // Beta 26: a hot key iOS wouldn't let the keyboard open itself. Only a saved hot key's link is opened.
            case HotKeyRelay.host:
                let store = HotKeyStore.shared()
                let saved = store?.load() ?? HotKeys()
                // Both locks: one of the saved hot keys, and the one-time code the keyboard just left.
                guard let store, HotKeyRelay.redeemCode(HotKeyRelay.code(in: url), in: store.folder),
                      let link = HotKeyRelay.link(from: url, savedIn: saved) else {
                    session.record("Hot key link not opened: not from the keyboard just now, or not a saved hot key")
                    break
                }
                let name = saved.keys.first { if case .open(_, let url) = $0.action { return url == link.absoluteString }
                                               return false }?.title ?? "it"
                UIApplication.shared.open(link) { opened in
                    session.record("Hot key opened for the keyboard: \(opened ? "opened" : "refused")")
                    if !opened { hotKeyFailure = name }
                }
            default: break
            }
        }
        .alert("Couldn't open \(hotKeyFailure ?? "it")", isPresented: Binding(get: { hotKeyFailure != nil },
                                                                             set: { if !$0 { hotKeyFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("It isn't on this iPhone, or its link or Shortcut name is wrong. Check it with Try it in Keyboard → Hot keys.")
        }
        .task {
            // For screenshots on the Mac: `-startTab keyboard` opens that tab.
            if let start = UserDefaults.standard.string(forKey: "startTab").flatMap(AppTab.init(rawValue:)) { tab = start }
            // A download stalls when the screen locks, so it stays awake while one runs.
            downloader.onDownloadingChange = { UIApplication.shared.isIdleTimerDisabled = $0 }
            UIApplication.shared.isIdleTimerDisabled = downloader.isDownloading
            refresh()
            await speech.load()
        }
        // The keyboard may have got Parakeet ready while another tab was in front.
        .onChange(of: tab) { setup.refreshParakeet() }
        .onChange(of: phase) { _, newPhase in
            guard newPhase == .active else { return }
            refresh()
            // Every time, so the keyboard's note on Apple's models is never more than a visit old.
            Task { await speech.load() }
        }
    }

    private func refresh() {
        // First, so the key a file brought is shown below as saved.
        importGeminiKey()
        settings.refresh()
        setup.refresh(fullAccessSeen: settings.fullAccessSeen)
        downloader.refresh()
    }

    /// Beta 36: a Gemini key dropped as `Library/import-gemini-key.txt` in the App Group (by `devicectl … copy to`) goes into
    /// the Keychain, and the file is always deleted. One line in the app's log, never the key.
    private func importGeminiKey() {
        guard let container = MicTestFolders.container(),
              let result = GeminiKeyImport.run(file: GeminiKeyImport.file(inContainer: container),
                                               save: { GeminiKey.save($0, accessGroup: MicTestIDs.appGroup) }) else { return }
        _ = EventLog.appGroup(LogFiles.app)?.append(GeminiKeyImport.line(result.outcome, removed: result.removed))
    }
}

/// Microphone, keyboard, Full Access and the ElevenLabs key, checked each time the app comes forward.
@MainActor
final class SetupStatus: ObservableObject {
    @Published private(set) var microphone = AVAudioApplication.shared.recordPermission
    @Published private(set) var keyboardAdded = false
    @Published private(set) var fullAccessSeen: Date?
    @Published private(set) var keySaved = false
    /// Beta 36: the Gemini key, shown as its length only, or nil; and why a saved one can't be read.
    @Published private(set) var geminiKey: String?
    @Published private(set) var geminiKeyProblem: String?
    /// Beta 43: the keyboard loaded Parakeet once on this version, so it can dictate at the next tap.
    @Published private(set) var parakeetPrepared = false

    var ready: Bool { microphone == .granted && keyboardAdded && fullAccessSeen != nil }

    /// The engine picked dictates in the cloud and its key isn't saved (Gemini and Transcribe Live share the Gemini key;
    /// ElevenLabs+ and ElevenLabs the ElevenLabs one).
    func needsKey(for engine: DictationChoice) -> Bool {
        engine.usesGeminiKey ? geminiKey == nil : !engine.isOnDevice && !keySaved
    }

    func refresh(fullAccessSeen seen: Date?) {
        microphone = AVAudioApplication.shared.recordPermission
        fullAccessSeen = seen
        // iOS lists the keyboards turned on under "AppleKeyboards"; a keyboard seen with Full Access is on for sure.
        let keyboardID = (Bundle.main.bundleIdentifier ?? "") + ".keyboard"
        let listed = (UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String])?.contains(keyboardID) ?? false
        keyboardAdded = listed || seen != nil
        refreshParakeet()
        if case .key = CloudKey.read(accessGroup: MicTestIDs.appGroup) { keySaved = true } else { keySaved = false }
        switch GeminiKey.read(accessGroup: MicTestIDs.appGroup) {
        case .key(let key):
            geminiKey = GeminiKey.describe(key)
            geminiKeyProblem = nil
        case .none:
            geminiKey = nil
            geminiKeyProblem = nil
        case .failed(let why):
            geminiKey = nil
            geminiKeyProblem = "The saved key can't be read (\(why)). Save it again."
        }
    }

    func refreshParakeet() {
        guard let store = LocalModelStore.shared(), let shared = UserDefaults(suiteName: MicTestIDs.appGroup) else { return }
        let prepared = DefaultsReadiness(defaults: shared, build: DefaultsReadiness.build())
            .wasPrepared(ParakeetTranscriber.readinessID(in: store))
        if prepared != parakeetPrepared { parakeetPrepared = prepared }
    }

    func askForMicrophone() {
        AVAudioApplication.requestRecordPermission { _ in
            Task { @MainActor in self.microphone = AVAudioApplication.shared.recordPermission }
        }
    }

    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// Apple's speech models (the engine used when there's no ElevenLabs key). What this app has goes in the App
/// Group too: iOS keeps each app's models apart, so the keyboard claims the ones this app has.
@MainActor
final class AppleSpeech: ObservableObject {
    struct LanguageState: Identifiable {
        let language: DictationLanguage
        let installed: Bool
        var id: String { language.rawValue }
    }

    @Published private(set) var languages: [LanguageState] = []
    @Published private(set) var permission = SFSpeechRecognizer.authorizationStatus()
    @Published private(set) var downloading = false
    @Published private(set) var note = ""

    var allInstalled: Bool { !languages.isEmpty && languages.allSatisfy(\.installed) }

    func load() async {
        permission = SFSpeechRecognizer.authorizationStatus()
        var states: [LanguageState] = []
        var speechInstalled: [String] = [], dictationInstalled: [String] = []
        for language in DictationLanguage.allCases {
            let locale = Locale(identifier: language.rawValue)
            let speech = await AssetInventory.status(forModules: [SpeechTranscriber(locale: locale, preset: .transcription)])
            let dictation = await AssetInventory.status(forModules: [DictationTranscriber(locale: locale, preset: .shortDictation)])
            if speech == .installed { speechInstalled.append(language.rawValue) }
            if dictation == .installed { dictationInstalled.append(language.rawValue) }
            states.append(LanguageState(language: language, installed: speech == .installed || dictation == .installed))
        }
        languages = states
        let reserved = await AssetInventory.reservedLocales.map { $0.identifier(.bcp47) }.sorted()
        let shared = SpeechModelNote(speech: speechInstalled, dictation: dictationInstalled, reserved: reserved, seen: Date())
        _ = try? SharedState.appGroup(MicTestIDs.appGroup)?.writeSpeechModels(shared)
    }

    func askPermission() {
        SFSpeechRecognizer.requestAuthorization { _ in
            Task { @MainActor in self.permission = SFSpeechRecognizer.authorizationStatus() }
        }
    }

    /// Spanish and English, only when Download is tapped.
    func download() async {
        downloading = true
        note = "Starting…"
        let modules: [any SpeechModule] = DictationLanguage.allCases.map { language in
            let locale = Locale(identifier: language.rawValue)
            if SpeechTranscriber.isAvailable { return SpeechTranscriber(locale: locale, preset: .transcription) }
            return DictationTranscriber(locale: locale, preset: .shortDictation)
        }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
                let progress = request.progress
                let watcher = Task { @MainActor in
                    while !Task.isCancelled {
                        self.note = "Downloading… \(Int(progress.fractionCompleted * 100))%"
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
                defer { watcher.cancel() }
                try await request.downloadAndInstall()
            }
            note = ""
        } catch {
            note = "Download failed: \(error.localizedDescription)"
        }
        downloading = false
        await load()
    }
}
