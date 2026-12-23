import SpikeKit
import SwiftUI

/// The user's own words: add one, search them, ★ the ones for dictation. Learning folds away above the list, or beside it
/// on the Duo's inner screen. While searching on one column there's only the list: the keyboard leaves room for little
/// more.
struct WordsTab: View {
    @ObservedObject var settings: SharedSettings
    @StateObject private var model = MyWordsModel()
    @State private var search = ""
    @State private var newWord = ""
    @State private var newForDictation = false
    @State private var pasting = false
    @State private var importing = false
    @State private var editing: String?
    @State private var editText = ""
    @State private var learned: (words: Int, pairs: Int)?

    private var shown: [DictionaryEntry] {
        let entries = model.dictionary.entries.reversed()
        guard isSearching else { return Array(entries) }
        return entries.filter { $0.text.localizedStandardContains(wanted) }
    }

    /// Without the space a keyboard types after a word picked from its suggestions (beta 43: "chivo " found nothing).
    private var wanted: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            TwoPane(leadingStepsAside: isSearching) {
                add
                learning
            } trailing: {
                if isSearching, !model.message.isEmpty {
                    Section { Text(model.message).font(.footnote) }
                }
                wordList
            }
            // Always there: left to itself it hides until the list is pulled down.
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your words")
            .onChange(of: isSearching) { model.message = "" }
            .onDisappear { model.message = "" }
            .navigationTitle("Words")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Paste a list", systemImage: "doc.on.clipboard") { pasting = true }
                        Button("Import a text file", systemImage: "square.and.arrow.down") { importing = true }
                        Button("Add the starter words", systemImage: "text.badge.plus") { model.addStarterWords() }
                    } label: {
                        Label("Add many", systemImage: "ellipsis")
                    }
                }
            }
            .sheet(isPresented: $pasting) {
                PasteListSheet { text, forDictation in model.addList(text, forDictation: forDictation, source: "pasted list") }
            }
            // Plain text and tables as text only: a Word, RTF or web page file would add its markup as words.
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .commaSeparatedText, .tabSeparatedText]) { result in
                switch result {
                case .success(let url): importFile(url)
                case .failure: model.message = "The file couldn't be opened."
                }
            }
            .alert("Edit", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Word", text: $editText)
                Button("Save") {
                    if let old = editing { model.rename(old, to: editText) }
                    editing = nil
                }
                Button("Cancel", role: .cancel) { editing = nil }
            }
            .alert(model.refusal?.title ?? "", isPresented: Binding(get: { model.refusal != nil }, set: { if !$0 { model.refusal = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.refusal?.why ?? "")
            }
            .task { await loadLearned() }
            .onAppear { model.reload() }
        }
    }

    private var isSearching: Bool { !wanted.isEmpty }

    @ViewBuilder private var add: some View {
        Section {
            HStack(spacing: Theme.Space.sm) {
                TextField("Add a word or phrase", text: $newWord, prompt: Theme.hint("Add a word or phrase"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(addOne)
                Button(action: addOne) {
                    Image(systemName: "plus.circle.fill").font(.title2)
                        .tapArea()
                }
                .buttonStyle(.borderless)
                .disabled(PersonalDictionary.clean(newWord) == nil)
                .accessibilityLabel("Add")
            }
            Toggle("Also for dictation ★", isOn: $newForDictation)
                .accessibilityLabel("Also for dictation")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                // What the last change did, right under where words go in.
                if !isSearching, !model.message.isEmpty {
                    Text(model.message).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                }
                Text("Your words are never corrected away. ★ words also go to the engine you dictate with "
                     + "(\(model.dictionary.dictationCount) of \(PersonalDictionary.dictationLimit)).")
                    .note()
            }
        }
        if !model.fileNote.isEmpty || model.store == nil {
            Section {
                if model.store == nil { Text("The shared folder can't be reached.").foregroundStyle(Theme.error) }
                if !model.fileNote.isEmpty { Text(model.fileNote).foregroundStyle(Theme.warning) }
            }
            .font(.footnote)
        }
    }

    private var learning: some View {
        Fold("Learning", systemImage: "graduationcap.fill", id: "learning") {
            Toggle("Suggest the next word", isOn: settings.nextWords)
            Toggle("Learn from my typing", isOn: settings.learning)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                if let learned {
                    LabeledContent("Learned so far", value: "\(learned.words) words · \(learned.pairs) pairs")
                }
                Text("Kept on this iPhone only, never in backups. Never from passwords, email or web fields.")
                    .font(.footnote).foregroundStyle(Theme.quietInk)
            }
        }
    }

    @ViewBuilder private var wordList: some View {
        if model.dictionary.entries.isEmpty {
            Section {
                ContentUnavailableView("No words yet", systemImage: "text.book.closed",
                                       description: Text("Add names, slang and anything the keyboard should never fix."))
            }
        } else {
            let shown = self.shown
            Section {
                if isSearching, shown.isEmpty {
                    ContentUnavailableView.search(text: wanted)
                }
                ForEach(shown, id: \.text) { entry in
                    HStack {
                        Button {
                            editText = entry.text
                            editing = entry.text
                        } label: {
                            Text(entry.text).foregroundStyle(Theme.ink)
                        }
                        .accessibilityHint("Edit")
                        Spacer()
                        Button {
                            model.setForDictation(entry.text, !entry.forDictation)
                        } label: {
                            // The whole 44-pt square is the star's, so a tap just beside it doesn't open Edit.
                            Image(systemName: entry.forDictation ? "star.fill" : "star")
                                .foregroundStyle(entry.forDictation ? Theme.accent : Theme.quietInk)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(minWidth: Theme.minTap, minHeight: Theme.minTap, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(entry.text), for dictation: \(entry.forDictation ? "on" : "off")")
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { model.remove(entry.text) }
                    }
                }
            } header: {
                Heading(wordsHeader(shown: shown.count))
            }
        }
    }

    /// "120 words", or while searching "3 of 120 words".
    private func wordsHeader(shown: Int) -> String {
        let total = Self.words(model.dictionary.entries.count)
        return isSearching ? "\(shown) of \(total)" : total
    }

    private static func words(_ count: Int) -> String {
        count == 1 ? "1 word" : "\(count) words"
    }

    private func addOne() {
        guard PersonalDictionary.clean(newWord) != nil else { return }
        model.addOne(newWord, forDictation: newForDictation)
        newWord = ""
    }

    /// Counts only, read from the keyboard's file (the app never writes it).
    private func loadLearned() async {
        guard let url = MicTestFolders.container()?.appendingPathComponent("Dictionary/learned-words.plist") else { return }
        let counts = await Task.detached(priority: .utility) { () -> (Int, Int)? in
            guard let data = try? Data(contentsOf: url),
                  let read = try? PropertyListDecoder().decode(LearnedWords.self, from: data) else { return nil }
            return (read.wordCount, read.pairCount)
        }.value
        if let counts {
            learned = (words: counts.0, pairs: counts.1)
        } else if !FileManager.default.fileExists(atPath: url.path) {
            learned = (words: 0, pairs: 0)
        }
    }

    /// Reads a picked file (1 MB at most): UTF-8, UTF-16 with its mark, or Windows text, as Excel and Numbers save
    /// lists. Every item on every line becomes an entry.
    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576 else {
            model.message = "That file is too big (1 MB at most) or can't be read."
            return
        }
        guard let data = try? Data(contentsOf: url), let text = PersonalDictionary.text(fromFile: data) else {
            model.message = "That file isn't text."
            return
        }
        let guessed = PersonalDictionary.isGuessedText(data)
        model.addList(text, forDictation: false, source: guessed ? "file read as Windows text" : "file",
                      warning: guessed ? " It wasn't Unicode, so it was read as Windows text: check the accents." : "")
    }
}
