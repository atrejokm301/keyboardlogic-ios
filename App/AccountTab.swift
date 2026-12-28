import SpikeKit
import SwiftUI

/// The ElevenLabs key, what leaves the phone, and about this app. The old mic tests live one level down.
struct AccountTab: View {
    @ObservedObject var session: AppMicSession
    @ObservedObject var setup: SetupStatus

    var body: some View {
        NavigationStack {
            PageForm {
                ElevenLabsKeySection { setup.refresh(fullAccessSeen: setup.fullAccessSeen) }
                GeminiKeySection(setup: setup)

                Section {
                    PrivacyRow(icon: "keyboard", text: "What you type stays on this iPhone. Learned words are never in backups.")
                    PrivacyRow(icon: "waveform",
                               text: "With ElevenLabs, your ★ words, word lists and voice go to ElevenLabs while you dictate, and only then.")
                    PrivacyRow(icon: "waveform.badge.magnifyingglass",
                               text: "With Gemini, the recording and your ★ words go to Google when you tap done, and only then.")
                    PrivacyRow(icon: "waveform.path",
                               text: "With Transcribe Live, your ★ words and word lists go to Google at the tap, before the mic opens, and your voice while the mic is on.")
                    PrivacyRow(icon: "iphone.gen3", text: "Parakeet, Kirinki and Apple's engine run on this iPhone: nothing leaves it.")
                    PrivacyRow(icon: "list.bullet.rectangle", text: "Logs keep counts only, never your words.")
                } header: {
                    Heading("Privacy")
                }

                Section {
                    LabeledContent("Version", value: "\(Self.version) (\(Self.build))")
                    NavigationLink("Testing tools") { TestingView(session: session) }
                } header: {
                    Heading("About")
                } footer: {
                    Text("""
                    Next-word starter pairs from [Tatoeba](https://tatoeba.org), CC BY 2.0 FR.
                    How common words are from Android's word lists and [OpenSubtitles](https://www.opensubtitles.org).
                    [Kirinki-110M](https://huggingface.co/FeanorLabs/Kirinki-110M) by Feanor Labs / Auri, built on NVIDIA \
                    Parakeet, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Its last layer is repackaged here \
                    so it can listen for your words.
                    """)
                    .note()
                }
            }
            .navigationTitle("Account")
        }
    }

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
}

private struct PrivacyRow: View {
    let icon: String
    let text: String

    var body: some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: icon).foregroundStyle(Theme.accent)
        }
    }
}

/// The mic tests from the first builds (the three ways a keyboard can hear), kept for checks.
struct TestingView: View {
    @ObservedObject var session: AppMicSession
    @State private var results: [ProbeResult] = []
    @State private var appLog = ""
    @AppStorage(MicProcessing.defaultsKey, store: UserDefaults(suiteName: MicTestIDs.appGroup))
    private var voiceProcessing = true
    private let store = ResultStore.appGroup(MicTestIDs.appGroup)

    var body: some View {
        PageForm {
            Section {
                Text(session.status).font(.footnote)
                if let cpu = session.idleCPU {
                    LabeledContent("Idle CPU", value: String(format: "%.1f%% of one core", cpu))
                }
                if let last = session.lastCapture {
                    Text(last).font(.footnote.monospaced())
                }
                if session.running {
                    Button("Stop session", role: .destructive) { session.stop(reason: "Stopped by you.") }
                } else {
                    Button("Start session") { session.start(reason: "started here") }
                }
                if !appLog.isEmpty {
                    Text(appLog).font(.caption2.monospaced()).foregroundStyle(Theme.quietInk)
                }
            } header: {
                Heading("App session (route 2)")
            }
            Section {
                ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                    Text(result.oneLine).font(.footnote.monospaced())
                }
                Button("Delete all results and recordings", role: .destructive) {
                    try? store?.deleteAll()
                    refresh()
                }
                .disabled(results.isEmpty)
            } header: {
                Heading("Saved results (\(results.count))")
            }
            Section {
                Toggle("Apple's voice processing", isOn: $voiceProcessing)
            } header: {
                Heading("Dictation microphone")
            } footer: {
                Text("On: iOS cleans up the sound (echo and noise), which can take whispers with it. Off: the raw "
                     + "microphone. For comparing whispers; takes effect at the next dictation.")
                    .note()
            }
            Section {
                Text(Self.steps).font(.footnote)
            } header: {
                Heading("How to run it")
            }
        }
        .navigationTitle("Testing tools")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { refresh() }
        .onAppear(perform: refresh)
        .onChange(of: session.status) { _, _ in refresh() }
    }

    private func refresh() {
        results = (try? store?.loadAll()) ?? []
        appLog = (EventLog.appGroup(LogFiles.app)?.entries().suffix(12) ?? [])
            .map { "\(Self.clock.string(from: $0.date)) \($0.text)" }
            .joined(separator: "\n")
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let steps = """
    1. In Notes, switch to \(Theme.appName), open its settings circle and tap Mic test.
    2. Tap “1 · Web” and count out loud for 3 seconds.
    3. Tap “2 · App”: it opens this app, which records once. Come back and tap it again.
    4. Tap “3 · Direct” last. It may close the keyboard; that's a result too.
    5. Tap “Insert report” to type the results into the note.
    """
}
