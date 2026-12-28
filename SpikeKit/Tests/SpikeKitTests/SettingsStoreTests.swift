import XCTest
@testable import SpikeKit

/// The redesign beta, step 1: the keyboard's settings move to the App Group's defaults without losing any.
final class SettingsStoreTests: XCTestCase {
    private var names: [String] = []

    private func defaults() -> UserDefaults {
        let name = "SettingsStoreTests-\(UUID().uuidString)"
        names.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        names.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        names = []
        super.tearDown()
    }

    /// The keys must stay exactly the ones builds 1–37 saved under, or the user's settings are lost on the update (plus
    /// beta 7's clean-up switch, beta 13's trail look, beta 14's tint, beta 17's lights and beta 21's swipe reader, beta
    /// 22's dictation look, beta 35's swipe-through share and beta 45's key sound, its loudness and the volume it follows,
    /// beta 49's space bar emblem, beta 51's hold time and beta 53's autocorrect level, new).
    func test_keys_areTheOnesTheKeyboardAlwaysUsed() {
        XCTAssertEqual(SettingsStore.keys, ["typingKeySize", "typingBackdrop", "autocorrectEnabled", "swipeTypingEnabled",
                                            "swipeTrailShape", "deleteSlideLook", "swipeTrailOpacity", "splitKeys",
                                            "nextWordsEnabled", "learningEnabled", "hapticSettings", "keyTiming",
                                            "dictationEngine", "dictationLanguages", "elevenLabsCleanup", "swipeTrailLook", "keyboardTint", "keyboardLights",
                                            "swipeEngine", "dictationLook", "swipeEffort", "swipeTwoThumbs", "keySound", "keySoundLevel", "keySoundWayTest",
                                            "spaceEmblem", "holdMilliseconds", "autocorrectLevel"])
        XCTAssertEqual(Set(SettingsStore.keys).count, SettingsStore.keys.count)
    }

    func test_firstOpen_copiesTheKeyboardsSettings_keepsWhatTheAppWrote() {
        let local = defaults(), shared = defaults()
        local.set(3, forKey: SettingsStore.Key.keySize)
        local.set(false, forKey: SettingsStore.Key.swipe)
        var haptics = HapticSettings()
        haptics.feel = .crisp
        haptics.strength = 0.35
        haptics.save(to: local)
        DictationChoice.auto.save(to: local)
        shared.set(4, forKey: SettingsStore.Key.keySize)   // the app picked a size before the keyboard opened

        let store = SettingsStore(local: local, shared: shared)

        XCTAssertTrue(store.isShared)
        XCTAssertTrue(store.defaults === shared)
        XCTAssertEqual(shared.integer(forKey: SettingsStore.Key.keySize), 4, "the app's pick is kept")
        XCTAssertEqual(shared.object(forKey: SettingsStore.Key.swipe) as? Bool, false)
        XCTAssertEqual(HapticSettings.load(from: shared), haptics, "the haptics blob arrives whole")
        XCTAssertEqual(DictationChoice.load(from: shared), .auto)
        XCTAssertEqual(local.integer(forKey: SettingsStore.Key.keySize), 4, "the keyboard's own copy follows")
        XCTAssertTrue(store.openNote.contains("copied 3 of 28"), store.openNote)
    }

    func test_laterOpen_theAppsChangesWin() {
        let local = defaults(), shared = defaults()
        local.set(2, forKey: SettingsStore.Key.keySize)
        _ = SettingsStore(local: local, shared: shared)
        shared.set(5, forKey: SettingsStore.Key.keySize)       // the app changed it
        shared.set("glass", forKey: SettingsStore.Key.backdrop)

        let store = SettingsStore(local: local, shared: shared)

        XCTAssertEqual(store.defaults.integer(forKey: SettingsStore.Key.keySize), 5)
        XCTAssertEqual(local.integer(forKey: SettingsStore.Key.keySize), 5)
        XCTAssertEqual(local.string(forKey: SettingsStore.Key.backdrop), "glass")
        XCTAssertTrue(store.openNote.contains("2 differed"), store.openNote)
        XCTAssertFalse(store.openNote.contains("sent up"), store.openNote)
    }

