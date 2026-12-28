import UIKit
import SpikeKit
import SwipeNet

/// What the typing screen needs from the keyboard controller.
protocol TypingKeyboardHost: AnyObject {
    var typingShowsGlobe: Bool { get }
    var typingContextBefore: String? { get }
    /// The text after the cursor (dictation adds no second space before it).
    var typingContextAfter: String? { get }
    /// The text selected in the field, if any (a delete or an insert then replaces it).
    var typingSelectedText: String? { get }
    var typingAutoCapMode: AutoCapMode { get }
    var typingReturnKeyType: UIReturnKeyType { get }
    /// False in password and one-time-code fields: no suggestions, and no word is kept in memory.
    var typingAllowsSuggestions: Bool { get }
    /// False where corrections would do harm: the field asked for none, or it's for a web address,
    /// an email address or a user name.
    var typingAllowsAutocorrect: Bool { get }
    func typingInsert(_ text: String)
    func typingDeleteBackward()
    /// Build 32: the cursor moved by this many characters (negative: to the left), for the space bar's
    /// cursor pad. A keyboard can only move it sideways.
    func typingMoveCursor(by offset: Int)
    func typingSwitchToMicTest()
    /// Beta 55: the hide key: the keyboard goes away, as when the app puts it away.
    func typingHideKeyboard()
    /// Redesign beta: open the app on its Keyboard tab (the settings that left the keyboard's panel).
    func typingOpenApp()
    func typingPreferredHeightChanged()
    func typingConfigureGlobe(_ button: UIButton)
    func typingTestEnded(_ file: TapTestFile)
    /// Apple's lexicon (contact names and text replacements), delivered on the main thread.
    func typingRequestLexicon(_ done: @escaping (UserLexicon) -> Void)
    /// A line for the keyboard's log. Counts only, never a typed word.
    func typingNote(_ line: String)
    /// Which text field the keyboard is typing into; it changes when the user moves to another
    /// field.
    var typingDocumentID: UUID? { get }
    /// The mic shows in the bar only when this is true: Full Access on, and not a password or code field.
    var typingAllowsDictation: Bool { get }
    /// The microphone and speech engine for one dictation. The recorder may put a hidden view in `view`.
    func typingDictationParts(in view: UIView) -> DictationParts
    /// The keyboard closes with this dictation running: kept, or dropped if this keyboard can't be coming straight back.
    func typingKeepDictation(_ kept: KeptDictation)
    /// Which engine dictates (build 12: ElevenLabs, Parakeet or Apple), and picking another.
    var typingDictationChoice: DictationChoice { get }
    func typingChooseDictation(_ choice: DictationChoice)
    /// A line about the engine for the settings panel: where it runs, whether it's ready.
    func typingDictationStatus(_ choice: DictationChoice) -> String
    /// Which languages dictation may write (build 15), kept in the keyboard's own settings.
    var typingDictationLanguages: DictationLanguages { get }
    func typingChooseDictationLanguages(_ languages: DictationLanguages)
    /// The emoji panel is about to open (build 12: the offline models let go of their memory first).
    func typingEmojiPanelWillOpen()
    /// Build 13, the personal dictionary: nil without Full Access (it lives in the shared folder).
    var typingDictionaryAvailable: Bool { get }
    /// Calls `done` with the dictionary when it's new or changed since the last call (read off the main
    /// thread); not at all when it didn't change or can't be reached.
    func typingLoadDictionary(_ done: @escaping (LoadedDictionary) -> Void)
    /// Adds a word from the keyboard; `done` gets what happened and the dictionary after it (nil: failed).
    func typingAddToDictionary(_ word: String,
                               _ done: @escaping (PersonalDictionary.AddOutcome?, LoadedDictionary?) -> Void)
    /// Beta 25: the hot keys saved in Mic Test (nil without Full Access: they live in the shared folder).
    func typingLoadHotKeys() -> HotKeys?
    /// Beta 25: opens an app or a Shortcut by its link; `done` (main thread) says whether iOS opened it (nil: no
    /// answer within 5 s).
    func typingOpen(_ url: URL, done: @escaping (Bool?) -> Void)
}

/// Build 5's typing screen:
/// - Apple's iPhone keyboard (iOS 26) in light and dark, measured from screenshots;
/// - a suggestion bar, with autocorrect in English and Spanish that respects slang, names and voseo;
/// - taps moved back by the measured tap habit, once the tap test has been run;
/// - keys that type the moment the finger lands (or on lift, a setting: see `KeyTiming`);
/// - a settings panel: key size, key timing, haptics (feel, strength, special keys), autocorrect, background;
/// - dictation (build 7): the mic on the bar's right, Apple's on-device engine, the text typed as it came;
///   from build 9, ElevenLabs instead when a key is saved (Spanish and English mixed, no ES/EN pill).
///
/// It's UIKit rather than SwiftUI because a keyboard needs raw multi-touch handling.
final class TypingKeyboardView: UIView {
    weak var host: TypingKeyboardHost?

    // The settings' keys (the redesign beta: one list, in SpikeKit's `SettingsStore`).
    private static let sizeKey = SettingsStore.Key.keySize
    private static let backdropKey = SettingsStore.Key.backdrop
    private static let autocorrectKey = SettingsStore.Key.autocorrect
    private static let swipeKey = SettingsStore.Key.swipe
    private static let trailShapeKey = SettingsStore.Key.trailShape
    /// Beta 13: the swipe line's look, for the log (its name only).
    var swipeLook: SwipeTrailLook { trail.look }
    private static let slideLookKey = SettingsStore.Key.slideLook
    private static let trailOpacityKey = SettingsStore.Key.trailOpacity
    /// Build 29: split keys on the Duo's inner screen (off, small or big keys).
    private static let splitKey = SettingsStore.Key.splitKeys
    /// Beta 38: the size the keys last split with, for the bar's split button. Not a setting: the keyboard only.
    private static let splitSizeKey = "lastSplitSize"
    /// Build 34: guesses for the next word after a space, and learning from typing.
    private static let nextWordsKey = SettingsStore.Key.nextWords
    private static let learningKey = SettingsStore.Key.learning
    /// Space and return end a word too; these do it as punctuation.
    private static let separators: Set<String> = [".", ",", "?", "!", ";", ":"]
    /// Apple's dictionaries are loaded and checked once per keyboard process, with fixed words (counts only).
    private static let noCalibrationText = "Off for this key size on this screen. Run the tap test (a few short sentences): "
        + "afterwards each tap is moved toward where you aim."
    /// The window's touch delays are reported once per keyboard process (counts only).
    private static var edgeDelaysNoted = false

    /// This keyboard's own storage: what stays on it (tap habit, Frequently Used emoji, the last dictation
    /// language). The settings are in `settings`.
    private let defaults = UserDefaults.standard
    /// The redesign beta: where the settings are, the App Group's copy with Full Access (the app can change them).
    private let settings: SettingsStore
    private let build: String
    private(set) var keySize: KeySize
    private var backdrop: KeyboardBackdrop
    /// Beta 14: the keys' pastel, picked in the app (its name goes in the log).
    let tint: KeyboardTint
    /// Beta 17: the light on Backgrounds RGB and Black, picked in the app (its name goes in the log on those).
    let lights: KeyboardLights
    /// Beta 17: that light, over the keys (nil on None).
    private(set) var lightsView: KeyLightsView?
    /// Beta 17: settles the light a few seconds after the last touch.
    private var lightsSettle: DispatchWorkItem?
    /// Beta 17: how long the light keeps moving after a touch (or the keyboard opening).
    static let lightsAwake: TimeInterval = 4
    /// The light in use: RGB's or Black's, or nil.
    var lightsInUse: KeyboardLights? { backdrop.hasLights ? lights : nil }
    private var hapticSettings: HapticSettings
    private var autocorrectOn: Bool
    /// Swipe typing (build 14): sliding from letter to letter types the word. A tap stays a tap.
    private var swipeOn: Bool
    /// The words that ship with the keyboard (read once per process, off the main thread), the
    /// user's own words as a swipe can type them, and where the letter keys are in the word paths'
    /// units.
    private var swipeWords: SwipeLexicon?
    private var swipeOwn: SwipeLexicon?
    private var swipeFrame: SwipeFrame?
    /// Beta 21: what reads a swipe (picked in the app; FUTO Swipe unless Classic is), FUTO Swipe's parts
    /// once read (off the main thread, once per process), and the tree of the user's own words' paths,
    /// made again when those words change.
    private var swipeEngine: SwipeEngine
    /// Beta 35: how much of a word must be swiped through for the words before to pick it (a setting, Balanced 85%).
    private var swipeEffort = SwipeEffort.standard
    /// Beta 56: a word may be swiped with both thumbs (the user's setting; the neural reader only).
    private var twoThumbsOn = true
    private var swipeNeural: SwipeNeural.Parts?
    private var ownTrie: (words: SwipeLexicon, trie: SwipeTrie)?
    /// Beta 50: what the user's own typing says about single words (worked out from `learned` when the keyboard opens,
    /// kept in memory only), and which language the user's last message leaned to: one number, kept for the next time a
    /// keyboard opens.
    private var swipeHabits = SwipeHabits.none
    private var habitRuns = 0
    private static let leanKey = "swipeLean"
    private var swipeLean = SwipeLeanMemory()
    /// Build 34: after a space the bar guesses the next word, from the starter file (read once per
    /// process, mapped) and from what was typed before. What was learned is kept beside the personal
    /// dictionary, on this iPhone only; logs get counts only.
    private var nextWordsOn: Bool
    private var learningOn: Bool
    private var nextTable: NextWordTable?
    private var learned = LearnedWords()
    /// The learned words were read (or there's nothing to read yet); until then nothing is learned.
    private var learnedLoaded = false
    private var learnedLoading = false
    /// Goes up at "Forget everything": a read that began before it is thrown away.
    private var learnedEpoch = 0
    /// Changes since the last save.
    private var learnedChanges = 0
    /// Words the user kept (two undone corrections): never corrected.
    private var keptWords: Set<String> = []
    private var learning = LearningSession()
    /// The end of the text before the cursor that the bar's guesses were made for: a tap on guesses made
    /// for other text (the cursor moved, a key was typed since) is dropped.
    private var nextShownFor: String?
    private let trail = SwipeTrailView()
    /// Beta 56: the other thumb's line, made the first time two swipe at once; it looks as `trail` does.
    private var otherTrail: SwipeTrailView?
    /// Beta 56: a word being swiped with both thumbs, from when that's clear until no thumb is left on the keys.
    private var thumbWord: ThumbWord?
    /// Build 32: the red behind delete while it slides, from the key to the finger (build 33: in several looks).
    private let slideBand = DeleteSlideView()
    /// Whether keys act the moment a finger lands or when it lifts.
    private var keyTiming: KeyTiming
    /// The measured tap habit for this key size on a keyboard this wide, from the last tap test (each
    /// width has its own: build 13).
    private var calibration: TapCalibration?
    /// Which key layout the tap fix was read for: its storage name (key size, width, split or whole).
    private var calibrationFor: String?
    /// Build 29: the keys in two halves on a keyboard wide enough (the Duo's inner screen).
    private var splitKeys: SplitKeys
    /// The size last written to the log (a page switch lays the same keys out again: no line for that).
    private var notedMetrics: KeyboardMetrics?

    private var page: KeyboardPage = .letters
    private var shift = ShiftState()
    private var compactHeight = false
    private var layout: KeyboardLayout?
    private var keyViews: [String: KeyCapView] = [:]
    private let suggestionBar = SuggestionBarView()
    /// The tap test's bar (stop button, sentence, count) and its summary.
    private let testBar = UIStackView()
    private var barMode: BarMode = .suggestions
    private var settingsView: KeyboardSettingsView?
    /// The emoji panel while it's open (build 11).
    private var emojiPanel: EmojiPanelView?
    /// The settings or the emoji panel are over the keys.
    private var keysCovered: Bool { settingsView != nil || emojiPanel != nil }
    private let popup = KeyPopupView()
    private let accentMenu = AccentMenuView()
    private var globeButton: UIButton?
    /// Beta 47: off. A globe key in the bottom row, where iOS shows none of its own (the Duo): it was too close to the emoji key.
    /// The settings have the globe now (`openSettings`).
    var globeAmongKeys = false
    private var tracked: [ObjectIdentifier: TrackedTouch] = [:]
    /// Beta 39: fingers iOS reports at the edge of a screen narrower than the keys, put back where they landed.
    private var movedLandings = MovedLandings()
    /// Fingers by that edge with nothing to say where they landed: they wait for their first move, their lift or the next
    /// finger (`place`, `placeWaiting`).
    private var unplaced: [ObjectIdentifier: (reported: CGPoint, landedAt: TimeInterval, touchedAt: TimeInterval)] = [:]
    private var touchCount = 0
    private var longPress: (touch: ObjectIdentifier, timer: Timer)?
    /// Beta 25: ⚡ was tapped: the next key is a hot key's letter (these are the hot keys then).
    private var hotKeysArmed: HotKeys?
    private var deleteTimer: Timer?
    private var lastSpaceAt: Date?
    /// Beta 49: what the middle of the space bar shows, picked in the app.
    private var spaceEmblem: SpaceEmblem
    /// The tap test in progress, and the layout it measures against.
    private var test: TapTestSession?
    private var testLayout: KeyboardLayout?
    /// What the key labels show now, so they're redrawn only when something changed.
    private var shownLabels: LabelState?
    private lazy var haptics = HapticPlayer(settings: hapticSettings, view: self)
    /// Beta 45: the sound the keys make (off until the user picks one), as it was read when this keyboard opened, and what
    /// plays it.
    private var keySound: KeySoundSetup
    private let sounds = KeySoundPlayer.shared

    // Typing help. All of it lives in memory and is cleared when the keyboard closes.
    private var corrector: Autocorrector
    private var composing = ComposingSession()
    private var strip = SuggestionStrip.empty
    /// What `strip` was worked out for; nil when it must be worked out again.
    private var stripKey: StripKey?
    private var suggestionUpdatePending = false
    private var lexiconRequested = false
    /// iOS's lexicon (contact names, text replacements) and the personal dictionary, combined into
    /// the corrector's lexicon whenever either arrives (build 13).
    private var iosLexicon = UserLexicon()
    private var dictionary = PersonalDictionary()
    /// The same dictionary as typing uses it (worked out off the main thread by the host).
    private var ownWords = OwnWords.none
    /// What the settings panel said after the add button (shown until the panel closes).
    private var addWordNote: String?
    private var stats = TypingStats()
    /// Every insert and delete the keyboard makes, counted: an accent may replace the letter its key
    /// typed on touch only if nothing else was typed or deleted since.
    private var editCount = 0
    /// While a key acts on touch, its edits are noted here, to work out what the field should show.
    private var editLog: [TextEdit]?
    /// The field didn't show a letter the keyboard typed, by the time its accent menu would open (it
    /// gives the keyboard no text, or it's full): there, keys with accents wait for the lift, so their
    /// hold menu still works. Reset in a new field and when the keyboard opens again.
    private var fieldHidesTyping = false
    /// Counted by `willShow`; `willHide` notes the count, so a late `didHide` can tell the keyboard
    /// has opened again since.
    private var shows = 0
    private var hiddenAtShow: Int?
    /// The keyboard closed: a bar update still queued mustn't read the word back from the text field.
    private var isClosed = false
    /// The text field typed into last, to notice a move to another field.
    private var documentID: UUID?
    /// Dictation. None of it exists until the mic is tapped, and it's all gone when the dictation ends.
    private var dictation: DictationSession?
    /// The keyboard's memory through the dictation (build 18): its peak goes on the dictation's last line.
    private var dictationWatch: FootprintWatch?
    private var dictationBar: DictationBarView?
    private var keyCover: KeyCoverView?
    /// Beta 22: the look shown while dictating (`DictationLook`), in a view over the keys and under the bar. Kept
    /// through its fade-out after the dictation ends.
    private var dictationArt: DictationArtwork?
    private var dictationArtView: DictationArtHostView?
    /// When the look last got a level (the session also changes for other reasons).
    private var dictationArtFedAt: CFTimeInterval = 0
    /// The look is fully lit: the mic is on. Until then it waits dim, as the bar's level bars did: what's said before
    /// the mic opens is lost.
    private var dictationArtLit = false
    private static let dictationArtWaiting: CGFloat = 0.35
    /// Ends a dictation if the app goes to the background without the keyboard closing first.
    private var backgroundObserver: NSObjectProtocol?
    /// Sees touches land before the keys do, to count any iOS never passes on (counts only).
    private let witness = TouchWitness()
    /// Build 25 (diagnostics only): fingers on the keys' area that are still down: which third they
    /// landed in, when iOS says they landed, and their contact's radius at the most so far.
    private var contactsDown: [ObjectIdentifier: (third: TouchContacts.Third, landed: TimeInterval, radius: CGFloat)] = [:]
    /// Build 25 (diagnostics only): a second witness on the keyboard's whole window, to count touches
    /// that go to anything other than this typing screen. Like the first, it takes and delays nothing.
    private let windowWitness = TouchWitness()
    private weak var witnessedWindow: UIWindow?
    /// Touches the witness saw land on the keys' area, followed until touchesBegan gets them.
    private var landings = TouchLandings<ObjectIdentifier>()
    private static let dictationLanguageKey = "dictationLanguage"
    /// The languages picked in the settings, as they were when the dictation now running (or the last
    /// one) began.
    private var dictationLanguages = DictationLanguages.both
    /// Whether that dictation's bar needs no ES/EN pill.
    private var dictationHearsBoth = false

    private struct LabelState: Equatable {
        let capitals: Bool
        let shiftSymbol: String
        let returnType: UIReturnKeyType
    }

    private enum BarMode: Equatable {
        case suggestions, test, summary(String), dictation
    }

    private struct StripKey: Equatable {
        let letters: [TypedLetter]
        /// The end of the text before the word (the language guess reads the last few words).
        let before: String?
        let autocorrect: Bool
        /// Words put back after a correction: one more means the bar must be worked out again.
        let rejected: Set<String>
        /// Beta 53: read at each word, so an open keyboard follows the app's choice.
        let level: CorrectionLevel
    }

    /// Beta 53: what the words before the one being typed say, kept while it's typed.
    private struct WordsBefore {
        let text: String?
        /// What the last message leaned to: after a message of one word the text before is the same ("") and this isn't.
        let message: Float
        let lean: Float
        let bonus: [String: Float]
    }
    private var wordsBefore: WordsBefore?

    private struct TrackedTouch {
        var key: LaidOutKey
        /// Where the finger came down, as measured (the tap test records this).
        let down: CGPoint
        /// Where the finger was aimed, after the tap fix; for autocorrect.
        var point: CGPoint
        /// Fingers are handled in the order they came down.
        let order: Int
        /// When the finger's touch reached the keyboard (system uptime): a lift right behind it means iOS
        /// held the touch back until then.
        let landedAt: TimeInterval
        /// The key acted when the finger landed (`KeyTiming`), decided once, then: lifting the finger does
        /// nothing more, except swap in an accent picked from the key's hold menu.
        var actedOnTouch = false
        /// What the key typed when the finger landed, and what the field should show right after it.
        var typed: TypedOnTouch?
        var variants: [String] = []
        var cells: [CGRect] = []
        var selected = 0
        /// Counted once: the finger slid more than a key away from where it landed.
        var slidFar = false
        /// Build 22, counted only: after its key typed on landing, the finger moved onto another key
        /// before it lifted (a thumb hopping to the next key without really leaving the glass).
        var crossed = false
        /// The finger's path was a swipe at some point, also one a second finger ended.
        var swiped = false
        /// The finger's path, if it landed alone on a letter where swiping is on (build 14).
        var swipe: SwipeTrack?
        /// The field the swipe began in: a word is only typed into that one.
        var swipeField: UUID?
        /// The field showed the letter this key typed the moment it was typed, so it can also be told
        /// whether a swiped word arrived (a full field refuses it).
        var shownAtOnce = false
        /// Beta 56: one of the fingers of `thumbWord`: it types nothing by itself. And the line it draws, once it slides.
        var inThumbWord = false
        var line: SwipeTrailView?
        /// Beta 56: letters tapped by fingers that were down together with this one and have lifted: should this one start
        /// swiping, they're the word's too ("the": t tapped, h-e slid by the other thumb).
        var tappedBeside: [ThumbPart] = []
        /// Where the finger is now (build 32: the cursor pad starts from here).
        var latest: CGPoint?
        /// Beta 24: where the finger was when its key's hold timer started (drift is measured from here).
        var holdAnchor: CGPoint?
        /// Beta 51: when that hold time is over, where the finger rests and since when (`HoldTime.still`).
        var holdDue: TimeInterval = 0
        var restPoint: CGPoint
        var restingSince: TimeInterval
        /// Beta 51: the hold time it was given, and the touch's own times of landing and lifting (-1: not known): a lift the
        /// keyboard hears of late, on a busy moment, still says how long the finger was down.
        var holdTime: TimeInterval = 0
        var touchedAt: TimeInterval = -1
        var liftedAt: TimeInterval = -1
        /// Beta 51: where the finger was when its symbols opened, and when the space bar became the cursor pad.
        var menuAt: CGPoint?
        var padAt: CGFloat = 0
        /// Build 32: the space bar was held down and is the cursor pad until this finger lifts. Beta 51: it moved the cursor.
        var cursor: CursorDrag?
        var cursorMoved = false
        /// Build 32, delete: the field's text before the cursor when the key landed, and the key's own edits
        /// since (its first delete and any repeats), so a slide can put back exactly what the press took.
        var pressBefore: String?
        var pressEdits: [TextEdit] = []
        /// Delete slid left far enough to take words away; it stays so until the finger lifts.
        var sliding = false
        /// Words the slide wants gone now (the finger's place), and the text of each word taken, last on top.
        /// Typed text: in memory only while the finger is down, never logged.
        var slideWords = 0
        var wordsTaken: [String] = []
        /// This delete can't slide: another finger came down, or text was selected when it landed.
        var slideBlocked = false
        /// The keyboard's own reckoning of the text before the cursor while sliding (nil until it has one):
        /// a word is taken only once the field's copy shows the last one gone. Typed text, memory only.
        var slideText: String?
        /// Where the slide's steps are measured from (the landing point, until the text ran out).
        var slideOrigin: CGFloat?
        /// Build 32, space: text selected when it landed (its space replaced it): put back if the hold becomes
        /// the cursor pad. Typed text, memory only.
        var selectedAtLanding: String?
    }

