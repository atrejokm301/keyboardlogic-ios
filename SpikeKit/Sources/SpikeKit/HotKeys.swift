import Foundation

/// Beta 25: a letter that, after the bar's ⚡ circle, types a saved text or opens an app. Set up in the app
/// → Keyboard → Hot keys; the keyboard only reads them.
public struct HotKey: Codable, Equatable, Identifiable, Sendable {
    /// The key: "a" to "z" or (beta 26) one on the numbers or symbols page. Still called `letter`, so hot
    /// keys saved by beta 25 load as they are.
    public var letter: String
    public var action: Action

    public var id: String { letter }

    public enum Action: Codable, Equatable, Sendable {
        /// Typed exactly as saved.
        case text(String)
        /// An app or a Shortcut, opened by its link; `name` is what the bar and the list show.
        case open(name: String, url: String)
    }

    public init(letter: String, action: Action) {
        self.letter = letter
        self.action = action
    }

    /// What the list and the keyboard's bar show for it: the app's name, or the start of the text.
    public var title: String {
        switch action {
        case .open(let name, _): return name
        case .text(let text):
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return line.count > 24 ? String(line.prefix(23)) + "…" : line
        }
    }

    /// Its key is one of `HotKeys.allowedKeys`; a text is at most `HotKeys.maxTextLength` characters and not
    /// empty; a link parses and has a scheme.
    public var isValid: Bool {
        guard HotKeys.allowedKeys.contains(letter) else { return false }
        switch action {
        case .text(let text):
            return !text.isEmpty && text.count <= HotKeys.maxTextLength
        case .open(let name, let url):
            return !name.trimmingCharacters(in: .whitespaces).isEmpty && HotKeys.link(url) != nil
        }
    }
}

/// Every hot key, at most one per key.
public struct HotKeys: Codable, Equatable, Sendable {
    public static let letters = "abcdefghijklmnopqrstuvwxyz".map(String.init)
    /// Beta 26: the numbers page's top row, and every other key on the numbers and symbols pages (. , ? ! ' are
    /// on both: listed once).
    public static let numbers = KeyboardLayout.numberRows[0].map(String.init)
    public static let symbols: [String] = {
        var seen = Set<String>()
        let all = (KeyboardLayout.numberRows.dropFirst() + KeyboardLayout.symbolRows).joined().map(String.init)
        return all.filter { seen.insert($0).inserted }
    }()
    public static let allowedKeys = letters + numbers + symbols
    public static let maxTextLength = 2_000

    public private(set) var keys: [HotKey] = []

    public init(_ keys: [HotKey] = []) {
        keys.forEach { set($0) }
    }

    public var isEmpty: Bool { keys.isEmpty }

    public func key(for letter: String) -> HotKey? {
        keys.first { $0.letter == letter.lowercased() }
    }

    /// Saves it on its letter (replacing what that letter had); invalid ones are ignored.
    public mutating func set(_ key: HotKey) {
        var key = key
        key.letter = key.letter.lowercased()
        guard key.isValid else { return }
        keys.removeAll { $0.letter == key.letter }
        keys.append(key)
        keys.sort { $0.letter < $1.letter }
    }

    public mutating func remove(letter: String) {
        keys.removeAll { $0.letter == letter.lowercased() }
    }

