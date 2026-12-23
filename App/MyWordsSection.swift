import SpikeKit
import SwiftUI
import UniformTypeIdentifiers

/// The personal dictionary (build 13; in the Words tab since the redesign). One word at a time, a pasted list, a .txt/.csv file, or
/// the starter lists. The keyboard reads the same file (and can add the word before the cursor).
@MainActor
final class MyWordsModel: ObservableObject {
    @Published private(set) var dictionary = PersonalDictionary()
    /// What the last change did, shown under the buttons.
    @Published var message = ""
    /// Beta 43: why a tap in the list changed nothing. An alert says it: the line under the add field may be far above.
    @Published var refusal: Refusal?

    struct Refusal {
        let title: String
        let why: String
    }
    /// Said in Step 6 when the word file can't be read, or earlier ones were set aside.
    @Published private(set) var fileNote = ""
    let store: DictionaryStore?
    /// Reads and changes run one after another, in the order asked: the screen never shows an older state
    /// over a newer one, and two quick taps on a ★ never both act on the same old state.
    private var last: Task<Void, Never>?
    private var setAsideLogged = 0

    init() {
        store = DictionaryStore.shared()
        reload()
    }

    private struct FileState: Sendable {
        var dictionary: PersonalDictionary
        var unreadable: Bool
        var setAside: Int
    }

    private nonisolated static func read(_ store: DictionaryStore) -> FileState {
        let dictionary = store.load()
        return FileState(dictionary: dictionary, unreadable: dictionary.entries.isEmpty && store.isUnreadable(),
                         setAside: store.setAsideCount())
    }

    private func inOrder(_ work: @escaping @MainActor () async -> Void) {
        let previous = last
        last = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    private func show(_ state: FileState) {
        dictionary = state.dictionary
        if state.unreadable {
            fileNote = "Your word file can't be read, so the list shows empty. The file is kept: your next change sets it aside and starts a new list."
        } else if state.setAside > 0 {
            fileNote = "\(state.setAside) word file\(state.setAside == 1 ? "" : "s") couldn't be read and "
                + "\(state.setAside == 1 ? "was" : "were") set aside (kept in the shared folder, not in use)."
        } else {
            fileNote = ""
        }
        if state.setAside != setAsideLogged || state.unreadable {
            setAsideLogged = state.setAside
            log((state.unreadable ? "the word file can't be read (counts as empty); " : "")
                + "\(state.setAside) unreadable file(s) set aside so far")
        }
    }

    func reload() {
        guard let store else { return }
        inOrder { [weak self] in
            let state = await Task.detached(priority: .userInitiated) { Self.read(store) }.value
            self?.show(state)
        }
    }

    /// Applies a change to the file (off the main thread), then shows the new dictionary and `describe`'s
    /// message. One line goes to the app's log, with counts only.
    func change<T: Sendable>(_ what: String, _ change: @escaping @Sendable (inout PersonalDictionary) -> T,
                             describe: @escaping (T, PersonalDictionary) -> String) {
        guard let store else {
            message = "The shared folder can't be reached."
            return
        }
        inOrder { [weak self] in
            let done: (result: T?, state: FileState, failure: String?) = await Task.detached(priority: .userInitiated) {
                do {
                    let result = try store.update(change)
                    return (result, Self.read(store), nil)
                } catch {
                    return (nil, Self.read(store), "\(String(describing: type(of: error))) \((error as NSError).code)")
                }
            }.value
            guard let self else { return }
            self.show(done.state)
            if let result = done.result {
                self.message = describe(result, done.state.dictionary)
                self.log("\(what) · \(done.state.dictionary.entries.count) entries, \(done.state.dictionary.dictationCount) for dictation")
            } else {
                self.message = "Couldn't save the change. Try again."
                self.log("\(what): failed (\(done.failure ?? "?"))")
            }
        }
    }

    private func log(_ line: String) {
        _ = EventLog.appGroup(LogFiles.app)?.append("Dictionary: \(line)")
    }

    func addOne(_ text: String, forDictation: Bool) {
        change("one added", { $0.add(text, forDictation: forDictation) }) { outcome, dictionary in
            switch outcome {
            case .added:
                let marked = dictionary.entries.last?.forDictation == true
                return forDictation && !marked
                    ? "Added, but not for dictation: ElevenLabs takes \(PersonalDictionary.dictationLimit) at most."
                    : "Added."
            case .duplicate: return "It's in your words already."
            case .invalid: return "That can't go in: it needs a letter, and \(PersonalDictionary.maxCharacters) characters at most."
            case .full: return "Your dictionary is full (\(PersonalDictionary.maxEntries) entries)."
            }
        }
    }

    /// `warning` follows the result (a file whose text had to be guessed).
    func addList(_ text: String, forDictation: Bool, source: String, warning: String = "") {
        let items = PersonalDictionary.parseList(text)
        guard !items.isEmpty else {
            message = "No words found: one per line, or separated by commas."
            return
        }
        change("\(items.count) from a \(source)", { $0.addMany(items, forDictation: forDictation) }) { outcome, _ in
            Self.summary(outcome) + warning
        }
    }

    /// The starter lists, bundled with the app: Salvadoran words and Bible words, with the keyterms from
    /// dictado.txt marked for dictation. Entries marked "?" are left out.
    func addStarterWords() {
        func list(_ name: String) -> [String] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return PersonalDictionary.parseList(text)
        }
        let words = list("salvadoreno") + list("biblia")
        let keyterms = list("dictado")
        guard !words.isEmpty else {
            message = "The starter lists are missing from this build."
            return
        }
        change("starter lists", { dictionary -> PersonalDictionary.BulkOutcome in
            var outcome = dictionary.addMany(words)
            for term in keyterms {
                if dictionary.contains(term) {
                    if !dictionary.setForDictation(term, true) { outcome.overDictationLimit += 1 }
                } else if dictionary.add(term, forDictation: true) == .added {
                    outcome.added += 1
                }
            }
            return outcome
        }) { outcome, dictionary in
            Self.summary(outcome) + " \(dictionary.dictationCount) are marked for dictation."
        }
    }