    init(build: String, settings: SettingsStore = .keyboardOnly()) {
        self.build = build
        self.settings = settings
        let defaults = settings.defaults
        let size = KeySize(rawValue: defaults.integer(forKey: Self.sizeKey)) ?? .standard
        keySize = size
        backdrop = KeyboardBackdrop.load(defaults.string(forKey: Self.backdropKey))
        // Beta 14: the tint, before any key is made (the key colours read it).
        tint = KeyboardTint.load(defaults.string(forKey: SettingsStore.Key.keyTint))
        lights = KeyboardLights.load(defaults.string(forKey: SettingsStore.Key.keyLights))
        // Beta 17/29: no tint on RGB or Black, which have their light instead (`applyLook` sets these again on a change).
        KeyboardLook.tint = backdrop.hasLights ? .none : tint
        KeyboardLook.lights = backdrop.hasLights ? lights : nil
        KeyboardLook.keysAreBlack = backdrop == .black
        spaceEmblem = SpaceEmblem.load(defaults.string(forKey: SettingsStore.Key.spaceEmblem))
        hapticSettings = HapticSettings.load(from: defaults)
        keySound = KeySoundSetup.load(from: defaults)
        autocorrectOn = defaults.object(forKey: Self.autocorrectKey) as? Bool ?? true
        swipeOn = defaults.object(forKey: Self.swipeKey) as? Bool ?? true
        swipeEngine = SwipeEngine.load(defaults.string(forKey: SettingsStore.Key.swipeEngine))
        swipeEffort = SwipeEffort.load(defaults.string(forKey: SettingsStore.Key.swipeEffort))
        twoThumbsOn = defaults.object(forKey: SettingsStore.Key.twoThumbs) as? Bool ?? true
        nextWordsOn = defaults.object(forKey: Self.nextWordsKey) as? Bool ?? true
        learningOn = defaults.object(forKey: Self.learningKey) as? Bool ?? true
        splitKeys = defaults.string(forKey: Self.splitKey).flatMap(SplitKeys.init(rawValue:)) ?? .off
        keyTiming = KeyTiming.load(from: defaults)
        // The tap habit is read at the first layout: it belongs to a key size and a keyboard width.
        // Real key positions arrive with the first layout, the dictionary once it's read (`loadDictionary`).
        corrector = Autocorrector(dictionary: nil, keys: LetterKeys(metrics: .forSize(size, width: 440, compactHeight: false)))
        super.init(frame: .zero)
        rememberSplitSize(splitKeys)   // beta 38: the app may have changed it
        isMultipleTouchEnabled = true
        // Build 26: something is drawn under the whole touch area, always (see `touchFill`).
        backgroundColor = KeyboardLook.touchFill
        // Beta 14: made before the tint was read, so their colours are worked out again.
        suggestionBar.refreshKeyColours()
        popup.backgroundColor = KeyboardLook.popup
        accentMenu.backgroundColor = KeyboardLook.popup
        witness.onLanded = { [weak self] touch in self?.witnessSawLanding(touch) }
        witness.onEnded = { [weak self] touch, cancelled in self?.witnessSawEnd(touch, cancelled: cancelled) }
        witness.onMoved = { [weak self] touch in self?.witnessSawMove(touch) }
        addGestureRecognizer(witness)
        windowWitness.onLanded = { [weak self] touch in self?.windowSawLanding(touch) }
        suggestionBar.onSettings = { [weak self] in self?.openSettings() }
        suggestionBar.onPick = { [weak self] word, slot in self?.pickSuggestion(word, slot: slot) }
        suggestionBar.onMic = { [weak self] in self?.startDictation() }
        suggestionBar.onPickNext = { [weak self] word, slot in self?.pickNextWord(word, slot: slot) }
        suggestionBar.onHoldGuess = { [weak self] in self?.haptics.play(specialKey: true) }
        suggestionBar.onForget = { [weak self] word in self?.forgetGuess(word) }
        suggestionBar.onHotKeys = { [weak self] in self?.hotKeysTapped() }
        suggestionBar.onNote = { [weak self] in self?.host?.typingOpenApp() }
        suggestionBar.onSplit = { [weak self] in self?.splitTapped() }
        addSubview(suggestionBar)
        testBar.axis = .horizontal
        testBar.spacing = 8
        testBar.alignment = .center
        testBar.isHidden = true
        addSubview(testBar)
        popup.isHidden = true
        accentMenu.isHidden = true
        // Build 22: the keys' margin depends on the width class (`screenWidthForKeys`), so a change lays
        // the keys out again even when the view's size stays the same.
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (view: TypingKeyboardView, _: UITraitCollection) in
            view.setNeedsLayout()
        }
        // Increase Contrast turned on or off: the keys' corner symbols take their alpha again (`KeyboardLook.hintAlpha`).
        NotificationCenter.default.addObserver(self, selector: #selector(darkerColorsChanged),
                                               name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        addSubview(trail)   // over the keys, under the key pop-up
        // Build 32: put in under the delete key when a slide starts.
        slideBand.look = settings.defaults.string(forKey: Self.slideLookKey).flatMap(DeleteSlideLook.init(rawValue:)) ?? .tint
        // Build 19: the line's shape and see-through, as picked in the settings.
        trail.shape = settings.defaults.string(forKey: Self.trailShapeKey).flatMap(SwipeTrailShape.init(rawValue:)) ?? .tapered
        trail.opacity = settings.defaults.string(forKey: Self.trailOpacityKey).flatMap(SwipeTrailOpacity.init(rawValue:)) ?? .medium
        // Beta 13: the line's look (rainbow when none is picked), picked in the app.
        trail.look = SwipeTrailLook.load(settings.defaults.string(forKey: SettingsStore.Key.trailLook))
        addSubview(popup)
        addSubview(accentMenu)
        applyLook()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The keyboard's height for the current key size; the width doesn't change it.
    var preferredHeight: CGFloat {
        KeyboardMetrics.forSize(keySize, width: 1, compactHeight: compactHeight).totalHeight
    }

    /// iPhone held sideways: smaller keys, so the keyboard doesn't cover the app.
    func setCompactHeight(_ compact: Bool) {
        guard compact != compactHeight else { return }
        compactHeight = compact
        layout = nil
        setNeedsLayout()
        host?.typingPreferredHeightChanged()
    }

    /// The typing screen is showing again: the keyboard opened, or it's back from the Mic Test.
    func willShow() {
        shows += 1
        keySound = KeySoundSetup.load(from: settings.defaults)   // iOS may have made this keyboard before the last one's settings changed
        sounds.use(keySound)
        let emblem = SpaceEmblem.load(settings.defaults.string(forKey: SettingsStore.Key.spaceEmblem))   // the same
        if emblem != spaceEmblem {
            spaceEmblem = emblem
            shownLabels = nil
            refreshKeyLabels()
        }
        lightsTouched()   // beta 17: the light moves as the keyboard opens, then settles
        isClosed = false
        setNeedsLayout()   // build 22: the screen may be another one since the last layout (the Duo opened or closed)
        fieldHidesTyping = false
        refreshMic()
        // Beta 50: read each time: iOS may have made this keyboard before the last one closed.
        swipeLean = SwipeLeanMemory(saved: UserDefaults.standard.float(forKey: Self.leanKey))
        hostTextChanged()
        refreshDictionary()
        loadSwipeWords()
        loadDictionary()
        loadNextWords()
        loadLearned()
    }

    /// Build 34: the next-word starter file, the first time guesses are on while the keyboard shows (beta 20:
    /// or swiping, which weighs the words before a swipe with it; beta 53: or autocorrect, which does the same).
    private func loadNextWords() {
        guard nextWordsOn || swipeOn || autocorrectOn, nextTable == nil else { return }
        NextWords.load { [weak self] table, note in
            guard let self else { return }
            self.nextTable = table
            self.corrector.nextWords = table
            self.stripKey = nil
            if let note { self.host?.typingNote(note + "; " + Self.memoryNote()) }
            self.scheduleSuggestionUpdate()
        }
    }

    /// Build 34: what was learned, read once per keyboard process (only the keyboard changes it). Needs
    /// Full Access, like the personal dictionary: without it nothing is learned or kept.
    private func loadLearned() {
        guard !learnedLoaded, !learnedLoading, host?.typingDictionaryAvailable == true else { return }
        learnedLoading = true
        let epoch = learnedEpoch
        LearnedWordsFile.load { [weak self] outcome in
            guard let self else { return }
            self.learnedLoading = false
            var read: LearnedWords
            let note: String
            switch outcome {
            case .notNow:
                // Never replaced by a near-empty file: nothing is learned until it can be read.
                self.host?.typingNote("Learned words: the file couldn't be read now; nothing is learned until it can be")
                return
            case .damaged:
                read = LearnedWords()
                note = "the file was damaged (moved aside as learned-words-damaged.plist); learning starts again"
            case .read(let words):
                read = words
                note = words.summary
            }
            // "Forget everything" while it was being read: what was read goes too.
            if epoch != self.learnedEpoch { read = LearnedWords() }
            // Guesses forgotten before it was read stay forgotten.
            for word in self.learned.forgotten where !read.forgotten.contains(word) {
                read.forget(word)
                self.learnedChanges += 1
            }
            self.learned = read
            self.learnedLoaded = true
            self.keptWords = read.keptWords
            self.stripKey = nil
            self.refreshSwipeHabits()
            self.host?.typingNote("Learned words: " + note)
            self.scheduleSuggestionUpdate()
        }
    }

    /// Learning happens only where autocorrect may (not in web, email, user-name, password or code fields)
    /// and once what was learned before has been read.
    private var learningAllowed: Bool {
        learningOn && learnedLoaded && assistanceOn && host?.typingAllowsAutocorrect == true
    }

    private func learn(_ word: LearningSession.Learned?) {
        guard let word, learningOn, learnedLoaded else { return }
        learned.learn(word.word, after: word.previous, midSentence: word.midSentence, day: LearnedWords.day())
        learnedChanges += 1
        stats.nextWords.learned += 1
        if learnedChanges >= 40 { saveLearned() }   // a keyboard can be ended without closing
    }

    /// A word just ended (space, punctuation, return, a word from the bar, or the space put in before the
    /// next word after a swipe): the word before it is learned now if the field still shows it. `textNow`
    /// is the text before the cursor as the keyboard left it (what it read before its edit, plus the edit):
    /// iOS's own copy can lag a moment behind an edit just made.
    private func noteWordEnded(_ textNow: String?) {
        guard learningAllowed else { return }
        learn(learning.wordEnded(textBefore: textNow ?? host?.typingContextBefore))
    }

    /// A correction of `word` was undone, or `word` was tapped in quotes: twice, and it's never
    /// corrected again.
    private func noteKept(_ word: String) {
        guard learningAllowed, !word.isEmpty else { return }
        learned.keep(word)
        learnedChanges += 1
        if learned.keptWords != keptWords {
            keptWords = learned.keptWords
            stripKey = nil
        }
    }

    private func saveLearned() {
        guard learnedLoaded, learnedChanges > 0 else { return }
        learned.prune(day: LearnedWords.day())
        LearnedWordsFile.save(learned)
        learnedChanges = 0
    }

    /// The swipe word list, the first time swiping is on while the keyboard shows.
    private func loadSwipeWords() {
        guard swipeOn, swipeWords == nil else { return }
        SwipeWords.load { [weak self] words, note in
            guard let self else { return }
            self.swipeWords = words
            if let note { self.host?.typingNote(note + "; " + Self.memoryNote()) }
            self.refreshSwipeHabits()
            self.loadSwipeNeural()
        }
    }

    /// Beta 21: FUTO Swipe's parts, once the word list is read, when FUTO Swipe reads swipes. Until they're
    /// read (or if they can't be), the classic reader reads them.
    private func loadSwipeNeural() {
        guard swipeOn, swipeEngine == .futo, swipeNeural == nil, let dictionary = corrector.dictionary else { return }
        SwipeNeural.load(for: dictionary) { [weak self] parts, note in
            guard let self else { return }
            self.swipeNeural = parts
            if let note { self.host?.typingNote(note + "; " + Self.memoryNote()) }
        }
    }

    /// Beta 21: FUTO Swipe's word search over the word list and the user's own words.
    private func neuralDecoder(_ parts: SwipeNeural.Parts) -> NeuralSwipeDecoder {
        var sources: [(lexicon: SwipeLexicon, trie: SwipeTrie)] = [(parts.words, parts.trie)]
        if let swipeOwn {
            if ownTrie?.words !== swipeOwn { ownTrie = (swipeOwn, SwipeTrie(lexicon: swipeOwn)) }
            if let ownTrie { sources.append((ownTrie.words, ownTrie.trie)) }
        }
        return NeuralSwipeDecoder(sources: sources)
    }

    /// Beta 53: the keyboard's own dictionary, for the bar and autocorrect (Apple's until beta 52), swiping on or off: one mapped
    /// copy per keyboard process. Until it's read, a moment after the keyboard opens, no word is changed. The neural reader
    /// searches its tree, so it's read after it.
    private func loadDictionary() {
        guard corrector.dictionary == nil else { return }
        KeyboardWords.load { [weak self] dictionary, note in
            guard let self else { return }
            if let note { self.host?.typingNote(note + "; " + Self.memoryNote()) }
            guard let dictionary, self.corrector.dictionary == nil else { return }
            self.corrector.dictionary = dictionary
            self.stripKey = nil
            self.scheduleSuggestionUpdate()
            self.loadSwipeNeural()
            if self.swipeWords == nil { self.refreshSwipeHabits() }   // with swiping off nothing else asks once the list is read
        }
    }

    /// The user's own words as a list a swipe can type: only made while swiping is on. Beta 50: and the words the user
    /// writes that no list has.
    private func refreshSwipeOwn() {
        let none = ownWords.words.isEmpty && swipeHabits.words.isEmpty
        swipeOwn = swipeOn && !none ? SwipeLexicon.own(ownWords.words.map(\.text), habits: swipeHabits.words) : nil
    }

    /// Beta 50: what the user writes often, for the user's swipes (beta 53: and for autocorrect), once the word list and what
    /// was learned are both read. Off the main thread (each of the user's words is looked up in the list); what the user types
    /// from here on counts the next time it opens.
    private func refreshSwipeHabits() {
        habitRuns += 1   // a run still at work is for what the user had learned before (a word forgotten since, say)
        guard swipeOn || autocorrectOn, learningOn, learnedLoaded, !learned.isEmpty,
              let swipeWords = swipeWords ?? corrector.dictionary?.words else { return useSwipeHabits(.none) }
        let learned = learned, run = habitRuns
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let habits = SwipeHabits(learned, day: LearnedWords.day(), lexicon: swipeWords)
            DispatchQueue.main.async {
                guard let self, run == self.habitRuns else { return }
                self.useSwipeHabits(habits)
                self.host?.typingNote("Swiping knows \(habits.gains.count) words written often and \(habits.words.count) no list has")
            }
        }
    }

    private func useSwipeHabits(_ habits: SwipeHabits) {
        let hadWords = !swipeHabits.words.isEmpty
        swipeHabits = habits
        if hadWords || !habits.words.isEmpty { refreshSwipeOwn() }
    }

    /// Beta 50: the field shows something else: a message being written, sent, deleted, or another field's. Beta 53: for
    /// autocorrect too, which weighs the language the same way.
    private func followLean(_ context: String?) {
        guard swipeOn || autocorrectOn, assistanceOn, !fieldHidesTyping else { return }
        let isEmpty = (context ?? "").isEmpty && (host?.typingContextAfter ?? "").isEmpty
        swipeLean.saw(context, isEmpty: isEmpty, field: host?.typingDocumentID, table: nextTable) { listedLanguages(of: $0) }
    }

    private func listedLanguages(of word: String) -> SwipeLanguages? {
        (swipeWords ?? corrector.dictionary?.words)?.languages(of: word)
    }

    /// The dictionary may have been changed in the app since the keyboard was last shown.
    private func refreshDictionary() {
        host?.typingLoadDictionary { [weak self] loaded in
            guard let self else { return }
            self.useDictionary(loaded)
            self.host?.typingNote("Dictionary for suggestions: \(loaded.dictionary.entries.count) entries, "
                                  + "\(loaded.dictionary.dictationCount) for dictation")
        }
    }

    private func useDictionary(_ loaded: LoadedDictionary) {
        dictionary = loaded.dictionary
        ownWords = loaded.own
        corrector.lexicon = iosLexicon.adding(loaded.own)
        refreshSwipeOwn()
        stripKey = nil
        scheduleSuggestionUpdate()
    }

    /// The text field changed (another field, the cursor moved, or our own typing): capitals, the
    /// return key, the globe key and the suggestions follow it.
    func hostTextChanged() {
        if !assistanceOn { composing.clear() }
        let context = host?.typingContextBefore
        if host?.typingDocumentID != documentID {
            // Another text field: nothing typed in the last one carries over, and a dictation ends unwritten.
            documentID = host?.typingDocumentID
            // Build 34: the last field's waiting word is learned unless delete was used after it.
            learn(learning.fieldChanged())
            cancelDictation("another field")
            refreshMic()
            composing.endWord()
            composing.swipeOver()
            lastSpaceAt = nil
            fieldHidesTyping = false
        }
        followLean(context)
        composing.fieldChanged(textBefore: context)
        updateAutomaticCapitals()
        refreshKeyLabels()
        setNeedsLayout()
        scheduleSuggestionUpdate()
        requestLexiconOnce()
    }

    /// The keyboard is on screen (iOS also makes keyboards it never shows: those take none of its audio).
    func didShow() {
        sounds.show(self)
        dictationMayType()
        stopEdgeDelays()
    }

    /// The typing screen is going away (the keyboard closes, or the Mic Test opens): drop held keys,
    /// save a test in progress if it has 10 taps or more, and forget the word being typed.
    func willHide() {
        handOverDictation()
        dropDictationArt()   // beta 22: nothing left fading on a closed keyboard
        dropAllTouches()
        trail.clear()   // the line is a word's path: none of it is kept
        otherTrail?.clear()
        if test != nil { finishTest(completed: false) }
        closeSettings()
        closeEmojiPanel()   // like Apple's keyboard, it opens on the letters
        shift = ShiftState()   // capitals start fresh next time
        composing.clear()
        strip = .empty
        stripKey = nil
        wordsBefore = nil
        suggestionBar.show(.empty)
        landings.close()
        stats.landingCounts = landings.counts
        landings.reset()
        contactsDown.removeAll()
        if let line = stats.line { host?.typingNote(line) }
        if let line = stats.touchLine {
            host?.typingNote(line)
            host?.typingNote(settingsLine)
        }
        if let line = stats.emojiLine { host?.typingNote(line) }
        if let line = stats.layoutLine { host?.typingNote(line) }
        if let line = stats.swipes.line { host?.typingNote("Swipe typing (counts only): " + line) }
        if let line = stats.gestures.line { host?.typingNote(line) }
        if let line = stats.contactLine { host?.typingNote(line) }
        for line in sounds.hide(self) { host?.typingNote(line) }
        // Build 34: the last word typed is learned if the field still ends with it (or it was sent), and
        // what was learned is saved (on this iPhone only, beside the personal dictionary).
        let written = host?.typingContextBefore
        let waiting = learning.closing(textBefore: written)
        if learningAllowed { learn(waiting) }
        saveLearned()
        followLean(written)
        swipeLean.end(table: nextTable) { listedLanguages(of: $0) }
        if let lean = swipeLean.toKeep { UserDefaults.standard.set(lean, forKey: Self.leanKey) }
        swipeLean = SwipeLeanMemory(saved: swipeLean.now)   // the words it was worked out from go
        if let line = stats.nextWords.line(store: learnedLoaded ? learned.summary : nil) { host?.typingNote(line) }
        stats = TypingStats()
        lastSpaceAt = nil
        if page != .letters { setPage(.letters) }   // like Apple's keyboard, it opens on the letters
        isClosed = true
        settleLights()
        hiddenAtShow = shows
    }

    /// Its keyboard was let go without being closed (build 17): the mic and the timers stop and held keys
    /// are dropped, but nothing reads the text field (iOS may have ended that keyboard's session), so not
    /// willHide (which can read it to reset the page, the emoji panel or a test).
    func dropUnclosed() {
        cancelDictation("the keyboard was let go")
        dropAllTouches()
        trail.clear()
        otherTrail?.clear()
        isClosed = true
        settleLights()
    }

    /// iOS warned the keyboard is using too much memory, and may close it next. The emoji panel goes: its
    /// cells are what the keyboard can give back (iOS keeps its own emoji pictures; see
    /// EmojiPanelView.largestEmoji). Losing the panel beats losing the keyboard.
    func memoryWarning() {
        // Written at once (MB only): if iOS closes the keyboard next, willHide never writes its lines.
        let used = ProcessMetrics.footprintBytes().map { String(format: "%.1f MB used", ProcessMetrics.megabytes($0)) }
        let left = ProcessMetrics.availableBytes().map { String(format: "%.1f MB left", ProcessMetrics.megabytes($0)) }
        host?.typingNote("Memory warning from iOS: " + ([used, left].compactMap { $0 }.joined(separator: ", "))
                         + (emojiPanel != nil ? "; emoji panel open, closing it" : "; emoji panel not open"))
        sounds.rest()
        // Beta 13: the swipe line's look lets go of its small pictures; made again at the next swipe.
        if !trail.isDrawing { trail.dropArt() }
        if otherTrail?.isDrawing == false {
            otherTrail?.removeFromSuperview()
            otherTrail = nil
        }
        guard emojiPanel != nil else { return }
        stats.emojiClosedForMemory += 1
        closeEmojiPanel()
    }

    /// The keyboard finished closing. A touch during the closing animation can still type and start a
    /// word, so everything typed is forgotten again here. False if it was opened again before the closing
    /// finished: then it's on screen and nothing was forgotten.
    @discardableResult
    func didHide() -> Bool {
        // Opened again before the closing finished: nothing to forget, and the bar must keep working.
        guard hiddenAtShow == shows else { return false }
        dropAllTouches()
        closeEmojiPanel()
        // Touches while closing: this session's lines are already written, so nothing carries over.
        landings.reset()
        contactsDown.removeAll()
        stats = TypingStats()
        composing.clear()
        strip = .empty
        stripKey = nil
        wordsBefore = nil
        suggestionBar.show(.empty)
        isClosed = true
        settleLights()
        return true
    }

    deinit {
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        deleteTimer?.invalidate()
        longPress?.timer.invalidate()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        hostAppearanceChanged()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Build 25: the window's witness follows this view from window to window, and leaves with it.
        if witnessedWindow !== window {
            witnessedWindow?.removeGestureRecognizer(windowWitness)
            window?.addGestureRecognizer(windowWitness)
            witnessedWindow = window
        }
        hostAppearanceChanged()
        if window != nil {
            stopEdgeDelays()
            setNeedsLayout()   // build 22: the screen's width is known from here on
        }
    }


    /// Build 22: the settings a showing's counts were made with, so two showings can be told apart
    /// (settings only, nothing typed). Written with the counts: when the keyboard closes or goes to Mic Test.
    private var settingsLine: String {
        let feel = haptics.settings
        let vibration = feel.enabled
            ? String(format: "on (%@, %.0f%%, special keys %@)", feel.feel.title, feel.strength * 100, feel.specialKeys.title.lowercased())
            : "off"
        let sound = keySound.sound == .off ? "off"
            : "\(keySound.sound.rawValue) (\(keySound.level.rawValue), way \(keySound.way.rawValue))"
        return "Settings (with the counts above): vibration \(vibration), key sound \(sound), keys type \(keyTiming.title.lowercased()), "
            + "swipe typing \(swipeOn ? "on" : "off")\(swipeOn && twoThumbsOn && swipeEngine == .futo ? " with both thumbs" : ""), autocorrect "
            + "\(autocorrectOn ? CorrectionLevel.load(settings.defaults.string(forKey: CorrectionLevel.key)).title.lowercased() : "off"), "
            + "tap fix \(calibration == nil ? "off" : "on"), key size \(keySize.rawValue), "
            + "split keys \(splitKeys.title.lowercased()), hold \(HoldTime.load(from: settings.defaults)) ms, "
            + "background \(backdrop.title.lowercased())"
    }

    /// The width of the screen the keyboard is on, where Apple's own keyboard spans that screen and was
    /// measured: an iPhone held upright (compact width). There iOS may give this keyboard less than the
    /// whole width (452 of 466 pt on the iPhone Duo's outer screen), and the keys make up for it
    /// (`KeyboardMetrics.forSize`). Nil sideways, on the Duo's inner screen and before the keyboard is on
    /// a screen: the keys keep Apple's margin, as before build 22.
    private var screenWidthForKeys: CGFloat? {
        guard !compactHeight, traitCollection.horizontalSizeClass == .compact else { return nil }
        return window?.windowScene?.screen.bounds.width
    }

    /// iOS can hold a touch back while it checks for its own swipes, so a key would type late, or never
    /// if iOS then keeps the touch. The gesture recognizers of every view above the keys, the window
    /// included, are told not to hold touches back (build 9 told only the window's). The log says how
    /// many were doing it (counts and iOS's class names only).
    func stopEdgeDelays() {
        guard window != nil else {
            if !Self.edgeDelaysNoted { host?.typingNote("Gestures above the keys: not checked, the keyboard has no window yet") }
            return
        }
        let recognizers = recognizersAbove()
        let holding = recognizers.filter(\.delaysTouchesBegan)
        holding.forEach { $0.delaysTouchesBegan = false }
        guard !Self.edgeDelaysNoted || !holding.isEmpty else { return }
        Self.edgeDelaysNoted = true
        // The recognizers' class names (iOS's own types), never anything typed.
        let kinds = Set(holding.map { String(describing: type(of: $0)) }).sorted().joined(separator: ", ")
        host?.typingNote("Gestures above the keys: \(recognizers.count), \(holding.count) holding touches back (now off)"
                         + (kinds.isEmpty ? "" : ": \(kinds)"))
    }

    /// The gesture recognizers of every view above this one, up to the window. They get the keys'
    /// touches too, and can hold them back or keep them.
    private func recognizersAbove() -> [UIGestureRecognizer] {
        var found: [UIGestureRecognizer] = []
        var view = superview
        while let current = view {
            // Build 25: the window's witness is ours (it delays and takes nothing), so it isn't counted.
            found += (current.gestureRecognizers ?? []).filter { !($0 is TouchWitness) }
            view = current.superview
        }
        return found
    }

