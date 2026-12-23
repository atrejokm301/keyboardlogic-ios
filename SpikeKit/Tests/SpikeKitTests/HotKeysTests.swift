import XCTest
@testable import SpikeKit

/// Beta 25: hot keys (⚡ then a letter types a saved text or opens an app).
final class HotKeysTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hotkeys-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func test_set_onePerLetter_theNewOneReplacesTheOld() {
        var keys = HotKeys()
        keys.set(HotKey(letter: "l", action: .text("first")))
        keys.set(HotKey(letter: "L", action: .text("second")))
        XCTAssertEqual(keys.keys.count, 1)
        XCTAssertEqual(keys.key(for: "l")?.action, .text("second"))
        XCTAssertEqual(keys.key(for: "L")?.action, .text("second"), "capital letters find the same key")
    }

    func test_set_keepsThemInLetterOrder_andRemoveTakesOne() {
        var keys = HotKeys()
        for letter in ["s", "a", "m"] { keys.set(HotKey(letter: letter, action: .text(letter))) }
        XCTAssertEqual(keys.keys.map(\.letter), ["a", "m", "s"])
        keys.remove(letter: "m")
        XCTAssertEqual(keys.keys.map(\.letter), ["a", "s"])
        XCTAssertNil(keys.key(for: "m"))
    }

    func test_invalidOnesAreIgnored() {
        var keys = HotKeys()
        keys.set(HotKey(letter: "ñ", action: .text("not a key on the keyboard")))
        keys.set(HotKey(letter: "😀", action: .text("an emoji")))
        keys.set(HotKey(letter: "ab", action: .text("two letters")))
        keys.set(HotKey(letter: "a", action: .text("")))
        keys.set(HotKey(letter: "b", action: .text(String(repeating: "x", count: HotKeys.maxTextLength + 1))))
        keys.set(HotKey(letter: "c", action: .open(name: "Nothing", url: "not a link")))
        keys.set(HotKey(letter: "d", action: .open(name: " ", url: "spotify://")))
        XCTAssertTrue(keys.isEmpty)
        keys.set(HotKey(letter: "e", action: .text(String(repeating: "x", count: HotKeys.maxTextLength))))
        XCTAssertNotNil(keys.key(for: "e"), "the longest text allowed is kept")
    }

    // Beta 26: the numbers and symbols pages' keys too.
    func test_numbersAndSymbolsPagesKeys_canBeHotKeys() {
        var keys = HotKeys()
        for key in ["1", "0", "@", "$", "€", "#", "\\", "•", "?", "'"] { keys.set(HotKey(letter: key, action: .text(key))) }
        XCTAssertEqual(keys.keys.count, 10)
        XCTAssertEqual(keys.key(for: "€")?.action, .text("€"))
    }

    func test_allowedKeys_areEveryCharacterKeyOnTheThreePages_once() {
        var expected = Set<String>()
        for page in KeyboardPage.allCases {
            let layout = KeyboardLayout(page: page, metrics: KeyboardMetrics(width: 440, keyHeight: 45), showsGlobe: false)
            for key in layout.keys { if case .character(let c) = key.kind { expected.insert(c) } }
        }
        XCTAssertEqual(Set(HotKeys.allowedKeys), expected)
        XCTAssertEqual(HotKeys.allowedKeys.count, expected.count, "a key listed twice")
        XCTAssertEqual(HotKeys.numbers, "1234567890".map(String.init))
    }

    func test_otherApps_goThroughAShortcutNamedForThem_andListedNamesMatchAnyCase() {
        XCTAssertEqual(HotKeys.shortcutName(forApp: " Recetas "), "Open Recetas")
        XCTAssertEqual(HotKeys.app(named: "reddit")?.url, "reddit://")
        XCTAssertNil(HotKeys.app(named: "Recetas"))
    }

    func test_relay_carriesTheLink_andOpensOnlySavedOnes() throws {
        let saved = HotKeys([HotKey(letter: "s", action: .open(name: "Spotify", url: "spotify://")),
                             HotKey(letter: "o", action: .open(name: "Recetas", url: "shortcuts://run-shortcut?name=Open%20Recetas%20%26%20m%C3%A1s"))])
        for link in ["spotify://", "shortcuts://run-shortcut?name=Open%20Recetas%20%26%20m%C3%A1s"] {
            let relay = try XCTUnwrap(HotKeyRelay.url(for: try XCTUnwrap(URL(string: link)), code: "abc-1"))
            XCTAssertEqual(relay.scheme, MicTestIDs.urlScheme)
            XCTAssertEqual(HotKeyRelay.link(from: relay, savedIn: saved)?.absoluteString, link)
            XCTAssertEqual(HotKeyRelay.code(in: relay), "abc-1")
        }
        // A link nobody saved, or another host or scheme, opens nothing.
        let other = try XCTUnwrap(HotKeyRelay.url(for: try XCTUnwrap(URL(string: "https://example.com")), code: "x"))
        XCTAssertNil(HotKeyRelay.link(from: other, savedIn: saved))
        XCTAssertNil(HotKeyRelay.link(from: try XCTUnwrap(URL(string: "\(MicTestIDs.urlScheme)://keyboard?link=spotify://")), savedIn: saved))
        XCTAssertNil(HotKeyRelay.link(from: try XCTUnwrap(URL(string: "evil://open-hot-key?link=spotify://")), savedIn: saved))
    }

    func test_relayCode_worksOnce_andOnlyFresh() throws {
        let now = Date()
        let code = try HotKeyRelay.issueCode(in: folder, now: now)
        XCTAssertFalse(HotKeyRelay.redeemCode("guessed", in: folder, now: now), "a wrong code")
        let again = try HotKeyRelay.issueCode(in: folder, now: now)
        XCTAssertNotEqual(code, again)
        XCTAssertFalse(HotKeyRelay.redeemCode(code, in: folder, now: now), "an earlier code, replaced")
        let third = try HotKeyRelay.issueCode(in: folder, now: now)
        XCTAssertTrue(HotKeyRelay.redeemCode(third, in: folder, now: now.addingTimeInterval(2)))
        XCTAssertFalse(HotKeyRelay.redeemCode(third, in: folder, now: now.addingTimeInterval(3)), "only once")
        let late = try HotKeyRelay.issueCode(in: folder, now: now)
        XCTAssertFalse(HotKeyRelay.redeemCode(late, in: folder, now: now.addingTimeInterval(HotKeyRelay.codeLifetime + 1)), "too old")
        XCTAssertFalse(HotKeyRelay.redeemCode(nil, in: folder, now: now), "none in the link")
        XCTAssertFalse(HotKeyRelay.redeemCode("x", in: folder.appendingPathComponent("nothing-here"), now: now), "none left")
    }

    func test_links_needAScheme() {
        XCTAssertNotNil(HotKeys.link("spotify://"))
        XCTAssertNotNil(HotKeys.link(" https://example.com/a?b=c "))
        XCTAssertNotNil(HotKeys.link("sms:"))
        XCTAssertNil(HotKeys.link("example.com"))
        XCTAssertNil(HotKeys.link(""))
        XCTAssertNil(HotKeys.link("://nothing"))
    }

    func test_shortcutLink_encodesTheName_soAmpersandsAndPlusesSurvive() throws {
        let link = try XCTUnwrap(HotKeys.shortcutLink(named: "Abrir Spotify & más + yo"))
        XCTAssertTrue(link.hasPrefix("shortcuts://run-shortcut?name="))
        let name = URLComponents(string: link)?.queryItems?.first?.value
        XCTAssertEqual(name, "Abrir Spotify & más + yo")
        XCTAssertFalse(link.contains("&"), "an & would split the name")
        XCTAssertNil(HotKeys.shortcutLink(named: "  "))
    }

    func test_everyListedAppsLink_parses_notProofItOpens() {
        for app in HotKeys.apps {
            XCTAssertNotNil(HotKeys.link(app.url), app.name)
            XCTAssertTrue(HotKey(letter: "a", action: .open(name: app.name, url: app.url)).isValid, app.name)
        }
        XCTAssertEqual(Set(HotKeys.apps.map(\.name)).count, HotKeys.apps.count, "no app twice")
    }

    func test_title_isTheAppName_orTheTextsFirstLine() {
        XCTAssertEqual(HotKey(letter: "s", action: .open(name: "Spotify", url: "spotify://")).title, "Spotify")
        XCTAssertEqual(HotKey(letter: "d", action: .text("Primera línea\nSegunda línea")).title, "Primera línea")
        let long = HotKey(letter: "e", action: .text("una.direccion.de.correo.larga@example.com")).title
        XCTAssertEqual(long.count, 24)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func test_store_savesAndLoads_bothKinds() throws {
        let store = HotKeyStore(folder: folder)
        var keys = HotKeys()
        keys.set(HotKey(letter: "l", action: .text("Line one\nLine two ✨")))
        keys.set(HotKey(letter: "s", action: .open(name: "Spotify", url: "spotify://")))
        try store.save(keys)
        XCTAssertEqual(store.load(), keys)
    }

    func test_store_noFile_orABadOne_loadsNone() throws {
        let store = HotKeyStore(folder: folder)
        XCTAssertTrue(store.load().isEmpty)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.url)
        XCTAssertTrue(store.load().isEmpty)
    }

    func test_store_leavesOutInvalidEntriesFromTheFile() throws {
        let store = HotKeyStore(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"{"version":1,"keys":[{"letter":"a","action":{"text":{"_0":"ok"}}},{"letter":"ñ","action":{"text":{"_0":"no"}}}]}"#
        try Data(json.utf8).write(to: store.url)
        XCTAssertEqual(store.load().keys.map(\.letter), ["a"])
    }

    func test_store_oneEntryItCantRead_leavesTheOthers() throws {
        let store = HotKeyStore(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"{"version":1,"keys":[{"letter":"a","action":{"text":{"_0":"ok"}}},"#
            + #"{"letter":"b","action":{"launchRocket":{}}},{"letter":"c","action":{"text":{"_0":"also"}}}]}"#
        try Data(json.utf8).write(to: store.url)
        XCTAssertEqual(store.load().keys.map(\.letter), ["a", "c"])
        XCTAssertFalse(store.isUnreadable())
        // The next save keeps a copy of the file, so the entry it couldn't read isn't lost.
        try store.save(HotKeys([HotKey(letter: "d", action: .text("new"))]))
        XCTAssertEqual(store.load().keys.map(\.letter), ["d"])
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let aside = try XCTUnwrap(files.first { $0.hasPrefix("hot-keys-unreadable-") })
        XCTAssertTrue(try String(contentsOf: folder.appendingPathComponent(aside), encoding: .utf8).contains("launchRocket"))
    }

    func test_store_aFileReadWhole_isSimplyReplaced_noCopies() throws {
        let store = HotKeyStore(folder: folder)
        try store.save(HotKeys([HotKey(letter: "a", action: .text("one"))]))
        try store.save(HotKeys([HotKey(letter: "b", action: .text("two"))]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["hot-keys.json"])
    }

    func test_store_anUnreadableFile_isSetAsideByTheNextSave_neverOverwritten() throws {
        let store = HotKeyStore(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{ damaged".utf8).write(to: store.url)
        XCTAssertTrue(store.isUnreadable())
        try store.save(HotKeys([HotKey(letter: "a", action: .text("new"))]))
        XCTAssertEqual(store.load().keys.map(\.letter), ["a"])
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let aside = try XCTUnwrap(files.first { $0.hasPrefix("hot-keys-unreadable-") })
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(aside), encoding: .utf8), "{ damaged")
    }

    func test_store_refusesToSaveMoreThanItWouldRead() throws {
        let store = HotKeyStore(folder: folder)
        // 26 texts of 2,000 family emoji (one character, 25 bytes each) are 1.3 MB, over 512 KB, yet each
        // text is "valid": 2,000 characters.
        let huge = String(repeating: "👨‍👩‍👧‍👦", count: HotKeys.maxTextLength)
        XCTAssertEqual(huge.count, HotKeys.maxTextLength)
        let keys = HotKeys(HotKeys.letters.map { HotKey(letter: $0, action: .text(huge)) })
        XCTAssertEqual(keys.keys.count, 26)
        XCTAssertThrowsError(try store.save(keys))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
    }

    func test_store_aHugeFileIsNotRead() throws {
        let store = HotKeyStore(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x20, count: HotKeyStore.maxBytes + 1).write(to: store.url)
        XCTAssertTrue(store.load().isEmpty)
    }
}
