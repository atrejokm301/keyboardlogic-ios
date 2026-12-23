import LocalSpeech
import SpikeKit
import SwiftUI

/// Setup first (it's what stops dictation when something's off), then the engine and the languages. The models
/// fold away below.
struct DictationTab: View {
    @ObservedObject var settings: SharedSettings
    @ObservedObject var setup: SetupStatus
    @ObservedObject var speech: AppleSpeech
    @ObservedObject var downloader: LocalModelDownloader
    @Binding var tab: AppTab
    /// Opens the Keyboard tab on the dictation looks.
    let showLooks: () -> Void

    var body: some View {
        NavigationStack {
            TwoPane {
                SetupCard(setup: setup, look: settings.stageLook, status: status, changeLook: showLooks)
                engine
                languages
            } trailing: {
                cleanup
                models
            }
            .navigationTitle("Dictation")
            // Read again when Parakeet is removed or downloaded below. While the keyboard still has to get it ready, every two
            // seconds, so the card changes by itself.
            .task(id: downloader.isInstalled(.parakeetUltra)) {
                setup.refreshParakeet()
                while downloader.isInstalled(.parakeetUltra), !setup.parakeetPrepared {
                    try? await Task.sleep(for: .seconds(2))
                    if Task.isCancelled { return }
                    setup.refreshParakeet()
                }
            }
        }
    }

    /// Whether the engine picked can write now, or what writes until its key is there.
    private var status: EngineStatus {
        let engine = settings.engine.wrappedValue
        return .of(engine, needsKey: setup.needsKey(for: engine),
                   parakeet: !downloader.isInstalled(.parakeetUltra) ? .missing : setup.parakeetPrepared ? .ready : .unprepared,
                   appleReady: speech.allInstalled && speech.permission == .authorized)
    }

    private var engine: some View {
        Section {
            ChipPicker(options: DictationChoice.offered, selection: settings.engine, title: \.title)
                .floating()
        } header: {
            Heading("Engine")
        } footer: {
            engineFooter.note()
        }
    }

    private var languages: some View {
        Section {
            ChipPicker(options: DictationLanguages.allCases, selection: settings.languages, title: \.title, spoken: \.name)
                .floating()
        } header: {
            Heading("Languages")
        } footer: {
            Text(settings.languages.wrappedValue.note(for: settings.engine.wrappedValue)).note()
        }
    }

    // Beta 34: Parakeet has the clean-up too (one switch for every engine).
    private var cleanup: some View {
        Section {
            Toggle("Clean up", isOn: settings.cleanup)
        } footer: {
            cleanupFooter.note()
        }
    }

    @ViewBuilder private var models: some View {
        Fold("On-device models", systemImage: "iphone.gen3", id: "models") {
            ForEach(LocalModel.allCases, id: \.self) { model in
                OfflineModelRow(model: model, downloader: downloader)
            }
            KirinkiRow()
        }
        Fold("Apple speech", systemImage: "apple.logo", id: "apple") {
            AppleSpeechRows(speech: speech)
        }
    }

    @ViewBuilder private var engineFooter: some View {
        let engine = settings.engine.wrappedValue
        let parakeetReady = downloader.isInstalled(.parakeetUltra)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            switch engine {
            case .elevenLabs:
                Text("ElevenLabs in the cloud: Spanish, English, or both in one sentence.")
            case .gemini:
                Text("Gemini in the cloud hears the whole recording when you tap done: Spanish, English, or both in one "
                     + "sentence. No backup: if it fails, the bar says why.")
            case .transcribeLive:
                Text("Transcribe Live in the cloud writes while you talk, with your word lists: Spanish, English, or both in one "
                     + "sentence. No backup: if it fails, the bar says why.")
            case .parakeet:
                Text("Parakeet on this iPhone, with or without internet: Spanish, English, or both. "
                     + "It listens for your Salvadoran and Bible words.")
            case .kirinki:
                Text("Kirinki on this iPhone, with or without internet. English only, and it writes numbers as words.")
            case .auto, .apple:
                Text("ElevenLabs while you're online. With no internet, Parakeet takes over on this iPhone.")
            }
            if setup.needsKey(for: engine) {
                Button {
                    tab = .account
                } label: {
                    Text("Add your \(engine.usesGeminiKey ? "Gemini" : "ElevenLabs") key in Account").tapArea()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
            } else if engine == .auto, !parakeetReady {
                Text("Download Parakeet, under On-device models, to have the offline backup.").foregroundStyle(Theme.warning)
            } else if engine == .parakeet, !parakeetReady {
                Text("Download Parakeet first, under On-device models.").foregroundStyle(Theme.warning)
            }
        }
    }

    private var cleanupFooter: some View {
        switch settings.engine.wrappedValue {
        case .kirinki:
            Text("Kirinki leaves out uh and um, stutters, and a first try you start over (“at nine, sorry, at ten”). "
                 + "Every other word stays as you said it.")
        case .parakeet:
            Text("Parakeet leaves out uh and um (and eh when you speak Spanish), stutters (“y, y después”), and a first "
                 + "try you start over (“a las tres, perdón, a las cuatro”). Every other word stays as you said it.")
        case .elevenLabs, .auto, .apple:
            Text("ElevenLabs takes out uh, um and eh, and the first try when you restart a sentence. "
                 + "Every other word stays as you said it. The text shows up about half a second later.")
        case .gemini:
            Text("Gemini leaves out uh, um and eh, stutters, and a number you take back; the keyboard checks it left out "
                 + "nothing else. Every other word stays as you said it.")
        case .transcribeLive:
            Text("The keyboard leaves out uh and um (and eh when you speak Spanish), stutters, and a first try you start over "
                 + "(“a las tres, perdón, a las cuatro”). Every other word stays as Transcribe Live wrote it.")
        }
    }
}