    private var assistanceOn: Bool { host?.typingAllowsSuggestions ?? false }
    private var autocorrectAllowed: Bool { autocorrectOn && (host?.typingAllowsAutocorrect ?? false) }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        settingsView?.frame = panelFrame
        emojiPanel?.frame = panelFrame
        trail.frame = bounds
        lightsView?.frame = bounds
        guard bounds.width > 0 else { return }
        let metrics = currentMetrics()
        // The bar owns everything above the top row's touch area, and nothing below it.
        suggestionBar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: metrics.touchTop)
        // Build 29: split, the settings circle and the mic go out to the sides with the keys.
        suggestionBar.side = metrics.isSplit ? metrics.sideInset : KeyboardMetrics.standardSideInset
        // Beta 38: the button that splits or joins them, only where they can split.
        suggestionBar.showsSplit = KeyboardMetrics.canSplit(width: bounds.width, compactHeight: compactHeight)
        suggestionBar.keysAreSplit = metrics.isSplit
        dictationBar?.side = suggestionBar.side
        testBar.frame = CGRect(x: 8, y: 0, width: bounds.width - 16, height: metrics.touchTop)
        dictationBar?.frame = suggestionBar.frame
        keyCover?.frame = CGRect(x: 0, y: metrics.touchTop, width: bounds.width, height: bounds.height - metrics.touchTop)
        let globe = globeAmongKeys && (host?.typingShowsGlobe ?? false)
        if layout?.metrics != metrics || layout?.page != page || layout?.showsGlobe != globe {
            let newLayout = KeyboardLayout(page: page, metrics: metrics, showsGlobe: globe)
            if notedMetrics != metrics {
                noteLayout(metrics, before: notedMetrics)
                notedMetrics = metrics
            }
            // A test measures one layout: if the keys move (the phone turned), the test ends here.
            if test != nil, testLayout?.keys != newLayout.keys { finishTest(completed: false) }
            rebuildKeys(newLayout)
            // New keys go on top: the cover stays over them while dictating.
            if let keyCover { bringSubviewToFront(keyCover) }
            if let emojiPanel { bringSubviewToFront(emojiPanel) }
        }
        layoutDictationArt()
    }

    /// The keys' measurements for this view's width now.
    private func currentMetrics() -> KeyboardMetrics {
        KeyboardMetrics.forSize(keySize, width: bounds.width, compactHeight: compactHeight,
                                screenWidth: screenWidthForKeys, split: splitKeys)
    }

    /// The tap habit for these keys: their size, the keyboard's width, split or whole (build 29).
    private func loadCalibration(for metrics: KeyboardMetrics) {
        calibrationFor = Self.calibrationName(keySize, metrics)
        calibration = metrics.width > 0
            ? TapCalibration.load(for: keySize, width: metrics.width, splitKeyWidth: metrics.splitKeyWidth, from: defaults)
            : nil
    }

    private static func calibrationName(_ size: KeySize, _ metrics: KeyboardMetrics) -> String {
        "\(size.rawValue)/\(Int(metrics.width.rounded()))/\(metrics.splitKeyWidth.map(String.init) ?? "whole")"
    }

    /// One line for the log each time the keys are laid out anew (numbers only). On the iPhone Duo it
    /// says which screen the keyboard is on and whether opening or closing it resized this same keyboard:
    /// 466 pt is the outer screen upright, 669 and 951 the inner one upright and sideways.
    private func noteLayout(_ metrics: KeyboardMetrics, before: KeyboardMetrics?) {
        // A resize drawn in many steps would write a line per step: past a few, only their number is kept.
        stats.layouts += 1
        guard stats.layouts <= TypingStats.layoutLinesKept else { return }
        func name(_ sizeClass: UIUserInterfaceSizeClass) -> String {
            switch sizeClass {
            case .compact: return "compact"
            case .regular: return "regular"
            default: return "unspecified"
            }
        }
        // Build 22: how wide the letter keys came out, our own margin, and the screen iOS says the keyboard
        // is on (its width, and where this view's left edge is on it, as far as iOS tells a keyboard).
        var widths = String(format: ", letter keys %.1f pt wide, %.1f pt at the sides", metrics.unit, metrics.sideInset)
        if let screen = window?.windowScene?.screen {
            let left = convert(CGPoint.zero, to: screen.coordinateSpace).x
            widths += String(format: ", on a %.0f-pt-wide screen (iOS puts the keyboard's left edge at %.1f, in a window %.0f pt wide)",
                             screen.bounds.width, left, window?.bounds.width ?? 0)
        }
        if let before, before.sideInset != metrics.sideInset {
            widths += String(format: "; before: %.1f pt at the sides", before.sideInset)
        }
        // Build 29: split keys, and how much room is between the halves.
        if metrics.isSplit {
            widths += String(format: "; split (%@), %.0f pt between the halves", splitKeys.title.lowercased(), metrics.splitGap)
        } else if splitKeys != .off {
            widths += String(format: "; split (%@) picked, but too narrow to split", splitKeys.title.lowercased())
        }
        host?.typingNote(String(format: "Keys laid out: %.0f × %.0f pt%@, key size %d (%.0f-pt keys%@), width class %@, height class %@",
                                metrics.width, metrics.totalHeight,
                                before.map { String(format: " (was %.0f × %.0f)", $0.width, $0.totalHeight) } ?? "",
                                keySize.rawValue, metrics.keyHeight, compactHeight ? ", short for a low screen" : "",
                                name(traitCollection.horizontalSizeClass), name(traitCollection.verticalSizeClass)) + widths)
    }

    private func rebuildKeys(_ newLayout: KeyboardLayout) {
        dropAllTouches()
        keyViews.values.forEach { $0.removeFromSuperview() }
        keyViews = [:]
        globeButton?.removeFromSuperview()
        globeButton = nil
        layout = newLayout
        swipeFrame = SwipeFrame(layout: newLayout)
        if Self.calibrationName(keySize, newLayout.metrics) != calibrationFor { loadCalibration(for: newLayout.metrics) }
        let letterKeys = LetterKeys(metrics: newLayout.metrics)
        if corrector.keys != letterKeys {
            // A half-typed word's taps follow its letters onto the new keys.
            composing.keysMoved(from: corrector.keys, to: letterKeys)
            corrector.keys = letterKeys
            // The bar was worked out for the old keys: again now, or a tap on one of its words would be
            // dropped as stale (build 13; the same after turning the phone).
            stripKey = nil
            scheduleSuggestionUpdate()
        }
        let covered = keysCovered
        for key in newLayout.keys {
            let view = KeyCapView(key: key)
            // Beta 24: the symbol holding the key gives, faint in its corner (letters only).
            if newLayout.page == .letters { view.setHint(HoldSymbols.hint(for: key.id)) }
            view.isHidden = covered
            updateKeyFade(view)   // keys made mid-dictation (turned, Duo opened) fade too
            insertSubview(view, belowSubview: trail)
            keyViews[key.id] = view
            if key.kind == .globe {
                // iOS's keyboard list needs a real control. It covers the globe key's whole touch
                // area (halfway through the gaps around it, down to the bottom), so there's no dead zone.
                let button = UIButton(type: .custom)
                button.frame = newLayout.touchArea(for: key)
                button.accessibilityLabel = "Next keyboard"
                button.isHidden = covered
                host?.typingConfigureGlobe(button)
                insertSubview(button, belowSubview: trail)
                globeButton = button
            }
        }
        // Beta 17: the light lies over the keys just made (and under the swipe line).
        if let lightsView { insertSubview(lightsView, belowSubview: trail) }
        shownLabels = nil
        refreshKeyLabels()
    }

    private func refreshKeyLabels() {
        guard let layout else { return }
        let capitals = page == .letters && shift.isUppercase
        let shiftSymbol = shift.mode == .locked ? "capslock.fill" : (shift.isUppercase ? "shift.fill" : "shift")
        let state = LabelState(capitals: capitals, shiftSymbol: shiftSymbol,
                               returnType: host?.typingReturnKeyType ?? .default)
        guard state != shownLabels else { return }
        shownLabels = state
        for key in layout.keys {
            guard let view = keyViews[key.id] else { continue }
            switch key.kind {
            case .character(let character):
                view.setCharacter(capitals ? character.uppercased() : character, capitals: capitals)
            case .space:
                view.setEmblem(spaceEmblem)   // a plain bar, without "EN · ES" (build 10); beta 49: the emblem
            case .returnKey:
                if state.returnType == .default {
                    // Beta 15: with a tint, the plain return key is solid in its accent too; without one, Apple's
                    // grey key as before.
                    view.isAccent = KeyboardLook.tint != .none || KeyboardLook.lights != nil   // beta 17: solid under a light
                    view.setSymbol("return.left")
                    view.accessibilityLabel = "return"
                } else {
                    view.isAccent = true
                    let title = Self.returnTitle(state.returnType)
                    // A word that would shrink below 85% shows as its symbol instead (beta 47). VoiceOver says the word.
                    let width = (title as NSString).size(withAttributes: [.font: KeyboardLook.returnFont]).width, air: CGFloat = 5
                    if width * 0.85 > key.frame.width - 2 * air {
                        view.setSymbol(Self.returnSymbol(state.returnType))
                    } else {
                        view.setTitle(title, font: KeyboardLook.returnFont, air: air)
                    }
                    view.accessibilityLabel = title
                }
                view.setHint(symbol: KeyboardLook.emojiSymbol)   // beta 55: held, it opens the emoji
                view.accessibilityHint = "Hold for emoji"
            case .shift:
                view.setSymbol(shiftSymbol)
                view.setSpokenState(shift.mode == .locked ? "caps lock" : (shift.isUppercase ? "on" : nil))
            case .delete:
                view.setSymbol("delete.left")
            case .page(let target):
                view.setTitle(target == .letters ? "ABC" : (target == .numbers ? "123" : "#+="), font: KeyboardLook.pageFont)
            case .globe:
                view.setSymbol("globe")
            case .hide:
                view.setSymbol(KeyboardLook.hideSymbol)
            }
        }
        refreshLights()   // beta 17: Breathe (and Spectrum, beta 19) draw the letters, which may have changed
    }

    /// The return key's symbol where its word doesn't fit.
    static func returnSymbol(_ type: UIReturnKeyType) -> String {
        switch type {
        case .google, .yahoo, .search: return "magnifyingglass"
        case .go, .next, .continue: return "arrow.right"
        case .send: return "arrow.up"
        case .done: return "checkmark"
        case .join: return "person.badge.plus"
        case .route: return "arrow.triangle.turn.up.right.diamond"
        case .emergencyCall: return "phone.fill"
        default: return "return.left"
        }
    }

    static func returnTitle(_ type: UIReturnKeyType) -> String {
        switch type {
        case .go: return "Go"
        case .google, .yahoo, .search: return "Search"
        case .join: return "Join"
        case .next: return "Next"
        case .route: return "Route"
        case .send: return "Send"
        case .done: return "Done"
        case .emergencyCall: return "Emergency"
        case .continue: return "Continue"
        case .default: return "return"
        @unknown default: return "return"
        }
    }

    // MARK: Landings iOS moves (beta 39)

    /// Where the screen iOS says the keyboard is on ends, when the keyboard goes on past it. Nil otherwise, which is
    /// always but for an iOS bug on the Duo: a keyboard opened on the inner screen can keep the outer one's size until
    /// the phone is folded, and iOS then reports every finger landing past that edge at the edge (`MovedLandings`).
    private var landingEdge: CGFloat? {
        guard let screen = window?.windowScene?.screen else { return nil }
        let edge = convert(CGPoint(x: screen.bounds.maxX, y: 0), from: screen.coordinateSpace).x
        return edge > 0 && edge < bounds.maxX - 1 ? edge : nil
    }

    /// Where the settings and the emoji go: over the whole keyboard, or only as far as iOS reports fingers where they
    /// land. Their lists take a finger's jump to its true place for a scroll.
    private var panelFrame: CGRect {
        CGRect(x: 0, y: 0, width: min(bounds.width, landingEdge ?? bounds.width), height: bounds.height)
    }

    /// In the simulator iOS asks which view is under a new finger twice: about the place it landed, then about the place it
    /// moved that to. Both times it's the view where the finger landed, the bar's buttons too.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let event, event.type == .touches, let edge = landingEdge,
              let landed = movedLandings.asked(about: point, at: event.timestamp, edge: edge) else {
            return super.hitTest(point, with: event)
        }
        return super.hitTest(landed, with: event)
    }

    /// Where `touch` landed; nil for one by the edge when nothing says whether iOS moved it there, or from where.
    private func landing(of touch: UITouch) -> CGPoint? {
        let reported = touch.location(in: self)
        guard let edge = landingEdge else { return reported }
        switch movedLandings.landed(at: reported, time: touch.timestamp, edge: edge) {
        case .asReported:
            return reported
        case .cameDown(let point):
            stats.landingsPutBack += 1
            return point
        case .unknown:
            stats.landingsWaited += 1
            return nil
        }
    }

    /// A finger that waited is somewhere else now: that's taken for the place it landed. `wherever`: also where iOS
    /// reported it, when there's nothing more to wait for.
    private func place(_ touch: UITouch, wherever: Bool = false) {
        let id = ObjectIdentifier(touch), point = touch.location(in: self)
        guard let landing = unplaced[id], wherever || point != landing.reported else { return }
        unplaced[id] = nil
        fingerDown(id, at: point, landedAt: landing.landedAt, touchedAt: landing.touchedAt)
    }

    /// `touches` land: the fingers still waiting came before them, so their keys go first, in order.
    private func placeWaiting(before touches: Set<UITouch>, _ event: UIEvent?) {
        guard !unplaced.isEmpty else { return }
        // iOS uses its UITouch objects again: an entry for one of these is an older finger's, whose end never came.
        touches.forEach { unplaced[ObjectIdentifier($0)] = nil }
        let down = event?.allTouches ?? []
        for (id, _) in unplaced.sorted(by: { $0.value.touchedAt < $1.value.touchedAt }) {
            if let touch = down.first(where: { ObjectIdentifier($0) == id }) { place(touch, wherever: true) }
        }
        unplaced = [:]   // any left are fingers iOS no longer has
    }

    // MARK: Touches

    /// Where a finger was aimed: the measured point moved back by the tap habit. The tap test
    /// measures raw points, so it gets them unchanged. A habit belongs to the keyboard width it was
    /// measured at (build 13), so one measured sideways is used sideways and nowhere else.
    private func aimed(_ point: CGPoint) -> CGPoint {
        guard test == nil, let calibration, let layout else { return point }
        return calibration.corrected(point, in: layout.metrics)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach { landings.reachedKeys(ObjectIdentifier($0)) }
        // The settings and emoji panels stop their own touches; this is a second guard.
        guard !keysCovered else { return }
        let started = CACurrentMediaTime()
        // Build 32: a cursor pad whose finger iOS no longer has down (its lift never reached the keys) ends
        // here, or it would keep every other finger from typing.
        if let all = event?.allTouches, tracked.values.contains(where: { $0.cursor != nil }) {
            let down = Set(all.filter { $0.phase != .ended && $0.phase != .cancelled }.map(ObjectIdentifier.init))
            for (id, held) in tracked where held.cursor != nil && !down.contains(id) {
                stats.gestures.cursorLostEnds += 1
                endPadWithoutLift(id)
                drop(id)
            }
        }
        // iOS may switch a touch delay back on while the keyboard is open: off again, and counted.
        let holding = recognizersAbove().filter(\.delaysTouchesBegan)
        if !holding.isEmpty {
            holding.forEach { $0.delaysTouchesBegan = false }
            stats.delaysCameBack += holding.count
        }
        placeWaiting(before: touches, event)
        let now = ProcessInfo.processInfo.systemUptime
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            stats.addTouch(delay: now - touch.timestamp)
            stats.addLanding(at: touch.timestamp)
            let id = ObjectIdentifier(touch)
            if let point = landing(of: touch) {
                fingerDown(id, at: point, landedAt: now, touchedAt: touch.timestamp)
            } else {
                unplaced[id] = (touch.location(in: self), now, touch.timestamp)
            }
        }
        stats.addHandling(seconds: CACurrentMediaTime() - started)
    }

    /// A finger came down at `raw` (measured, before the tap fix).
    /// `touchedAt`: the touch's own time (beta 21, for FUTO Swipe; -1 for the simulator checks' fingers).
    private func fingerDown(_ id: ObjectIdentifier, at raw: CGPoint,
                            landedAt: TimeInterval = ProcessInfo.processInfo.systemUptime, touchedAt: TimeInterval = -1) {
        isClosed = false
        lightsTouched()   // beta 17: the light moves while typing
        slideBand.hurry()   // beta 44: the last slide's finish gets out of the way of the next key
        if let layout {
            stats.addZone(layout.metrics.zone(of: raw))
            // Build 26: a landing below the bar on no key cap (a gap, the blank beside a row, an edge
            // strip) and under no pop-up: a spot where only `touchFill` is drawn. While nothing was drawn
            // there, iOS passed on next to none of these.
            if raw.y >= layout.metrics.touchTop, !layout.keys.contains(where: { $0.frame.contains(raw) }),
               !([popup, accentMenu] as [UIView]).contains(where: { !$0.isHidden && $0.frame.contains(raw) }) {
                stats.offCaps += 1
            }
        }
        if test != nil { return beginTestTouch(id, at: raw, landedAt: landedAt) }
        if hotKeysArmed == nil, suggestionBar.note != nil { suggestionBar.showNote(nil) }
        if let armed = hotKeysArmed {
            let touched = layout?.key(touched: raw, aimed: aimed(raw))
            if case .page = touched?.kind {
                // Beta 26: 123, #+= and ABC change the page with ⚡ still on (setPage lights the new page's keys).
            } else {
                disarmHotKeys()
                if let touched, case .character(let character) = touched.kind {
                    return runHotKey(armed.key(for: character))
                }
            }
        }
        // Build 32: while the space bar is the cursor pad, other fingers type nothing (on Apple's keyboard a
        // second finger selects text, which a keyboard can't do).
        if let (pad, held) = tracked.first(where: { $0.value.cursor != nil }) {
            // Beta 51: with a short hold time this may be the next letter, landing before the space's own finger lifts. (On a
            // key, that is: a palm on the bar isn't.)
            guard isTapSoFar(held), layout?.key(touched: raw, aimed: aimed(raw)) != nil else {
                stats.gestures.cursorOtherFingers += 1
                return
            }
            commit(pad)
        }
        // A finger landing next to a held delete ends its slide where it is (the words stay gone) and keeps it
        // from starting one.
        for (other, held) in tracked where held.key.kind == .delete && !held.slideBlocked {
            if held.sliding {
                endSlide(held)
                slideBand.hurry()
            }
            tracked[other]?.sliding = false
            tracked[other]?.slideBlocked = true
            tracked[other]?.wordsTaken = []
        }
        if case .summary = barMode { showBar(.suggestions) }
        let point = aimed(raw)
        guard let current = layout, let first = current.key(touched: raw, aimed: point) else {
            // On the bar's empty strip there's no key, nor between split keys' halves (build 29); anywhere
            // else this would be a lost tap.
            if let current = layout, current.metrics.zone(of: raw) != .bar {
                if current.isBetweenHalves(point) { stats.betweenHalves += 1 } else { stats.noKeyElsewhere += 1 }
            }
            return
        }
        // Delete repeats only while it's the last key down.
        if first.kind != .delete { stopDeleteRepeat() }
        if thumbWord != nil, first.kind != .shift {
            if first.isCharacter {
                // Beta 56: the word's other thumb, or a third finger (a palm), which does nothing.
                if tracked.values.filter({ $0.inThumbWord }).count < 2, (thumbWord?.parts.count ?? 0) < ThumbWord.mostParts {
                    track(id, key: first, down: raw, aimed: point, landedAt: landedAt, touchedAt: touchedAt)
                }
                return
            }
            finishThumbWord()   // space, delete, a mark: the word goes in first
        }
        // Beta 56: a second thumb on a letter leaves the first one be: they may be swiping a word together.
        if first.kind != .shift, !mayShareWord(with: first, touchedAt: touchedAt) {
            finishHeldFingers(nextTouchedAt: touchedAt)
        } else if first.isCharacter, tracked.values.contains(where: { $0.swipe?.isSwipe == true }) {
            beginThumbWord()
        }
        // That can switch pages (a held space after a number, or 123/ABC): find the key again.
        guard let key = layout?.key(touched: raw, aimed: point) else {
            if layout?.isBetweenHalves(point) == true { stats.betweenHalves += 1 } else { stats.noKeyElsewhere += 1 }
            return
        }
        // Beta 26: a page key that waited for its lift ("On lift", private fields) changed the page under this finger
        // with ⚡ still on: this finger is the hot key's (or, on anything but a page key, ends ⚡).
        if let armed = hotKeysArmed {
            if case .page = key.kind {} else {
                disarmHotKeys()
                if case .character(let character) = key.kind { return runHotKey(armed.key(for: character)) }
            }
        }
        track(id, key: key, down: raw, aimed: point, landedAt: landedAt, touchedAt: touchedAt)
    }

    /// In the tap test every finger counts, in the order they came down, so fingers still down are
    /// recorded first. A finger landing on the bar is recorded at once, as an up/down miss.
    private func beginTestTouch(_ id: ObjectIdentifier, at point: CGPoint, landedAt: TimeInterval) {
        heldInOrder().forEach { commit($0) }
        // Recording those may have ended the test; then this finger types nothing.
        guard test != nil else { return }
        guard let key = layout?.key(at: point) else { return recordTestTap(hit: nil, at: point) }
        track(id, key: key, down: point, aimed: point, landedAt: landedAt)
    }

    private func track(_ id: ObjectIdentifier, key: LaidOutKey, down: CGPoint, aimed point: CGPoint,
                       landedAt: TimeInterval, touchedAt: TimeInterval = -1) {
        touchCount += 1
        var touch = TrackedTouch(key: key, down: down, point: point, order: touchCount, landedAt: landedAt, restPoint: down,
                                 restingSince: landedAt, touchedAt: touchedAt)
        // A finger alone on a letter may turn out to be swiping (shift may be held with it).
        // Beta 56: or with one other finger that was left be (`mayShareWord`).
        if canSwipe, key.isCharacter, let swipeFrame, tracked.values.allSatisfy({ $0.key.kind == .shift || $0.swipe?.isOver == false }) {
            touch.swipe = SwipeTrack(start: swipeFrame.keyPoint(point), time: touchedAt)
        }
        if thumbWord != nil, key.isCharacter {   // (not shift: it stays shift)
            touch.inThumbWord = true
            tracked[id] = touch
            sound(KeySoundRole(key.kind))
            keyViews[key.id]?.isPressed = true
            haptics.play(specialKey: false)
            haptics.prepare()
            return
        }
        tracked[id] = touch
        // Beta 19, Ripple: a ring runs out from the key pressed (wherever its pop-up would show, the test too).
        if let frame = keyViews[key.id]?.frame { lightsView?.ripple(around: frame) }
        sound(KeySoundRole(key.kind))   // with the haptic, as the finger lands (a swipe's own comes once it slides: `fingerMoved`)
        haptics.play(specialKey: !key.isCharacter)
        keyDown(key, touch: id)
        haptics.prepare()
    }

    /// Beta 45: a key's sound, or a swipe's. None while the keyboard closes: a touch can still land then, and the sounds were let go
    /// already.
    private func sound(_ role: KeySoundRole) {
        if hiddenAtShow != shows { sounds.play(role) }
    }

    /// Swiping is possible here: the switch is on, the letters are showing, the words are read, and the
    /// field takes suggestions (never a password or code field, never the tap test). Off with VoiceOver,
    /// which moves a finger over the keys to hear them.
    private var canSwipe: Bool {
        swipeOn && test == nil && page == .letters && swipeWords != nil && assistanceOn && !fieldHidesTyping
            && !UIAccessibility.isVoiceOverRunning
    }

    /// A new finger (delete too), or the split button (beta 38), finishes what other fingers still hold (rollover), in
    /// the order they came down: a key waiting for its lift types now, and a finger choosing an accent types its accent.
    /// `nextTouchedAt`: the new finger's own time of landing (-1: not known).
    private func finishHeldFingers(nextTouchedAt: TimeInterval = -1) {
        if thumbWord != nil { finishThumbWord() }   // beta 56: the split button, mid-word
        for other in heldInOrder() {
            guard let held = tracked[other], held.key.kind != .shift, held.key.kind != .delete else { continue }
            // A swipe is one finger alone: a second one ends it, and its key did what a tap does.
            if held.swipe?.isSwipe == true {
                stats.swipes.interrupted += 1
                held.line?.end()
            }
            tracked[other]?.swipe?.end()
            // The hide key acts only when its own finger lifts, and so does return once it shows the emoji: a second finger
            // cancels both.
            if held.key.kind == .hide {
                drop(other)
                stats.hideKeyCancelled += 1
            } else if held.key.kind == .returnKey, !held.variants.isEmpty {
                if held.touchedAt >= 0, nextTouchedAt >= 0, nextTouchedAt - held.touchedAt < held.holdTime {
                    // A quick return all along: the keyboard was busy, and the emoji showed before it heard of the next finger.
                    tracked[other]?.variants = []
                    accentMenu.isHidden = true
                    stats.tapsHeardLate += 1
                    commit(other)
                } else {
                    drop(other)
                    stats.returnHoldsLetGo += 1
                }
            } else {
                commit(other)
            }
        }
    }

    private func heldInOrder() -> [ObjectIdentifier] {
        tracked.sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            place(touch)
            fingerMoved(ObjectIdentifier(touch), to: touch.location(in: self), at: touch.timestamp)
        }
    }

    /// `time`: the touch's own (beta 21, for FUTO Swipe; -1 for the simulator checks' fingers).
    private func fingerMoved(_ id: ObjectIdentifier, to raw: CGPoint, at time: TimeInterval = -1) {
        guard let layout, var held = tracked[id] else { return }
        held.latest = raw
        if hypot(raw.x - held.restPoint.x, raw.y - held.restPoint.y) > HoldTime.still * layout.metrics.pitch {
            held.restPoint = raw
            held.restingSince = ProcessInfo.processInfo.systemUptime
        }
        tracked[id] = held
        // Build 32: the space bar's cursor pad, and delete's slide.
        if held.cursor != nil { return moveCursor(id, to: raw) }
        if held.key.kind == .delete {
            if canSlide(held) { slideDelete(id, to: raw, pitch: layout.metrics.pitch) }
            return
        }
        if var track = held.swipe, !track.isOver, let swipeFrame {
            let became = track.add(swipeFrame.keyPoint(aimed(raw)), time: time)
            held.swipe = track
            if became {
                let alone = !tracked.contains { $0.key != id && $0.value.key.kind != .shift }
                // Beta 56: the other thumb is down too, or tapped its letter just now while this one was: one word.
                // (Not when the other one has its symbols open, nor when what was tapped beside it was a while ago or more than a
                // couple of letters: that's typing, with a finger left on the glass. Then nothing typed is touched.)
                if ThumbPart.isTyping(held.tappedBeside, at: time) { held.tappedBeside = [] }
                if thumbWord == nil, twoThumbsReady, tracked.values.allSatisfy({ $0.variants.isEmpty }), !alone || !held.tappedBeside.isEmpty {
                    tracked[id] = held
                    beginThumbWord()
                    held = tracked[id] ?? held
                }
                if alone || held.inThumbWord, held.variants.isEmpty {
                    // From here on this finger writes a word: no accent menu, no key pop-up.
                    if longPress?.touch == id {
                        longPress?.timer.invalidate()
                        longPress = nil
                    }
                    popup.isHidden = true
                    held.line = lineToDraw()
                    held.line?.begin(from: held.down, to: raw)
                    // Beta 46: with the line's first light. A finger that lands can still be a tap: this is the first moment
                    // anything knows it's a swipe.
                    sound(.swipe)
                    held.swipeField = host?.typingDocumentID
                    stats.swipes.start(after: ProcessInfo.processInfo.systemUptime - held.landedAt)
                } else {
                    held.swipe?.end()
                }
            }
            if held.swipe?.isSwipe == true {
                held.swiped = true
                held.line?.add(raw)
                if held.key.isCharacter, !held.actedOnTouch, !held.inThumbWord {
                    // Waiting for the lift: should no word fit, the key under the finger is typed, as
                    // sliding to a neighbour always did (no pop-up and no accent menu while swiping).
                    let point = aimed(raw)
                    if let now = layout.key(at: point), now.isCharacter, now.id != held.key.id {
                        held.key = now
                        held.point = point
                    }
                }
                tracked[id] = held
                return
            }
        }
        if held.inThumbWord {
            tracked[id] = held
            return
        }
        let m = layout.metrics
        if held.variants.isEmpty, !held.slidFar,
           abs(raw.x - held.down.x) > 1.5 * m.pitch || abs(raw.y - held.down.y) > m.keyHeight + m.rowGap {
            held.slidFar = true
            stats.farSlides += 1
        }
        if test == nil, held.actedOnTouch, held.key.isCharacter, held.variants.isEmpty, !held.crossed,
           let now = layout.key(at: aimed(raw)), now.id != held.key.id {
            held.crossed = true
        }
        if !held.variants.isEmpty {
            // The accent under the finger itself. Beta 51: once it has left the spot where they opened; until then the first
            // stays picked, wherever on its key the finger is (e held at its right edge gave é for the 3).
            if held.selected == 0, let menuAt = held.menuAt, hypot(raw.x - menuAt.x, raw.y - menuAt.y) < Self.holdSlop * m.pitch {
                tracked[id] = held
                return
            }
            // Beta 24: well away from the menu, none (every letter has a menu now: one opened by mistake can
            // be let go, and the letter stays).
            let index = Self.awayFromMenu(raw, cells: held.cells, key: held.key.frame, metrics: m)
                ? -1 : KeyboardLayout.variantIndex(at: raw, openedAt: held.menuAt ?? held.down, cells: held.cells) ?? held.selected
            if index != held.selected {
                held.selected = index
                accentMenu.select(index)
            }
        } else if test == nil, held.key.isCharacter, !held.actedOnTouch {
            let point = aimed(raw)
            if let now = layout.key(at: point), now.isCharacter, now.id != held.key.id {
                // Waiting for the lift, sliding to a neighbour types the neighbour, as on Apple's keyboard.
                // A key that typed on touch keeps its letter.
                held.key = now
                held.point = point
                tracked[id] = held
                showPopup(for: now)
                scheduleAccentMenu(for: now, touch: id)
                held = tracked[id] ?? held   // with the new key's hold time and where drift counts from
            }
        }
        tracked[id] = held
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let now = ProcessInfo.processInfo.systemUptime
        touches.forEach {
            place($0, wherever: true)
            fingerUp(ObjectIdentifier($0), at: now, lifted: $0.timestamp)
        }
    }

    /// `lifted`: the touch's own time (beta 51; -1 for the simulator checks' fingers).
    private func fingerUp(_ id: ObjectIdentifier, at now: TimeInterval = ProcessInfo.processInfo.systemUptime, lifted: TimeInterval = -1) {
        tracked[id]?.liftedAt = lifted
        // A real tap lasts 50 ms or more: a lift right behind the landing means iOS held the touch back.
        if let held = tracked[id], now - held.landedAt < 0.008 { stats.heldBack += 1 }
        commit(id)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Every cancel counts, also of a touch whose key the next finger already finished (rollover).
        stats.cancelledByIOS += touches.count
        touches.forEach { fingerCancelled(ObjectIdentifier($0)) }
    }

    /// iOS took the touch away. A key that already acted the moment it landed keeps what it did: it
    /// was pressed, and iOS's own swipes start outside the keys. (Build 9 took the letter back, which
    /// looks exactly like a key that never registered.) A key still waiting for its lift types
    /// nothing.
    private func fingerCancelled(_ id: ObjectIdentifier) {
        unplaced[id] = nil
        guard let held = tracked[id] else { return }
        endPadWithoutLift(id)
        drop(id)
        if held.actedOnTouch { stats.cancelledAfterActing += 1 }
    }

    // MARK: Touches iOS never passes on

    /// A touch landed. Only touches on the keys' area are followed: the bar's buttons and the globe take
    /// their own, and while dictating or in the settings nothing reaches the keys on purpose.
    private func witnessSawLanding(_ touch: UITouch) {
        guard !keysCovered, keyCover == nil, let layout else { return }
        let point = touch.location(in: self)
        guard witnessFollows(point, in: layout) else { return }
        let id = ObjectIdentifier(touch)
        // Build 25: how this finger touches the keys (never which key).
        // With this finger the only one down, anything still listed is an end that was never seen.
        if witness.fingersDown <= 1 || contactsDown.count > 12 { contactsDown.removeAll() }
        let third = TouchContacts.Third.at(x: Double(point.x), width: Double(bounds.width))
        stats.contacts.landed(in: third, othersDown: witness.fingersDown - 1)
        contactsDown[id] = (third, touch.timestamp, touch.majorRadius)
        landings.landed(id, at: ProcessInfo.processInfo.systemUptime)
        // UIKit hands the keys a touch in the same turn, right after the witness: look once that's done.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.landings.isWaiting(id) else { return }
            self.landings.lookedAfterLanding(id, recognized: self.recognizersThatRecognized())
        }
    }

    /// Only landings on the keys' area are followed. One on the bar while it shows words is counted
    /// first: a tap meant for the top row that lands high goes to a word there (build 11).
    private func witnessFollows(_ point: CGPoint, in layout: KeyboardLayout) -> Bool {
        if point.y < layout.metrics.touchTop {
            if barMode == .suggestions, suggestionBar.showsWords { stats.barLandingsWithWords += 1 }
            return false
        }
        return globeButton?.frame.contains(point) != true
    }

    /// Build 25: the contact grows as a finger presses; the most it reached is what's kept.
    private func witnessSawMove(_ touch: UITouch) {
        let id = ObjectIdentifier(touch)
        guard let contact = contactsDown[id], touch.majorRadius > contact.radius else { return }
        contactsDown[id]?.radius = touch.majorRadius
    }

    /// Build 25: a touch landed somewhere in the keyboard's window. One that went to anything but this
    /// typing screen is counted with that view's class name and where it was (never a key).
    private func windowSawLanding(_ touch: UITouch) {
        guard window != nil, !isHidden else { return }
        if let view = touch.view, view === self || view.isDescendant(of: self) {
            return stats.windowTouches.landedOnTypingScreen()
        }
        let point = touch.location(in: self)
        let place: String
        if touch.view?.typingScreen != nil {
            // iOS keeps earlier keyboards' screens, sometimes in the same window. Seen from one of those,
            // every tap on the live keyboard lands here; seen from the live one, this would mean an
            // earlier screen takes its touches. The line's session says which.
            place = "on another typing screen"
        } else if point.y < 0 {
            place = "above the keyboard"
        } else if point.y > bounds.height {
            place = "below the keyboard"
        } else if point.x < 0 {
            place = "left of the keyboard"
        } else if point.x > bounds.width {
            place = "right of the keyboard"
        } else {
            place = "over the keyboard"
        }
        stats.windowTouches.landedElsewhere(view: touch.view.map { String(describing: type(of: $0)) } ?? "no view",
                                            place: place)
    }

    private func witnessSawEnd(_ touch: UITouch, cancelled: Bool) {
        let id = ObjectIdentifier(touch)
        if let contact = contactsDown.removeValue(forKey: id), !cancelled {
            stats.contacts.lifted(in: contact.third, milliseconds: (touch.timestamp - contact.landed) * 1000,
                                  radius: Double(max(contact.radius, touch.majorRadius)))
        }
        guard landings.isWaiting(id) else { return }
        landings.ended(id, at: ProcessInfo.processInfo.systemUptime, cancelled: cancelled,
                       recognized: recognizersThatRecognized())
    }

    /// iOS's recognizers above the keys that have recognized something (class names only).
    private func recognizersThatRecognized() -> [String] {
        recognizersAbove()
            .filter { $0.state == .began || $0.state == .changed || $0.state == .ended }
            .map { String(describing: type(of: $0)) }
    }

    private func keyDown(_ key: LaidOutKey, touch id: ObjectIdentifier) {
        if test != nil {
            // The test only measures: no shifting, deleting or page changes.
            if key.isCharacter {
                showPopup(for: key)
            } else {
                keyViews[key.id]?.isPressed = true
            }
            return
        }
        // Decided once, here: whatever the setting or the field does later, lifting this finger
        // follows what happened now.
        var onTouch = keyTiming.actsOnTouch(key.kind, inPrivateField: !assistanceOn)
        if onTouch, fieldHidesTyping, !AccentVariants.variants(for: key.id, uppercase: false).isEmpty {
            onTouch = false   // this field can't show the letter, so an accent couldn't replace it
        }
        switch key.kind {
        case .character(let character):
            showPopup(for: key)
            scheduleAccentMenu(for: key, touch: id)
            if onTouch { typeOnTouch(character, touch: id) }
        case .shift:
            keyViews[key.id]?.isPressed = true
            shift.press(at: Date())
            refreshKeyLabels()
        case .delete:
            keyViews[key.id]?.isPressed = true
            // Build 32: what the field showed and what this press does, for a slide (selected text goes
            // whole with one delete, so a slide can't tell what it took: none then).
            tracked[id]?.pressBefore = host?.typingContextBefore
            if host?.typingSelectedText?.isEmpty == false { tracked[id]?.slideBlocked = true }
            pressDelete(id, isRepeat: false)
            startDeleteRepeat()
        case .space:
            keyViews[key.id]?.isPressed = true
            if onTouch, let selected = host?.typingSelectedText, !selected.isEmpty {
                tracked[id]?.selectedAtLanding = selected
            }
            if onTouch { actOnTouch(id, typing: " ") { typeSpace() } }
            scheduleCursorPad(touch: id)
        case .page(let target):
            keyViews[key.id]?.isPressed = true
            if onTouch {
                tracked[id]?.actedOnTouch = true
                stats.actedOnTouch += 1
                setPage(target)
            }
        case .returnKey:
            keyViews[key.id]?.isPressed = true
            scheduleEmojiBubble(touch: id)
        case .hide:
            keyViews[key.id]?.isPressed = true
        case .globe:
            break
        }
    }

    /// A letter, digit or symbol typed the moment its finger landed.
    private func typeOnTouch(_ character: String, touch id: ObjectIdentifier) {
        guard let point = tracked[id]?.point else { return }
        let text = page == .letters && shift.isUppercase ? character.uppercased() : character
        let origin: TypedLetter.Origin = page != .letters ? .exact : .touch(point)
        actOnTouch(id, typing: text) { typeCharacter(text, origin: origin) }
    }

    /// What a key does the moment its finger lands, with its edits noted: what the field should show
    /// right after it decides whether an accent from the key's hold menu may take it back later.
    private func actOnTouch(_ id: ObjectIdentifier, typing text: String, _ act: () -> Void) {
        let before = host?.typingContextBefore
        // Marked before acting: an apostrophe or a space on the number pages switches back to the
        // letters, which lets go of every finger, this one included.
        tracked[id]?.actedOnTouch = true
        stats.actedOnTouch += 1
        editLog = []
        act()
        let typed = TypedOnTouch(text: text, before: before, edits: editLog ?? [], editCount: editCount,
                                 field: host?.typingDocumentID)
        editLog = nil
        tracked[id]?.typed = typed
        // Counted only: whether the keyboard's copy of the field shows a letter the moment it's typed.
        // Nothing is decided on it, since iOS may update that copy only once the app answers.
        if typed.isPlainInsert, text.count == 1, text.first?.isLetter == true {
            stats.lettersChecked += 1
            if typed.stillShows(textBefore: host?.typingContextBefore, editCount: editCount,
                                field: host?.typingDocumentID) {
                stats.lettersShownAtOnce += 1
                tracked[id]?.shownAtOnce = true
            }
        }
    }

    /// The accent picked from the hold menu of a key that already typed its letter: the letter is taken
    /// back first, but only if the field still shows exactly what the key left (no edit since, the same
    /// field, the last 40 characters before the cursor unchanged). Otherwise the letter stays as typed.
    private func swapInAccent(_ accent: String, for typed: TypedOnTouch) {
        // Beta 24: right after a swiped word the key put a space in before its letter. A mark that closes a
        // word (. , ? ! : ; ) ' " /) goes right after the word, as from the numbers page, so that space goes too;
        // a digit, @, an opening " or an accent keeps it.
        // A " closes when the text before it has an odd number of them, else it opens (and keeps the space).
        let quoteCloses = accent == "\"" && (host?.typingContextBefore ?? "").filter { $0 == "\"" }.count % 2 == 1
        let closes = typed.edits.count > 1
            && (Self.separators.contains(accent) || Self.closingMarks.contains(accent) || quoteCloses)
        let edits = closes
            ? composing.takeBackAll(typed, editCount: editCount, field: host?.typingDocumentID,
                                    textBefore: host?.typingContextBefore)
            : composing.takeBack(typed, editCount: editCount, field: host?.typingDocumentID,
                                 textBefore: host?.typingContextBefore)
        guard !edits.isEmpty else {
            stats.accentsNotSwapped += 1
            return
        }
        apply(edits)
        typeCharacter(accent, origin: .exact)
        if page == .letters, Self.isHoldSymbol(accent) { stats.symbolsByHold += 1 }
    }

    // MARK: Beta 25: hot keys

    /// ⚡: on (the keys with a hot key light up, the bar lists them), or off again.
    private func hotKeysTapped() {
        guard test == nil, !keysCovered, dictation == nil else { return }
        if hotKeysArmed != nil { return disarmHotKeys() }
        haptics.play(specialKey: true)
        guard let keys = host?.typingLoadHotKeys() else {
            return showHotKeyNote("Hot keys need Full Access")
        }
        guard !keys.isEmpty else {
            stats.hotKeys.noneSaved += 1
            return showHotKeyNote("Add hot keys in \(KeyboardSettingsView.appName)", tappable: true,
                                  short: "Add hot keys in the app")
        }
        stats.hotKeys.armed += 1
        armHotKeys(keys)
    }

    /// Beta 26: on the page showing (letters, numbers or symbols), its keys with a hot key light up, the others
    /// fade, and the bar lists this page's hot keys (or says to tap a lit key when they don't fit).
    private func armHotKeys(_ keys: HotKeys) {
        hotKeysArmed = keys
        var onPage: [HotKey] = []
        for key in layout?.keys ?? [] {
            guard case .character(let character) = key.kind, let view = keyViews[key.id] else { continue }
            if let hotKey = keys.key(for: character) {
                view.isAccent = true
                onPage.append(hotKey)
            } else {
                view.alpha = 0.35
            }
        }
        suggestionBar.setHotKeysOn(true)
        if lightsInUse?.drawsLetters == true { refreshLights() }
        if onPage.isEmpty {
            suggestionBar.showNote("None on this page")
        } else {
            suggestionBar.showNote(onPage.map { "\($0.letter.uppercased()) \($0.title)" }.joined(separator: " · "),
                                   short: "Tap a lit key")
        }
    }

    private func disarmHotKeys() {
        guard hotKeysArmed != nil else { return }
        hotKeysArmed = nil
        for key in layout?.keys ?? [] where key.isCharacter {
            guard let view = keyViews[key.id] else { continue }
            view.isAccent = false
            updateKeyFade(view)
        }
        suggestionBar.setHotKeysOn(false)
        suggestionBar.showNote(nil)
        if lightsInUse?.drawsLetters == true { refreshLights() }
    }

    /// A short line in the bar that goes by itself (a tappable one opens the app). `short`: when `text` doesn't fit.
    private func showHotKeyNote(_ text: String, tappable: Bool = false, short: String? = nil) {
        suggestionBar.showNote(text, tappable: tappable, short: short)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.hotKeysArmed == nil, self.suggestionBar.note == text else { return }
            self.suggestionBar.showNote(nil)
        }
    }

    /// The letter tapped after ⚡: its text is typed, or its app opened (nil: that letter has none).
    private func runHotKey(_ key: HotKey?) {
        guard let key else {
            stats.hotKeys.unassigned += 1
            return
        }
        sound(.letter)
        haptics.play(specialKey: false)
        switch key.action {
        case .text(let text):
            typeHotKeyText(text)
            stats.hotKeys.typed += 1
        case .open(let name, let link):
            guard let url = HotKeys.link(link) else { return }
            stats.hotKeys.opened += 1
            let shown = shows
            host?.typingOpen(url) { [weak self] opened in
                guard let self else { return }
                // nil: iOS didn't answer in 5 s (most likely the app opened and this keyboard was put away).
                guard opened == false else {
                    if opened == nil { self.stats.hotKeys.noAnswer += 1 }
                    return
                }
                self.stats.hotKeys.refused += 1
                guard self.shows == shown, !self.isClosed, self.hotKeysArmed == nil else { return }
                self.showHotKeyNote("Couldn't open \(name)")
            }
        }
    }

    /// A hot key's text goes in exactly as saved, like a dictated one: the word before it ends (and is
    /// learned as usual), the text itself is never learned. Right after a swiped word a space goes first,
    /// as for a typed letter.
    private func typeHotKeyText(_ text: String) {
        if assistanceOn, swipeShowing() != nil {
            let before = host?.typingContextBefore
            insertText(" ")
            composing.swipeOver()
            noteWordEnded(before.map { $0 + " " })
        }
        let waiting = learning.dictating(textBefore: host?.typingContextBefore)
        if learningAllowed { learn(waiting) }
        composing.endWord()
        insertText(text)
        lastSpaceAt = nil
        shift.didEdit()
        afterEdit()
    }

    /// (Beta 52: and "/", which joins two words, as from the numbers page.)
    private static let closingMarks: Set<String> = [")", "'", "/"]
    /// Beta 24: how far (in keys) a finger may drift and still be holding its key.
    static let holdSlop: CGFloat = 0.35

    /// Beta 24: a finger this far from the hold menu (a key's width past either end, a row below its key, a
    /// row above the menu) picks nothing.
    private static func awayFromMenu(_ point: CGPoint, cells: [CGRect], key: CGRect, metrics m: KeyboardMetrics) -> Bool {
        guard let first = cells.first else { return false }
        let menu = cells.reduce(first) { $0.union($1) }
        return point.x < menu.minX - m.pitch || point.x > menu.maxX + m.pitch
            || point.y > key.maxY + m.keyHeight || point.y < menu.minY - m.keyHeight
    }

    /// Beta 24: a pick from the hold menu that's a symbol, not a letter (counted in the log).
    private static func isHoldSymbol(_ text: String) -> Bool {
        text.count == 1 && text.first.map { !$0.isLetter } == true
    }

    private func commit(_ id: ObjectIdentifier) {
        guard var held = tracked.removeValue(forKey: id) else { return }
        if held.inThumbWord {
            release(held, touch: id)
            thumbWord?.parts.append(ThumbPart(held))
            if !tracked.values.contains(where: \.inThumbWord) { typeThumbWord() }
            return
        }
        passToOtherThumb(held)
        if !held.variants.isEmpty, held.selected == 0, held.touchedAt >= 0, held.liftedAt >= 0, held.liftedAt - held.touchedAt < held.holdTime {
            // Beta 51: a tap all along: the keyboard was busy, and its symbols opened before it heard of the lift.
            held.variants = []
            accentMenu.isHidden = true
            stats.tapsHeardLate += 1
        }
        if held.cursor != nil, !held.cursorMoved {
            if isTapSoFar(held) {
                // Beta 51: a tap after all, a little slower than the user's hold time: it types its
                // space.
                held.cursor = nil
                setKeysBlank(false)
                stats.gestures.cursorTaps += 1
            } else {
                takeBackHeldSpace(&held)
            }
        }
        release(held, touch: id)
        if test != nil { return recordTestTap(hit: held.key, at: held.down) }
        // Build 32: a space bar that became the cursor pad types nothing when it lifts (also where the space
        // waits for the lift, in password fields).
        if held.cursor != nil { return }
        // A swipe types its word; if no word fits, the key does what a tap does.
        if held.swipe?.isSwipe == true, typeSwipe(held) { return }
        if held.actedOnTouch {
            if held.crossed, !held.swiped { stats.crossedAfterTyping += 1 }
            if held.variants.indices.contains(held.selected), let typed = held.typed {
                swapInAccent(held.variants[held.selected], for: typed)
            } else if !held.variants.isEmpty {
                stats.holdMenusLetGo += 1
            }
            return
        }
        switch held.key.kind {
        case .character(let character):
            let chosen = held.variants.indices.contains(held.selected)
            if !held.variants.isEmpty, !chosen { stats.holdMenusLetGo += 1 }
            let text = chosen
                ? held.variants[held.selected]
                : (page == .letters && shift.isUppercase ? character.uppercased() : character)
            if chosen, page == .letters, Self.isHoldSymbol(text) { stats.symbolsByHold += 1 }
            // An accent picked from the menu, or a key on the number pages, was meant exactly.
            let origin: TypedLetter.Origin = chosen || page != .letters ? .exact : .touch(held.point)
            typeCharacter(text, origin: origin)
        case .space:
            typeSpace()
        case .returnKey:
            // Beta 55: held until the emoji showed: lifting opens them, or nothing if the finger slid away. Never a return.
            guard held.variants.isEmpty else {
                if held.selected == 0 { openEmojiPanel() } else { stats.returnHoldsLetGo += 1 }
                return
            }
            // (Beta 47: a finger that slid more than a key away changed its mind.)
            guard !held.slidFar else { return stats.returnKeySlidAway += 1 }
            endWord(with: "\n")
            lastSpaceAt = nil
            shift.didEdit()
            afterEdit()
        case .page(let target):
            setPage(target)
        case .hide:
            guard !held.slidFar else { return stats.hideKeySlidAway += 1 }
            stats.hideKeyUsed += 1
            host?.typingHideKeyboard()
        case .shift, .delete, .globe:
            break
        }
    }

    private func drop(_ id: ObjectIdentifier) {
        guard let held = tracked.removeValue(forKey: id) else { return }
        release(held, touch: id)
        // Beta 56: iOS took a thumb away: no word. What was typed on landing stays, and the other thumb is a tap.
        if held.inThumbWord, thumbWord != nil {
            thumbWord = nil
            for other in Array(tracked.keys) where tracked[other]?.inThumbWord == true {
                tracked[other]?.line?.end()
                tracked[other]?.swipe?.end()
                tracked[other]?.inThumbWord = false
            }
        }
    }

    private func dropAllTouches() {
        disarmHotKeys()
        unplaced = [:]
        thumbWord = nil   // beta 56
        heldInOrder().forEach { drop($0) }
        slideBand.clear()   // beta 44: no finish left playing, with its words, on keys that change or a keyboard that closes
        longPress?.timer.invalidate()
        longPress = nil
        stopDeleteRepeat()
        popup.isHidden = true
        accentMenu.isHidden = true
    }

    private func release(_ held: TrackedTouch, touch id: ObjectIdentifier) {
        if held.swipe?.isSwipe == true { held.line?.end() }
        // Build 32: every way a finger goes (lift, iOS cancelling it, the keyboard closing) ends these.
        if held.cursor != nil { endCursor() }
        if held.sliding { endSlide(held) }
        // Another finger may still hold the same key.
        if !tracked.values.contains(where: { $0.key.id == held.key.id }) {
            keyViews[held.key.id]?.isPressed = false
        }
        if held.key.kind == .delete, !tracked.values.contains(where: { $0.key.kind == .delete }) {
            stopDeleteRepeat()
            scheduleSuggestionUpdate()   // the bar waits while delete repeats
        }
        if held.key.kind == .shift, test == nil, !tracked.values.contains(where: { $0.key.kind == .shift }) {
            shift.release()
            refreshKeyLabels()
        }
        if longPress?.touch == id {
            longPress?.timer.invalidate()
            longPress = nil
        }
        if !held.variants.isEmpty { accentMenu.isHidden = true }
        // Beta 56: the pop-up is the last finger's; an earlier one may still be down.
        if !tracked.values.contains(where: { $0.key.isCharacter && $0.order > held.order }) { popup.isHidden = true }
    }

    private func setPage(_ newPage: KeyboardPage) {
        guard newPage != page else { return }
        let armed = hotKeysArmed   // beta 26: the new keys drop it (rebuildKeys); lit again on the new page below
        page = newPage
        layout = nil
        setNeedsLayout()
        let waiting = unplaced   // beta 39: the new keys drop every finger (rebuildKeys), but these have no key yet
        layoutIfNeeded()
        unplaced = waiting
        if newPage == .letters { updateAutomaticCapitals() }
        refreshKeyLabels()
        if let armed { armHotKeys(armed) }
    }

    private func updateAutomaticCapitals() {
        guard page == .letters, test == nil else { return }
        shift.setAutomatic(AutoCapitalization.shouldCapitalize(before: host?.typingContextBefore,
                                                               mode: host?.typingAutoCapMode ?? .sentences))
    }

    // MARK: Typing and autocorrect

    /// A letter, digit or symbol. Letters and apostrophes build the word; punctuation ends it (and
    /// applies its correction); anything else ends it as typed.
    private func typeCharacter(_ text: String, origin: TypedLetter.Origin) {
        if text.count == 1, let character = text.first, Letters.isWordCharacter(character) {
            // Right after a swiped word, a letter starts the next word: the space goes in first.
            if assistanceOn, swipeShowing() != nil, !Letters.isApostrophe(character) {
                let before = host?.typingContextBefore
                insertText(" ")
                composing.swipeOver()
                noteWordEnded(before.map { $0 + " " })   // build 34: the swiped word ended here
            }
            if assistanceOn { syncComposing(host?.typingContextBefore) }
            insertText(text)
            if assistanceOn {
                composing.typed(TypedLetter(text, origin: origin))
                learning.typedWord()
            }
        } else if Self.separators.contains(text) {
            endWord(with: text)
        } else {
            insertText(text)
            composing.endWord()
        }
        lastSpaceAt = nil
        if page == .letters { shift.didType() } else { shift.didEdit() }
        // Like Apple's keyboard, back to the letters after an apostrophe: it's nearly always mid-word.
        if page != .letters, text == "'" { setPage(.letters) }
        afterEdit()
    }

    private func typeSpace() {
        let now = Date()
        if DoubleSpacePeriod.applies(before: host?.typingContextBefore, lastSpaceAt: lastSpaceAt, now: now) {
            deleteBackwardOnce()
            insertText(". ")
            composing.endWord()
            lastSpaceAt = nil
        } else {
            endWord(with: " ")
            lastSpaceAt = now
        }
        shift.didEdit()
        if page != .letters { setPage(.letters) }
        afterEdit()
    }

    /// Space, return or punctuation: the word ends, and the bar's correction replaces it first, but
    /// only if the text field still shows that word right before the cursor.
    private func endWord(with separator: String) {
        guard assistanceOn else {
            insertText(separator)
            composing.endWord()
            return
        }
        let context = host?.typingContextBefore
        // A swiped word is a whole word from the lists: it stays as it is.
        if swipeShowing() != nil {
            insertText(separator)
            composing.swipeOver()
            composing.endWord()
            noteWordEnded(context.map { $0 + separator })
            return
        }
        syncComposing(context)
        let word = composing.word
        // Only a correction the user could see in the bar is made.
        let correction = word.isEmpty || barMode != .suggestions ? nil : currentStrip().correction
        let edits = composing.separator(separator, correction: correction, textBefore: context)
        if !word.isEmpty { stats.words += 1 }
        if let correction, correction != word {
            if edits.count > 1 {
                stats.corrected += 1
                stats.fixes.made(.of(word, correction, isShortcut: corrector.lexicon.replacements[word.lowercased()] != nil))
            } else {
                stats.notReplaced += 1
            }
        }
        apply(edits)
        let now = context.map { SwipeText.text($0, after: edits) }
        // Two words went in for one ("hola como"): each ends in its turn, so both are learned, and the word before them.
        if let correction, correction != word, edits.count > 1, corrector.lexicon.replacements[word.lowercased()] == nil,
           let space = correction.firstIndex(of: " "), let now {
            noteWordEnded(String(now.dropLast(correction[space...].dropFirst().count + separator.count)))
            learning.typedWord()
        }
        noteWordEnded(now)
    }

    private func deleteOnce(isRepeat: Bool) {
        learning.deleted()
        /// Beta 45: what a held delete still has to go through (nil: nothing, or a field that doesn't show its text).
        var before: String?
        if assistanceOn, !isRepeat, let swiped = swipeShowing() {
            // Delete right after a swipe takes the whole word away, and (beta 20) a swipe at that spot again
            // won't give it first.
            apply([.deleteBackward(swiped.word.count)])
            if composing.swipeDeleted(swiped, editCount: editCount) { stats.swipes.deletedAgain += 1 }
            stats.swipes.deleted += 1
            stats.swipes.turnedDown(swiped.languages)
            if swiped.byThumbs { stats.swipes.thumbTurnedDown += 1 }
            if swiped.byContext { stats.swipes.contextDeleted += 1 }
        } else if assistanceOn {
            let context = host?.typingContextBefore
            before = context
            syncComposing(context)
            let undoing = !isRepeat && composing.canUndoCorrection
            let edits = composing.delete(isRepeat: isRepeat, textBefore: context)
            if undoing, edits.count > 1 {
                stats.undone += 1
                stats.fixes.undoneLast()
                noteKept(composing.word)   // the word as the user typed it, back in the field
            }
            apply(edits)
        } else {
            if isRepeat { before = host?.typingContextBefore }
            deleteBackwardOnce()
        }
        if isRepeat {
            // A tick for each letter that goes: none in a field that's empty already.
            if before.map({ !$0.isEmpty }) ?? fieldHidesTyping { sound(.again) }
            if hapticSettings.deleteRepeatTaps { haptics.play(specialKey: true) }
        }
        lastSpaceAt = nil
        shift.didEdit()
        // While delete repeats, the bar waits until it's let go.
        afterEdit(updatingBar: !isRepeat)
    }

    /// A word in the bar was tapped.
    private func pickSuggestion(_ word: String, slot: SuggestionBarView.Slot) {
        guard test == nil, !keysCovered, assistanceOn else { return }
        stopDeleteRepeat()   // a delete still held would eat the word
        let context = host?.typingContextBefore
        if let swiped = swipeShowing() { return pickAfterSwipe(word, slot: slot, swiped: swiped, context: context) }
        syncComposing(context)
        // Only a bar made for the word now before the cursor counts (the cursor may have moved, or
        // a key may have been typed since the bar was drawn).
        guard let madeFor = stripKey, madeFor.letters == composing.letters, !composing.letters.isEmpty else {
            stats.wordTapsDropped += 1   // e.g. the next finger typed before this one lifted
            return scheduleSuggestionUpdate()
        }
        let keeps = slot == .typed
        let edits = composing.pick(word, keepsTypedWord: keeps, textBefore: context)
        guard !edits.isEmpty else {
            stats.wordTapsDropped += 1
            return scheduleSuggestionUpdate()
        }
        stats.words += 1
        if keeps { stats.kept += 1 } else { stats.picked += 1 }
        haptics.play(specialKey: true)
        if keeps { noteKept(word) }   // the slot showed the word as the user typed it
        apply(edits)
        learning.typedWord()
        noteWordEnded(context.map { SwipeText.text($0, after: edits) })
        lastSpaceAt = nil
        shift.didEdit()
        afterEdit()
    }

    /// Build 34: a next-word guess was tapped: it's typed with a space after it, like a word picked
    /// while typing. Only guesses made for the text now before the cursor count.
    private func pickNextWord(_ word: String, slot: SuggestionBarView.Slot) {
        guard test == nil, !keysCovered, assistanceOn, nextWordsOn else { return }
        stopDeleteRepeat()
        let context = host?.typingContextBefore
        guard swipeShowing() == nil, composing.letters.isEmpty, NextWordContext.before(context) != nil,
              nextShownFor == context.map({ String($0.suffix(80)) }) ?? "" else {
            stats.wordTapsDropped += 1
            return scheduleSuggestionUpdate()
        }
        insertText(word + " ")
        composing.endWord()
        stats.words += 1
        stats.nextWords.picked[slot.rawValue] += 1
        haptics.play(specialKey: true)
        learning.typedWord()
        noteWordEnded(context.map { $0 + word + " " })
        lastSpaceAt = nil
        shift.didEdit()
        afterEdit()
    }

    /// Build 34: a held guess's "Forget" was tapped: it's never guessed again (unless it's typed again
    /// a few times), and what was learned about it goes.
    private func forgetGuess(_ word: String) {
        haptics.play(specialKey: true)
        stats.nextWords.forgotten += 1
        learned.forget(word)   // before what was learned is read too: it's kept when it is
        if learnedLoaded {
            learnedChanges += 1
            saveLearned()
        }
        refreshSwipeHabits()
        scheduleSuggestionUpdate()
    }

    // MARK: Swipe typing (build 14)

    /// The word a swipe just typed, while the field still shows it and nothing was typed since.
    private func swipeShowing() -> SwipedWord? {
        // Nothing swiped (always so with the switch off): the field isn't even read. With text selected,
        // a delete or an insert would replace the selection first, so nothing is treated as the word.
        guard composing.swiped != nil, host?.typingSelectedText?.isEmpty != false else { return nil }
        return composing.swipeShowing(textBefore: host?.typingContextBefore, editCount: editCount, field: host?.typingDocumentID)
    }

    /// A swiping finger lifted. True if a word was typed; false if none fitted (or the letter the key
    /// typed when the finger landed couldn't be taken back safely), and then the key has done, or does,
    /// exactly what a tap would. Nothing about the path or the word is logged: counts and a time only.
    /// Beta 56: `parts` when both thumbs swiped it, in the order they landed (`held` is the first of them).
    private func typeSwipe(_ held: TrackedTouch, parts: [ThumbPart] = []) -> Bool {
        guard let track = held.swipe, let swipeWords else { return false }
        // What the fingers' keys typed as they landed, before anything showed they were swiping.
        let landed = parts.isEmpty ? [held.typed].compactMap { $0 } : parts.compactMap(\.typed)
        let landedText = landed.map(\.text).joined()
        // Asked again at the lift: the field may have changed under the finger (a password field now).
        guard canSwipe, host?.typingDocumentID == held.swipeField else {
            stats.swipes.unread += 1
            return false
        }
        var context = host?.typingContextBefore
        // What was before the finger landed says which language is being written.
        let written = landed.isEmpty ? context : String((context ?? "").dropLast(landedText.count))
        // Beta 50: as a leaning, from what the last message was in and how much commoner each word is in one language.
        let lean = swipeLean.lean(before: written, table: nextTable) { swipeWords.languages(of: $0) }
        let prefer = abs(lean) < SwipeLean.clear ? nil : SwipeLean.language(lean)
        let habits = swipeHabits.gains
        let began = CACurrentMediaTime()
        // Beta 20: the words before say which word is meant ("yo" + the path of creo/creó: creo), and a word
        // just swiped at this spot and deleted isn't given first again. `spot`: the text the word will
        // follow, with the space the swipe puts in.
        let spot = written.map { SwipeText.needsSpace(before: $0) ? $0 + " " : $0 }
        let demoted = composing.deletedSwipes.demoted(before: spot, field: host?.typingDocumentID, editCount: editCount)
        // Beta 21: FUTO Swipe reads the path when it's picked and ready; otherwise the classic reader.
        var neural: (parts: SwipeNeural.Parts, emissions: [Float])?
        // Beta 56: each thumb's stroke read by itself.
        var strokes: [ThumbStroke] = []
        if !parts.isEmpty {
            guard let reader = swipeNeural, reader.words === swipeWords,
                  let read = Self.read(parts, with: reader.network, keys: swipeWords.keys) else {
                stats.swipes.networkFailed += 1
                stats.swipes.unread += 1
                return false
            }
            strokes = read
            neural = (reader, [])
            stats.swipes.byNetwork += 1
        } else if swipeEngine == .futo {
            if let parts = swipeNeural, parts.words === swipeWords {
                if let emissions = parts.network.emissions(track.timed) {
                    neural = (parts, emissions)
                    stats.swipes.byNetwork += 1
                } else {
                    stats.swipes.networkFailed += 1
                }
            } else {
                stats.swipes.networkNotReady += 1
            }
        }
        let bonus: [String: Float]
        var found: [SwipeCandidate]
        // Beta 35: the reader's own best word, without the words before (read only when they say something).
        var own: SwipeCandidate?
        if let neural {
            bonus = swipeContextBonus(before: spot, prefer: prefer, settings: NeuralSwipeSettings.context)
            // One search gives both: the words with the words before counted, and the swiped line's best without
            // them.
            let read = strokes.isEmpty
                ? neuralDecoder(neural.parts).decodeWithOwn(emissions: neural.emissions, frames: SwipeNetwork.frames,
                                                            limit: 6, bonus: bonus, demoted: demoted, lean: lean,
                                                            points: track.points, habits: habits)
                : neuralDecoder(neural.parts).decodeWithOwn(strokes: strokes, limit: 6, bonus: bonus, demoted: demoted, lean: lean,
                                                            habits: habits)
            found = read.found
            own = read.own
        } else {
            bonus = swipeContextBonus(before: spot, prefer: prefer)
            let decoder = SwipeDecoder(lexicons: [swipeWords] + (swipeOwn.map { [$0] } ?? []))
            found = decoder.decode(track.points, limit: 6, bonus: bonus, demoted: demoted, lean: lean, habits: habits)
            if !bonus.isEmpty { own = decoder.decode(track.points, limit: 1, demoted: demoted, lean: lean, habits: habits).first }
        }
        // Beta 35: the words before may only bring out a word that was swiped through at least the setting's share
        // of; otherwise the word of the line itself stays first.
        let effort = swipeEffort.settings
        func traced(_ path: [UInt8]) -> SwipeTraced.Share {
            parts.isEmpty ? SwipeTraced.share(track.points, path: path, keys: swipeWords.keys, radius: effort.radius, liftRadius: effort.liftRadius)
                : SwipeTraced.share(strokes: parts.map(\.track.points), path: path, keys: swipeWords.keys, radius: effort.radius,
                                    liftRadius: effort.liftRadius)
        }
        let kept = SwipeTraced.choose(found, own: own, demoted: demoted, keys: swipeWords.keys, settings: effort, share: traced)
        found = kept.found
        // The words before changed the word (exact now that the line's own best is read too).
        let byContext = own.map { found.first?.word.lowercased() != $0.word.lowercased() } ?? false
        stats.swipes.slowestMilliseconds = max(stats.swipes.slowestMilliseconds, (CACurrentMediaTime() - began) * 1000)
        guard let best = found.first else {
            stats.swipes.unread += 1
            return false
        }
        // Capitals as the keyboard was set when the finger landed.
        let capital = landed.first.map { $0.text != $0.text.lowercased() } ?? shift.isUppercase
        let allCapitals = capital && (shift.mode == .locked || shift.isHeld)
        if !landed.isEmpty {
            // The letter the key typed on landing goes first, but only if the field still shows exactly
            // what the key left. Otherwise it stays, and so does everything else.
            let edits = composing.takeBack(landed, editCount: editCount, field: host?.typingDocumentID, textBefore: context)
            guard !edits.isEmpty else {
                stats.swipes.letterStayed += 1
                return false
            }
            apply(edits)
            context = context.map { String($0.dropLast(landedText.count)) }
        }
        // From here the field is followed by what is put into it, not by reading it back: iOS may hand
        // the keyboard its copy of the field a moment late.
        editLog = []
        if swipeShowing() == nil { syncComposing(context) }
        if !composing.word.isEmpty || swipeShowing() != nil {
            // After a half-typed word: it ends as a space would end it (its fix included).
            endWord(with: " ")
        } else if SwipeText.needsSpace(before: context) {
            insertText(" ")
            composing.endWord()
        }
        let spaced = editLog ?? []
        editLog = nil
        let before = context.map { SwipeText.text($0, after: spaced) }
        // The space just put in may have started a sentence ("¿Cómo? " + a swipe).
        let starts = AutoCapitalization.shouldCapitalize(before: before, mode: host?.typingAutoCapMode ?? .sentences)
        let word = SwipeText.cased(best.word, capital: capital || starts, allCapitals: allCapitals)
        // The bar's two other places: first the words on the very same path ("perro" beside "pero":
        // no swipe can tell those apart), then the next best. The same word in another case isn't another.
        // Beta 20: a word just deleted here (held back) comes after all of them, its twin's place too.
        var alternatives: [String] = []
        // A word the lists flag as possibly offensive is never offered there.
        let others = found.dropFirst().filter { !$0.languages.contains(.flagged) }
        let fresh = others.filter { !demoted.contains($0.word.lowercased()) }
        let ordered = fresh.filter { $0.path == best.path } + fresh.filter { $0.path != best.path }
            + others.filter { demoted.contains($0.word.lowercased()) }
        for other in ordered {
            let cased = SwipeText.cased(other.word, capital: capital || starts, allCapitals: allCapitals)
            let lowered = cased.lowercased()
            if lowered != word.lowercased(), !alternatives.contains(where: { $0.lowercased() == lowered }) {
                alternatives.append(cased)
            }
        }
        alternatives = Array(alternatives.prefix(2))
        let shown = host?.typingContextBefore
        insertText(word)
        if held.shownAtOnce, !landed.isEmpty, let shown, let before,
           shown.suffix(ComposingSession.undoContext) == before.suffix(ComposingSession.undoContext),
           host?.typingContextBefore == shown {
            // This field showed the key's letter at once, showed exactly what we worked out just before
            // the word (so its copy is up to date, not a moment behind), and shows nothing new now: it
            // refused the word (a field that is full, most likely). Back to what a tap would have left:
            // our space goes, the key's letter returns. In any doubt the word counts as typed.
            if spaced.last == .insert(" "), shown.hasSuffix(" ") { apply([.deleteBackward(1)]) }
            insertText(landedText)
            composing.swipeOver()
            syncComposing(host?.typingContextBefore)
            stats.swipes.letterStayed += 1
            afterEdit()
            return false
        }
        if let next = host?.typingContextAfter?.first, next.isLetter || next.isNumber {
            // Text follows the cursor: a space keeps the word off it, and the word is then like any
            // other word in the middle of a text (no bar of its own, delete takes a character).
            insertText(" ")
            composing.swipeOver()
            composing.endWord()
        } else {
            composing.swipeTyped(SwipedWord(word: word, alternatives: alternatives, before: before, editCount: editCount,
                                            field: host?.typingDocumentID, heldBack: demoted, secondTry: !demoted.isEmpty,
                                            byContext: byContext, languages: best.languages, byThumbs: !parts.isEmpty))
        }
        if !parts.isEmpty { stats.swipes.thumbTyped += 1 }
        stats.swipes.typed += 1
        stats.swipes.typed(best.languages)
        if best.languages == .own, swipeHabits.words.contains(where: { $0.text == best.word }) { stats.swipes.onlyHis += 1 }
        if byContext { stats.swipes.changedByContext += 1 }
        if kept.keptToLine { stats.swipes.heldToLine += 1 }
        // Beta 35: how much of the typed word the finger traced (a count; the word and the path go nowhere).
        if let path = swipeWords.keys.path(for: best.word) {
            let share = traced(path)
            if share.first, share.last, share.traced == share.letters { stats.swipes.tracedAll += 1 }
            else if share.passes(effort.minimum) { stats.swipes.tracedEnough += 1 }
            else { stats.swipes.tracedLess += 1 }
        }
        if !demoted.isEmpty {
            stats.swipes.again += 1
            if composing.deletedSwipes.offered.contains(best.word.lowercased()) { stats.swipes.againOffered += 1 }
        }
        stats.words += 1
        learning.typedWord()
        if parts.isEmpty, SwipeDecoder.length(of: track.points) <= 2 { stats.swipes.short += 1 }
        lastSpaceAt = nil
        if page == .letters { shift.didType() }
        afterEdit()
        return true
    }

    // MARK: One word with both thumbs (beta 56)

    /// One finger's part of the word: its path, when it lifted, and what its key typed when it landed.
    private struct ThumbPart {
        let order: Int
        let track: SwipeTrack
        let isTap: Bool
        let lifted: TimeInterval
        let typed: TypedOnTouch?
        let finger: TrackedFinger

        init(_ held: TrackedTouch) {
            order = held.order
            track = held.swipe ?? SwipeTrack(start: KeyPoint(x: 0, y: 0))
            // A short slide (d-e-s, a-s) is letters too, though it never went far enough to start a swipe by itself.
            isTap = held.swipe.map { ThumbStroke.isTap($0.points) } ?? true
            lifted = max(held.liftedAt, held.swipe?.timed.last?.time ?? -1)
            typed = held.typed
            finger = TrackedFinger(held)
        }

        /// Letters tapped beside a finger that starts sliding at `time` are its word's only when they're few and just now.
        static func isTyping(_ parts: [ThumbPart], at time: TimeInterval) -> Bool {
            parts.count > 2 || parts.contains { $0.lifted < 0 || time - $0.lifted > 0.4 }
        }
    }

    /// The finger as it was (a class: a finger keeps the parts tapped beside it, and those are fingers too).
    private final class TrackedFinger {
        let held: TrackedTouch
        init(_ held: TrackedTouch) { self.held = held }
    }

    private struct ThumbWord {
        /// More strokes than any real word needs; past it a finger does nothing (each one is a run of the network).
        static let mostParts = 10
        /// The strokes that are over.
        var parts: [ThumbPart] = []
        let field: UUID?
    }

    private var twoThumbsReady: Bool {
        guard twoThumbsOn, swipeEngine == .futo, let swipeNeural else { return false }
        return swipeNeural.words === swipeWords && canSwipe
    }

    /// A finger landing on `key` while one other is on a letter: that one stays down as it is, for the two may be swiping one
    /// word. It's already swiping, or its letter went in as it landed (so there is nothing left for it to type).
    private func mayShareWord(with key: LaidOutKey, touchedAt: TimeInterval) -> Bool {
        guard key.isCharacter, touchedAt >= 0, twoThumbsReady else { return false }
        let others = tracked.values.filter { $0.key.kind != .shift }
        guard others.count == 1, let other = others.first, other.key.isCharacter, other.variants.isEmpty,
              let track = other.swipe, !track.isOver else { return false }
        return track.isSwipe || (other.actedOnTouch && other.typed != nil)
    }

    /// Every finger on a letter now swipes one word: none of them opens a menu, shows its pop-up or types by itself.
    private func beginThumbWord() {
        var word = ThumbWord(field: host?.typingDocumentID)
        for (id, held) in tracked where held.key.isCharacter {
            word.parts += held.tappedBeside
            tracked[id]?.tappedBeside = []
            tracked[id]?.inThumbWord = true
        }
        longPress?.timer.invalidate()
        longPress = nil
        popup.isHidden = true
        thumbWord = word
        stats.swipes.thumbWords += 1
    }

    /// A finger that only tapped lifted while another is down on a letter: kept with that one in case it starts swiping.
    private func passToOtherThumb(_ held: TrackedTouch) {
        guard twoThumbsReady, held.key.isCharacter, held.actedOnTouch, held.typed != nil, held.variants.isEmpty,
              let track = held.swipe, !track.isOver, !track.isSwipe,
              let other = tracked.first(where: { $0.value.key.isCharacter && $0.value.swipe?.isOver == false })?.key else { return }
        tracked[other]?.tappedBeside += held.tappedBeside + [ThumbPart(held)]
    }

    /// A key that isn't a letter was pressed with a thumb still down: the word ends as if every finger had lifted.
    private func finishThumbWord() {
        for id in heldInOrder() where tracked[id]?.inThumbWord == true { commit(id) }
    }

    /// The last thumb lifted.
    private func typeThumbWord() {
        guard let word = thumbWord else { return }
        thumbWord = nil
        let parts = word.parts.sorted { $0.order < $1.order }
        guard var first = parts.first?.finger.held else { return }
        stats.swipes.thumbStrokes += parts.count
        stats.swipes.thumbTaps += parts.filter(\.isTap).count
        first.swipeField = word.field
        guard !typeSwipe(first, parts: parts), page == .letters, host?.typingDocumentID == word.field else { return }
        // No word fits: every finger is the tap it landed as. The first ones typed their letters then.
        for part in parts where part.typed == nil {
            guard case .character(let character) = part.finger.held.key.kind else { continue }
            typeCharacter(shift.isUppercase ? character.uppercased() : character, origin: .touch(part.finger.held.point))
        }
    }

    /// Each stroke as the network reads it alone; nil when it fails on one (or a finger's times aren't known).
    private static func read(_ parts: [ThumbPart], with network: SwipeNetwork, keys: SwipeKeys) -> [ThumbStroke]? {
        var strokes: [ThumbStroke] = []
        for part in parts {
            guard let first = part.track.timed.first, first.time >= 0 else { return nil }
            if part.isTap {
                strokes.append(ThumbStroke(tapAt: first.point, from: first.time, until: part.lifted, keys: keys))
            } else {
                guard let emissions = network.emissions(part.track.timed),
                      let stroke = ThumbStroke(emissions: emissions, frames: SwipeNetwork.frames, track: part.track.timed,
                                               lifted: part.lifted) else { return nil }
                strokes.append(stroke)
            }
        }
        return strokes
    }

    /// The line for a finger that starts swiping: `trail`, or the other one while that is drawing the other thumb's.
    private func lineToDraw() -> SwipeTrailView {
        guard trail.isDrawing else { return trail }
        let other = otherTrail ?? SwipeTrailView()
        if otherTrail == nil {
            otherTrail = other
            insertSubview(other, aboveSubview: trail)
        }
        other.frame = trail.frame
        other.overrideUserInterfaceStyle = trail.overrideUserInterfaceStyle
        other.shape = trail.shape
        other.opacity = trail.opacity
        other.look = trail.look
        return other
    }

    /// Beta 20: what each word a swipe could mean gains from the words before it (`before`: the text the
    /// word will follow, its space in; nil when the field says nothing). Read from the next-word file and
    /// what was typed before, as the bar's next-word guesses are; nothing is kept.
    private func swipeContextBonus(before: String?, prefer: SwipeLanguages?,
                                   settings: SwipeContextSettings = SwipeContextSettings()) -> [String: Float] {
        guard let before, nextTable != nil || learnedLoaded else { return [:] }
        let language: WordLanguage? = prefer == .english ? .english : prefer == .spanish ? .spanish : nil
        return SwipeContextBonus.bonuses(after: NextWordContext.before(before), language: language, table: nextTable,
                                         learned: learned, day: LearnedWords.day(), settings: settings)
    }

    /// The bar was tapped while it showed a swiped word and what else the swipe could mean. The word
    /// itself: it stays, and a space follows (as for a typed word). Another: it takes the word's place.
    private func pickAfterSwipe(_ word: String, slot: SuggestionBarView.Slot, swiped: SwipedWord, context: String?) {
        if slot == .typed || word == swiped.word {
            insertText(" ")
            composing.swipeOver()
            composing.endWord()
            stats.kept += 1
            noteWordEnded(context.map { $0 + " " })
        } else {
            guard swiped.alternatives.contains(word) else {
                stats.wordTapsDropped += 1
                return scheduleSuggestionUpdate()
            }
            apply([.deleteBackward(swiped.word.count)])
            insertText(word)
            let before = context.map { String($0.dropLast(swiped.word.count)) }
            let languages = swipeWords?.languages(of: word) ?? .own
            // Beta 20: the word swapped away from counts as turned down here, should this one be deleted too.
            composing.swipeTyped(SwipedWord(word: word, alternatives: [swiped.word] + swiped.alternatives.filter { $0 != word },
                                            before: before, editCount: editCount, field: host?.typingDocumentID,
                                            heldBack: swiped.heldBack.union([swiped.word.lowercased()]),
                                            secondTry: swiped.secondTry, languages: languages))
            stats.swipes.swapped += 1
            stats.swipes.turnedDown(swiped.languages)
            if swiped.byThumbs { stats.swipes.thumbTurnedDown += 1 }
            stats.swipes.typed(languages)
            if swiped.byContext { stats.swipes.contextDeleted += 1 }
        }
        haptics.play(specialKey: true)
        lastSpaceAt = nil
        shift.didEdit()
        afterEdit()
    }

    private func afterEdit(updatingBar: Bool = true) {
        updateAutomaticCapitals()
        refreshKeyLabels()
        if updatingBar { scheduleSuggestionUpdate() }
    }

    private func apply(_ edits: [TextEdit]) {
        for edit in edits {
            switch edit {
            case .deleteBackward(let count):
                for _ in 0..<count { deleteBackwardOnce() }
            case .insert(let text):
                insertText(text)
            }
        }
    }

    private func insertText(_ text: String) {
        editCount += 1
        editLog?.append(.insert(text))
        host?.typingInsert(text)
    }

    private func deleteBackwardOnce() {
        editCount += 1
        editLog?.append(.deleteBackward(1))
        swipeLean.deletedOne()
        host?.typingDeleteBackward()
    }

    private func syncComposing(_ context: String?) {
        let before = composing.letters
        composing.sync(textBefore: context)
        if !before.isEmpty, composing.letters != before { stats.resyncs += 1 }
    }

    /// The bar is worked out after the key is handled, once per run of keys, so typing never waits
    /// for the dictionaries.
    private func scheduleSuggestionUpdate() {
        guard !suggestionUpdatePending else { return }
        suggestionUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.suggestionUpdatePending = false
            self.updateSuggestions()
        }
    }

    private func updateSuggestions() {
        guard !isClosed, barMode == .suggestions else { return }
        guard assistanceOn else { return suggestionBar.show(.empty) }
        let context = host?.typingContextBefore
        if let swiped = swipeShowing() {
            // The swiped word, and what else the swipe could have meant.
            stripKey = nil
            return suggestionBar.show(SuggestionStrip(typed: swiped.word, correction: nil, others: swiped.alternatives))
        }
        if composing.letters.isEmpty {
            // After a delete back into a word, the bar offers words for it.
            composing.sync(textBefore: context)
        } else if let context, WordRules.trailingWord(in: context) != composing.word {
            // The field changed under the word (the cursor moved): nothing to offer until the next key.
            return suggestionBar.show(.empty)
        }
        // Build 34: between words, guesses for the next one.
        if composing.letters.isEmpty {
            let shownBefore = nextShownFor
            let guesses = nextGuesses(context)
            if !guesses.isEmpty {
                if nextShownFor != shownBefore || !suggestionBar.showsNext { stats.nextWords.shown += 1 }   // once per place
                return suggestionBar.showNext(guesses)
            }
        }
        suggestionBar.show(currentStrip())
    }

    /// Build 34: up to three guesses for the word after the cursor, capitalised as the shift key now
    /// would (the start of a sentence), or none: guesses off, a field where autocorrect may not act, text
    /// selected, or the cursor right after a letter or mark.
    private func nextGuesses(_ context: String?) -> [String] {
        nextShownFor = nil
        guard nextWordsOn, host?.typingAllowsAutocorrect == true, host?.typingSelectedText?.isEmpty != false,
              let wordContext = NextWordContext.before(context) else { return [] }
        let language = NextWordGuesser.language(of: context, table: nextTable)
        // Before what was learned is read, `learned` holds only guesses forgotten since.
        var guesses = NextWordGuesser.guesses(for: wordContext, language: language, table: nextTable,
                                              learned: learned, day: LearnedWords.day())
        if shift.mode == .locked {
            guesses = guesses.map { $0.uppercased() }
        } else if shift.isUppercase {
            guesses = guesses.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        }
        nextShownFor = context.map { String($0.suffix(80)) } ?? ""
        return guesses
    }

    /// The bar for the word now being typed, worked out again only if something it depends on changed.
    private func currentStrip() -> SuggestionStrip {
        guard !isClosed, assistanceOn else { return .empty }
        let letters = composing.letters
        let word = composing.word
        let context = host?.typingContextBefore
        let before = context.map { WordRules.trailingWord(in: $0) == word ? String($0.dropLast(word.count)) : $0 }
        // Words picked up from the field (the cursor moved there) get suggestions but no automatic
        // change: only a word with at least one letter typed now is corrected by itself.
        let typedNow = letters.contains { $0.origin != .unknown }
        let rejected = keptWords.isEmpty ? composing.rejected : composing.rejected.union(keptWords)
        let key = StripKey(letters: letters, before: before.map { String($0.suffix(80)) },
                           autocorrect: autocorrectAllowed && typedNow, rejected: rejected,
                           level: CorrectionLevel.load(settings.defaults.string(forKey: CorrectionLevel.key)))
        if key == stripKey { return strip }
        if letters.isEmpty {
            strip = .empty
        } else {
            let started = CACurrentMediaTime()
            corrector.rules = key.level.rules
            strip = corrector.strip(for: letters, textBefore: before, autocorrect: key.autocorrect,
                                    rejected: rejected, writing: writing(word, after: before))
            stats.addStrip(milliseconds: (CACurrentMediaTime() - started) * 1000)
        }
        stripKey = key
        return strip
    }

    /// Beta 53: what the moment says about the word being typed: the language of this message and the one before, as for swipes;
    /// the words before it, the user's own pairs too; and how often the user has written it themselves.
    private func writing(_ word: String, after before: String?) -> WritingContext {
        // `stripKey` is nil when something those are worked out from has been read or changed since.
        if stripKey == nil || wordsBefore == nil || wordsBefore?.text != before || wordsBefore?.message != swipeLean.now {
            let lean = swipeLean.lean(before: before, table: nextTable) { listedLanguages(of: $0) }
            let prefer = abs(lean) < SwipeLean.clear ? nil : SwipeLean.language(lean)
            wordsBefore = WordsBefore(text: before, message: swipeLean.now, lean: lean,
                                      bonus: swipeContextBonus(before: before ?? "", prefer: prefer, settings: Autocorrector.contextSettings))
        }
        let uses = learningOn && learnedLoaded ? learned.words[word.lowercased()]?.uses.value(on: LearnedWords.day()) ?? 0 : 0
        return WritingContext(lean: wordsBefore?.lean, bonus: wordsBefore?.bonus, uses: uses, habits: swipeHabits.gains)
    }

    private func requestLexiconOnce() {
        guard !lexiconRequested, let host else { return }
        lexiconRequested = true
        host.typingRequestLexicon { [weak self] lexicon in
            guard let self else { return }
            self.iosLexicon = lexicon
            self.corrector.lexicon = lexicon.adding(self.ownWords)
            self.stripKey = nil
            self.host?.typingNote("Lexicon for suggestions: \(lexicon.knownWords.count) names, "
                                  + "\(lexicon.replacements.count) text replacements")
            self.scheduleSuggestionUpdate()
        }
    }

    // MARK: Pop-ups, accents, delete

    private func showPopup(for key: LaidOutKey) {
        guard let layout, case .character(let character) = key.kind else { return }
        popup.text = page == .letters && shift.isUppercase ? character.uppercased() : character
        popup.frame = layout.popupFrame(for: key)
        popup.isHidden = false
        bringSubviewToFront(popup)
    }

    private func scheduleAccentMenu(for key: LaidOutKey, touch id: ObjectIdentifier) {
        longPress?.timer.invalidate()
        longPress = nil
        // Beta 24: every letter has a hold menu (its symbol), not only the keys with accents.
        guard test == nil, !HoldSymbols.menu(for: key.id, uppercase: false).isEmpty else { return }
        if let held = tracked[id] { tracked[id]?.holdAnchor = held.latest ?? held.down }
        let hold = holdSeconds
        tracked[id]?.holdTime = hold
        tracked[id]?.holdDue = ProcessInfo.processInfo.systemUptime + hold
        waitForHold(of: key, touch: id, hold)
    }

    /// Beta 51: the user's hold time (the app's Keyboard tab). Read at each key, so a keyboard that's open follows the
    /// slider.
    private var holdSeconds: TimeInterval { TimeInterval(HoldTime.load(from: settings.defaults)) / 1000 }

    private func waitForHold(of key: LaidOutKey, touch id: ObjectIdentifier, _ seconds: TimeInterval) {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.showAccentMenu(for: key, touch: id)
        }
        RunLoop.main.add(timer, forMode: .common)
        longPress = (id, timer)
    }

    private func showAccentMenu(for key: LaidOutKey, touch id: ObjectIdentifier) {
        longPress = nil
        guard var held = tracked[id], held.key.id == key.id, !held.crossed, let layout else { return }
        // Beta 24 (every letter has a menu now): a finger that has moved more than a third of a key since its
        // key's timer started is starting a swipe or a slide, not holding (keys waiting for the lift restart the
        // timer on each key they slide to, so it's measured from there).
        let anchor = held.holdAnchor ?? held.down
        if let latest = held.latest,
           hypot(latest.x - anchor.x, latest.y - anchor.y) > Self.holdSlop * layout.metrics.pitch {
            stats.holdMenusSkippedMoving += 1
            return
        }
        // Beta 51: with a short hold time a swipe may still be on its key now, but it's on its way: the menu waits until the
        // finger rests, and a swipe has moved too far by then.
        let now = ProcessInfo.processInfo.systemUptime
        if let more = HoldTime.wait(over: now - held.holdDue, resting: now - held.restingSince) {
            return waitForHold(of: key, touch: id, more)
        }
        // A key that typed on touch offers its accents in the case it typed (shift is used up by then);
        // otherwise worked out now, not when the key went down: shift may have been pressed meanwhile.
        let uppercase = held.typed.map { $0.text != $0.text.lowercased() } ?? (page == .letters && shift.isUppercase)
        let variants = HoldSymbols.menu(for: key.id, uppercase: uppercase)
        guard !variants.isEmpty else { return }
        if held.actedOnTouch {
            // An accent would replace the letter the key typed: offered only if that can still happen.
            guard let typed = held.typed,
                  typed.stillShows(textBefore: host?.typingContextBefore, editCount: editCount,
                                   field: host?.typingDocumentID) else {
                // Beta 51: with a short hold time iOS may not have shown the letter yet: asked again until 0.4 s
                // after the finger landed, what every hold took before.
                if let typed = held.typed, typed.editCount == editCount, now - held.landedAt < 0.4 {
                    return waitForHold(of: key, touch: id, 0.05)
                }
                stats.accentMenusWithheld += 1
                // Nothing else typed, the same field, and 0.4 s on the field's text still doesn't end with
                // the letter: it shows the keyboard no text, or it's full. Keys with accents wait for the
                // lift there (until the field changes or the keyboard opens again).
                if let typed = held.typed, typed.editCount == editCount, typed.field == host?.typingDocumentID,
                   host?.typingContextBefore?.hasSuffix(typed.text) != true, !fieldHidesTyping,
                   !AccentVariants.variants(for: key.id, uppercase: false).isEmpty {
                    fieldHidesTyping = true
                    stats.fieldsHidingTyping += 1
                }
                return
            }
        }
        held.variants = variants
        held.cells = layout.variantCells(for: key, count: variants.count)
        held.selected = 0
        held.menuAt = held.latest ?? held.down
        held.swipe?.end()   // choosing an accent, not swiping
        tracked[id] = held
        popup.isHidden = true
        accentMenu.show(variants, cells: held.cells, selected: 0)
        bringSubviewToFront(accentMenu)
        haptics.play(specialKey: false)
        stats.holdMenus += 1
    }

    /// Beta 55: return held shows the emoji in a bubble over it, and lifting opens the panel.
    private func scheduleEmojiBubble(touch id: ObjectIdentifier) {
        longPress?.timer.invalidate()
        longPress = nil
        guard test == nil else { return }
        let hold = HoldTime.onReturn(holdSeconds)
        tracked[id]?.holdTime = hold
        let timer = Timer(timeInterval: hold, repeats: false) { [weak self] _ in self?.showEmojiBubble(touch: id) }
        RunLoop.main.add(timer, forMode: .common)
        longPress = (id, timer)
    }

    /// Unlike a letter's symbols it doesn't wait for a finger that drifts a little: that one would send on lifting instead.
    private func showEmojiBubble(touch id: ObjectIdentifier) {
        if longPress?.touch == id {
            longPress?.timer.invalidate()
            longPress = nil
        }
        guard var held = tracked[id], held.key.kind == .returnKey, held.variants.isEmpty, !held.slidFar, test == nil, !keysCovered,
              keyCover == nil, let layout else { return }
        held.variants = [KeyboardLook.emojiSymbol]
        held.cells = layout.variantCells(for: held.key, count: 1)
        held.selected = 0
        held.menuAt = held.latest ?? held.down
        tracked[id] = held
        accentMenu.show([.symbol(KeyboardLook.emojiSymbol, size: 24)], cells: held.cells, selected: 0)
        bringSubviewToFront(accentMenu)
        haptics.play(specialKey: true)
        stats.returnHolds += 1
    }

    /// Holding delete: after 0.5 s it repeats ten times a second.
    private func startDeleteRepeat() {
        stopDeleteRepeat()
        let wait = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self else { return }
            let again = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.repeatDelete() }
            RunLoop.main.add(again, forMode: .common)
            self.deleteTimer = again
        }
        RunLoop.main.add(wait, forMode: .common)
        deleteTimer = wait
    }

    private func stopDeleteRepeat() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    // MARK: Build 32: the space bar's cursor pad, delete's slide

    /// A delete by delete's own finger (its first one, or a repeat): its edits are kept, so a slide can put
    /// back exactly what the press took.
    private func pressDelete(_ id: ObjectIdentifier?, isRepeat: Bool) {
        let outer = editLog
        editLog = []
        deleteOnce(isRepeat: isRepeat)
        let made = editLog ?? []
        editLog = outer.map { $0 + made }
        if let id { tracked[id]?.pressEdits += made }
    }

    private func repeatDelete() {
        pressDelete(tracked.first { $0.value.key.kind == .delete && !$0.value.sliding }?.key, isRepeat: true)
    }

    /// The space bar held down this long becomes the cursor pad (Apple's keyboard, and Raycast's).
    private func scheduleCursorPad(touch id: ObjectIdentifier) {
        guard test == nil, tracked[id]?.key.kind == .space, !UIAccessibility.isVoiceOverRunning else { return }
        longPress?.timer.invalidate()
        let timer = Timer(timeInterval: holdSeconds, repeats: false) { [weak self] _ in
            self?.startCursor(touch: id)
        }
        RunLoop.main.add(timer, forMode: .common)
        longPress = (id, timer)
    }

    private func startCursor(touch id: ObjectIdentifier) {
        longPress = nil
        // Still the space bar, alone on the keys, nothing over them.
        guard var held = tracked[id], held.key.kind == .space, tracked.count == 1, test == nil, !keysCovered,
              keyCover == nil else { return }
        // (Beta 51: the space it typed on landing stays until the cursor moves or the finger lifts, `takeBackHeldSpace`: with
        // a short hold time this may still be a tap.)
        let at = held.latest ?? held.down
        held.cursor = CursorDrag(x: Double(at.x), time: ProcessInfo.processInfo.systemUptime)
        held.padAt = at.x
        tracked[id] = held
        stats.gestures.cursorPads += 1
        keyViews[held.key.id]?.isPressed = false
        popup.isHidden = true
        setKeysBlank(true)
        haptics.play(specialKey: true)
    }

    /// Beta 51: the space bar's finger opened the cursor pad, but so soon after landing, and with the cursor where it was, that
    /// it may be a slow tap (`HoldTime.tap`).
    private func isTapSoFar(_ held: TrackedTouch) -> Bool {
        let down = held.touchedAt >= 0 && held.liftedAt >= 0 ? held.liftedAt - held.touchedAt : ProcessInfo.processInfo.systemUptime - held.landedAt
        return !held.cursorMoved && down < HoldTime.tap
    }

    /// Beta 51: the pad's finger is gone without a lift (iOS took the touch, or its end was never seen): the space it typed on
    /// landing goes, as at a lift, unless it may still have been a tap.
    private func endPadWithoutLift(_ id: ObjectIdentifier) {
        guard var held = tracked[id], held.cursor != nil, !held.cursorMoved, !isTapSoFar(held) else { return }
        takeBackHeldSpace(&held)
        tracked[id] = held
    }

    /// The space the bar typed on landing goes, with its double-space period or the correction it made: Apple's
    /// keyboard types the space only on the lift, so a held one types none.
    private func takeBackHeldSpace(_ held: inout TrackedTouch) {
        if let typed = held.typed {
            let edits = composing.takeBackAll(typed, editCount: editCount, field: host?.typingDocumentID,
                                              textBefore: host?.typingContextBefore)
            if edits.isEmpty {
                stats.gestures.cursorSpacesKept += 1
            } else {
                apply(edits)
                // Text was selected when the space landed and the space replaced it: it comes back.
                if let selected = held.selectedAtLanding { insertText(selected) }
            }
        }
        held.typed = nil
        held.selectedAtLanding = nil
        lastSpaceAt = nil
    }

    /// Sideways only, a character per step (see `CursorDrag`), never past the text the field shows.
    private func moveCursor(_ id: ObjectIdentifier, to raw: CGPoint) {
        guard let waiting = tracked[id], var drag = waiting.cursor, let layout else { return }
        if !waiting.cursorMoved {
            // Beta 51: a slow tap rolls a little: nothing moves before the finger has clearly slid, or it can't be a tap any more.
            if isTapSoFar(waiting), abs(raw.x - waiting.padAt) < Self.holdSlop * layout.metrics.pitch { return }
            // The space it typed goes first, and iOS may not have shown it yet: tried again at the next move, for 0.4 s.
            if let typed = waiting.typed, typed.editCount == editCount, ProcessInfo.processInfo.systemUptime - waiting.landedAt < 0.4,
               !typed.stillShows(textBefore: host?.typingContextBefore, editCount: editCount, field: host?.typingDocumentID) { return }
        }
        let steps = drag.move(toX: Double(raw.x), at: ProcessInfo.processInfo.systemUptime)
        tracked[id]?.cursor = drag
        guard steps != 0, var held = tracked[id] else { return }
        if !held.cursorMoved {
            takeBackHeldSpace(&held)
            held.cursorMoved = true
            tracked[id] = held
        }
        let before = host?.typingContextBefore, after = host?.typingContextAfter
        let move = CursorDrag.clamp(steps, before: before, after: after)
        if move != steps {
            drag.dropRemainder()
            tracked[id]?.cursor = drag
        }
        guard move != 0 else { return }
        editCount += 1   // the text around the cursor changed: nothing typed before may be taken back now
        host?.typingMoveCursor(by: move)
        stats.gestures.cursorMoves += 1
        stats.gestures.cursorCharacters += abs(move)
        // Counted only: whether the keyboard's copy of the field showed the cursor's new place at once.
        if let before, move < 0 || after != nil {
            let expected = move < 0 ? String(before.dropLast(-move)) : before + (after?.prefix(move) ?? "")
            stats.gestures.cursorChecked += 1
            if host?.typingContextBefore.map({ String($0.suffix(24)) }) == String(expected.suffix(24)) {
                stats.gestures.cursorShownAtOnce += 1
            }
        }
    }

    private func endCursor() {
        setKeysBlank(false)
        // The cursor is somewhere else: the word there is read from the field when typing goes on.
        composing.endWord()
        composing.swipeOver()
        lastSpaceAt = nil
        shift.didEdit()
        stripKey = nil
        afterEdit()
    }

    /// While the space bar is the cursor pad, every key shows blank, as on Apple's keyboard.
    private func setKeysBlank(_ blank: Bool) {
        UIView.animate(withDuration: 0.15) {
            self.keyViews.values.forEach { $0.isBlank = blank }
        }
    }

    /// Delete may slide: not in the tap test or with VoiceOver, and not in a field that hides its text (a
    /// slide must see the words it takes, to put them back).
    private func canSlide(_ held: TrackedTouch) -> Bool {
        test == nil && !held.slideBlocked && !fieldHidesTyping && !UIAccessibility.isVoiceOverRunning
    }

    /// Delete slid left takes whole words away, a word per step; back right puts them back, the last first.
    private func slideDelete(_ id: ObjectIdentifier, to raw: CGPoint, pitch: CGFloat) {
        guard var held = tracked[id] else { return }
        let words = WordDelete.words(slidLeft: Double((held.slideOrigin ?? held.down.x) - raw.x), pitch: Double(pitch),
                                     now: held.slideWords)
        var changed = false
        if !held.sliding {
            guard words > 0, let before = host?.typingContextBefore,
                  !before.isEmpty || held.pressBefore?.isEmpty == false else { return }
            held.sliding = true
            stopDeleteRepeat()
            startSlideLook(held)
            stats.gestures.slides += 1
            // The press's own deletes were the start of the first word: the rest of it goes now, and sliding back
            // puts all of it back, so the text is again as it was before delete landed.
            if let (word, rest) = pressWord(held), let pressBefore = held.pressBefore {
                for _ in 0..<rest { deleteBackwardOnce() }
                held.wordsTaken = [word]
                held.slideText = String(pressBefore.dropLast(word.count))
                stats.gestures.wordsTaken += 1
                changed = true
            } else if let pressBefore = held.pressBefore {
                // What the press did (a correction undone, repeats past a word) stays done; the text it left is
                // still known, so the first word is checked against the field's copy too.
                held.slideText = WordDelete.replay(held.pressEdits, on: pressBefore)
            }
        }
        held.slideWords = words
        var ranOut = false
        while held.wordsTaken.count < words {
            // What's before the cursor: the keyboard's own reckoning, checked against the field's copy. If the
            // copy doesn't show the last word gone yet, no word is taken this time (the next move tries again):
            // a word worked out from a stale copy would delete the wrong letters.
            let fresh = host?.typingContextBefore ?? ""
            var known = fresh
            if let reckoned = held.slideText {
                let tail = String(reckoned.suffix(24))
                guard fresh.hasSuffix(tail) || (fresh.count < tail.count && tail.hasSuffix(fresh)) else {
                    stats.gestures.slideWaited += 1
                    break
                }
                if fresh.count < reckoned.count { known = reckoned }   // the field shows less than is known
            }
            let count = WordDelete.lastWordLength(in: known)
            guard count > 0 else {
                ranOut = true   // nothing more before the cursor
                break
            }
            held.wordsTaken.append(String(known.suffix(count)))
            for _ in 0..<count { deleteBackwardOnce() }
            known.removeLast(count)
            held.slideText = known
            stats.gestures.wordsTaken += 1
            changed = true
            // Counted only: whether the keyboard's copy of the field showed the word gone at once.
            stats.gestures.slideChecked += 1
            if host?.typingContextBefore.map({ String($0.suffix(24)) }) == String(known.suffix(24)) {
                stats.gestures.slideShownAtOnce += 1
            }
        }
        if ranOut {
            // The text ran out: the steps start again from here, so turning back brings the last word back at once.
            held.slideWords = held.wordsTaken.count
            held.slideOrigin = held.wordsTaken.isEmpty
                ? raw.x : raw.x + CGFloat(WordDelete.boundary(held.wordsTaken.count, pitch: Double(pitch))) + 2
        }
        while held.wordsTaken.count > words, let word = held.wordsTaken.popLast() {
            insertText(word)   // as it was: no autocorrect
            if let reckoned = held.slideText { held.slideText = reckoned + word }
            stats.gestures.wordsPutBack += 1
            changed = true
        }
        tracked[id] = held
        if changed {
            haptics.play(specialKey: true)
            // The word being typed is gone or back: the bar follows the text, not the word it had.
            composing.endWord()
            composing.swipeOver()
            stripKey = nil
            scheduleSuggestionUpdate()
        }
        layoutSlideBand(for: held.key, fingerX: raw.x)
    }

    /// The first word, if the press's own edits were plain deletes (not a correction undone) that the field
    /// shows, and no more than that word: its whole text, and how much of it is still before the cursor.
    private func pressWord(_ held: TrackedTouch) -> (word: String, rest: Int)? {
        var deleted = 0
        for edit in held.pressEdits {
            guard case .deleteBackward(let count) = edit else { return nil }
            deleted += count
        }
        guard deleted > 0, let before = held.pressBefore, before.count >= deleted,
              let now = host?.typingContextBefore,
              now.hasSuffix(String(before.dropLast(deleted).suffix(24))) else { return nil }
        let first = WordDelete.lastWordLength(in: before)
        guard first >= deleted else { return nil }   // repeats took more than a word: that stays gone
        return (String(before.suffix(first)), first - deleted)
    }

    private func startSlideLook(_ held: TrackedTouch) {
        guard let keyView = keyViews[held.key.id] else { return }
        keyView.isDestructive = true
        slideBand.clear()   // nothing from the last slide (a slide begun while the last one finishes)
        if slideBand.sitsBehindKeys, let lowest = keyViews.values.compactMap({ subviews.firstIndex(of: $0) }).min() {
            insertSubview(slideBand, at: lowest)   // behind every key: it shows around the keys it passes
        } else {
            insertSubview(slideBand, belowSubview: keyView)   // over the keys it passes, under the delete key
        }
        addSubview(slideBand.overlay)   // the words and the count, above every key
        popup.isHidden = true
    }

    /// The band from the finger to the delete key, and what the look puts over the keys (`DeleteSlideArt`).
    private func layoutSlideBand(for key: LaidOutKey, fingerX: CGFloat) {
        guard let held = tracked.values.first(where: { $0.key.id == key.id && $0.sliding }), let layout else { return }
        let frame = key.frame
        let left = max(0, min(fingerX - frame.height / 2, frame.minX))
        let passed = layout.keys.filter {
            $0.id != key.id && abs($0.frame.midY - frame.midY) < 1 && $0.frame.maxX > left && $0.frame.minX < frame.minX
        }.map(\.frame)
        // The middle of the gaps under and over delete's row (or just past the key, at the keyboard's edge).
        let below = layout.keys.map(\.frame.minY).filter { $0 > frame.maxY }.min()
        let above = layout.keys.map(\.frame.maxY).filter { $0 < frame.minY }.max()
        slideBand.update(SlideGeometry(
            key: frame, fingerX: fingerX, origin: held.slideOrigin ?? held.down.x, pitch: layout.metrics.pitch,
            gapBelow: below.map { (frame.maxY + $0) / 2 } ?? frame.maxY + 4,
            gapAbove: above.map { (frame.minY + $0) / 2 } ?? frame.minY - 4,
            passed: passed, words: held.wordsTaken, keyboard: bounds, traits: KeyboardLook.keysTraits(traitCollection), panel: traitCollection))
    }

    private func endSlide(_ held: TrackedTouch) {
        keyViews[held.key.id]?.isDestructive = false
        slideBand.finish()   // beta 44: the look destroys the words its own way, then takes all it drew away
        composing.endWord()
        composing.swipeOver()
        lastSpaceAt = nil
        shift.didEdit()
        stripKey = nil
        afterEdit()
    }

    // MARK: Tap test

    private func startTest() {
        dropAllTouches()
        shift = ShiftState()
        page = .letters
        layout = nil
        setNeedsLayout()
        layoutIfNeeded()
        test = TapTestSession(startedAt: Date())
        testLayout = layout
        showBar(.test)
    }

    /// One test tap: where the finger came down, and the key there (nil for the bar).
    private func recordTestTap(hit: LaidOutKey?, at point: CGPoint) {
        guard var run = test, let testLayout else { return }
        let outcome = run.record(hit: hit, point: point, in: testLayout)
        test = run
        switch outcome {
        case .next?:
            showBar(.test)
        case .finished?:
            finishTest(completed: true)
        case .stoppedForRealTyping?:
            finishTest(completed: false, note: "Stopped: 5 misses in a row look like real typing, so those taps weren't kept.")
        case nil:
            finishTest(completed: false)
        }
    }

    /// Ends the test: saves it if it finished or has at least 10 taps, turns the tap fix on if it
    /// has enough letter taps, and shows the summary (or why it stopped) in the bar.
    private func finishTest(completed: Bool, note: String? = nil) {
        guard var run = test else { return }
        test = nil
        // Fingers still down were tapping the test: lifting them must not type into the app.
        dropAllTouches()
        let measured = testLayout
        testLayout = nil
        updateAutomaticCapitals()
        refreshKeyLabels()
        guard let measured, let records = run.recordsToSave(completed: completed) else {
            return showBar(note.map { .summary($0) } ?? .suggestions)
        }
        let summary = TapTestSummary(records: records, keySize: keySize.rawValue,
                                     keyHeight: Double(measured.metrics.keyHeight))
        host?.typingTestEnded(TapTestFile(build: build, startedAt: run.startedAt, finishedAt: Date(), completed: completed,
                                          layout: measured, summary: summary, records: records))
        var line = note ?? summary.barLine
        if let made = TapCalibration(records: records, viewWidth: Double(measured.metrics.width)) {
            // For the width it was measured at; in use now if the keyboard is still that wide.
            made.save(for: keySize, width: measured.metrics.width, splitKeyWidth: measured.metrics.splitKeyWidth,
                      to: defaults)
            loadCalibration(for: layout?.metrics ?? currentMetrics())
            line += " Tap fix on."
            host?.typingNote(String(format: "Tap fix saved for key size %d at %.0f pt wide%@: %d letter taps, %+.0f%% down, "
                                    + "%+.0f%% / %+.0f%% right (left / right half)", keySize.rawValue,
                                    measured.metrics.width, measured.metrics.isSplit ? ", split" : "", made.taps,
                                    made.dy * 100, made.dxLeft * 100, made.dxRight * 100))
        } else if calibration == nil {
            line += " The tap fix needs \(TapCalibration.minimumTaps) letter taps."
        }
        showBar(.summary(line))
    }

    // MARK: Dictation

    private func refreshMic() {
        suggestionBar.showsMic = host?.typingAllowsDictation ?? false
        suggestionBar.showsHotKeys = host?.typingDictionaryAvailable ?? false   // beta 25: Full Access
    }

    /// The mic was tapped: the mic and the speech engine (ElevenLabs with a key, else Apple's) start, the
    /// bar becomes the dictation bar, and the keys are covered until the dictation ends.
    private func startDictation() {
        guard dictation == nil, test == nil, !keysCovered, !isClosed,
              let host, host.typingAllowsDictation else { return }
        stopDeleteRepeat()
        dropAllTouches()
        sounds.rest()   // beta 45: the mic opens in a moment, and waits for this (`HushedRecorder`)
        let saved = defaults.string(forKey: Self.dictationLanguageKey).flatMap(DictationLanguage.init(rawValue:))
        var parts = host.typingDictationParts(in: self)
        parts.recorder = HushedRecorder(parts.recorder, player: sounds)
        // The languages picked in the settings (build 15): with one picked, that is the language, whatever
        // was used last, and the bar's ES/EN pill is gone.
        let languages = host.typingDictationLanguages
        dictationLanguages = languages
        dictationHearsBoth = parts.hearsBothLanguages || languages.only != nil
        let session = DictationSession(language: languages.starting(saved: saved), parts: parts)
        session.onChange = { [weak self] in self?.dictationChanged() }
        session.onEnd = { [weak self] end in self?.dictationEnded(end) }
        dictation = session
        showDictation()
        haptics.play(specialKey: true)
        // With the memory so far: a peak that rises between this line and the dictation's last line
        // belongs to this dictation (the peak is the keyboard's since it started, emoji panel included).
        host.typingNote("Dictation started (\(session.language.rawValue), languages: \(languages.rawValue))" + Self.memoryNote())
        dictationWatch = FootprintWatch()
        session.start()
    }

    /// The dictation's bar and look, and the cover that keeps taps off the keys.
    private func showDictation() {
        let bar = DictationBarView()
        bar.side = suggestionBar.side   // build 29: out at the sides over split keys
        bar.hearsBothLanguages = dictationHearsBoth
        bar.onCancel = { [weak self] in self?.cancelDictation("cancel tapped") }
        bar.onDone = { [weak self] in self?.dictation?.finish() }
        bar.onLanguage = { [weak self] in
            guard let self, self.dictationLanguages.only == nil else { return }
            self.dictation?.switchLanguage()
        }
        addSubview(bar)
        dictationBar = bar
        let cover = KeyCoverView()
        cover.backgroundColor = .clear   // build 20: it only stops taps; the keys fade themselves
        addSubview(cover)
        keyCover = cover
        startDictationArt(under: bar)
        // No level bars and no spinner, with a look or with Plain. `dictationArt != nil` here brings them back for Plain.
        bar.middleEmpty = true
        updateKeyFade()
        showBar(.dictation)
        dictationChanged()
        setNeedsLayout()
        layoutIfNeeded()
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: .NSExtensionHostDidEnterBackground, object: nil, queue: .main
        ) { [weak self] _ in
            self?.cancelDictation("the app went to the background")
        }
    }

    /// The bar, the cover and the background check go; the keys come back.
    private func hideDictation() {
        dictationBar?.removeFromSuperview()
        dictationBar = nil
        keyCover?.removeFromSuperview()
        keyCover = nil
        updateKeyFade()
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
    }

    // MARK: The phone turned while dictating

    /// The keyboard closes with a dictation running. iOS also does that to turn the screen, and then this keyboard is back in
    /// a moment: the mic goes off, what was heard is written meanwhile, and the host keeps it till then (`KeptDictation`).
    /// With nothing heard yet, or the field already gone, it ends here as it always did.
    private func handOverDictation() {
        guard let session = dictation else { return }
        guard session.phase != .starting, let host, let field = host.typingDocumentID, field == documentID else {
            return cancelDictation("the keyboard closed")
        }
        session.onChange = nil
        session.onEnd = nil
        session.finish()
        let kept = KeptDictation(session, languages: dictationLanguages, hearsBothLanguages: dictationHearsBoth, field: field,
                                 watch: dictationWatch)
        dictation = nil
        dictationWatch = nil
        hideDictation()
        showBar(.suggestions)   // this screen may be used again before it finished closing, with the dictation dropped
        host.typingKeepDictation(kept)
    }

    /// The keyboard is back from the turn, opening: the dictation shows again, writing, with the keys covered as before. Its
    /// text waits for `dictationMayType`, once the keyboard is on screen.
    func takeUp(_ kept: KeptDictation, watch: FootprintWatch?) {
        guard dictation == nil, test == nil, !isClosed else { return kept.session.cancel(reason: "the keyboard closed") }
        dictation = kept.session
        dictationWatch = watch
        dictationLanguages = kept.languages
        dictationHearsBoth = kept.hearsBothLanguages
        kept.session.onChange = { [weak self] in self?.dictationChanged() }
        showDictation()
    }

    /// The keyboard is on screen: a dictation taken up after a turn types its text now, or as soon as it's written.
    func dictationMayType() {
        guard let dictation, dictation.onEnd == nil else { return }
        dictation.onEnd = { [weak self] end in self?.dictationEnded(end) }
    }

    /// Ends the dictation with nothing typed, also one taken up after a turn that nobody listens to yet.
    private func cancelDictation(_ reason: String) {
        dictation?.cancel(reason: reason)
        dictationMayType()
    }

    /// Build 20: the keys fade while the dictation's cover is up, and come back when it goes. Faded, each
    /// key is kept as one picture (rasterized): the bars move every frame while somebody talks, and a key
    /// faded as a group would otherwise be drawn off-screen again for every frame.
    private func updateKeyFade() {
        keyViews.values.forEach { updateKeyFade($0) }
        lightsView?.alpha = keyCover != nil ? dictatingKeyAlpha : 1   // beta 17: the light fades with them
    }

    /// Beta 22: under a dictation look the keys fade almost away.
    private var dictatingKeyAlpha: CGFloat {
        KeyboardLook.dictatingKeyAlpha(underLook: dictationArt != nil, on: traitCollection)
    }

    private func updateKeyFade(_ view: KeyCapView) {
        let faded = keyCover != nil
        view.alpha = faded ? dictatingKeyAlpha : 1
        view.layer.rasterizationScale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        view.layer.shouldRasterize = faded
    }

    private func dictationChanged() {
        guard let dictation else { return }
        dictationBar?.show(phase: dictation.phase, language: dictation.language, level: dictation.level)
        if dictation.phase != .starting, !dictationArtLit, let view = dictationArtView {
            dictationArtLit = true
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                view.alpha = 1
            }
        }
        if let dictationArt {
            switch dictation.phase {
            case .listening:
                // The level comes about 10 times a second; other changes (the language) don't count as one.
                let now = CACurrentMediaTime()
                if now - dictationArtFedAt >= 0.08 {
                    dictationArtFedAt = now
                    dictationArt.heard(dictation.level)
                }
            case .finishing, .ended:   // (ended: after a turn, its text waits for the keyboard to be on screen)
                dictationArt.startWriting()
            default:
                break
            }
        }
    }

    // MARK: Beta 22: the dictation's look

    private func startDictationArt(under bar: UIView) {
        dropDictationArt()
        let look = DictationLook.load(settings.defaults.string(forKey: SettingsStore.Key.dictationLook))
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        guard let art = DictationArtworks.make(look, dark: traitCollection.userInterfaceStyle == .dark, scale: scale,
                                               reduceMotion: DictationArt.reduceMotionForChecks ?? UIAccessibility.isReduceMotionEnabled)
        else { return }
        let view = DictationArtHostView(frame: bounds)
        view.layer.addSublayer(art.root)
        insertSubview(view, belowSubview: bar)
        dictationArt = art
        dictationArtView = view
        dictationArtFedAt = 0
        dictationArtLit = false
        layoutDictationArt()
        // It comes up over a quarter of a second, as the keys fade: dim until the mic is on (`dictationChanged`).
        view.alpha = 0
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            view.alpha = Self.dictationArtWaiting
        }
    }

    /// Beta 47: a look is drawn for light or for dark, so it's made again when that changes under a dictation: the phone turning at
    /// sunset, or a dictation taken up by a keyboard that iOS tells only while it opens. It goes on in the phase it was in.
    private func turnDictationArt() {
        guard let dictationArt, let dictationBar, dictation != nil,
              dictationArt.dark != (traitCollection.userInterfaceStyle == .dark) else { return }
        startDictationArt(under: dictationBar)
        dictationChanged()
    }

    private func layoutDictationArt() {
        // Once the dictation is over the look only fades out (0.3 s): laid out again then, without the bar, it would
        // start over (the ES/EN pill no longer known moves the bar's middle).
        guard dictation != nil, let dictationArt, let dictationArtView, bounds.width > 0 else { return }
        dictationArtView.frame = bounds
        let bar = suggestionBar.frame, top = bar.maxY
        // Beta 22: where the dictation bar's buttons will be (it may not be laid out yet). Its middle is empty under a
        // look (no level bars, no spinner), so the look gets no middle to keep off: it fills it.
        let room = DictationBarView.room(width: bar.width, height: bar.height, side: suggestionBar.side,
                                         showsLanguage: dictationBar?.showsLanguage ?? true, scale: traitCollection.displayScale)
        dictationArt.layout(DictationStage(bounds: bounds, bar: bar,
                                           keys: CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top),
                                           side: suggestionBar.side, middle: nil,
                                           buttonsLeft: bar.minX + room.buttonsLeft, buttonsRight: bar.minX + room.buttonsRight))
    }

    /// The dictation ended: a last surge for typed text, then the look fades out (the text never waits for it).
    private func endDictationArt(typed: Bool) {
        guard let art = dictationArt, let view = dictationArtView, !isClosed else { return dropDictationArt() }
        art.land(typed: typed)
        UIView.animate(withDuration: 0.3, delay: typed ? 0.12 : 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            view.alpha = 0
        } completion: { [weak self] _ in
            guard let self, self.dictationArt === art else { return }
            self.dropDictationArt()
        }
    }

    /// Gone at once.
    private func dropDictationArt() {
        dictationArt?.stop()
        dictationArt = nil
        dictationArtView?.removeFromSuperview()
        dictationArtView = nil
    }

    /// The bar and the cover go; the text (if any) is typed; a failure is shown on the bar until the next key.
    private func dictationEnded(_ end: DictationEnd) {
        dictation = nil
        endDictationArt(typed: end.text != nil)
        hideDictation()
        // Build 36: with ElevenLabs+, Parakeet may have written the text while ElevenLabs refused the key or ran
        // out of credits: the bar says so after typing, so it's never hidden.
        var message = end.failure?.message ?? end.notice.map { "Parakeet wrote it. " + $0 } ?? end.warning
        // The language is kept for next time only once its engine got going. A language whose model this
        // keyboard can't use must never become the one every tap starts in: it would fail before the ES/EN
        // pill could be reached. With its model missing, the next tap tries the other language.
        let language = end.report.language
        if end.report.engine != nil {
            defaults.set(language.rawValue, forKey: Self.dictationLanguageKey)
        } else if end.failure?.code == "notInstalled", dictationLanguages.allows(language.other) {
            // (Never to a language the settings leave out.)
            defaults.set(language.other.rawValue, forKey: Self.dictationLanguageKey)
            message = (message ?? "") + " Next tap: \(language.other.name)."
        }
        let watched = dictationWatch?.stop()
        dictationWatch = nil
        host?.typingNote(end.report.line + Self.memoryNote() + Self.peakNote(watched))
        if let text = end.text, !isClosed {
            haptics.play(specialKey: true)
            typeDictated(text)
        }
        if let message, !isClosed {
            showBar(.summary(message))
        } else {
            showBar(.suggestions)
        }
    }

    /// Types the text as the engine wrote it, with a space before it where needed and one after. The
    /// word being typed is forgotten first, and the space after means the next word starts fresh: nothing
    /// dictated is ever autocorrected.
    private func typeDictated(_ text: String) {
        // Build 34: nothing dictated is learned; the word typed before it still is, if it's there.
        let waiting = learning.dictating(textBefore: host?.typingContextBefore)
        if learningAllowed { learn(waiting) }
        composing.endWord()
        insertText(DictationText.insertion(text, before: host?.typingContextBefore, after: host?.typingContextAfter))
        lastSpaceAt = nil
        shift.didEdit()
        afterEdit()
    }

    /// The keyboard's memory when a dictation ends (Apple's engine may load its model in this process), and
    /// the most it has used since it started (build 13): the offline models' real cost at their worst
    /// moment, which the "used" figure, read after the text, misses.
    static func memoryNote() -> String {
        guard let used = ProcessMetrics.footprintBytes(), let left = ProcessMetrics.availableBytes() else { return "" }
        let peak = ProcessMetrics.peakFootprintBytes().map { String(format: ", %.0f MB at the most so far", ProcessMetrics.megabytes($0)) } ?? ""
        return String(format: " · memory %.0f MB used, %.0f MB left",
                      ProcessMetrics.megabytes(used), ProcessMetrics.megabytes(left)) + peak
    }

    static func peakNote(_ reading: FootprintWatch.Reading?) -> String {
        reading.map { String(format: " · this dictation: %.0f MB at the tap, %.0f MB at the most", $0.startMB, $0.peakMB) } ?? ""
    }

    // MARK: Bar

    private func showBar(_ mode: BarMode) {
        barMode = mode
        testBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let covered = keysCovered
        suggestionBar.isHidden = covered || mode != .suggestions
        testBar.isHidden = covered || mode == .suggestions || mode == .dictation
        dictationBar?.isHidden = covered || mode != .dictation
        dictationArtView?.isHidden = covered
        switch mode {
        case .dictation:
            break
        case .suggestions:
            scheduleSuggestionUpdate()
        case .test:
            let stop = Pills.circle(symbol: "xmark", spoken: "Stop the tap test")
            stop.addTarget(self, action: #selector(testStopped), for: .touchUpInside)
            NSLayoutConstraint.activate([stop.widthAnchor.constraint(equalToConstant: Design.chip),
                                         stop.heightAnchor.constraint(equalToConstant: Design.chip)])
            testBar.addArrangedSubview(stop)
            testBar.addArrangedSubview(phraseLabel())
            testBar.addArrangedSubview(text(test?.phrase.counterText ?? ""))
        case .summary(let line):
            let label = text(line)
            label.textColor = .label
            label.numberOfLines = 2
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            testBar.addArrangedSubview(label)
            let ok = Pills.make("OK")
            ok.accessibilityLabel = "Close the summary"
            ok.addTarget(self, action: #selector(summaryDone), for: .touchUpInside)
            testBar.addArrangedSubview(ok)
        }
    }

    private func text(_ string: String) -> UILabel {
        let label = UILabel()
        label.text = string
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    /// The test sentence around the next letter: done part dimmed, next letter marked.
    private func phraseLabel() -> UILabel {
        let label = UILabel()
        label.lineBreakMode = .byClipping
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        guard let progress = test?.phrase.progress else { return label }
        let font = UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        let string = NSMutableAttributedString()
        string.append(NSAttributedString(string: String(progress.done.suffix(12)),
                                         attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]))
        string.append(NSAttributedString(string: progress.next == " " ? "␣" : progress.next,
                                         attributes: [.font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
                                                      .foregroundColor: UIColor.label,
                                                      .backgroundColor: UIColor.systemBlue.withAlphaComponent(0.3)]))
        string.append(NSAttributedString(string: progress.rest, attributes: [.font: font, .foregroundColor: UIColor.label]))
        label.attributedText = string
        label.accessibilityLabel = "Type the letter \(progress.next == " " ? "space" : progress.next)"
        return label
    }

    @objc private func testStopped() { finishTest(completed: false) }
    @objc private func darkerColorsChanged() { keyViews.values.forEach { $0.refreshColours() } }
    @objc private func summaryDone() { showBar(.suggestions) }

    // MARK: Settings

    /// Build 29: under the split keys' choice in the settings.
    private var splitNote: String {
        let metrics = layout?.metrics ?? currentMetrics()
        if splitKeys != .off, !metrics.isSplit {
            return "Only on the big inner screen: here the keys stay whole."
        }
        return "On the big inner screen the keys go to the sides in two halves, for both thumbs. "
            + "iOS keeps a strip at each side of the screen for itself, so the halves stop there."
    }

    private func settingsState() -> KeyboardSettingsView.State {
        let dictation = host?.typingDictationChoice ?? .elevenLabs
        let languages = host?.typingDictationLanguages ?? .both
        return KeyboardSettingsView.State(keySize: keySize, keyTiming: keyTiming, haptics: hapticSettings, autocorrect: autocorrectOn,
                                   swipe: swipeOn, trailShape: trail.shape, trailOpacity: trail.opacity,
                                   splitKeys: splitKeys, splitNote: splitNote, slideLook: slideBand.look,
                                   nextWords: nextWordsOn, learning: learningOn, learnedNote: learnedNote,
                                   autocorrectNote: fieldNote,
                                   calibrationText: calibration?.summary ?? Self.noCalibrationText,
                                   hasCalibration: calibration != nil, backdrop: backdrop, build: build,
                                   dictation: dictation, dictationNote: host?.typingDictationStatus(dictation) ?? "",
                                   languages: languages, languagesNote: languages.note(for: dictation),
                                   wordToAdd: wordToAdd, dictionaryNote: dictionaryNote,
                                   settingsInApp: settings.isShared, keySound: keySound)
    }

    /// The word before the cursor as the dictionary would take it (never a fragment, never a capital the
    /// sentence start put in). Nil where suggestions are off: a password or code field shows nothing of
    /// what's in it, here or in the note under the button.
    private var wordBeforeCursor: String? {
        guard host?.typingDictionaryAvailable == true, host?.typingAllowsSuggestions == true,
              let word = PersonalDictionary.wordToAdd(before: host?.typingContextBefore, after: host?.typingContextAfter),
              PersonalDictionary.clean(word) != nil else { return nil }
        return word
    }

    /// Build 34: counts only, or why nothing is learned.
    private var learnedNote: String {
        guard host?.typingDictionaryAvailable == true else {
            return "Learning needs Full Access (Settings › \(KeyboardSettingsView.appName) › Keyboards)."
        }
        guard learnedLoaded else { return "Reading what was learned…" }
        var parts = ["\(learned.wordCount) words", "\(learned.pairCount) pairs"]
        if !learned.keptWords.isEmpty { parts.append("\(learned.keptWords.count) it stopped fixing") }
        if !learned.forgotten.isEmpty { parts.append("\(learned.forgotten.count) it stopped offering") }
        return "Learned so far: " + parts.joined(separator: ", ") + "."
    }

    /// Build 34: "Forget everything" in the settings: what was learned goes, file and all.
    private func forgetAllLearned() {
        learnedEpoch += 1
        learned.forgetAll()
        keptWords = []
        learning = LearningSession()
        learnedChanges = 0
        stripKey = nil
        useSwipeHabits(.none)
        swipeLean = SwipeLeanMemory()
        UserDefaults.standard.removeObject(forKey: Self.leanKey)
        LearnedWordsFile.remove()
        host?.typingNote("Learned words: forgotten (settings)")
        settingsView?.update(settingsState())
        scheduleSuggestionUpdate()
    }

    /// The word before the cursor, if the dictionary doesn't have it yet.
    private var wordToAdd: String? {
        wordBeforeCursor.flatMap { dictionary.contains($0) ? nil : $0 }
    }

    private var dictionaryNote: String {
        if let addWordNote { return addWordNote }
        guard host?.typingDictionaryAvailable == true else {
            return "Your dictionary needs Full Access (Settings › \(KeyboardSettingsView.appName) › Keyboards)."
        }
        let count = dictionary.entries.count
        let words = count == 1 ? "1 word" : "\(count) words"
        if let word = wordBeforeCursor, dictionary.contains(word) {
            return "“\(word)” is in your dictionary already. \(words) in it; add, edit or paste many in the app, under Words."
        }
        return "\(words) in your dictionary: never corrected away, offered as you type. Add, edit or paste many in the app, under Words."
    }

    private func addToDictionary(_ word: String) {
        host?.typingAddToDictionary(word) { [weak self] outcome, loaded in
            guard let self else { return }
            if let loaded { self.useDictionary(loaded) }
            // The panel closed meanwhile: nothing is left to say at its next opening.
            guard self.settingsView != nil else { return }
            switch outcome {
            case .added?: self.addWordNote = "Added “\(word)”. \(self.dictionary.entries.count) words in your dictionary."
            case .duplicate?: self.addWordNote = "“\(word)” is in your dictionary already."
            case .full?: self.addWordNote = "Your dictionary is full (\(PersonalDictionary.maxEntries) words)."
            case .invalid?: self.addWordNote = "That can't go in the dictionary."
            case nil: self.addWordNote = "Couldn't save it. Try again."
            }
            self.haptics.play(specialKey: true)
            self.settingsView?.update(self.settingsState())
        }
    }

    /// A model's first load started or ended (build 12): the open settings panel shows it.
    func dictationStatusChanged() {
        settingsView?.update(settingsState())
    }

    /// Why the current text field gets no corrections, if it doesn't.
    private var fieldNote: String? {
        guard let host else { return nil }
        // One line each on the folded phone, so nothing under them is pushed off the panel.
        if !host.typingAllowsSuggestions { return "No suggestions or fixes here: it's for a password or a code." }
        if !host.typingAllowsAutocorrect { return "No fixes here: this kind of field doesn't take them." }
        return nil
    }

    private func openSettings() {
        guard test == nil, !keysCovered else { return }
        dropAllTouches()
        // Beta 47: the way to the other keyboards, where iOS shows no globe of its own (it was a key in the bottom row: `globeAmongKeys`).
        let globe: ((UIButton) -> Void)? = host?.typingShowsGlobe == true
            ? { [weak self] button in self?.host?.typingConfigureGlobe(button) } : nil
        let panel = KeyboardSettingsView(state: settingsState(), globe: globe)
        panel.onChange = { [weak self] state in self?.applySettings(state) }
        panel.onPreviewHaptic = { [weak self] settings in
            guard let self else { return }
            self.haptics.settings = settings
            self.haptics.play(specialKey: false)
        }
        panel.onPreviewSound = { [weak self] in
            guard let self else { return }
            self.sounds.preview(swiping: self.swipeOn)
        }
        panel.onDone = { [weak self] in self?.closeSettings() }
        panel.onRunTapTest = { [weak self] in
            self?.closeSettings()
            self?.startTest()
        }
        panel.onResetCalibration = { [weak self] in
            guard let self else { return }
            let metrics = self.layout?.metrics ?? self.currentMetrics()
            TapCalibration.reset(for: self.keySize, width: metrics.width, splitKeyWidth: metrics.splitKeyWidth, in: self.defaults)
            self.calibration = nil
            self.settingsView?.update(self.settingsState())
        }
        panel.onMicTest = { [weak self] in
            self?.closeSettings()
            self?.host?.typingSwitchToMicTest()
        }
        panel.onOpenApp = { [weak self] in self?.host?.typingOpenApp() }
        panel.onAddWord = { [weak self] word in self?.addToDictionary(word) }
        panel.onForgetLearned = { [weak self] in self?.forgetAllLearned() }
        panel.onForgetEmoji = { [weak self] in
            guard let self else { return }
            EmojiRecents.clear(in: self.defaults)
            self.haptics.play(specialKey: true)
        }
        // Build 29: see-through on every Background. On None it was a white sheet inside iOS's grey keyboard
        // frame; now it sits on the same grey as the keys, which it hides.
        panel.backgroundColor = .clear
        panel.frame = panelFrame
        // Beta 42: the keys fade out under it as it comes up.
        settingsView = panel
        panel.layoutIfNeeded()
        swapScreen {
            self.addSubview(panel)
            self.setKeysHidden(true)
        }
        panel.arrive()
        UIAccessibility.post(notification: .screenChanged, argument: panel)   // as the emoji panel
    }

    /// The keys and the panel over them, one fading into the other.
    private func swapScreen(_ change: @escaping () -> Void) {
        guard window != nil else { return change() }
        UIView.transition(with: self, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: change)
    }

    private func closeSettings() {
        addWordNote = nil
        guard let panel = settingsView else { return }
        settingsView = nil
        sounds.stopPreview()
        swapScreen {
            panel.removeFromSuperview()
            self.setKeysHidden(false)
        }
        scheduleSuggestionUpdate()
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    // MARK: Emoji

    /// Return was held and lifted: the panel covers the keyboard until ABC.
    private func openEmojiPanel() {
        guard test == nil, !keysCovered, dictation == nil, !isClosed else { return }
        dropAllTouches()
        host?.typingEmojiPanelWillOpen()
        let panel = EmojiPanelView(recents: EmojiRecents.load(from: defaults).items,
                                   lettersOnTouch: keyTiming.actsOnTouch(.page(.letters), inPrivateField: !assistanceOn))
        panel.onEmoji = { [weak self] emoji in self?.typeEmoji(emoji) }
        panel.onDeleteDown = { [weak self] in
            guard let self, self.emojiPanel != nil else { return }
            self.sound(.back)
            self.haptics.play(specialKey: true)
            self.deleteOnce(isRepeat: false)
            self.startDeleteRepeat()
        }
        panel.onDeleteUp = { [weak self] in
            self?.stopDeleteRepeat()
            self?.scheduleSuggestionUpdate()   // the bar waits while delete repeats
        }
        panel.onLetters = { [weak self] in
            self?.sound(.num)
            self?.closeEmojiPanel()
        }
        panel.onScrollEnded = { [weak self] in self?.noteEmojiMemory() }
        // As the settings (build 29): see-through on every Background, on the same grey as the keys.
        panel.backgroundColor = .clear
        panel.frame = panelFrame
        addSubview(panel)
        emojiPanel = panel
        setKeysHidden(true)
        stats.emojiPanels += 1
        panel.layoutIfNeeded()
        noteEmojiMemory()
        UIAccessibility.post(notification: .screenChanged, argument: panel)
    }

    private func closeEmojiPanel() {
        guard let panel = emojiPanel else { return }
        stopDeleteRepeat()
        noteEmojiMemory()
        panel.removeFromSuperview()
        emojiPanel = nil
        setKeysHidden(false)
        if page != .letters { setPage(.letters) }
        updateAutomaticCapitals()
        refreshKeyLabels()
        scheduleSuggestionUpdate()
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// The emoji goes in as it is: the word before it stays as typed (no autocorrect), like Apple's.
    private func typeEmoji(_ emoji: String) {
        guard emojiPanel != nil, !isClosed else { return }
        stopDeleteRepeat()
        composing.endWord()
        insertText(emoji)
        // Not remembered from password or code fields (no suggestions there either).
        if assistanceOn {
            var recents = EmojiRecents.load(from: defaults)
            recents.use(emoji)
            recents.save(to: defaults)
        }
        stats.emojiTyped += 1
        sound(.letter)
        haptics.play(specialKey: false)
        lastSpaceAt = nil
        shift.didEdit()
        afterEdit()
    }

    /// The most memory the keyboard used while the emoji panel was open, and the least iOS had left
    /// for it (the log shows both; checked when the panel opens, rests after a scroll, and closes).
    private func noteEmojiMemory() {
        if let bytes = ProcessMetrics.footprintBytes() { stats.emojiMemoryMost = max(stats.emojiMemoryMost, bytes) }
        if let left = ProcessMetrics.availableBytes() {
            stats.emojiMemoryLeastLeft = min(stats.emojiMemoryLeastLeft ?? left, left)
        }
    }

    private func setKeysHidden(_ hidden: Bool) {
        keyViews.values.forEach { $0.isHidden = hidden }
        lightsView?.isHidden = hidden
        globeButton?.isHidden = hidden
        suggestionBar.isHidden = hidden || barMode != .suggestions
        testBar.isHidden = hidden || barMode == .suggestions || barMode == .dictation
        dictationBar?.isHidden = hidden || barMode != .dictation
        dictationArtView?.isHidden = hidden
    }

    /// Build 29: the keys are laid out again, split or whole, with that layout's tap habit.
    private func chooseSplit(_ split: SplitKeys) {
        splitKeys = split
        settings.defaults.set(split.rawValue, forKey: Self.splitKey)
        rememberSplitSize(split)
        loadCalibration(for: currentMetrics())
        layout = nil
        setNeedsLayout()
    }

    /// Beta 38: the size the split button goes back to, in the keyboard's own copy.
    private func rememberSplitSize(_ size: SplitKeys) {
        guard size != .off else { return }
        defaults.set(size.rawValue, forKey: Self.splitSizeKey)
    }

    /// Beta 38: the same setting as the app's Split keys, so both always agree.
    private func splitTapped() {
        guard test == nil, !keysCovered, dictation == nil else { return }
        disarmHotKeys()   // the keys are made anew: none would be lit
        finishHeldFingers()   // …and a letter still held down is typed, not lost with its key
        haptics.play(specialKey: true)
        // A size just picked in the app, with this keyboard open there, is the one to go back to.
        if let saved = settings.defaults.string(forKey: Self.splitKey).flatMap(SplitKeys.init(rawValue:)) { rememberSplitSize(saved) }
        chooseSplit(splitKeys.toggled(lastSize: defaults.string(forKey: Self.splitSizeKey).flatMap(SplitKeys.init(rawValue:))))
        settings.changed()
        layoutIfNeeded()   // the new keys and the button's new name first, then VoiceOver hears about them
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
        UIAccessibility.post(notification: .announcement, argument: suggestionBar.keysAreSplit ? "Keys split" : "Keys joined")
    }

    private func applySettings(_ state: KeyboardSettingsView.State) {
        if state.dictation != host?.typingDictationChoice {
            host?.typingChooseDictation(state.dictation)
            settingsView?.update(settingsState())
        }
        if let host, state.languages != host.typingDictationLanguages {
            host.typingChooseDictationLanguages(state.languages)
            settingsView?.update(settingsState())
        }
        if state.keySize != keySize {
            keySize = state.keySize
            settings.defaults.set(keySize.rawValue, forKey: Self.sizeKey)
            loadCalibration(for: currentMetrics())   // each key size has its own, on each screen width
            layout = nil
            host?.typingPreferredHeightChanged()
            setNeedsLayout()
            settingsView?.update(settingsState())
        }
        if state.splitKeys != splitKeys {
            chooseSplit(state.splitKeys)
            settingsView?.update(settingsState())
        }
        if state.keyTiming != keyTiming {
            keyTiming = state.keyTiming
            keyTiming.save(to: settings.defaults)
        }
        if state.haptics != hapticSettings {
            // Redesign beta: the app changes haptics too, and they're saved as one value. Only what changed
            // here goes over what's saved, so a feel picked here never puts back an old strength from the app.
            var saved = HapticSettings.load(from: settings.defaults)
            let old = hapticSettings, new = state.haptics
            if new.enabled != old.enabled { saved.enabled = new.enabled }
            if new.feel != old.feel { saved.feel = new.feel }
            if new.strength != old.strength { saved.strength = new.strength }
            if new.specialKeys != old.specialKeys { saved.specialKeys = new.specialKeys }
            if new.deleteRepeatTaps != old.deleteRepeatTaps { saved.deleteRepeatTaps = new.deleteRepeatTaps }
            saved.save(to: settings.defaults)
            hapticSettings = saved
            haptics.settings = saved
        }
        if state.keySound != keySound {
            state.keySound.save(to: settings.defaults, changedFrom: keySound)
            keySound = KeySoundSetup.load(from: settings.defaults)   // with the loudness the app may have changed meanwhile
            sounds.use(keySound)
        }
        if state.autocorrect != autocorrectOn {
            autocorrectOn = state.autocorrect
            settings.defaults.set(autocorrectOn, forKey: Self.autocorrectKey)
            stripKey = nil
            loadNextWords()   // beta 53: it weighs the words before, and what the user writes often
            refreshSwipeHabits()
        }
        if state.swipe != swipeOn {
            swipeOn = state.swipe
            settings.defaults.set(swipeOn, forKey: Self.swipeKey)
            loadSwipeWords()
            loadNextWords()   // beta 20: swipes weigh the words before them with it
            refreshSwipeOwn()
            refreshSwipeHabits()
            if !swipeOn {
                // Switched off: the word just swiped is an ordinary word from here on.
                composing.swipeOver()
                stripKey = nil
                scheduleSuggestionUpdate()
            }
        }
        if state.trailShape != trail.shape {
            trail.shape = state.trailShape
            settings.defaults.set(trail.shape.rawValue, forKey: Self.trailShapeKey)
        }
        if state.trailOpacity != trail.opacity {
            trail.opacity = state.trailOpacity
            settings.defaults.set(trail.opacity.rawValue, forKey: Self.trailOpacityKey)
        }
        if state.slideLook != slideBand.look {
            slideBand.look = state.slideLook
            settings.defaults.set(state.slideLook.rawValue, forKey: Self.slideLookKey)
        }
        if state.nextWords != nextWordsOn {
            nextWordsOn = state.nextWords
            settings.defaults.set(nextWordsOn, forKey: Self.nextWordsKey)
            loadNextWords()
        }
        if state.learning != learningOn {
            learningOn = state.learning
            settings.defaults.set(learningOn, forKey: Self.learningKey)
            if !learningOn { learning = LearningSession() }   // a word waiting isn't learned either
            refreshSwipeHabits()
        }
        if state.backdrop != backdrop {
            backdrop = state.backdrop
            settings.defaults.set(backdrop.rawValue, forKey: Self.backdropKey)
            applyLook()   // beta 17: the keys' colours change too
        }
        // Beta 45: what the app changed meanwhile was read above, but the panel still has the old value and would save it with its next pick.
        if state.haptics != hapticSettings || state.keySound != keySound { settingsView?.update(settingsState()) }
        // The keyboard's own copy follows (or, without Full Access, the change is marked to go up later).
        settings.changed()
    }

    /// Beta 17/30: the look on everything already made, at the start and when the Background changes: RGB and Black have their
    /// light on solid keys (Black's near black in Light Mode too); None brings back the tint, or Apple's greys without one.
    /// Beta 48: on every one of them iOS's own keyboard panel runs uninterrupted behind the keys. Nothing goes there again, or it
    /// has a grey frame (`KeyboardBackdrop`); only the invisible `KeyboardLook.touchFill` is still drawn, on this view itself.
    private func applyLook() {
        let lit = backdrop.hasLights
        KeyboardLook.tint = lit ? .none : tint
        KeyboardLook.lights = lit ? lights : nil
        KeyboardLook.keysAreBlack = backdrop == .black
        // What's drawn on the keys has their colours, Black's in Light Mode too (the caps see to it themselves).
        for view in [trail, slideBand, slideBand.overlay, popup, accentMenu, lightsView] { view?.overrideUserInterfaceStyle = KeyboardLook.keysStyle }
        (window ?? superview ?? self).updateTraitsIfNeeded()
        suggestionBar.refreshKeyColours()
        popup.backgroundColor = KeyboardLook.popup
        accentMenu.backgroundColor = KeyboardLook.popup
        keyViews.values.forEach { $0.refreshColours() }
        shownLabels = nil
        refreshKeyLabels()   // the return key's accent
        if lit {
            if lightsView == nil {
                let made = KeyLightsView(style: lights)
                made.overrideUserInterfaceStyle = KeyboardLook.keysStyle   // before its colours are worked out
                made.frame = bounds
                insertSubview(made, belowSubview: trail)
                lightsView = made
            }
            lightsView?.applyAppearance()
            refreshLights()
            lightsTouched()
        } else if let lightsView {
            lightsSettle?.cancel()
            lightsView.stop()
            lightsView.removeFromSuperview()
            self.lightsView = nil
        }
    }

    /// Beta 17: the light's shapes for the keys now shown.
    private func refreshLights() {
        guard let lightsView, let layout else { return }
        lightsView.frame = bounds
        lightsView.show(layout.keys.compactMap { key in
            guard let view = keyViews[key.id] else { return nil }
            return KeyLightsView.Key(frame: view.frame, isSpace: key.kind == .space, isReturn: key.kind == .returnKey,
                                     glyphs: lights.drawsLetters && !view.isAccent ? view.glyphPath() : nil)
        })
        lightsView.isHidden = keysCovered
        lightsView.alpha = keyCover != nil ? dictatingKeyAlpha : 1
    }

    /// Beta 17: a touch (or the keyboard opening): the light moves, and settles `lightsAwake` after the last one.
    private func lightsTouched() {
        guard let lightsView else { return }
        lightsView.wake()
        lightsSettle?.cancel()
        let settle = DispatchWorkItem { [weak self] in self?.lightsView?.settle() }
        lightsSettle = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lightsAwake, execute: settle)
    }

    private func settleLights() {
        lightsSettle?.cancel()
        lightsView?.settle()
        lightsView?.clearRipple()   // beta 19: no ring left half-run on a closed keyboard
    }

    /// Beta 30: when the host field or iPhone flips between light and dark, the lights work their colours out again
    /// synchronously (key and bar `UIColor` closures resolve automatically via UIKit traits). Black's stay as they are.
    func hostAppearanceChanged() {
        (window ?? superview ?? self).updateTraitsIfNeeded()
        turnDictationArt()
        lightsView?.applyAppearance()
        if keyCover != nil { updateKeyFade() }   // beta 48: black keys fade further on a light panel
    }
}

/// What happened while the keyboard was open, as counts only (never a word), logged when it closes:
/// enough to see on the phone whether autocorrect helps and how long the bar takes.
private struct TypingStats {
    /// Times the keys were laid out at a new size while the keyboard was up (build 13: the iPhone Duo
    /// opening or closing, the phone turning, a new key size). Each writes a line, up to `layoutLinesKept`.
    var layouts = 0
    static let layoutLinesKept = 8
    var layoutLine: String? {
        layouts > Self.layoutLinesKept
            ? "Keys laid out at a new size \(layouts)× while the keyboard was up (the first \(Self.layoutLinesKept) are written above)"
            : nil
    }
    var words = 0
    /// Swipe typing (build 14): how many, never which words or where.
    var swipes = SwipeCounts()
    /// Build 34: next-word guesses and learning (counts only).
    var nextWords = NextWordCounts()
    /// Build 32: the space bar's cursor pad and delete's slide: how often, never what text.
    var gestures = GestureCounts()
    var corrected = 0
    var undone = 0
    /// Beta 53: of which kinds.
    var fixes = CorrectionCounts()
    /// Corrections not made because the text field didn't show the word right before the cursor.
    var notReplaced = 0
    var picked = 0
    var kept = 0
    /// Times the word being typed had to be read again from the text field.
    var resyncs = 0
    private var strips = 0
    private var totalMilliseconds = 0.0
    private var maxMilliseconds = 0.0
    /// Key touches, and how many acted the moment the finger landed.
    var touches = 0
    var actedOnTouch = 0
    /// Touches that reached the keyboard only together with their lift (iOS held them back).
    var heldBack = 0
    /// Accents picked on a key that had already typed its letter, where the letter couldn't be swapped.
    var accentsNotSwapped = 0
    /// Hold menus not opened, because the letter the key typed could no longer be swapped.
    var accentMenusWithheld = 0
    /// Beta 24: hold menus opened, and symbols (not letters) typed from them.
    var holdMenus = 0
    var symbolsByHold = 0
    /// Hold menus let go well away from them (the letter stayed), and not opened because the finger was moving.
    var holdMenusLetGo = 0
    var holdMenusSkippedMoving = 0
    /// Beta 51: taps whose symbols had opened before the keyboard heard of the lift: they typed their letter.
    var tapsHeardLate = 0
    /// Beta 25: ⚡ turned on, and what the next letter did (counts only: never a text or a link).
    struct HotKeyCounts: Equatable {
        var armed = 0, typed = 0, opened = 0, refused = 0, noAnswer = 0, unassigned = 0, noneSaved = 0
        var line: String {
            "Hot keys: ⚡ \(armed) times, \(typed) texts typed, \(opened) apps opened (\(refused) refused, \(noAnswer) no answer), "
                + "\(unassigned) letters without one, \(noneSaved) with none saved"
        }
    }
    var hotKeys = HotKeyCounts()
    /// Every touch iOS cancelled, and those cancelled while their key, which had acted, was still held
    /// (kept, since build 10).
    var cancelledByIOS = 0
    var cancelledAfterActing = 0
    /// Touches the witness saw land on the keys' area, and those that never reached the keys.
    var landingCounts = TouchLandings<ObjectIdentifier>.Counts()
    /// Touch delays iOS switched back on while the keyboard was open (each turned off again).
    var delaysCameBack = 0
    /// Beta 39, on a screen narrower than the keyboard: fingers on the keys that iOS reported at its edge, put back where
    /// they landed; and those by the edge that had to wait, some of which may have landed there.
    var landingsPutBack = 0
    var landingsWaited = 0
    /// Build 25 (diagnostics only): how fingers touch the keys, and touches in the whole window.
    var contacts = TouchContacts()
    var windowTouches = WindowTouches()
    /// One line for both, so a session adds one line to the log; nil when no finger landed anywhere.
    var contactLine: String? {
        let parts = [contacts.line, windowTouches.line].compactMap { $0 }
        return parts.isEmpty ? nil : "Contacts (counts and sizes only): " + parts.joined(separator: "; ")
    }
    /// Fingers that slid more than a key away from where they landed (outside accent menus): a second
    /// tap iOS took for a slide would show here.
    var farSlides = 0
    /// Build 22: fingers that moved onto another key after their own key typed on landing, swipes left out.
    var crossedAfterTyping = 0
    /// Build 22: landings that came this soon after the one before, and the closest two.
    static let quickLanding: TimeInterval = 0.08
    var quickLandings = 0
    var closestLandings: TimeInterval?
    private var lastLanding: TimeInterval?
    /// Where touches landed at the keyboard's edges (build 11): on the bar's strip, where there's no
    /// key; just above the top row's keys; under the bottom row's keys, and of those, how many in the
    /// 3 pt build 10 didn't have.
    var onBar = 0
    var aboveTopRow = 0
    var underBottomRow = 0
    var underBottomRowNew = 0
    /// Build 26: landings below the bar on no key cap (between keys or rows, beside a row's outer key,
    /// on an edge strip), those under a key's pop-up or an accent menu left out: spots where only the
    /// invisible `touchFill` is drawn. In typing they go to the nearest key. Read it as a share of the
    /// touches, against a showing on Frost (the settings line names the Background): a far smaller
    /// share on None means iOS isn't passing on taps that land on the fill alone.
    var offCaps = 0
    /// Touches off the bar that found no key: lost taps (should stay 0).
    var noKeyElsewhere = 0
    /// Build 29: landings in the room between split keys' halves, past every key's reach: they type
    /// nothing, on purpose (not lost).
    var betweenHalves = 0
    /// Landings on the bar while it showed words (a high tap meant for the top row ends there), and word
    /// taps that typed nothing: mostly because the bar had changed since it was drawn (a second finger
    /// typed first), or because the field gives the keyboard no text before the cursor.
    var barLandingsWithWords = 0
    var wordTapsDropped = 0
    /// Beta 55, the hide key: keyboards put away with it, and presses that did nothing: cancelled by the next finger, or slid away.
    var hideKeyUsed = 0
    var hideKeyCancelled = 0
    var hideKeySlidAway = 0
    /// Beta 55: return held until it showed the emoji, and how many of those opened nothing.
    var returnHolds = 0
    var returnHoldsLetGo = 0
    /// Beta 47: fingers that landed on return and slid off it: nothing typed.
    var returnKeySlidAway = 0
    /// The emoji panel: times opened, emoji typed (never which), and the keyboard's memory at most.
    var emojiPanels = 0
    var emojiTyped = 0
    var emojiMemoryMost: UInt64 = 0
    var emojiMemoryLeastLeft: UInt64?
    /// Times iOS warned of low memory while the panel was open, which closes it.
    var emojiClosedForMemory = 0
    /// Fields that didn't show a letter the keyboard typed (keys with accents then waited for the lift).
    var fieldsHidingTyping = 0
    /// Letters typed on touch, and how many the keyboard's copy of the field showed at once.
    var lettersChecked = 0
    var lettersShownAtOnce = 0
    private var delays = Timing()
    private var handling = Timing()

    private struct Timing {
        var count = 0
        var total = 0.0
        var most = 0.0

        mutating func add(milliseconds: Double) {
            count += 1
            total += milliseconds
            most = max(most, milliseconds)
        }

        var average: Double { count > 0 ? total / Double(count) : 0 }
    }

    /// From the finger landing (the touch's own time) to the keyboard getting it.
    mutating func addTouch(delay seconds: TimeInterval) {
        touches += 1
        guard seconds >= 0, seconds < 2 else { return }
        delays.add(milliseconds: seconds * 1000)
    }

    /// Build 22: how close together fingers land (iOS's own time of each landing). Counts only.
    mutating func addLanding(at time: TimeInterval) {
        defer { lastLanding = time }
        guard let lastLanding, time >= lastLanding else { return }
        let gap = time - lastLanding
        if gap < Self.quickLanding { quickLandings += 1 }
        closestLandings = min(closestLandings ?? gap, gap)
    }

    mutating func addZone(_ zone: TouchZone) {
        switch zone {
        case .bar: onBar += 1
        case .aboveTopRow: aboveTopRow += 1
        case .keys: break
        case .underBottomRow: underBottomRow += 1
        case .underBottomRowNew: underBottomRow += 1; underBottomRowNew += 1
        }
    }

    /// The keyboard's own work for one batch of landings: typing, haptics, the key's pop-up.
    mutating func addHandling(seconds: Double) {
        handling.add(milliseconds: seconds * 1000)
    }


    var touchLine: String? {
        guard touches > 0 || landingCounts.landed > 0 else { return nil }
        return "Touches (counts only): \(touches) on the keyboard (\(onBar) on the bar's empty strip, where there's no key), "
            + "\(actedOnTouch) acted the moment they landed; "
            + String(format: "reached the keyboard %.1f ms after landing on average, %.1f ms at most; ",
                     delays.average, delays.most)
            + "\(heldBack) only with their lift; "
            + String(format: "handled in %.1f ms on average, %.1f ms at most", handling.average, handling.most)
            + (accentsNotSwapped > 0 ? "; \(accentsNotSwapped) accents not swapped in" : "")
            + (accentMenusWithheld > 0 ? "; \(accentMenusWithheld) accent menus not offered" : "")
            + (holdMenus > 0 ? "; \(holdMenus) hold menus, \(symbolsByHold) symbols typed from them, \(holdMenusLetGo) let go, \(holdMenusSkippedMoving) skipped (finger moving)" : "")
            + (tapsHeardLate > 0 ? "; \(tapsHeardLate) taps heard of late (their letters, not their symbols)" : "")
            + (hotKeys != HotKeyCounts() ? "; " + hotKeys.line : "")
            + "; \(cancelledByIOS) cancelled by iOS (\(cancelledAfterActing) while their key, which had acted, was held: kept)"
            + (landingCounts.landed > 0 ? "; " + landingCounts.line : "")
            + (landingsPutBack + landingsWaited > 0
               ? "; iOS took the screen for a narrower one: \(landingsPutBack) landings past its edge put back, "
                 + "\(landingsWaited) by the edge had to wait" : "")
            + (farSlides > 0 ? "; \(farSlides) fingers slid more than a key" : "")
            + "; \(crossedAfterTyping) fingers moved onto another key after typing theirs (not swipes)"
            + (closestLandings.map { String(format: "; %d landings under %.0f ms after the one before, the closest %.0f ms apart",
                                            quickLandings, Self.quickLanding * 1000, $0 * 1000) } ?? "")
            + "; edges: \(aboveTopRow) just above the top row's keys, \(underBottomRow) under the bottom row's keys "
            + "(\(underBottomRowNew) in the 3 pt build 10 didn't have), "
            + "\(offCaps) on no key cap in all"
            + (noKeyElsewhere > 0 ? "; \(noKeyElsewhere) off the bar found no key (lost)" : "")
            + (betweenHalves > 0 ? "; \(betweenHalves) between the split halves (typed nothing)" : "")
            + "; \(barLandingsWithWords) landed on the bar while it showed words, "
            + "\(wordTapsDropped) word taps typed nothing"
            + (hideKeyUsed + hideKeyCancelled + hideKeySlidAway > 0
               ? "; hide key: \(hideKeyUsed) used, \(hideKeyCancelled) cancelled by the next finger, \(hideKeySlidAway) slid away" : "")
            + (returnHolds > 0 ? "; return held for the emoji: \(returnHolds), \(returnHoldsLetGo) let go" : "")
            + (returnKeySlidAway > 0 ? "; return: \(returnKeySlidAway) slid away" : "")
            + (delaysCameBack > 0 ? "; touch delays came back \(delaysCameBack)×, turned off again" : "")
            + (lettersChecked > 0 ? "; \(lettersShownAtOnce) of \(lettersChecked) letters showed in the field at once" : "")
            + (fieldsHidingTyping > 0
               ? "; \(fieldsHidingTyping) fields didn't show typed letters (accent keys waited for the lift there)" : "")
    }

    var emojiLine: String? {
        guard emojiPanels > 0 else { return nil }
        return "Emoji (counts only): panel opened \(emojiPanels)×, \(emojiTyped) emoji typed; "
            + String(format: "the keyboard used %.1f MB at most while it was open", ProcessMetrics.megabytes(emojiMemoryMost))
            + (emojiMemoryLeastLeft.map { String(format: ", %.1f MB left at the least", ProcessMetrics.megabytes($0)) } ?? "")
            + (emojiClosedForMemory > 0 ? "; closed by itself \(emojiClosedForMemory)× when iOS warned memory was low" : "")
    }

    mutating func addStrip(milliseconds: Double) {
        strips += 1
        totalMilliseconds += milliseconds
        maxMilliseconds = max(maxMilliseconds, milliseconds)
    }

    var line: String? {
        guard words > 0 || strips > 0 else { return nil }
        let average = strips > 0 ? totalMilliseconds / Double(strips) : 0
        return "Typing (counts only): \(words) words, \(corrected) autocorrected\(fixes.line.map { " (\($0))" } ?? ""), \(undone) undone, "
            + "\(picked) suggestions tapped, \(kept) kept as typed, \(notReplaced) fixes skipped (field didn't match), "
            + "\(resyncs) word re-reads; bar worked out \(strips)× in "
            + String(format: "%.1f ms on average, %.1f ms at most", average, maxMilliseconds)
    }
}

private extension UIView {
    /// Build 25: the typing screen this view belongs to, if any.
    var typingScreen: TypingKeyboardView? {
        var view: UIView? = self
        while let current = view {
            if let typing = current as? TypingKeyboardView { return typing }
            view = current.superview
        }
        return nil
    }
}