    func remove(_ text: String) {
        change("one removed", { $0.remove(text) }) { removed, _ in removed ? "Removed." : "It wasn't there." }
    }

    func rename(_ old: String, to new: String) {
        change("one edited", { $0.replace(old, with: new) }) { [weak self] outcome, _ in
            switch outcome {
            case .added: return "Changed."
            case .duplicate: self?.refusal = Refusal(title: "Not changed", why: "That word is in your words already.")
            case .invalid, .full:
                self?.refusal = Refusal(title: "Not changed", why: "It needs a letter, and \(PersonalDictionary.maxCharacters) characters at most.")
            }
            return ""
        }
    }

    func setForDictation(_ text: String, _ on: Bool) {
        change(on ? "one marked for dictation" : "one unmarked", { $0.setForDictation(text, on) }) { [weak self] done, _ in
            if !done {
                self?.refusal = Refusal(title: "No room for another ★",
                                        why: "\(PersonalDictionary.dictationLimit) words at most (\(PersonalDictionary.dictationCharacterLimit) "
                                            + "letters in all). Take the ★ off another one first.")
            }
            return ""
        }
    }

    static func summary(_ outcome: PersonalDictionary.BulkOutcome) -> String {
        var parts = ["Added \(outcome.added) \(outcome.added == 1 ? "word" : "words")"]
        if outcome.duplicates > 0 { parts.append("\(outcome.duplicates) already there") }
        if outcome.invalid > 0 { parts.append("\(outcome.invalid) not words (or over \(PersonalDictionary.maxCharacters) characters)") }
        if outcome.full > 0 { parts.append("\(outcome.full) didn't fit (the dictionary is full)") }
        if outcome.overDictationLimit > 0 { parts.append("\(outcome.overDictationLimit) over the dictation limit") }
        return parts.joined(separator: ", ") + "."
    }
}

/// Paste many words at once.
struct PasteListSheet: View {
    let onAdd: (String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var forDictation = false

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: Theme.editorMinHeight)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("One word or phrase per line, or separated by commas. Lines starting with # are skipped, and so is anything ending in \" ?\". Words already there are skipped.")
                        .note()
                }
                Toggle("★ All for dictation", isOn: $forDictation)
                    .accessibilityLabel("All for dictation")
            }
            .navigationTitle("Paste a list")
            .navigationBarTitleDisplayMode(.inline)
            .barStays()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add them") {
                        onAdd(text, forDictation)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
