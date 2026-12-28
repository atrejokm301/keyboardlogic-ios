import Foundation

/// The redesign beta, step 1: the keyboard's settings, where the Mic Test app can read and change them too.
///
/// Until build 37 every setting lived in the keyboard's own `UserDefaults.standard`, which the app can't open.
/// Now, with Full Access on, they live in the App Group's defaults (`shared`), which both can. Only the keyboard
/// can read its old settings, so it copies them over the first time. Without Full Access the keyboard can't reach
/// the App Group at all, so it keeps its own copy (`local`) in step and falls back to it.
///
/// The keyboard's own copy also keeps a note of every setting as it was the last time the two copies agreed
/// (`snapshotKey`). On each open with Full Access, a setting is sent up only if the keyboard's own copy changed
/// since then (without Full Access, or by an older build such as 37 put back over this one), so a change the app
/// made to another setting meanwhile is kept. Then the keyboard's own copy follows the shared one.
///
/// Stays in the keyboard only (not in `keys`): tap calibration (per key size and screen width), the last
/// dictation language used, the size the keys last split with (beta 38), Frequently Used emoji, the keyboard's mode, and the per-build readiness flags.
public final class SettingsStore {
    /// The settings that move, under the keys the keyboard has always used.
    public enum Key {
        public static let keySize = "typingKeySize"
        public static let backdrop = "typingBackdrop"
        public static let autocorrect = "autocorrectEnabled"
        public static let swipe = "swipeTypingEnabled"
        public static let trailShape = "swipeTrailShape"
        public static let slideLook = "deleteSlideLook"
        public static let trailOpacity = "swipeTrailOpacity"
        public static let splitKeys = "splitKeys"
        public static let nextWords = "nextWordsEnabled"
        public static let learning = "learningEnabled"
        public static let haptics = HapticSettings.storageKey
        public static let keyTiming = KeyTiming.defaultsKey
        public static let dictationEngine = DictationChoice.key
        public static let dictationLanguages = DictationLanguages.key
        /// Beta 7: ElevenLabs cleans each piece with `TranscriptCleanup.prompt` (Bool, on when unset).
        public static let elevenLabsCleanup = "elevenLabsCleanup"
        /// Beta 13: the swipe line's look (`SwipeTrailLook`, rainbow when unset).
        public static let trailLook = "swipeTrailLook"
        /// Beta 14: a pastel on the keys (`KeyboardTint`, none when unset).
        public static let keyTint = "keyboardTint"
        /// Beta 17: the light on Backgrounds RGB and Black (`KeyboardLights`).
        public static let keyLights = "keyboardLights"
        /// Beta 21: what reads a swipe (`SwipeEngine`, FUTO Swipe when unset).
        public static let swipeEngine = SwipeEngine.key
        /// Beta 22: what the keyboard shows while dictating (`DictationLook`; unset: Ice since beta 23, Plain before).
        public static let dictationLook = "dictationLook"
        /// Beta 35: how much of a word must be swiped through for the words before to pick it (`SwipeEffort`,
        /// Balanced).
        public static let swipeEffort = SwipeEffort.key
        /// Beta 56: a word may be swiped with both thumbs (on unless switched off).
        public static let twoThumbs = "swipeTwoThumbs"
        /// Beta 45: the sound the keys make (`KeySound`, off when unset), how loud (`KeySoundLevel`), and the volume they
        /// follow (`KeySoundWay`; beta 45 saved it as a test's, and under that name it stays).
        public static let keySound = "keySound"
        public static let keySoundLevel = "keySoundLevel"
        public static let keySoundWay = "keySoundWayTest"
        /// Beta 49: what the middle of the space bar shows (`SpaceEmblem`, the lion when unset).
        public static let spaceEmblem = "spaceEmblem"
        /// Beta 51: how long a key is held for its symbols, and the space bar for the cursor (`HoldTime`, 600 ms when unset).
        public static let holdTime = HoldTime.key
        /// Beta 53: how much autocorrect changes by itself (`CorrectionLevel`, Default when unset).
        public static let correctionLevel = CorrectionLevel.key
    }

