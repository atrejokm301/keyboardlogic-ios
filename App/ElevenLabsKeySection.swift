import SwiftUI
import Security
import SpikeKit

/// The ElevenLabs key, in the Account tab. Saved in this iPhone's Keychain, where only this app and its keyboard can
/// read it. Once saved it's never shown again: only that it's there, and its length.
struct ElevenLabsKeySection: View {
    /// The key was saved or removed (the Account badge follows).
    var onChange: () -> Void = {}
    @State private var field = ""
    /// How the saved key starts and its length, when there is one.
    @State private var saved: String?
    @State private var note = ""
    @State private var testing = false
    @State private var passed = 0
    @State private var failed = 0
    /// The last key test failed: the row loses its tick and the note shows in the error colour, until the key is
    /// tested again, replaced or removed.
    @State private var testFailed = false
    @State private var confirmingRemove = false
    /// The test in flight, so a newer one (or Remove) can stop it. Only its answer is shown.
    @State private var test: CloudDictationEngine?

    var body: some View {
        Section {
            StatusRow(title: saved == nil ? "No key yet" : testFailed ? "Key test failed" : "Key saved",
                      detail: saved ?? "Paste yours to dictate with ElevenLabs.", ok: saved != nil && !testFailed) {
                if saved != nil {
                    Button(testing ? "Testing…" : "Test", action: runTest).pillButton(prominent: false).disabled(testing)
                }
            }
            HStack(spacing: Theme.Space.sm) {
                let asks = saved == nil ? "Paste your key (sk_…)" : "Paste a new key to replace it"
                SecureField(asks, text: $field, prompt: Theme.hint(asks))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(save)
                if !field.isEmpty {
                    Button("Save", action: save).pillButton()
                }
            }
            if !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(testFailed && !testing ? Theme.error : Theme.quietInk)
            }
            if saved != nil {
                Button("Remove the key", role: .destructive) { confirmingRemove = true }
                    .confirmationDialog("Remove the ElevenLabs key?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                        Button("Remove the key", role: .destructive, action: remove)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("It's deleted from this iPhone. Paste it here again to dictate with ElevenLabs.")
                    }
            }
        } header: {
            Heading("ElevenLabs")
        } footer: {
            Text("Kept in this iPhone's Keychain, for this app and its keyboard only.").note()
        }
        .sensoryFeedback(.success, trigger: passed)
        .sensoryFeedback(.error, trigger: failed)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        switch CloudKey.read(accessGroup: MicTestIDs.appGroup) {
        case .key(let key):
            saved = CloudKey.describe(key)
        case .none:
            saved = nil
        case .failed(let why):
            saved = nil
            note = "The saved key can't be read (\(why)). Save it again."
        }
    }

    private func save() {
        switch CloudKey.check(field) {
        case .problem(let message):
            note = message
        case .key(let key):
            let status = CloudKey.save(key, accessGroup: MicTestIDs.appGroup)
            field = ""
            guard status == errSecSuccess else {
                refresh()
                note = "The Keychain didn't save it (status \(status))."
                log("ElevenLabs key not saved: Keychain status \(status)")
                return
            }
            log("ElevenLabs key saved")
            testFailed = false
            refresh()
            onChange()
            runTest()
        }
    }

    /// Connects to ElevenLabs with the saved key and hangs up as soon as it answers. No audio is sent.
    private func runTest() {
        guard case .key(let key) = CloudKey.read(accessGroup: MicTestIDs.appGroup) else { return refresh() }
        test?.cancel()
        testing = true
        note = "Connecting to ElevenLabs (no audio is sent)…"
        let engine = CloudDictationEngine(socket: URLSessionDictationSocket(url: Scribe.url(), key: key))
        test = engine
        engine.start(language: .spanish, found: {}, ready: { result in
            let checks = engine.checks.joined(separator: "; ")
            engine.cancel()
            // An older test that was replaced says nothing.
            guard test === engine else { return }
            test = nil
            testing = false
            switch result {
            case .success:
                testFailed = false
                note = "ElevenLabs accepted the key."
                passed += 1
                log("ElevenLabs key test: accepted · \(checks)")
            case .failure(let failure):
                // Only ElevenLabs refusing the key itself (HTTP 401/403, or an auth error) marks the key bad. Offline,
                // busy, out of credits or a server problem says why in the note but keeps the tick (review of beta 33).
                testFailed = failure.code.hasPrefix("cloudKey") || failure.code.contains("auth")
                note = failure.message
                failed += 1
                log("ElevenLabs key test: \(failure.code)" + (checks.isEmpty ? "" : " · \(checks)"))
            }
        })
    }

    private func remove() {
        test?.cancel()
        test = nil
        testing = false
        testFailed = false
        let status = CloudKey.remove(accessGroup: MicTestIDs.appGroup)
        log("ElevenLabs key removed (Keychain status \(status))")
        refresh()
        onChange()
        note = saved == nil ? "Removed. Without a key, ElevenLabs+ dictates with Parakeet." : "The key is still there (status \(status))."
    }

    /// The app's log: what happened, never the key.
    private func log(_ line: String) {
        _ = EventLog.appGroup(LogFiles.app)?.append(line)
    }
}
