import SwiftUI
import Security
import SpikeKit

/// Beta 36: the Gemini key (Gemini, and since beta 37 Transcribe Live), in the Account tab, beside the ElevenLabs one and kept the
/// same way (this iPhone's Keychain, for this app and its keyboard only). Once saved it's never shown again: only that it's there,
/// and its length. Only its shape is checked here; a key Google refuses shows on the bar at the next dictation. The key can also
/// arrive as a file the app takes in when it opens (`GeminiKeyImport`, RootView); this section then shows it like one pasted here.
struct GeminiKeySection: View {
    @ObservedObject var setup: SetupStatus
    @State private var field = ""
    @State private var note = ""
    @State private var confirmingRemove = false

    var body: some View {
        Section {
            StatusRow(title: setup.geminiKey == nil ? "No key yet" : "Key saved",
                      detail: setup.geminiKey ?? setup.geminiKeyProblem ?? "Paste yours to dictate with Gemini or Transcribe Live.",
                      ok: setup.geminiKey != nil) {
                EmptyView()
            }
            HStack(spacing: Theme.Space.sm) {
                let asks = setup.geminiKey == nil ? "Paste your Gemini key" : "Paste a new key to replace it"
                SecureField(asks, text: $field, prompt: Theme.hint(asks))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(save)
                if !field.isEmpty {
                    Button("Save", action: save).pillButton()
                }
            }
            if !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(Theme.quietInk)
            }
            if setup.geminiKey != nil {
                Button("Remove the key", role: .destructive) { confirmingRemove = true }
                    .confirmationDialog("Remove the Gemini key?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                        Button("Remove the key", role: .destructive, action: remove)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("It's deleted from this iPhone. Paste it here again to dictate with Gemini or Transcribe Live.")
                    }
            }
        } header: {
            Heading("Gemini")
        } footer: {
            Text("Kept in this iPhone's Keychain, for this app and its keyboard only. Gemini and Transcribe Live both use it.")
                .note()
        }
    }

    private func save() {
        switch GeminiKey.check(field) {
        case .problem(let message):
            note = message
        case .key(let key):
            let status = GeminiKey.save(key, accessGroup: MicTestIDs.appGroup)
            field = ""
            refresh()
            guard status == errSecSuccess else {
                note = "The Keychain didn't save it (status \(status))."
                log("Gemini key not saved: Keychain status \(status)")
                return
            }
            note = "Saved. It's checked at your next dictation."
            log("Gemini key saved")
        }
    }

    private func remove() {
        let status = GeminiKey.remove(accessGroup: MicTestIDs.appGroup)
        log("Gemini key removed (Keychain status \(status))")
        refresh()
        note = setup.geminiKey == nil ? "Removed. Without a key, Gemini and Transcribe Live can't dictate." : "The key is still there (status \(status))."
    }

    private func refresh() {
        setup.refresh(fullAccessSeen: setup.fullAccessSeen)
    }

    /// The app's log: what happened, never the key.
    private func log(_ line: String) {
        _ = EventLog.appGroup(LogFiles.app)?.append(line)
    }
}