    /// Build 37 put back over the beta (same app), a setting changed there, then the beta again: that change stays.
    func test_changeByAnOlderBuild_goesUp() {
        let local = defaults(), shared = defaults()
        local.set(3, forKey: SettingsStore.Key.keySize)
        _ = SettingsStore(local: local, shared: shared)
        local.set(4, forKey: SettingsStore.Key.keySize)        // build 37 writes only its own copy

        let back = SettingsStore(local: local, shared: shared)

        XCTAssertEqual(shared.integer(forKey: SettingsStore.Key.keySize), 4)
        XCTAssertEqual(local.integer(forKey: SettingsStore.Key.keySize), 4)
        XCTAssertTrue(back.openNote.contains("sent up 1"), back.openNote)
    }

    /// Full Access off: swipe changed in the keyboard, Background changed in the app. Both changes stay.
    func test_changesOnBothSides_eachKept() {
        let local = defaults(), shared = defaults()
        local.set("frost", forKey: SettingsStore.Key.backdrop)
        _ = SettingsStore(local: local, shared: shared)
        let offline = SettingsStore.keyboardOnly(local)
        offline.defaults.set(false, forKey: SettingsStore.Key.swipe)
        offline.changed()
        shared.set("glass", forKey: SettingsStore.Key.backdrop)

        let back = SettingsStore(local: local, shared: shared)

        XCTAssertEqual(shared.object(forKey: SettingsStore.Key.swipe) as? Bool, false)
        XCTAssertEqual(shared.string(forKey: SettingsStore.Key.backdrop), "glass", "the app's change isn't overwritten")
        XCTAssertEqual(local.string(forKey: SettingsStore.Key.backdrop), "glass")
        XCTAssertTrue(back.openNote.contains("sent up 1 "), back.openNote)
    }

    /// The app puts a setting back to its default by removing it: the keyboard's own copy loses it too.
    func test_removedByTheApp_goesFromTheKeyboardsCopy() {
        let local = defaults(), shared = defaults()
        local.set("none", forKey: SettingsStore.Key.backdrop)
        _ = SettingsStore(local: local, shared: shared)
        shared.removeObject(forKey: SettingsStore.Key.backdrop)

        _ = SettingsStore(local: local, shared: shared)

        XCTAssertNil(local.object(forKey: SettingsStore.Key.backdrop))
        XCTAssertNil(shared.object(forKey: SettingsStore.Key.backdrop), "and it isn't sent back up")
    }

    /// The note of what last agreed is missing: like the first time, gaps are filled and the app's values stay.
    func test_noteMissing_fillsGapsOnly() {
        let local = defaults(), shared = defaults()
        _ = SettingsStore(local: local, shared: shared)
        local.removeObject(forKey: SettingsStore.snapshotKey)
        local.set(2, forKey: SettingsStore.Key.keySize)
        local.set(false, forKey: SettingsStore.Key.autocorrect)
        shared.set(5, forKey: SettingsStore.Key.keySize)

        _ = SettingsStore(local: local, shared: shared)

        XCTAssertEqual(shared.integer(forKey: SettingsStore.Key.keySize), 5)
        XCTAssertEqual(shared.object(forKey: SettingsStore.Key.autocorrect) as? Bool, false)
    }

    func test_changeWithoutFullAccess_goesUpNextTime_once() {
        let local = defaults(), shared = defaults()
        _ = SettingsStore(local: local, shared: shared)
        shared.set(3, forKey: SettingsStore.Key.keySize)

        let offline = SettingsStore.keyboardOnly(local)
        XCTAssertFalse(offline.isShared)
        XCTAssertTrue(offline.defaults === local)
        offline.defaults.set(1, forKey: SettingsStore.Key.keySize)
        offline.changed()

        let back = SettingsStore(local: local, shared: shared)
        XCTAssertEqual(shared.integer(forKey: SettingsStore.Key.keySize), 1, "the newer change wins")
        XCTAssertTrue(back.openNote.contains("sent up 1"), back.openNote)

        shared.set(4, forKey: SettingsStore.Key.keySize)   // the app, afterwards
        _ = SettingsStore(local: local, shared: shared)
        XCTAssertEqual(shared.integer(forKey: SettingsStore.Key.keySize), 4, "sent up once, not every open")
    }