    /// A link a hot key may open: it parses and has a scheme (`spotify:`, `https://…`, `shortcuts://…`).
    public static func link(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty,
              scheme.allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }) else { return nil }
        return url
    }

    /// The link that runs a Shortcut by name (a Shortcut can open any app).
    public static func shortcutLink(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = "shortcuts"
        parts.host = "run-shortcut"
        parts.queryItems = [URLQueryItem(name: "name", value: trimmed)]
        // URLComponents leaves "&" and "+" alone in a value; Shortcuts would read them as separators.
        parts.percentEncodedQuery = parts.percentEncodedQuery?
            .replacingOccurrences(of: "&", with: "%26").replacingOccurrences(of: "+", with: "%2B")
        return parts.url?.absoluteString
    }

    /// Apps offered by name. A third-party keyboard can't open an app by its bundle ID, only by a link the
    /// app answers to; any other app goes through a Shortcut (the app shows how), or a link typed in by
    /// hand.
    public struct App: Equatable, Sendable {
        public let name: String
        public let url: String
        /// Whether Mic Test can check that it's installed (its scheme is listed in the app's Info.plist).
        public let checkable: Bool
    }

    /// Apple's: "sim" = opened on the iOS 27.3 simulator by `simctl openurl` (2026-12-18); the rest aren't on
    /// the simulator (Mic Test's "Try it" checks them on the phone). Others' links are the ones they publish.
    public static let apps: [App] = [
        App(name: "Calendar", url: "calshow://", checkable: false),          // sim
        App(name: "Files", url: "shareddocuments://", checkable: false),     // sim
        App(name: "Fitness", url: "fitnessapp://", checkable: false),        // sim
        App(name: "Health", url: "x-apple-health://", checkable: false),     // sim
        App(name: "Mail", url: "message://", checkable: false),
        App(name: "Maps", url: "maps://", checkable: false),                 // sim
        App(name: "Messages", url: "sms:", checkable: false),                // sim
        App(name: "Music", url: "music://", checkable: false),
        App(name: "News", url: "applenews://", checkable: false),            // sim
        App(name: "Notes", url: "mobilenotes://", checkable: false),
        App(name: "Photos", url: "photos-redirect://", checkable: false),    // sim
        App(name: "Podcasts", url: "podcasts://", checkable: false),
        App(name: "Reminders", url: "x-apple-reminderkit://", checkable: false),  // sim
        App(name: "Safari", url: "x-web-search://", checkable: false),       // sim
        App(name: "Settings", url: "App-prefs:", checkable: false),          // sim
        App(name: "Shortcuts", url: "shortcuts://", checkable: false),       // sim
        App(name: "App Store", url: "itms-apps://", checkable: false),
        App(name: "Books", url: "ibooks://", checkable: false),
        App(name: "Wallet", url: "shoebox://", checkable: false),            // sim
        App(name: "Facebook", url: "fb://", checkable: true),
        App(name: "Gmail", url: "googlegmail://", checkable: true),
        App(name: "Instagram", url: "instagram://", checkable: true),
        App(name: "Reddit", url: "reddit://", checkable: true),
        App(name: "Spotify", url: "spotify://", checkable: true),
        App(name: "Telegram", url: "tg://", checkable: true),
        App(name: "WhatsApp", url: "whatsapp://", checkable: true),
        App(name: "X", url: "twitter://", checkable: true),
        App(name: "YouTube", url: "youtube://", checkable: true),
    ]

    /// Beta 26: any other app: a Shortcut named "Open <app>" that opens it, made once in the Shortcuts app.
    public static func shortcutName(forApp name: String) -> String {
        "Open " + name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The listed app with this name (any case), if there is one.
    public static func app(named name: String) -> App? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return apps.first { $0.name.lowercased() == wanted }
    }
}

/// The hot keys' file, `<App Group>/HotKeys/hot-keys.json`: outside Library, so copying the logs off
/// the phone never takes the texts along. The app writes it whole and atomically; the keyboard only
/// reads it.
public final class HotKeyStore {
    public let url: URL
    /// Files above this are not read (26 texts of 2,000 characters are well under it).
    static let maxBytes = 512 * 1024

    public init(folder: URL) {
        url = folder.appendingPathComponent("hot-keys.json")
    }

    /// The hot keys' folder (the relay's one-time code lives here too).
    public var folder: URL { url.deletingLastPathComponent() }

    /// The store in the App Group, or nil without access to it (a keyboard without Full Access).
    public static func shared() -> HotKeyStore? {
        MicTestFolders.container().map { HotKeyStore(folder: $0.appendingPathComponent("HotKeys", isDirectory: true)) }
    }

    private struct File: Codable {
        var version = 1
        var keys: [HotKey]
        /// How many entries the file had (read only), so a save knows whether reading it left any out.
        var entries = 0

        private enum CodingKeys: String, CodingKey { case version, keys }

        init(keys: [HotKey]) {
            self.keys = keys
        }