    public static let keys = [Key.keySize, Key.backdrop, Key.autocorrect, Key.swipe, Key.trailShape, Key.slideLook,
                              Key.trailOpacity, Key.splitKeys, Key.nextWords, Key.learning, Key.haptics,
                              Key.keyTiming, Key.dictationEngine, Key.dictationLanguages,
                              Key.elevenLabsCleanup, Key.trailLook, Key.keyTint, Key.keyLights, Key.swipeEngine,
                              Key.dictationLook, Key.swipeEffort, Key.twoThumbs, Key.keySound, Key.keySoundLevel, Key.keySoundWay,
                              Key.spaceEmblem, Key.holdTime, Key.correctionLevel]
    /// In the shared copy: the keyboard has copied its own settings over (once).
    static let copiedKey = "settingsCopiedFromKeyboard"
    /// In the keyboard's own copy: every setting as it was when the two copies last agreed (a setting missing
    /// from it was missing from both).
    static let snapshotKey = "settingsLastAgreed"
    /// In the shared copy, not a setting: when the keyboard was last shown with Full Access (seconds since 1970).
    /// Without Full Access the keyboard can't write there, so the app can only say when it last saw it on.
    public static let fullAccessSeenKey = "keyboardSeenWithFullAccess"

    /// Where settings are read and written: the shared copy when there is one, else the keyboard's own.
    public let defaults: UserDefaults
    public var isShared: Bool { shared != nil }
    /// What opening did, for the log (counts only).
    public private(set) var openNote = ""

    private let local: UserDefaults
    private let shared: UserDefaults?

    /// The keyboard's own copy only, as before (no Full Access).
    public static func keyboardOnly(_ local: UserDefaults = .standard) -> SettingsStore {
        SettingsStore(local: local, shared: nil)
    }

    /// `shared` is nil without Full Access: the App Group can't be reached then.
    public init(local: UserDefaults, shared: UserDefaults?) {
        self.local = local
        self.shared = shared
        defaults = shared ?? local
        guard let shared else {
            openNote = "Settings: this keyboard's own copy (no shared copy without Full Access)"
            return
        }
        var parts: [String] = []
        let snapshot = local.dictionary(forKey: Self.snapshotKey)
        if !shared.bool(forKey: Self.copiedKey) || snapshot == nil {
            // The first time (or the note is gone): fill in what the shared copy doesn't have; the app's values stay.
            let copied = Self.keys.filter { key in
                guard shared.object(forKey: key) == nil, let value = local.object(forKey: key) else { return false }
                shared.set(value, forKey: key)
                return true
            }.count
            shared.set(true, forKey: Self.copiedKey)
            parts.append("copied \(copied) of \(Self.keys.count) from this keyboard (first time)")
        } else if let snapshot {
            // Changed in the keyboard's own copy since the copies last agreed: goes up.
            let sent = Self.keys.filter { key in
                guard let value = local.object(forKey: key), !Self.same(value, snapshot[key]) else { return false }
                shared.set(value, forKey: key)
                return true
            }.count
            if sent > 0 { parts.append("sent up \(sent) changed outside the shared copy") }
        }
        parts.append("\(followShared()) differed in this keyboard's own copy")
        openNote = "Settings: shared copy · " + parts.joined(separator: " · ")
    }

    /// After a setting changes: the keyboard's own copy follows the shared one, so it's current if Full Access goes
    /// off later. Without a shared copy there's nothing more to do: the change shows against the note of what last
    /// agreed, and goes up the next time there is one.
    public func changed() {
        followShared()
    }

    /// The keyboard's own copy becomes the shared one (values the shared copy doesn't have go too), and the note
    /// of what agrees is renewed. Nothing without a shared copy. Returns how many settings differed.
    @discardableResult
    public func followShared() -> Int {
        guard let shared else { return 0 }
        var differed = 0
        var snapshot: [String: Any] = [:]
        for key in Self.keys {
            let value = shared.object(forKey: key)
            if !Self.same(local.object(forKey: key), value) {
                local.set(value, forKey: key)   // nil removes it
                differed += 1
            }
            if let value { snapshot[key] = value }
        }
        local.set(snapshot, forKey: Self.snapshotKey)
        return differed
    }

    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return (a as AnyObject).isEqual(b)
        default: return false
        }
    }
}