    func test_closingWithoutFullAccess_marksNothing() {
        let local = defaults(), shared = defaults()
        _ = SettingsStore(local: local, shared: shared)
        shared.set(3, forKey: SettingsStore.Key.keySize)
        SettingsStore.keyboardOnly(local).followShared()   // closed, nothing changed

        _ = SettingsStore(local: local, shared: shared)
        XCTAssertEqual(shared.integer(forKey: SettingsStore.Key.keySize), 3, "the app's change isn't overwritten")
        XCTAssertEqual(local.integer(forKey: SettingsStore.Key.keySize), 3)
    }

    func test_secondOpen_changesNothing() {
        let local = defaults(), shared = defaults()
        local.set(true, forKey: SettingsStore.Key.learning)
        KeyTiming.lift.save(to: local)
        _ = SettingsStore(local: local, shared: shared)
        let before = SettingsStore.keys.map { shared.object(forKey: $0) as? NSObject }

        let again = SettingsStore(local: local, shared: shared)

        XCTAssertEqual(SettingsStore.keys.map { shared.object(forKey: $0) as? NSObject }, before)
        XCTAssertTrue(again.openNote.contains("0 differed"), again.openNote)
        XCTAssertFalse(again.openNote.contains("copied"), again.openNote)
        XCTAssertEqual(KeyTiming.load(from: shared), .lift)
    }

    func test_changed_keepsTheKeyboardsCopyCurrent() {
        let local = defaults(), shared = defaults()
        let store = SettingsStore(local: local, shared: shared)
        store.defaults.set(SplitKeys.big.rawValue, forKey: SettingsStore.Key.splitKeys)
        XCTAssertNil(local.string(forKey: SettingsStore.Key.splitKeys))
        store.changed()
        XCTAssertEqual(local.string(forKey: SettingsStore.Key.splitKeys), "big")
    }

    func test_whatStaysInTheKeyboard_isNeverCopied() {
        let local = defaults(), shared = defaults()
        let stays = ["tapCalibration.size2", "emojiRecents", "dictationLanguage", "keyboardMode", "keytermLibraryRefused"]
        stays.forEach { local.set("x", forKey: $0) }
        _ = SettingsStore(local: local, shared: shared)
        stays.forEach { XCTAssertNil(shared.object(forKey: $0), $0) }
    }

    func test_nothingSaved_staysAtTheDefaults() {
        let local = defaults(), shared = defaults()
        let store = SettingsStore(local: local, shared: shared)
        XCTAssertTrue(store.openNote.contains("copied 0 of 28"), store.openNote)
        XCTAssertEqual(DictationChoice.load(from: store.defaults), .elevenLabs)
        XCTAssertEqual(DictationLanguages.load(from: store.defaults), .both)
        XCTAssertEqual(HapticSettings.load(from: store.defaults), HapticSettings())
        SettingsStore.keys.forEach { XCTAssertNil(shared.object(forKey: $0), $0) }
    }
}

/// The redesign beta's engine row: ElevenLabs+, ElevenLabs and Whisper; Whisper was taken out later.
final class EngineRowTests: XCTestCase {
    private var names: [String] = []

    private func defaults() -> UserDefaults {
        let name = "EngineRowTests-\(UUID().uuidString)"
        names.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        names.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        names = []
        super.tearDown()
    }

    /// Beta 31: Parakeet's button back, and Kirinki's beside it. Beta 36: Gemini with the cloud's; beta 37: Transcribe Live
    /// beside it.
    func test_sixButtons_inOrder() {
        XCTAssertEqual(DictationChoice.offered, [.auto, .elevenLabs, .gemini, .transcribeLive, .parakeet, .kirinki])
        XCTAssertEqual(DictationChoice.offered.map(\.title), ["ElevenLabs+", "ElevenLabs", "Gemini", "Transcribe Live", "Parakeet", "Kirinki"])
        XCTAssertEqual(DictationChoice.offered.map(\.isOnDevice), [false, false, false, false, true, true])
        XCTAssertEqual(DictationChoice.kirinki.rawValue, "kirinki", "saved under this name: never rename it")
        XCTAssertFalse(DictationChoice.allCases.map(\.rawValue).contains("whisper"))
    }