        /// One entry that can't be read (a later build's kind, a damaged one) is left out, not the whole file.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? container.decode(Int.self, forKey: .version)) ?? 1
            let all = try container.decode([Lenient].self, forKey: .keys)
            entries = all.count
            keys = all.compactMap(\.key)
        }
    }

    /// Never throws, so the list goes on past an entry it can't read.
    private struct Lenient: Decodable {
        let key: HotKey?
        init(from decoder: Decoder) throws {
            key = try? HotKey(from: decoder)
        }
    }

    public enum SaveError: Error {
        /// The hot keys don't fit in `maxBytes`.
        case tooBig
    }

    /// The saved hot keys (none when there's no file or it can't be read). Invalid entries are left out.
    public func load() -> HotKeys {
        read()?.keys ?? HotKeys()
    }

    /// A file is there that can't be read: it counts as none, and the next save sets it aside first.
    public func isUnreadable() -> Bool {
        FileManager.default.fileExists(atPath: url.path) && read() == nil
    }

    /// Writes them whole and atomically. A file that couldn't be read, or that had entries reading left out, is
    /// moved aside first, never overwritten, so nothing in it is lost to the next save.
    public func save(_ keys: HotKeys) throws {
        let data = try JSONEncoder().encode(File(keys: keys.keys))
        guard data.count <= Self.maxBytes else { throw SaveError.tooBig }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path), (read()?.leftOut ?? 1) > 0 {
            let aside = url.deletingLastPathComponent()
                .appendingPathComponent("hot-keys-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: url, to: aside)
        }
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The hot keys, and how many of the file's entries were left out (unreadable, invalid, a letter twice).
    private func read() -> (keys: HotKeys, leftOut: Int)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int, size <= Self.maxBytes,
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let keys = HotKeys(file.keys)
        return (keys, file.entries - keys.keys.count)
    }
}

/// Beta 26: when iOS won't let the keyboard open a hot key's app itself, the keyboard opens this app (which it can)
/// with the link, and the app opens it. Two locks, so no other app or web page can use it to open links or run
/// Shortcuts: the link must be one of the saved hot keys, and the keyboard leaves a one-time code in the App Group
/// just before, which the URL carries and the app accepts once, within `codeLifetime`.
public enum HotKeyRelay {
    public static let host = "open-hot-key"
    public static let codeLifetime: TimeInterval = 10

    public static func url(for link: URL, code: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = MicTestIDs.urlScheme
        parts.host = host
        parts.queryItems = [URLQueryItem(name: "link", value: link.absoluteString), URLQueryItem(name: "code", value: code)]
        parts.percentEncodedQuery = parts.queryItems.map { items in
            items.map { item in
                var allowed = CharacterSet.urlQueryAllowed
                allowed.remove(charactersIn: "&+=?#")
                return item.name + "=" + (item.value?.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
            }.joined(separator: "&")
        }
        return parts.url
    }

    /// The link `url` carries, only if it's Mic Test's own relay link and one of `keys` opens exactly it.
    public static func link(from url: URL, savedIn keys: HotKeys) -> URL? {
        guard url.scheme == MicTestIDs.urlScheme, url.host == host, let value = value("link", in: url),
              keys.keys.contains(where: { if case .open(_, let saved) = $0.action { return saved == value } else { return false } })
        else { return nil }
        return URL(string: value)
    }

    public static func code(in url: URL) -> String? { value("code", in: url) }

    private static func value(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == name })?.value
    }

    // MARK: The one-time code, `<folder>/relay-code.json` (the hot keys' folder, outside Library)

    private struct Code: Codable {
        let code: String
        let made: Date
    }

    /// The keyboard, right before it opens the app: a fresh code (replacing any earlier one).
    public static func issueCode(in folder: URL, now: Date = Date()) throws -> String {
        let code = UUID().uuidString
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Code(code: code, made: now))
            .write(to: folder.appendingPathComponent("relay-code.json"), options: .atomic)
        return code
    }

    /// The app: true once for the code the keyboard just left (then it's gone), false for any other, an old one, or
    /// none.
    public static func redeemCode(_ code: String?, in folder: URL, now: Date = Date()) -> Bool {
        let file = folder.appendingPathComponent("relay-code.json")
        guard let code, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Code.self, from: data)
        else { return false }
        try? FileManager.default.removeItem(at: file)
        let age = now.timeIntervalSince(saved.made)
        return saved.code == code && age >= 0 && age <= codeLifetime
    }
}
