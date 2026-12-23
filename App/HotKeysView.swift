import SpikeKit
import SwiftUI
import UIKit

/// Beta 25: the app → Keyboard → Hot keys. Each letter can type a saved text or open an app; in the
/// keyboard, the bar's ⚡ circle and then the letter.
struct HotKeysView: View {
    @State private var keys = HotKeys()
    @State private var editing: HotKey?
    @State private var adding = false
    @State private var saveFailed = false
    private let store: HotKeyStore?

    /// `store`: the App Group's; the simulator's pictures pass one in a temporary folder.
    init(store: HotKeyStore? = HotKeyStore.shared()) {
        self.store = store
    }

    var body: some View {
        PageForm {
            Section {
                if keys.isEmpty {
                    ContentUnavailableView("No hot keys yet", systemImage: "bolt",
                                           description: Text("One key can type a whole text or open an app."))
                }
                ForEach(keys.keys) { key in
                    Button { editing = key } label: { HotKeyRow(key: key) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Edit")
                }
                .onDelete { offsets in
                    var next = keys
                    offsets.map { keys.keys[$0].letter }.forEach { next.remove(letter: $0) }
                    if !save(next) { saveFailed = true }
                }
                Button { adding = true } label: {
                    HotKeyLine { Image(systemName: "plus") } words: { Text("Add a hot key") }
                }
                .disabled(keys.keys.count == HotKeys.allowedKeys.count || store == nil)
            } footer: {
                Text("""
                In the keyboard, tap \(Image(systemName: "bolt.fill")) in the bar above the keys, then the key: a letter, or a number or \
                symbol on the 123 and #+= pages. Hot keys need Full Access.
                """)
                    .note()
                    // Said in words, not the picture's name (the keyboard's button is called Hot keys).
                    .accessibilityLabel("In the keyboard, tap the Hot keys button in the bar above the keys, then the key: "
                                        + "a letter, or a number or symbol on the 123 and #+= pages. Hot keys need Full Access.")
            }
        }
        .navigationTitle("Hot keys")
        .onAppear { keys = store?.load() ?? HotKeys() }
        .sheet(item: $editing) { key in
            HotKeyEditor(original: key, taken: taken(except: key.letter), onSave: { replace(key.letter, with: $0) },
                         onDelete: {
                             var next = keys
                             next.remove(letter: key.letter)
                             return save(next)
                         })
        }
        .sheet(isPresented: $adding) {
            HotKeyEditor(original: nil, taken: taken(except: nil), onSave: { replace(nil, with: $0) }, onDelete: nil)
        }
        .alert("Couldn't save the hot keys", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func taken(except letter: String?) -> Set<String> {
        Set(keys.keys.map(\.letter)).subtracting(letter.map { [$0] } ?? [])
    }

    /// Saves `key`; when it moved to another letter, its old letter is freed. False: not saved.
    private func replace(_ oldLetter: String?, with key: HotKey) -> Bool {
        var next = keys
        if let oldLetter, oldLetter != key.letter { next.remove(letter: oldLetter) }
        next.set(key)
        return save(next)
    }

    /// False: nothing changed (the editor says so and stays open; the list's own deletes show the alert here).
    private func save(_ next: HotKeys) -> Bool {
        guard let store, (try? store.save(next)) != nil else { return false }
        keys = next
        return true
    }
}

/// A line of the list: a sign in a circle, then words. Every line's words start, and are ruled off, at the same place.
private struct HotKeyLine<Sign: View, Words: View>: View {
    @ViewBuilder let sign: Sign
    @ViewBuilder let words: Words
    /// The choices' size, growing with larger text (a capsule only if a letter ever outgrows it).
    @ScaledMetric(relativeTo: .subheadline) private var circle = Theme.chip

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            sign.font(.headline)
                .frame(minWidth: circle, minHeight: circle)
                .background(Capsule().fill(Theme.choice))
            words.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// The letter in a circle, then what it does.
private struct HotKeyRow: View {
    let key: HotKey

    var body: some View {
        HotKeyLine {
            Text(key.letter.uppercased())
        } words: {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(words).lineLimit(2)
                Text(Self.detail(key)).font(.footnote).foregroundStyle(Theme.quietInk)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// All of a text, as far as two lines go (`title` stops at 23 letters, for the keyboard's bar).
    private var words: String {
        guard case .text(let text) = key.action else { return key.title }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func detail(_ key: HotKey) -> String {
        switch key.action {
        case .text: return "Types this text"
        case .open(_, let url):
            if url.hasPrefix("shortcuts://run-shortcut") {
                return HotKeyEditor.shortcutName(in: url) == HotKeys.shortcutName(forApp: key.title)
                    ? "Opens this app (through its Shortcut)" : "Runs this Shortcut"
            }
            if HotKeys.apps.contains(where: { $0.url == url }) { return "Opens this app" }
            return "Opens this link"
        }
    }
}

/// Adding or changing one hot key.
struct HotKeyEditor: View {
    enum Kind: String, CaseIterable, Hashable {
        case text, app, shortcut, link

        var title: String {
            switch self {
            case .text: return "Type text"
            case .app: return "Open an app"
            case .shortcut: return "Run a Shortcut"
            case .link: return "Open a link"
            }
        }
    }

    let original: HotKey?
    let taken: Set<String>
    /// Each returns false when it couldn't save: the editor stays open and says so.
    let onSave: (HotKey) -> Bool
    let onDelete: (() -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @State private var letter: String?
    @State private var kind: Kind = .text
    @State private var text = ""
    @State private var appName: String?
    @State private var shortcut = ""
    @State private var link = ""
    @State private var linkName = ""
    @State private var installed: [String: Bool] = [:]
    @State private var saveFailed = false
    @State private var confirmingDelete = false
    /// Beta 26: an app that isn't listed, opened through a Shortcut named for it.
    @State private var otherApp = ""
    @State private var usesOtherApp = false
    @State private var tried: String?

    init(original: HotKey?, taken: Set<String>, onSave: @escaping (HotKey) -> Bool, onDelete: (() -> Bool)?) {
        self.original = original
        self.taken = taken
        self.onSave = onSave
        self.onDelete = onDelete
        guard let original else { return }
        _letter = State(initialValue: original.letter)
        switch original.action {
        case .text(let saved):
            _kind = State(initialValue: .text)
            _text = State(initialValue: saved)
        case .open(let name, let url):
            if let app = HotKeys.apps.first(where: { $0.url == url }) {
                _kind = State(initialValue: .app)
                _appName = State(initialValue: app.name)
            } else if let saved = Self.shortcutName(in: url), saved == HotKeys.shortcutName(forApp: name) {
                _kind = State(initialValue: .app)
                _usesOtherApp = State(initialValue: true)
                _otherApp = State(initialValue: name)
            } else if let saved = Self.shortcutName(in: url) {
                _kind = State(initialValue: .shortcut)
                _shortcut = State(initialValue: saved)
            } else {
                _kind = State(initialValue: .link)
                _link = State(initialValue: url)
                _linkName = State(initialValue: name)
            }
        }
    }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    KeyPicker(selection: $letter, taken: taken)
                        .floating()
                } header: {
                    // Its own group may not be the one showing, so the key picked is said here too.
                    Heading(letter.map { "Key: \($0.uppercased())" } ?? "Key")
                } footer: {
                    if !taken.isEmpty { Text("The faint ones have a hot key already.").note() }
                }
                Section {
                    ChipPicker(options: Kind.allCases, selection: $kind, title: \.title)
                        .floating()
                } header: {
                    Heading("What it does")
                }
                switch kind {
                case .text:
                    Section {
                        TextField("The text to type", text: $text, prompt: Theme.hint("The text to type"), axis: .vertical)
                            .lineLimit(3...8)
                    } footer: {
                        Text("Typed exactly as written, line breaks too.").note()
                    }
                case .app:
                    Section {
                        TextField("Another app: its name", text: $otherApp, prompt: Theme.hint("Another app: its name"))
                            .onChange(of: otherApp) { _, name in usesOtherApp = !name.trimmingCharacters(in: .whitespaces).isEmpty }
                        if usesOtherApp, HotKeys.app(named: otherApp) == nil {
                            let shortcut = HotKeys.shortcutName(forApp: otherApp)
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                Text("iOS only lets a keyboard open apps through a link or a Shortcut. Once, in Shortcuts:")
                                Text("1. Tap +, add the action Open App, and pick \(otherApp.trimmingCharacters(in: .whitespaces)).")
                                Text("2. Name the Shortcut \u{201C}\(shortcut)\u{201D}.")
                            }
                            .font(.footnote)
                            .foregroundStyle(Theme.quietInk)
                            Button("Open Shortcuts") {
                                if let url = URL(string: "shortcuts://create-shortcut") { UIApplication.shared.open(url) }
                            }
                        } else if usesOtherApp, let app = HotKeys.app(named: otherApp) {
                            Text("\(app.name) is in the list: its own link is used, no Shortcut needed.")
                                .font(.footnote)
                                .foregroundStyle(Theme.quietInk)
                        }
                    } footer: {
                        Text("Any app you have: type its name, or pick one below.").note()
                    }
                    Section {
                        ForEach(shownApps, id: \.name) { app in
                            Button {
                                appName = app.name
                                usesOtherApp = false
                            } label: {
                                HStack {
                                    Text(app.name).foregroundStyle(Theme.ink)
                                    Spacer()
                                    if appName == app.name, !usesOtherApp {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                                .frame(minHeight: Theme.minTap)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(appName == app.name && !usesOtherApp ? .isSelected : [])
                        }
                    }
                case .shortcut:
                    Section {
                        TextField("The Shortcut's name", text: $shortcut, prompt: Theme.hint("The Shortcut's name"))
                            .textInputAutocapitalization(.never)
                    } footer: {
                        Text("Exactly as it's named in the Shortcuts app.").note()
                    }
                case .link:
                    Section {
                        TextField("Name", text: $linkName, prompt: Theme.hint("Name"))
                        TextField("Link, like https://… or spotify:", text: $link, prompt: Theme.hint("Link, like https://… or spotify:"))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                if kind != .text {
                    Section {
                        Button("Try it") { tryIt() }
                            .disabled(made == nil)
                        if let tried {
                            Text(tried).font(.footnote).foregroundStyle(Theme.quietInk)
                        }
                    }
                }
                if let onDelete {
                    Section {
                        Button("Delete this hot key", role: .destructive) { confirmingDelete = true }
                            .confirmationDialog("Delete this hot key?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                Button("Delete this hot key", role: .destructive) {
                                    if onDelete() { dismiss() } else { saveFailed = true }
                                }
                                Button("Cancel", role: .cancel) {}
                            }
                    }
                }
            }
            .navigationTitle(original == nil ? "New hot key" : "Hot key")
            .navigationBarTitleDisplayMode(.inline)
            .barStays()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let made else { return }
                        if onSave(made) { dismiss() } else { saveFailed = true }
                    }
                    .disabled(made == nil)
                }
            }
            .onAppear(perform: checkInstalled)
            .alert("Couldn't save the hot keys", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    /// The hot key as filled in, or nil while something it needs is missing.
    private var made: HotKey? {
        guard let letter else { return nil }
        let action: HotKey.Action
        switch kind {
        case .text:
            action = .text(text)
        case .app:
            if usesOtherApp {
                // A listed name typed in uses its link; any other app, its Shortcut.
                if let app = HotKeys.app(named: otherApp) {
                    action = .open(name: app.name, url: app.url)
                } else {
                    let name = otherApp.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let url = HotKeys.shortcutLink(named: HotKeys.shortcutName(forApp: name)) else { return nil }
                    action = .open(name: name, url: url)
                }
            } else {
                guard let app = HotKeys.apps.first(where: { $0.name == appName }) else { return nil }
                action = .open(name: app.name, url: app.url)
            }
        case .shortcut:
            guard let url = HotKeys.shortcutLink(named: shortcut) else { return nil }
            action = .open(name: shortcut.trimmingCharacters(in: .whitespacesAndNewlines), url: url)
        case .link:
            guard let url = HotKeys.link(link) else { return nil }
            let name = linkName.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .open(name: name.isEmpty ? (url.host ?? url.scheme ?? "Link") : name, url: url.absoluteString)
        }
        let key = HotKey(letter: letter, action: action)
        return key.isValid ? key : nil
    }

    /// The listed apps, A to Z, without the ones iOS says aren't on this iPhone (they can still be typed in).
    private var shownApps: [HotKeys.App] {
        HotKeys.apps.filter { installed[$0.name] != false }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The name of the Shortcut a `shortcuts://run-shortcut?name=…` link runs (nil for any other link).
    static func shortcutName(in url: String) -> String? {
        guard url.hasPrefix("shortcuts://run-shortcut") else { return nil }
        return URLComponents(string: url)?.queryItems?.first(where: { $0.name == "name" })?.value
    }

    /// Opens what the hot key would open, from here: proof on this iPhone that the link (or Shortcut) works.
    private func tryIt() {
        guard let made, case .open(_, let link) = made.action, let url = URL(string: link) else { return }
        tried = nil
        UIApplication.shared.open(url) { opened in
            tried = opened ? "It opened." : "Nothing opened it: the app isn't on this iPhone, or the link or Shortcut name is wrong."
        }
    }

    /// Apps whose links Info.plist lists can be checked (iOS answers only for those).
    private func checkInstalled() {
        for app in HotKeys.apps where app.checkable {
            if let url = URL(string: app.url) { installed[app.name] = UIApplication.shared.canOpenURL(url) }
        }
    }
}

/// Every key as a circle, one group at a time behind its tab, so what the key does is in sight too (all 71 at once until
/// beta 42).
private struct KeyPicker: View {
    enum Group: CaseIterable, Hashable {
        case letters, numbers, symbols

        var title: String {
            switch self {
            case .letters: return "Letters"
            case .numbers: return "Numbers"
            case .symbols: return "Symbols"
            }
        }

        var icon: String {
            switch self {
            case .letters: return "abc"
            case .numbers: return "textformat.123"
            case .symbols: return "number"
            }
        }

        var keys: [String] {
            switch self {
            case .letters: return HotKeys.letters
            case .numbers: return HotKeys.numbers
            case .symbols: return HotKeys.symbols
            }
        }
    }

    @Binding var selection: String?
    let taken: Set<String>
    @State private var group: Group

    /// Opens on the group its key is in (once: after that the tabs decide).
    init(selection: Binding<String?>, taken: Set<String>) {
        _selection = selection
        self.taken = taken
        _group = State(initialValue: Group.allCases.first { $0.keys.contains(selection.wrappedValue ?? "") } ?? .letters)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            OpenTabs(tabs: Group.allCases, selection: $group, title: \.title, icon: { Image(systemName: $0.icon) })
            LetterGrid(selection: $selection, taken: taken, keys: group.keys)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)   // larger ones would leave two to a row
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

private struct LetterGrid: View {
    @Binding var selection: String?
    let taken: Set<String>
    let keys: [String]
    /// The choices' circle, growing with larger text (a capsule only if a key's sign ever outgrows it).
    @ScaledMetric(relativeTo: .subheadline) private var circle = Theme.chip

    var body: some View {
        FlowLayout(spacing: Theme.Space.sm) {
            ForEach(keys, id: \.self) { letter in
                let isOn = selection == letter
                let isTaken = taken.contains(letter)
                Button { selection = letter } label: {
                    Text(letter.uppercased())
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: circle, minHeight: circle)
                        .choiceSurface(isOn: isOn)
                        .opacity(isTaken ? 0.5 : 1)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isTaken)
                .accessibilityLabel(isTaken ? "\(letter.uppercased()), used by another hot key" : letter.uppercased())
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