    /// A saved Whisper pick, in the keyboard's own settings: it loads as ElevenLabs+, and the replacement the
    /// keyboard saves at its next open is ElevenLabs+ (not plain ElevenLabs, which an unknown value gives).
    func test_aSavedWhisperPick_becomesElevenLabsPlus() {
        let local = defaults()
        local.set("whisper", forKey: DictationChoice.key)
        XCTAssertEqual(DictationChoice.load(from: local), .auto)
        XCTAssertEqual(DictationChoice.replacement(in: local), .auto)
        DictationChoice.replacement(in: local)?.save(to: local)
        XCTAssertEqual(local.string(forKey: DictationChoice.key), "auto")
        XCTAssertNil(DictationChoice.replacement(in: local), "saved once, then left alone")
    }

    /// The same pick in the App Group's copy (beta 9–11 with Full Access): the store hands it over as it is, and
    /// both the keyboard and the app read ElevenLabs+.
    func test_aSavedWhisperPick_inTheSharedCopy_becomesElevenLabsPlus() {
        let local = defaults(), shared = defaults()
        local.set("whisper", forKey: DictationChoice.key)
        _ = SettingsStore(local: local, shared: shared)
        shared.set("whisper", forKey: DictationChoice.key)
        let store = SettingsStore(local: local, shared: shared)
        XCTAssertTrue(store.defaults === shared)
        XCTAssertEqual(DictationChoice.load(from: store.defaults).withButton, .auto)
        XCTAssertEqual(DictationChoice.replacement(in: store.defaults), .auto)
        DictationChoice.replacement(in: store.defaults)?.save(to: store.defaults)
        store.changed()
        XCTAssertEqual(shared.string(forKey: DictationChoice.key), "auto")
        XCTAssertEqual(DictationChoice.load(from: SettingsStore(local: local, shared: shared).defaults), .auto)
    }

    /// Full Access on once (the copies agree on "whisper"), then off: the keyboard saves nothing (it only saves
    /// the replacement into the shared copy), plain ElevenLabs is picked in the app, Full Access back on: that
    /// pick stays.
    func test_aWhisperPick_withFullAccessOffForAWhile_leavesTheAppsPickAlone() {
        let local = defaults(), shared = defaults()
        local.set("whisper", forKey: DictationChoice.key)
        _ = SettingsStore(local: local, shared: shared)
        let offline = SettingsStore(local: local, shared: nil)
        XCTAssertFalse(offline.isShared)
        XCTAssertEqual(DictationChoice.load(from: offline.defaults).withButton, .auto, "read as ElevenLabs+ unsaved")
        DictationChoice.elevenLabs.save(to: shared)
        let back = SettingsStore(local: local, shared: shared)
        XCTAssertEqual(DictationChoice.load(from: back.defaults), .elevenLabs)
        XCTAssertNil(DictationChoice.replacement(in: back.defaults))
    }

    func test_replacement_leavesPicksWithAButtonAndNoPickAlone() {
        let local = defaults()
        XCTAssertNil(DictationChoice.replacement(in: local), "nothing picked yet: the default stays unsaved")
        for choice in DictationChoice.offered {
            choice.save(to: local)
            XCTAssertNil(DictationChoice.replacement(in: local), choice.rawValue)
        }
        DictationChoice.apple.save(to: local)
        XCTAssertEqual(DictationChoice.replacement(in: local), .auto)
        local.set("gpt", forKey: DictationChoice.key)
        XCTAssertEqual(DictationChoice.replacement(in: local), .elevenLabs, "an unknown value: the default")
    }

    func test_aPickWithNoButton_becomesElevenLabsPlus() {
        XCTAssertEqual(DictationChoice.apple.withButton, .auto)
        for choice in DictationChoice.offered { XCTAssertEqual(choice.withButton, choice) }
        XCTAssertTrue(DictationChoice.allCases.allSatisfy { DictationChoice.offered.contains($0.withButton) })
    }
}