/// Beta 31: Kirinki comes with the app, so there's nothing to download or remove.
private struct KirinkiRow: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("Kirinki").font(.body.weight(.semibold))
                Text("Comes with the app. English only.").font(.footnote).foregroundStyle(Theme.quietInk)
            }
            Spacer(minLength: Theme.Space.sm)
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.title3)
                .frame(minWidth: Theme.minTap, minHeight: Theme.minTap, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .combine)
    }
}

/// Everything set: the keyboard's bar, listening in the look picked, and one "Ready" line. Until then, what's missing.
private struct SetupCard: View {
    @ObservedObject var setup: SetupStatus
    let look: StageLook
    let status: EngineStatus
    let changeLook: () -> Void
    @State private var isShown = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Side by side, or one under the other at the largest text sizes.
    private var line: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.sm))
            : AnyLayout(HStackLayout(spacing: Theme.Space.sm))
    }

    var body: some View {
        Section {
            if setup.ready {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    // It looks like something to touch, so it does what the button under it does.
                    Button(action: changeLook) {
                        KeyboardStage(look: look, act: .dictate, crop: .bar, isPlaying: isShown && phase == .active, text: .constant(""))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    line {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            switch status {
                            case .ready(let standIn):
                                Text("Ready to dictate").font(.headline)
                                Text(standIn ?? "Full Access checked \(seenShort).").font(.footnote).foregroundStyle(Theme.quietInk)
                            case .waiting(let why):
                                Text("Not ready yet").font(.headline).foregroundStyle(Theme.warning)
                                Text(why).font(.footnote).foregroundStyle(Theme.quietInk)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Looks", action: changeLook).pillButton(prominent: false)
                            .accessibilityLabel("Change the dictation look")
                    }
                    .padding(.leading, Theme.Space.lg)
                    .padding(.trailing, Theme.Space.sm)
                }
                .onAppear { isShown = true }
                .onDisappear { isShown = false }
                .floating(top: 0, bottom: 0)
            } else {
                StatusRow(title: "Microphone", detail: microphoneDetail, ok: setup.microphone == .granted) {
                    switch setup.microphone {
                    case .undetermined: Button("Allow") { setup.askForMicrophone() }.pillButton()
                    case .denied: Button("Settings") { SetupStatus.openSettings() }.pillButton(prominent: false)
                    default: EmptyView()
                    }
                }
                StatusRow(title: "Keyboard", detail: setup.keyboardAdded ? "\(Theme.appName) is added."
                          : "Settings › General › Keyboard › Keyboards › Add New Keyboard.", ok: setup.keyboardAdded) {
                    if !setup.keyboardAdded { Button("Settings") { SetupStatus.openSettings() }.pillButton(prominent: false) }
                }
                StatusRow(title: "Full Access", detail: fullAccessDetail, ok: setup.fullAccessSeen != nil) {
                    if setup.fullAccessSeen == nil { Button("Settings") { SetupStatus.openSettings() }.pillButton(prominent: false) }
                }
            }
        }
        .animation(reduceMotion ? Theme.quietMotion : Theme.motion, value: setup.ready)
    }

    private var microphoneDetail: String {
        switch setup.microphone {
        case .granted: return "Allowed."
        case .denied: return "Turned off. Allow it in Settings."
        default: return "The keyboard needs it to hear you."
        }
    }

    private var fullAccessDetail: String {
        guard let seen = setup.fullAccessSeen else {
            return "Turn on Allow Full Access, then open the keyboard once."
        }
        return "On, last checked \(seenText)."
    }

    /// Short enough for one line beside the button.
    private var seenShort: String {
        setup.fullAccessSeen.map { $0.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)) } ?? ""
    }

    private var seenText: String {
        setup.fullAccessSeen.map { $0.formatted(.relative(presentation: .named)) } ?? ""
    }
}

/// Apple's own models: used when there's no ElevenLabs key.
private struct AppleSpeechRows: View {
    @ObservedObject var speech: AppleSpeech

    var body: some View {
        ForEach(speech.languages) { state in
            LabeledContent(state.language.name) {
                Text(state.installed ? "On this iPhone" : "Not downloaded")
                    .foregroundStyle(state.installed ? Theme.quietInk : Theme.warning)
            }
        }
        if !speech.allInstalled {
            Button(speech.downloading ? "Downloading…" : "Download Spanish and English") {
                Task { await speech.download() }
            }
            .disabled(speech.downloading)
        }
        if !speech.note.isEmpty {
            Text(speech.note).font(.footnote).foregroundStyle(Theme.quietInk)
        }
        LabeledContent("Speech recognition") {
            switch speech.permission {
            case .authorized: Text("Allowed").foregroundStyle(Theme.quietInk)
            case .notDetermined: Button("Allow") { speech.askPermission() }.pillButton()
            default: Button("Settings") { SetupStatus.openSettings() }.pillButton(prominent: false)
            }
        }
        Text("ElevenLabs falls back to it when no key is saved.").font(.footnote).foregroundStyle(Theme.quietInk)
    }
}
