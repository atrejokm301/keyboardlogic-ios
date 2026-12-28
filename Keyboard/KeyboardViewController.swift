import UIKit
import Speech
import SpikeKit

/// The keyboard. It opens on the typing screen (Apple's look, a suggestion bar with autocorrect, the tap
/// fix, adjustable haptics). The microphone test from builds 1–3 (three routes plus a log) is in the typing
/// screen's settings and is only built when it's opened, so typing never pays for it.
final class KeyboardViewController: UIInputViewController {
    private enum Mode: String { case typing, micTest }

    private static let modeKey = "keyboardMode"
    private static let micTestHeight: CGFloat = 300

    /// Remembered: after route 2's app switch iOS builds a fresh keyboard, which must reopen on the Mic Test.
    private var mode = Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .typing
    private var heightConstraint: NSLayoutConstraint?
    private var typingView: TypingKeyboardView?
    private var micTestView: UIView?

    private lazy var header = UILabel()
    private lazy var levelLabel = UILabel()
    private lazy var logView = UITextView()
    private var routeButtons: [UIButton] = []
    /// Only used without Full Access (no shared folder); otherwise the report lives in a file.
    private var memoryReport: [String] = []
    private var busy = false
    /// The "tap 2 now" hint is on screen.
    private var appHintShown = false
    /// iOS can build a fresh keyboard screen (this controller) in the same process, e.g. after an app switch.
    private let screenID = String(UUID().uuidString.prefix(4))

    private lazy var store: ResultStore? = hasFullAccess ? ResultStore.appGroup(MicTestIDs.appGroup) : nil
    /// The redesign beta: the settings, in the App Group's copy with Full Access (where the Mic Test app can change
    /// them; the first time, this keyboard copies its own over), else in this keyboard's own. Opened once per
    /// controller; what opening did goes in the log (counts only).
    private lazy var settings: SettingsStore = {
        let shared = hasFullAccess && MicTestFolders.container() != nil ? UserDefaults(suiteName: MicTestIDs.appGroup) : nil
        let opened = SettingsStore(local: .standard, shared: shared)
        note(opened.openNote)
        // The redesign beta: Parakeet and Apple have no button any more, and Whisper is gone (2026-12-15), so a
        // pick of one becomes ElevenLabs+. Saved only into the App Group's copy: without Full Access every reader
        // already reads it as ElevenLabs+ (`withButton`), and a save into this keyboard's own copy alone would be
        // taken for a change made here and override a pick made in the app meanwhile, once Full Access is back.
        let saved = opened.defaults.string(forKey: DictationChoice.key) ?? "-"
        if opened.isShared, let replacement = DictationChoice.replacement(in: opened.defaults) {
            replacement.save(to: opened.defaults)
            opened.changed()
            note("Dictation engine: \(saved) has no button now, so \(replacement.title)")
        }
        return opened
    }()
    /// 256 KB since build 25 (64 KB held too little). It is read back whole only
    /// when the Mic Test screen first opens, never while typing.
    private lazy var eventLog: EventLog? = hasFullAccess ? EventLog.appGroup(LogFiles.keyboard, maxBytes: LogFiles.keyboardCap) : nil
    private lazy var reportLog: EventLog? = hasFullAccess ? EventLog.appGroup(LogFiles.report) : nil
    private lazy var systemText = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion) \(DeviceInfo.modelIdentifier())"

    private var webProbe: WebMicProbe?
    private var directProbe: DirectMicProbe?
    private let appClient = AppSessionClient()
    private var memorySampler: MemorySampler?
    private var cpuDuring: CPUWindow?
    /// The personal dictionary as last read (build 13), for dictation too; and the file's date then, to
    /// read it only when it changed (the app or this keyboard changed it).
    fileprivate(set) var dictionary = PersonalDictionary()
    fileprivate var dictionaryDate: Date?
    fileprivate var dictionaryRead = false
    /// Each read and each add takes a number; only the newest one's result is kept, so a slow first read
    /// can't land on top of a word just added.
    fileprivate var dictionaryTurn = 0
    /// Whether the ★ words go along to ElevenLabs (build 13). One for the keyboard's process: iOS makes a
    /// new controller each time the keyboard opens, and a refusal must outlast that.
    fileprivate static var keytermPolicy = KeytermPolicy()
    /// Build 27: the Salvadoran and Bible lists (bundled from WordLists), as ElevenLabs' keyterm library,
    /// and whether it goes (`KeytermLibraryGate`). Read once per process, on the first ElevenLabs dictation.
    fileprivate static let libraryGate: KeytermLibraryGate = {
        let bundle = Bundle(for: KeyboardViewController.self)
        func text(_ name: String) -> String? {
            bundle.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        // A missing list means no library (the log says so), never a dictation that can't start.
        let library = text("salvadoreno").flatMap { salvadoran in text("biblia").map { bible in
            KeytermLibrary.build(lists: [salvadoran, bible], skip: text("keyterm-skip") ?? "")
        } } ?? .empty
        return KeytermLibraryGate(library: library, build: build, defaults: .standard)
    }()
    /// An unreadable dictionary file is logged once per process (counts only).
    fileprivate static var unreadableNoted = false
    /// Every keyboard this process made, held weakly, for one log line per opening: the keyboard's own
    /// memory rose about 1 MB per opening, and in the simulator UIKit keeps the view of every closed
    /// keyboard controller (even a bare one) after the controller itself is gone.
    fileprivate static var madeControllers: [WeakObject] = []
    fileprivate static var madeShells: [WeakObject] = []
    fileprivate static var madeTypingScreens: [WeakObject] = []
    fileprivate static var letGoNoted = false
    fileprivate static var madeCounts = (controllers: 0, typingScreens: 0)
    /// Where this keyboard is in iOS's show-and-close calls (build 17). On the Duo iOS made keyboards, put
    /// them in a window, never showed them at their real width or closed them, and kept them (more than one
    /// opening in four), each with its typing screen. A keyboard that opens lets those go
    /// (letGoOfAbandonedKeyboards).
    private enum Appearance { case none, appearing, shown, closing, closed }
    private var appearance = Appearance.none
    /// Which of those calls it ever had: flags for the log line when it's let go that way.
    private var calls = (willAppear: false, didAppear: false, willDisappear: false, didDisappear: false)
    /// Its typing screen went that way: if iOS puts it in a window again, it gets a new one even without
    /// viewWillAppear (viewWillLayoutSubviews).
    private var letGoUnclosed = false
    /// The last kept counts written, so an unchanged one isn't written at every opening.
    private static var keptNoted = 0

    /// The dictation this keyboard closed under, while it may still be back (the phone is being turned).
    private var keptDictation: KeptDictation?
    /// The only way to the text field (2026-12-19): iOS swaps its state on a thread of its own, see TextFieldGate.
    private lazy var field = TextFieldGate(self) { [weak self] in self?.note($0) }

    private static let seconds = 3.0
    private static let headerText = "Mic Test — tap 1, 2, 3 in order and talk 3 s each"
    private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        // The keyboard has its own mic, so iOS hides its dictation key below it. Without Full Access the
        // keyboard can't dictate, so iOS's key stays.
        hasDictationKey = hasFullAccess
        // Build 12: the offline models' first loads write their own log line and refresh the settings panel.
        bindEngines()
        // Build 36: whether there's internet, for "ElevenLabs+", and its backup ready before it's needed: a new
        // build or iOS makes Parakeet load for the first time again, and it can't do that in the middle of a
        // dictation (build 36 review: the speech was lost). Nothing happens if it's ready or loading already.
        NetworkWatch.shared.start()
        // Beta 31: the same when Parakeet itself is picked, so the first tap on a new build dictates.
        if [.auto, .parakeet].contains(typingDictationChoice), hasFullAccess { LocalEngines.shared.picked(.parakeet) }
        Self.madeControllers.removeAll { $0.object == nil }
        Self.madeShells.removeAll { $0.object == nil }
        Self.madeControllers.append(WeakObject(self))
        Self.madeShells.append(WeakObject(view))
        Self.madeCounts.controllers += 1
        let height = view.heightAnchor.constraint(equalToConstant: Self.micTestHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: KeyboardViewController, _: UITraitCollection) in
            controller.typingView?.hostAppearanceChanged()
            controller.noteLook(changed: true)
        }
        switchTo(mode)
    }

    /// The Mic Test's start-up from build 3 (earlier log lines, memory, killed runs, speech languages,
    /// idle CPU). Runs the first time the Mic Test is opened on this screen, never for typing.
    private func startMicTest() {
        let earlier = eventLog?.entries(since: Date().addingTimeInterval(-600)).suffix(8) ?? []
        log("\(KeyboardSettingsView.appName) keyboard build \(Self.build) · \(systemText) · Full Access: \(hasFullAccess ? "on" : "OFF")")
        if !hasFullAccess {
            log("⚠️ Turn on Full Access: Settings › General › Keyboard › Keyboards › \(KeyboardSettingsView.appName) › Allow Full Access.")
        }
        if !earlier.isEmpty {
            show("Earlier on this iPhone (last 10 min):")
            earlier.forEach { show("   \(Self.clock.string(from: $0.date)) \($0.text)") }
        }
        log("Screen \(screenID) opened in keyboard process \(getpid())")
        if hasFullAccess, let container = MicTestFolders.container() {
            RootStateSnapshot.takeOnce(container: container, into: MicTestFolders.logs(inContainer: container),
                                       by: "keyboard build \(Self.build)")
        }
        log(memoryLine("Memory now"))
        recordKilledRuns()
        Task { [weak self] in await self?.logSpeechLanguages() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.measureIdleCPU(seconds: 3) { percent in
                self?.log(String(format: "Keyboard idle CPU with nothing running: %.1f%%", percent))
            }
        }
    }

    /// Closing the keyboard mid-test cancels the test, so the mic never stays on behind a hidden
    /// keyboard. Route 2's first tap opens the app on purpose; nothing is running then, so it's untouched.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        appearance = .closing
        calls.willDisappear = true
        letGoUnclosed = false
        typingView?.willHide()
        // The keyboard's own copy of the settings follows the shared one, once more on closing.
        settings.followShared()
        guard mode == .micTest else { return }
        note("screen closing")
        guard webProbe != nil || directProbe != nil else { return }
        log("Keyboard closing → cancelling the running test")
        webProbe?.cancel(reason: "keyboard closed during the test")
        directProbe?.cancel(reason: "keyboard closed during the test")
    }

    /// However this keyboard ends (Mic Test up, a closing iOS didn't announce), its screens leave the view
    /// iOS may keep after it. On the main queue: UIKit work, wherever the last reference went.
    deinit {
        let screens: [UIView?] = [typingView, micTestView]
        DispatchQueue.main.async {
            screens.forEach { $0?.removeFromSuperview() }
        }
    }

    /// iOS is short of memory for the keyboard and may close it next: give back what can be given.
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        if let typingView {
            typingView.memoryWarning()
        } else {
            // Closed (its typing screen already let go): the warning is still worth a line (MB only).
            note("Memory warning from iOS while the keyboard is closed" + TypingKeyboardView.memoryNote())
        }
        LocalEngines.shared.memoryWarning()
    }

    /// A touch during the closing animation can still type: the typing screen forgets it once closed.
    /// Then it goes (2026-12-08): iOS can keep this keyboard's view after it closes, and a typing screen in
    /// it keeps its keys, bar, trail and word checker. A fresh one is made if this keyboard opens again.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        calls.didDisappear = true
        letGoUnclosed = false   // closed the usual way: only viewWillAppear may make it a typing screen again
        // Opened again before this closing finished: it's appearing again, and stays marked so.
        if appearance != .appearing { appearance = .closed }
        // The Mic Test is showing: the hidden typing screen is kept, but it read the settings before this
        // closing, so it's made again when typing comes back (the app may change them meanwhile).
        if mode != .typing, typingView != nil { typingScreenStale = true }
        // Opened again before the closing finished (didHide says so), or the Mic Test is showing: kept.
        guard let typingView, typingView.didHide(), mode == .typing else { return }
        // Not known yet: whether iOS still has the keyboard's view in a window at this point (once per process).
        if !Self.letGoNoted {
            Self.letGoNoted = true
            note("Typing screen let go on closing; the keyboard's view was \(view.window == nil ? "out of" : "still in") a window")
        }
        letGoOfTypingScreen()
    }

    /// The offline models' log lines and status changes go to this keyboard. A line that comes once it's gone
    /// still reaches the log under its screen (build 18: a first load ended while no keyboard was open, and
    /// its "ready" line was lost).
    private func bindEngines() {
        let log = eventLog
        let screen = screenID
        LocalEngines.shared.note = { [weak self] line in
            if let self { self.note(line) } else { log?.append("[\(screen)] " + line) }
        }
        LocalEngines.shared.onChange = { [weak self] in self?.typingView?.dictationStatusChanged() }
        KeySoundPlayer.shared.note = LocalEngines.shared.note   // beta 45
    }

    /// The typing screen was kept hidden through a closing (the Mic Test was showing).
    private var typingScreenStale = false

    /// The typing screen goes: on closing (build 16), or when a later keyboard opens and this one was never
    /// closed (build 17). The personal dictionary is read again for the next typing screen: the new one
    /// starts with none. A read or an add still running belonged to the old screen: its result is dropped
    /// (it can't set the flag).
    private func letGoOfTypingScreen() {
        typingView?.removeFromSuperview()
        typingView = nil
        dictionaryRead = false
        dictionaryTurn += 1
    }

    /// This keyboard is on screen (build 17). A keyboard made before it that iOS let go without closing,
    /// and keeps, has its typing screen still: if it's out of every window, nobody can see it, and the
    /// screen goes now (its mic and timers stopped first). One in a window is never touched (it could be on
    /// screen) and is counted in the log line; one made after this one is left alone (it may be about to
    /// open). If iOS shows a let-go one again it gets a new typing screen: viewWillAppear, the viewDidAppear
    /// backstop, or, with neither, the first layout in a window (viewWillLayoutSubviews).
    private func letGoOfAbandonedKeyboards() {
        var letGo: [KeyboardViewController] = []
        var kept = 0
        let mine = Self.madeControllers.firstIndex { $0.object === self } ?? Self.madeControllers.count
        for case let earlier as KeyboardViewController in Self.madeControllers[..<mine].compactMap(\.object) {
            guard earlier.typingView != nil, earlier.mode == .typing else { continue }
            if earlier.view.window != nil {
                kept += 1
            } else {
                letGo.append(earlier)
            }
        }
        let keptChanged = kept != Self.keptNoted
        Self.keptNoted = kept
        guard !letGo.isEmpty || keptChanged else { return }
        // Which calls they had, and where they were (counts only): the log says how iOS left them.
        func had(_ flag: (KeyboardViewController) -> Bool) -> Int { letGo.filter(flag).count }
        let state = "calls they had: will appear \(had { $0.calls.willAppear }), did appear \(had { $0.calls.didAppear }), "
            + "will disappear \(had { $0.calls.willDisappear }), did disappear \(had { $0.calls.didDisappear })"
        for earlier in letGo {
            earlier.typingView?.dropUnclosed()
            earlier.letGoOfTypingScreen()
            earlier.letGoUnclosed = true
        }
        note("Earlier keyboards iOS never closed: \(letGo.count) out of a window let go of their typing screens"
             + (letGo.isEmpty ? "" : " (\(state))") + "; \(kept) in a window kept theirs")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        appearance = .appearing
        calls.willAppear = true
        letGoUnclosed = false
        // The offline models' lines and status go to the keyboard being shown (viewDidLoad bound them to
        // the last one loaded, which can be one iOS makes and never shows).
        bindEngines()
        followEnginePickedElsewhere()
        // For the app's setup card: Full Access was on when this keyboard was last shown.
        if settings.isShared { settings.defaults.set(Date().timeIntervalSince1970, forKey: SettingsStore.fullAccessSeenKey) }
        if mode == .typing {
            // Let go when this keyboard last closed: a new one (switchTo calls its willShow).
            if typingView == nil { switchTo(.typing) } else { typingView?.willShow() }
            takeUpKeptDictation()
        } else {
            typingView?.hostTextChanged()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // A backstop: shown again without viewWillAppear would be a blank keyboard (never seen; logged).
        if mode == .typing, typingView == nil {
            note("Keyboard shown without a typing screen: made one now")
            switchTo(.typing)
        }
        noteLook(changed: false)
        appearance = .shown
        calls.didAppear = true
        // Again here: a keyboard iOS loaded after this one's viewWillAppear may have taken them.
        bindEngines()
        if mode == .typing {
            typingView?.didShow()
            letGoOfAbandonedKeyboards()
        }
        guard mode == .micTest else { return }
        note("screen shown")
        updateAppHint()
    }

    /// iOS is about to swap what it knows about the text field: until `textDidChange`, nothing here may touch it.
    override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        field.willChange()
    }

    /// The typing screen closed with a dictation running. Only a real closing keeps it: going to the Mic Test ends it.
    func typingKeepDictation(_ kept: KeptDictation) {
        let log = eventLog, screen = screenID
        kept.wait(note: { log?.append("[\(screen)] " + $0) }, gone: { [weak self, weak kept] in
            if self?.keptDictation === kept { self?.keptDictation = nil }
        })
        guard appearance == .closing else { return kept.drop("the keyboard closed") }
        keptDictation?.drop("another dictation")
        kept.content = field.content
        keptDictation = kept
    }

    /// Opening again with a dictation kept from the moment before: this keyboard never left its field if the field's ID is
    /// the same, so it goes on (its text is typed once the keyboard is on screen: `viewDidAppear`).
    private func takeUpKeptDictation() {
        guard let kept = keptDictation, let typingView else { return }
        keptDictation = nil
        guard field.id == kept.field, field.content == kept.content, typingAllowsDictation else { return kept.drop("another field") }
        guard let (closedFor, watch) = kept.takeUp() else { return }
        note(String(format: "Dictation kept: the keyboard closed and is back after %.2f s, same field, ", closedFor)
             + (kept.session.phase == .ended ? "already written" : "still being written"))
        typingView.takeUp(kept, watch: watch)
        // iOS always says when the keyboard is on screen; should it ever not, the text doesn't wait for good.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak typingView] in typingView?.dictationMayType() }
    }

    /// Another text field, or the cursor moved: follow its capitals and return key.
    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        field.didChange()
        typingView?.hostTextChanged()
    }

    /// iPhone held sideways: smaller keys (not tested on the phone yet).
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // Build 17's backstop: its typing screen went while iOS kept it out of a window unclosed, and now
        // it's in a window again without viewWillAppear. Not seen yet; logged.
        if letGoUnclosed, mode == .typing, typingView == nil, view.window != nil {
            letGoUnclosed = false
            note("A keyboard let go unclosed is in a window again without viewWillAppear: made a new typing screen")
            switchTo(.typing, remember: false)
        }
        typingView?.setCompactHeight(traitCollection.verticalSizeClass == .compact)
    }

    /// If a test never finished last time (pending marker left behind), record that as its result.
    private func recordKilledRuns() {
        guard let store else { return }
        for orphan in store.orphanedPending() {
            var killed = orphan
            killed.finishedAt = Date()
            killed.capturedAudio = false
            killed.error = PendingVerdict.explain(markerPID: orphan.processID, currentPID: getpid())
            killed.steps.append("Found on the next keyboard launch: the run never finished")
            _ = try? store.save(killed, audio: nil)
            store.clearPending(orphan.route)
            addToReport(killed.oneLine)
            log("⚠️ " + killed.oneLine)
        }
    }

    // MARK: UI

    private func buildMicTestUI() -> UIView {
        header.text = Self.headerText
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.adjustsFontSizeToFitWidth = true

        let routeRow = makeRow([("1 · Web", #selector(runWeb)),
                                ("2 · App", #selector(runApp)),
                                ("3 · Direct", #selector(runDirect))], prominent: true)
        let toolRow = makeRow([("Insert report", #selector(insertReport)),
                               ("Delete saved", #selector(deleteSaved)),
                               ("Keyboard", #selector(backToTyping))], prominent: false)
        if field.showsGlobe {
            let globe = UIButton(type: .system)
            globe.setImage(UIImage(systemName: "globe"), for: .normal)
            globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            toolRow.addArrangedSubview(globe)
        }

        levelLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        levelLabel.text = "Level: —"

        logView.isEditable = false
        logView.isSelectable = false
        logView.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        logView.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.7)
        logView.layer.cornerRadius = 10

        let stack = UIStackView(arrangedSubviews: [header, routeRow, toolRow, levelLabel, logView])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        view.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            container.topAnchor.constraint(equalTo: view.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])
        return container
    }

    private func makeRow(_ items: [(String, Selector)], prominent: Bool) -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 6
        row.distribution = .fillEqually
        for (title, action) in items {
            var configuration: UIButton.Configuration = prominent ? .filled() : .gray()
            configuration.title = title
            configuration.cornerStyle = .capsule
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = .systemFont(ofSize: 14, weight: .semibold)
                return outgoing
            }
            let button = UIButton(configuration: configuration)
            button.addTarget(self, action: action, for: .touchUpInside)
            row.addArrangedSubview(button)
            if prominent { routeButtons.append(button) }
        }
        return row
    }

    /// Shows a line and keeps it in the keyboard's log file, which outlives this screen.
    private func log(_ line: String) {
        note(line)
        show("\(Self.clock.string(from: Date())) \(line)")
    }

    /// On screen only.
    private func show(_ text: String) {
        logView.text = logView.text.isEmpty ? text : logView.text + "\n" + text
        let length = (logView.text as NSString).length
        if length > 0 { logView.scrollRangeToVisible(NSRange(location: length - 1, length: 1)) }
    }

    /// In the log file only, tagged with this screen's ID.
    private func note(_ line: String) {
        eventLog?.append("[\(screenID)] " + line)
    }

    /// The report lives in a file, so a rebuilt keyboard screen still has it for "Insert report".
    /// If the file can't be written, the line is kept in memory instead of being lost.
    private func addToReport(_ line: String) {
        if reportLog?.append(line) != true {
            memoryReport.append(line)
        }
    }

    /// After an app switch iOS builds a fresh keyboard screen. In build 2 that screen said nothing
    /// about test 2, and the next touch pressed no button. Now the header says what to do.
    private func updateAppHint() {
        let live = hasFullAccess && !busy && appClient.isSessionAlive()
        header.text = live ? "▶ \(KeyboardSettingsView.appName)'s mic is on: tap 2 · App now and talk 3 s" : Self.headerText
        header.textColor = live ? .systemOrange : .label
        if live && !appHintShown {
            log("App: the app's mic session is live → tap 2 · App now to record")
        }
        appHintShown = live
    }

    /// The Mic Test app's own log, read from the shared folder: what the app did while we waited.
    private func showAppDiary(lines count: Int) {
        guard hasFullAccess else {
            return log("App diary: needs Full Access (the app's log is in the shared folder)")
        }
        let entries = EventLog.appGroup(LogFiles.app)?.entries(since: Date().addingTimeInterval(-600)) ?? []
        guard !entries.isEmpty else {
            return log("App diary: nothing from the app in the last 10 min")
        }
        show("App diary (the app's last \(min(count, entries.count)) lines):")
        entries.suffix(count).forEach { show("   \(Self.clock.string(from: $0.date)) \($0.text)") }
    }

    private func showLevel(_ decibels: Double) {
        let bars = max(0, min(20, Int((decibels + 60) / 3)))
        levelLabel.text = String(format: "Level: %4.0f dB ", decibels) + String(repeating: "▮", count: bars)
    }

    // MARK: Routes

    /// Tests 1 and 3 must not run while the Mic Test app still holds the mic (route 2's session).
    private func appMicIsOff(_ name: String) -> Bool {
        guard hasFullAccess, appClient.isSessionAlive() else { return true }
        appClient.stopAppSession()
        log("\(name): \(KeyboardSettingsView.appName) still has its mic on → asked it to stop. Tap \(name) again in 2 seconds.")
        return false
    }

    /// Build 3's test 1b (keep the music) has no button; its code is still in WebMicProbe (`keepMusic`),
    /// unused.
    @objc private func runWeb() {
        guard appMicIsOff("1 · Web"), begin(.webView, "1 · Web: a hidden web view records (the Nov-2026 trick)") else { return }
        let prefix = "Web: "
        // Lines written after this screen is gone go straight to the log file.
        let file = eventLog
        let tag = "[\(screenID)] \(prefix)"
        let probe = WebMicProbe(seconds: Self.seconds, result: newResult(.webView),
                                onStep: { [weak self] in self?.log(prefix + $0) },
                                onLevel: { [weak self] in self?.showLevel($0) },
                                lateNote: { file?.append(tag + $0) })
        webProbe = probe
        probe.run(in: view) { [weak self] result, audio in
            self?.webProbe = nil
            self?.finish(result, audio: audio)
        }
    }

    @objc private func runApp() {
        guard begin(.appSession, "2 · App: \(KeyboardSettingsView.appName) records in the background (the old way)") else { return }
        guard hasFullAccess else {
            log("App: ✗ needs Full Access (shared folder and signals)")
            return end()
        }
        log("App: " + appClient.heartbeatDescription())
        if appClient.isSessionAlive() {
            log("App: the app's session is live → asking it to record 3 s. Talk now.")
            let requestID = UUID().uuidString
            let sent = Date()
            do {
                try appClient.requestCapture(requestID: requestID, timeout: 10) { [weak self] answered in
                    self?.log(String(format: "App: %@ %.1f s after the request",
                                     answered ? "the app said done" : "no done signal", Date().timeIntervalSince(sent)))
                    self?.showAppResult(requestID: requestID, answered: answered)
                }
                log("App: request \(requestID.prefix(8)) written to the shared folder and signalled")
            } catch {
                addToReport("App: FAIL — could not send the request: \(error.localizedDescription)")
                log("App: ✗ could not send the request: \(error.localizedDescription)")
                end()
            }
        } else {
            showAppDiary(lines: 3)
            log("App: no live session → opening \(KeyboardSettingsView.appName)…")
            appClient.openApp(from: self, log: { [weak self] in self?.log("App: " + $0) }) { [weak self] summary in
                self?.addToReport("App (opening): " + summary)
                self?.log("App: when the app says “Session running”, come back here (swipe right along the bottom edge, or tap ◀ at the top left) and tap 2 again.")
                self?.end()
            }
        }
    }

    /// Shows the app's result for this request only, then checks that the app's mic went off.
    private func showAppResult(requestID: String, answered: Bool) {
        let saved = answered ? (try? store?.result(forRequest: requestID)) ?? nil : nil
        if let saved {
            saved.steps.forEach { log("App (in the app): " + $0) }
            addToReport(saved.oneLine)
            log(saved.oneLine)
        } else if answered {
            addToReport("App: FAIL — the app answered but saved no result for this request")
            log("App: ✗ the app answered but saved no result for this request")
            showAppDiary(lines: 6)
        } else {
            addToReport("App: FAIL — the app did not answer within 10 s")
            log("App: ✗ no answer from the app within 10 s")
            showAppDiary(lines: 6)
        }
        log("App: checking in 4 s that the app turned its mic off…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            let off = !self.appClient.isSessionAlive()
            let line = "App: mic session ended after the test: " + (off ? "yes" : "NO, still running")
            self.addToReport(line)
            self.log(line + " (\(self.appClient.heartbeatDescription()))")
            if !off {
                self.appClient.stopAppSession()
                self.log("App: asked \(KeyboardSettingsView.appName) to stop its mic now")
            }
            self.end()
        }
    }

    @objc private func runDirect() {
        guard appMicIsOff("3 · Direct"),
              begin(.direct, "3 · Direct: the keyboard records by itself (may crash it)") else { return }
        let result = newResult(.direct)
        try? store?.markPending(result)
        let probe = DirectMicProbe(seconds: Self.seconds, result: result,
                                   onStep: { [weak self] in self?.log("Direct: " + $0) },
                                   onLevel: { [weak self] in self?.showLevel($0) })
        directProbe = probe
        probe.run { [weak self] result, audio in
            self?.directProbe = nil
            self?.finish(result, audio: audio)   // clears the pending marker after saving
        }
    }

    private func newResult(_ route: ProbeRoute) -> ProbeResult {
        var result = ProbeResult(route: route, system: systemText, hasFullAccess: hasFullAccess)
        result.build = Self.build
        result.processID = getpid()
        return result
    }

    private func begin(_ route: ProbeRoute, _ title: String) -> Bool {
        guard !busy else {
            log("Busy — wait for the current test to finish.")
            return false
        }
        busy = true
        routeButtons.forEach { $0.isEnabled = false }
        updateAppHint()
        log("— \(title) —")
        memorySampler = MemorySampler()
        memorySampler?.start()
        cpuDuring = CPUWindow()
        return true
    }

    private func end() {
        memorySampler?.stop()
        memorySampler = nil
        cpuDuring = nil
        busy = false
        routeButtons.forEach { $0.isEnabled = true }
        levelLabel.text = "Level: —"
        updateAppHint()
    }

    /// Adds memory and CPU numbers and saves at once, so the result survives the keyboard closing.
    /// Then waits for things to settle, measures idle CPU, and saves again over the same file.
    private func finish(_ result: ProbeResult, audio: Data?) {
        var final = result
        final.cpuDuringPercent = cpuDuring?.percent()
        if let memory = memorySampler?.stop() {
            final.memoryPeakMB = memory.peakMB
            final.memoryLimitEstimateMB = memory.limitMB
        }
        memorySampler = nil
        final.finishedAt = Date()
        final = save(final, audio: audio)
        store?.clearPending(final.route)
        if final.cancelledReason != nil {
            addToReport(final.oneLine)
            log(final.oneLine)
            return end()
        }
        log("Measuring the keyboard's idle CPU for 5 s — don't touch anything…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.measureIdleCPU(seconds: 5) { percent in
                guard let self else { return }
                final.cpuIdleAfterPercent = percent
                final = self.save(final, audio: nil)
                self.addToReport(final.oneLine)
                self.log(final.oneLine)
                self.end()
            }
        }
    }

    @discardableResult
    private func save(_ result: ProbeResult, audio: Data?) -> ProbeResult {
        guard let store else { return result }
        do {
            return try store.save(result, audio: audio)
        } catch {
            log("✗ Could not save: \(error.localizedDescription)")
            return result
        }
    }

    // MARK: Tools

    @objc private func insertReport() {
        let header = "\(KeyboardSettingsView.appName) build \(Self.build) · \(systemText) · Full Access \(hasFullAccess ? "on" : "off")"
        let saved = reportLog?.entries(since: Date().addingTimeInterval(-3_600))
            .map { "\(Self.clock.string(from: $0.date)) \($0.text)" } ?? []
        let lines = saved + memoryReport
        let body = lines.isEmpty ? ["(no tests in the last hour)"] : lines
        field.insert(([header] + body).joined(separator: "\n") + "\n")
        note("report inserted (\(lines.count) lines)")
    }

    @objc private func deleteSaved() {
        do {
            try store?.deleteAll()
            reportLog?.clear()
            memoryReport.removeAll()
            log("Deleted saved results, recordings and the report. The logs stay.")
        } catch {
            log("✗ Delete failed: \(error.localizedDescription)")
        }
    }

    // MARK: Measurements

    private func measureIdleCPU(seconds: Double, done: @escaping (Double) -> Void) {
        let window = CPUWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done(window.percent()) }
    }

    private func memoryLine(_ prefix: String) -> String {
        let used = ProcessMetrics.footprintBytes().map(ProcessMetrics.megabytes) ?? -1
        guard let left = ProcessMetrics.availableBytes().map(ProcessMetrics.megabytes) else {
            return String(format: "%@: %.1f MB used", prefix, used)
        }
        return String(format: "%@: %.1f MB used, %.1f MB left → limit ≈ %.0f MB", prefix, used, left, used + left)
    }

    private func logSpeechLanguages() async {
        let supported = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        let relevant: ([String]) -> String = { list in
            let picked = list.filter { $0.hasPrefix("es") || $0 == "en-US" }.sorted()
            return picked.isEmpty ? "none" : picked.joined(separator: " ")
        }
        log("Apple on-device speech — supported: \(relevant(supported)); installed: \(relevant(installed))")
    }
}

// MARK: - Typing screen (builds 4 and 5)

extension KeyboardViewController: TypingKeyboardHost {
    /// Shows the typing screen or the Mic Test, building each the first time it's needed, and remembers the
    /// choice. remember: false when it wasn't picked by hand (build 17's layout backstop on a kept
    /// keyboard), so the next keyboard still opens on the last pick.
    private func switchTo(_ newMode: Mode, remember: Bool = true) {
        mode = newMode
        if remember { UserDefaults.standard.set(newMode.rawValue, forKey: Self.modeKey) }
        switch newMode {
        case .typing:
            micTestView?.isHidden = true
            if typingScreenStale {
                typingScreenStale = false
                if typingView?.isHidden == true { letGoOfTypingScreen() }
            }
            let typing = typingView ?? makeTypingView()
            typing.isHidden = false
            typing.willShow()   // the text may have changed meanwhile (Insert report ends with a new line)
            heightConstraint?.constant = typing.preferredHeight
        case .micTest:
            typingView?.willHide()
            typingView?.isHidden = true
            heightConstraint?.constant = Self.micTestHeight
            if let micTestView {
                micTestView.isHidden = false
            } else {
                micTestView = buildMicTestUI()
                startMicTest()
            }
            updateAppHint()
        }
    }

    private func makeTypingView() -> TypingKeyboardView {
        let typing = TypingKeyboardView(build: Self.build, settings: settings)
        typing.host = self
        typing.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(typing)
        NSLayoutConstraint.activate([
            typing.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            typing.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            typing.topAnchor.constraint(equalTo: view.topAnchor),
            typing.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        typingView = typing
        letGoUnclosed = false
        note("Typing screen opened · build \(Self.build) · key size \(typing.keySize.rawValue) · Full Access \(hasFullAccess ? "on" : "off")"
             + " · swipe look \(typing.swipeLook.rawValue) · tint \(typing.tint.rawValue)"
             + " · light \(typing.lightsInUse?.rawValue ?? "none")")
        noteEarlierKeyboards(new: typing)
        return typing
    }

    /// One line per typing screen made (counts and MB only): how many keyboards from earlier openings
    /// are still in memory, controller, view and typing screen counted apart, so the log says which
    /// one iOS keeps.
    private func noteEarlierKeyboards(new typing: TypingKeyboardView) {
        func alive(_ list: [WeakObject], except current: AnyObject) -> Int {
            list.filter { $0.object != nil && $0.object !== current }.count
        }
        Self.madeTypingScreens.removeAll { $0.object == nil }
        let controllers = alive(Self.madeControllers, except: self)
        let shells = alive(Self.madeShells, except: view)
        let screens = alive(Self.madeTypingScreens, except: typing)
        // Out of every one made earlier in this process (dead entries are dropped, the totals kept).
        let earlierControllers = Self.madeCounts.controllers - 1
        note("Earlier keyboards still in memory: \(controllers) of \(earlierControllers) controllers, "
             + "\(shells) of \(earlierControllers) views, \(screens) of \(Self.madeCounts.typingScreens) typing screens"
             + TypingKeyboardView.memoryNote())
        Self.madeTypingScreens.append(WeakObject(typing))
        Self.madeCounts.typingScreens += 1
    }

    /// The Mic Test's "Keyboard" button.
    @objc private func backToTyping() {
        guard !busy else { return log("Busy — wait for the current test to finish.") }
        switchTo(.typing)
    }

    /// Beta 47: light or dark is the mode iOS gives the keyboard, and everything here follows it by itself. It turns with the phone,
    /// and with the field where an app asks for a light or a dark keyboard (about 10 ms after the field's answer, before the keyboard
    /// is on screen). Until beta 46 the field's answer was laid over it: for a field that asks for nothing that is the phone's
    /// mode at the moment it was opened, and it stays that, so once the phone had changed, white keys lay on iOS's dark tray.
    /// The answer is only read for the log, on opening, where the two should agree (they always have). Never at a change: that also
    /// reaches keyboards iOS has kept, whose text field is no longer theirs to touch (beta 32's crash).
    private func noteLook(changed: Bool) {
        let mode = traitCollection.userInterfaceStyle == .dark ? "dark" : "light"
        if changed { return note("Look: iOS's mode is now \(mode)") }
        let asked = field.appearance == .dark ? "dark" : field.appearance == .light ? "light" : mode
        if asked != mode { note("Look: \(mode) on opening, though the field asks for \(asked)") }
    }

    var typingShowsGlobe: Bool { field.showsGlobe }
    var typingContextBefore: String? { field.before }
    var typingContextAfter: String? { field.after }
    var typingSelectedText: String? { field.selected }
    var typingReturnKeyType: UIReturnKeyType { field.returnKey ?? .default }

    var typingAutoCapMode: AutoCapMode {
        guard let type = field.capitals else { return .sentences }
        switch type {
        case .none: return .off
        case .words: return .words
        case .sentences: return .sentences
        case .allCharacters: return .allCharacters
        @unknown default: return .sentences
        }
    }

    /// No suggestions in password and one-time-code fields, and no word kept in memory there.
    var typingAllowsSuggestions: Bool {
        if field.isSecure { return false }
        guard let content = field.content else { return true }
        return ![.password, .newPassword, .oneTimeCode].contains(content)
    }

    /// No corrections where the field asks for none, or where they'd break what's typed: web and
    /// email addresses and user names.
    var typingAllowsAutocorrect: Bool {
        guard typingAllowsSuggestions, field.correction != .no else { return false }
        if let keyboard = field.keyboard, [.URL, .emailAddress].contains(keyboard) { return false }
        guard let content = field.content else { return true }
        return ![.URL, .emailAddress, .username].contains(content)
    }

    /// Contact names (never corrected) and the user's text replacements, from iOS. Kept in memory
    /// only.
    func typingRequestLexicon(_ done: @escaping (UserLexicon) -> Void) {
        requestSupplementaryLexicon { lexicon in
            let lexicon = UserLexicon(entries: lexicon.entries.map { (userInput: $0.userInput, documentText: $0.documentText) })
            DispatchQueue.main.async { done(lexicon) }
        }
    }

    func typingNote(_ line: String) { note(line) }
    var typingDocumentID: UUID? { field.id }

    /// The mic in the bar: only with Full Access (the microphone needs it), never in password or code fields.
    var typingAllowsDictation: Bool { hasFullAccess && typingAllowsSuggestions }

    func typingDictationParts(in view: UIView) -> DictationParts {
        let choice = typingDictationChoice
        #if targetEnvironment(simulator)
        // The simulator's microphone would be the Mac's: dictation never opens it there. Nor does it ever
        // use ElevenLabs: no key is read and nothing goes to the cloud from the simulator.
        let recorder: DictationRecorder = NoMicRecorder()
        #else
        let recorder: DictationRecorder = WebMicRecorder(
            host: view,
            voiceProcessing: MicProcessing.voiceProcessing(in: hasFullAccess ? UserDefaults(suiteName: MicTestIDs.appGroup) : nil))
        #endif
        // The ★ words (build 13), for the engines that take them: Apple's and ElevenLabs.
        let hints = dictionary.dictationWords
        // The languages dictation may write (build 15), as picked now.
        let languages = typingDictationLanguages
        // Beta 31: the ★ words for the offline engines' hints too, and the app's Clean up switch for Kirinki (beta 34: and
        // Parakeet).
        let cleansUp = settings.defaults.object(forKey: SettingsStore.Key.elevenLabsCleanup) as? Bool ?? true
        LocalEngines.shared.starred = hints
        LocalEngines.shared.ownWords = dictionary.protectedWords
        LocalEngines.shared.cleansUp = cleansUp
        LocalEngines.shared.library = { Self.libraryGate.library.terms }
        switch choice {
        case .parakeet, .kirinki:
            // Build 12: a model on this iPhone. Its audio never leaves the phone, and it never falls back to
            // the cloud: a missing model ends the dictation with a message instead.
            guard let model = LocalEngines.shared.model(choice) else {
                note("Dictation engine: \(choice.title) (shared folder unavailable)")
                return DictationParts(recorder: recorder, makeEngine: {
                    UnavailableEngine(failure: DictationFailure(code: "localNoFolder",
                                                                message: "\(choice.title) needs Full Access to reach its files."))
                }, hearsBothLanguages: true)
            }
            note("Dictation engine: \(choice.title) (on this iPhone), "
                 + (choice == .kirinki ? "English only" : "languages: \(languages.rawValue)") + ", clean-up: \(cleansUp ? "on" : "off")")
            return DictationParts(recorder: recorder,
                                  makeEngine: { LocalEngines.shared.engine(for: model, languages: languages) },
                                  hearsBothLanguages: true)
        case .apple:
            note("Dictation engine: Apple's (picked)")
            return DictationParts(recorder: recorder, makeEngine: { AppleSpeech.makeEngine(hints: hints) })
        case .gemini:
            return geminiParts(recorder: recorder, hints: hints, cleansUp: cleansUp)
        case .transcribeLive:
            return transcribeLiveParts(recorder: recorder, hints: hints, cleansUp: cleansUp)
        case .elevenLabs, .auto:
            break
        }
        #if targetEnvironment(simulator)
        note("Dictation engine: Apple's (simulator: no cloud)")
        return DictationParts(recorder: recorder, makeEngine: { AppleSpeech.makeEngine(hints: hints) })
        #else
        // "ElevenLabs+" (build 36): Parakeet on this iPhone behind ElevenLabs. Offline it dictates from the
        // tap; online it takes over (with everything heard) if ElevenLabs fails. Not installed: no backup.
        let backup = choice == .auto ? parakeetBackup(languages: languages) : nil
        let plus = choice == .auto ? "ElevenLabs+, " : ""
        if choice == .auto {
            if let backup, NetworkWatch.shared.isOffline {
                note("Dictation engine: ElevenLabs+ → \(backup.name) (no internet), languages: \(languages.rawValue)")
                return DictationParts(recorder: recorder, makeEngine: backup.makeEngine, hearsBothLanguages: true)
            }
            if backup == nil, !hasFullAccess || !(LocalEngines.shared.model(.parakeet)?.isInstalled ?? false) {
                note("ElevenLabs+: Parakeet isn't on this iPhone or can't be reached (Full Access, the app's Dictation tab), so no backup")
            }
        }
        // With an ElevenLabs key saved in the app, dictation goes to ElevenLabs; without it, to Apple's
        // engine on this iPhone (ElevenLabs+: to Parakeet). The key is read at each tap, so saving or
        // removing it in the app counts from the next dictation.
        switch CloudKey.read(accessGroup: MicTestIDs.appGroup) {
        case .key(let key):
            // The ★ words go along as keyterms (build 13). They only help ElevenLabs spell, so a
            // dictation never depends on them: see `KeytermPolicy` and the engine's one retry without.
            let wanted = Scribe.keyterms(from: hints)
            let keyterms = !wanted.isEmpty && Self.keytermPolicy.takeTurn() ? wanted : []
            let (libraryTerms, libraryNote) = Self.libraryGate.takeTurn()
            // Beta 7: ElevenLabs takes out uh/um and cut-off restarts (`TranscriptCleanup`); a switch in the app.
            let cleanup = cleansUp
            note("Dictation engine: \(plus)ElevenLabs (key found\(backup.map { ", backup: \($0.name), \(NetworkWatch.shared.line)" } ?? "")), languages: \(languages.rawValue)"
                 + (wanted.isEmpty ? "" : ", \(keyterms.count) of \(wanted.count) keyterms sent"
                    + (keyterms.isEmpty ? " (\(Self.keytermPolicy.summary))" : ""))
                 + ", keyterm library: " + libraryNote + ", clean-up: " + (cleanup ? "on" : "off"))
            // Weak here too: the inner [weak self] alone made this closure hold the keyboard strongly, and the
            // dictation parts keep it (build 28 review).
            let watchLibrary: (CloudDictationEngine) -> Void = { [weak self] engine in
                guard !libraryTerms.isEmpty else { return }
                engine.onLibrary = { [weak self] outcome in
                    Self.libraryGate.note(outcome)
                    // Taken is the usual case and needs no line.
                    if outcome != .started {
                        self?.note("ElevenLabs keyterm library: \(outcome) → \(Self.libraryGate.summary)")
                    }
                }
            }
            // Held to the languages picked; should ElevenLabs ever refuse that setting, the same tap goes
            // on without it (`withoutLanguages`) and the dictation's log line says so.
            // Beta 7: also the way around the clean-up, should ElevenLabs ever refuse it: this last try goes
            // without it (and the engine stops waiting for edits), so with the clean-up on it's always there.
            let unheld: (() -> DictationSocket)? = languages.allowed == nil && !cleanup
                ? nil : { URLSessionDictationSocket(url: Scribe.url(), key: key) }
            return DictationParts(recorder: recorder, makeEngine: { [weak self] in
                guard !keyterms.isEmpty else {
                    let engine = CloudDictationEngine(
                        socket: URLSessionDictationSocket(url: Scribe.url(languages: languages, cleanup: cleanup), key: key),
                        withoutLanguages: unheld, keytermLibrary: libraryTerms, cleanup: cleanup)
                    watchLibrary(engine)
                    return engine
                }
                let engine = CloudDictationEngine(
                    socket: URLSessionDictationSocket(url: Scribe.url(keyterms: keyterms, languages: languages,
                                                                      cleanup: cleanup), key: key),
                    withoutKeyterms: { URLSessionDictationSocket(url: Scribe.url(languages: languages, cleanup: cleanup), key: key) },
                    withoutLanguages: unheld, keytermLibrary: libraryTerms, cleanup: cleanup)
                watchLibrary(engine)
                engine.onKeyterms = { [weak self] outcome in
                    Self.keytermPolicy.note(outcome)
                    // A session that started is the usual case and needs no line.
                    if outcome != .started {
                        self?.note("ElevenLabs keyterms: \(outcome) → \(Self.keytermPolicy.summary)")
                    }
                }
                return engine
            }, hearsBothLanguages: true, fallback: backup)
        case .none:
            if let backup {
                note("Dictation engine: ElevenLabs+ → \(backup.name) (no ElevenLabs key saved), languages: \(languages.rawValue)")
                return DictationParts(recorder: recorder, makeEngine: backup.makeEngine, hearsBothLanguages: true)
            }
            note("Dictation engine: Apple's (no ElevenLabs key saved)")
        case .failed(let why):
            if let backup {
                note("Dictation engine: ElevenLabs+ → \(backup.name) (ElevenLabs key not readable: \(why)), languages: \(languages.rawValue)")
                return DictationParts(recorder: recorder, makeEngine: backup.makeEngine, hearsBothLanguages: true)
            }
            note("Dictation engine: Apple's (ElevenLabs key not readable: \(why))")
        }
        return DictationParts(recorder: recorder, makeEngine: { AppleSpeech.makeEngine(hints: hints) })
        #endif
    }

    /// Beta 36: the whole recording goes to Gemini 3.5 Flash at done, with the listening prompt and the ★ words in it. No
    /// backup and no second try: a failure ends the dictation and the bar says why. No key, or no internet, ends it before
    /// the mic opens. The key is read at each tap; the simulator never reads one (and never reaches Gemini).
    private func geminiParts(recorder: DictationRecorder, hints: [String], cleansUp: Bool) -> DictationParts {
        #if targetEnvironment(simulator)
        let key = GeminiKey.forDictation(.none)
        #else
        let key = GeminiKey.forDictation(GeminiKey.read(accessGroup: MicTestIDs.appGroup))
        #endif
        let found: String
        switch key {
        case .success: found = "key found"
        case .failure(let failure): found = failure.code
        }
        note("Dictation engine: Gemini (\(found), \(NetworkWatch.shared.line)), \(Gemini.starCount(hints)) ★ words in its prompt, "
             + "languages: \(typingDictationLanguages.rawValue) (not held), clean-up: \(cleansUp ? "on" : "off")")
        return DictationParts(recorder: recorder, makeEngine: {
            GeminiDictationEngine(key: key, words: hints, cleansUp: cleansUp, isOffline: { NetworkWatch.shared.isOffline })
        }, hearsBothLanguages: true, textLimit: Gemini.textLimit(audioSeconds:))
    }

    /// Beta 37: Gemini Transcribe Live 1, streamed while talking, with the Gemini key and, as its vocabulary, the ★ words and then
    /// the Salvadoran and Bible lists (the keyterm library, read here without taking ElevenLabs' turn), up to 1,000. No backup and
    /// no second try. The key goes in the `x-goog-api-key` header; the simulator never reads a key.
    private func transcribeLiveParts(recorder: DictationRecorder, hints: [String], cleansUp: Bool) -> DictationParts {
        #if targetEnvironment(simulator)
        let key = GeminiKey.forDictation(.none)
        #else
        let key = GeminiKey.forDictation(GeminiKey.read(accessGroup: MicTestIDs.appGroup))
        #endif
        let (vocabulary, starred) = TranscribeLive.vocabulary(starred: hints, library: Self.libraryGate.library.terms)
        let found: String
        switch key {
        case .success: found = "key found"
        case .failure(let failure): found = failure.code
        }
        note("Dictation engine: Transcribe Live (\(found), \(NetworkWatch.shared.line)), vocabulary \(vocabulary.count) terms (\(starred) ★), "
             + "languages: \(typingDictationLanguages.rawValue) (not held), clean-up: \(cleansUp ? "on" : "off")")
        return DictationParts(recorder: recorder, makeEngine: {
            TranscribeLiveDictationEngine(key: key, vocabulary: vocabulary, starred: starred, cleansUp: cleansUp,
                                          isOffline: { NetworkWatch.shared.isOffline })
        }, hearsBothLanguages: true)
    }

    /// "ElevenLabs+" (build 36): Parakeet as the backup, when it's on this iPhone and the shared folder can be
    /// reached (Full Access). Its audio never leaves the phone.
    private func parakeetBackup(languages: DictationLanguages) -> DictationFallback? {
        guard hasFullAccess, let model = LocalEngines.shared.model(.parakeet), model.isInstalled else { return nil }
        // Not ready on this build: it couldn't take over (it refuses a first load mid-dictation), so this
        // dictation goes without a backup and Parakeet gets ready now, for the next one.
        guard LocalEngines.shared.isReady(.parakeet) else {
            LocalEngines.shared.picked(.parakeet)
            note("ElevenLabs+: Parakeet isn't ready on this build yet (getting it ready), so no backup this time")
            return nil
        }
        return DictationFallback(name: "Parakeet", replacing: "ElevenLabs") {
            LocalEngines.shared.engine(for: model, languages: languages)
        }
    }

    /// Which engine dictates: picked in the settings (build 12), kept with the other settings.
    var typingDictationChoice: DictationChoice { DictationChoice.load(from: settings.defaults).withButton }

    func typingChooseDictation(_ choice: DictationChoice) {
        guard choice != typingDictationChoice else { return }
        choice.save(to: settings.defaults)
        settings.changed()
        note("Dictation engine picked: \(choice.title)")
        // The other models' memory goes (a loading one's when its load ends).
        // ElevenLabs+ keeps Parakeet (its backup) and gets it ready now if this keyboard never did.
        actOnEngine(choice)
    }

    /// The models' memory follows the picked engine: the others are freed and the picked one is got ready.
    /// ElevenLabs+ keeps Parakeet (its backup) and gets it ready if this keyboard never did.
    private func actOnEngine(_ choice: DictationChoice) {
        UserDefaults.standard.set(choice.rawValue, forKey: Self.engineActedOnKey)
        let model: DictationChoice = choice == .auto ? .parakeet : choice
        LocalEngines.shared.unloadAll(except: model)
        if hasFullAccess { LocalEngines.shared.picked(model) }
    }

    /// Redesign beta: the engine can be picked in the app too. The last engine this keyboard acted on stays
    /// here (its own defaults, not a setting), so a pick made in the app is acted on at the next open.
    private static let engineActedOnKey = "dictationEngineActedOn"

    private func followEnginePickedElsewhere() {
        let current = typingDictationChoice
        guard let acted = UserDefaults.standard.string(forKey: Self.engineActedOnKey) else {
            UserDefaults.standard.set(current.rawValue, forKey: Self.engineActedOnKey)
            return
        }
        guard acted != current.rawValue else { return }
        // A pick with no button (Whisper until 2026-12-15, Parakeet, Apple) became ElevenLabs+ on its own: not
        // something picked in the app.
        note(DictationChoice.offered.contains { $0.rawValue == acted }
             ? "Dictation engine picked in the app: \(current.title)"
             : "Dictation engine: \(acted) has no button now, so \(current.title)")
        actOnEngine(current)
    }

    /// Which languages dictation may write (build 15): English and Spanish before any pick.
    var typingDictationLanguages: DictationLanguages { DictationLanguages.load(from: settings.defaults) }

    func typingChooseDictationLanguages(_ languages: DictationLanguages) {
        guard languages != typingDictationLanguages else { return }
        languages.save(to: settings.defaults)
        settings.changed()
        note("Dictation languages picked: \(languages.rawValue)")
    }

    func typingDictationStatus(_ choice: DictationChoice) -> String {
        var keySaved = false
        #if !targetEnvironment(simulator)
        if choice == .elevenLabs || choice == .auto, case .key = CloudKey.read(accessGroup: MicTestIDs.appGroup) { keySaved = true }
        if choice == .gemini || choice == .transcribeLive, case .key = GeminiKey.read(accessGroup: MicTestIDs.appGroup) { keySaved = true }
        #endif
        return LocalEngines.shared.status(choice, fullAccess: hasFullAccess, cloudKeySaved: keySaved)
    }

    /// The emoji panel is opening: its pictures can take +118 MB, so the offline models go first (they
    /// load again at the next dictation, in about a second).
    // MARK: The personal dictionary (build 13)

    var typingDictionaryAvailable: Bool { hasFullAccess && DictionaryStore.shared() != nil }

    func typingLoadDictionary(_ done: @escaping (LoadedDictionary) -> Void) {
        guard hasFullAccess, let store = DictionaryStore.shared() else { return }
        let date = store.modificationDate()
        guard !dictionaryRead || date != dictionaryDate else { return }
        dictionaryRead = true
        dictionaryDate = date
        dictionaryTurn += 1
        let turn = dictionaryTurn
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = LoadedDictionary(store.load())
            let unreadable = loaded.dictionary.entries.isEmpty && store.isUnreadable()
            let aside = store.setAsideCount()
            DispatchQueue.main.async {
                guard let self, self.dictionaryTurn == turn else { return }
                self.dictionary = loaded.dictionary
                self.noteUnreadable(now: unreadable, setAside: aside)
                done(loaded)
            }
        }
    }

    /// Once per keyboard process, and counts only: the dictionary's file can't be read (it counts as
    /// empty), or earlier ones were set aside. The app says the same.
    private func noteUnreadable(now: Bool, setAside: Int) {
        guard now || setAside > 0, !Self.unreadableNoted else { return }
        Self.unreadableNoted = true
        note("Dictionary: " + (now ? "the word file can't be read (counts as empty); " : "")
             + "\(setAside) unreadable file(s) set aside so far")
    }

    func typingAddToDictionary(_ word: String,
                               _ done: @escaping (PersonalDictionary.AddOutcome?, LoadedDictionary?) -> Void) {
        guard hasFullAccess, let store = DictionaryStore.shared() else { return done(nil, nil) }
        dictionaryTurn += 1
        let turn = dictionaryTurn
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = try? store.update { $0.add(word) }
            // The date first: if Mic Test changes the file between the two, the next opening reads again.
            let date = store.modificationDate()
            let fresh = outcome == nil ? nil : LoadedDictionary(store.load())
            DispatchQueue.main.async {
                guard let self else { return }
                // Counts only: never the word.
                self.note("Dictionary: add from the keyboard: \(outcome.map { "\($0)" } ?? "failed")"
                          + (fresh.map { " · \($0.dictionary.entries.count) entries" } ?? ""))
                guard self.dictionaryTurn == turn else {
                    // Something newer is on its way (another add, or a read): this add is in the file, and
                    // the next read picks it up.
                    self.dictionaryRead = false
                    return done(outcome, nil)
                }
                if let fresh {
                    self.dictionary = fresh.dictionary
                    self.dictionaryDate = date
                    self.dictionaryRead = true
                } else {
                    // The add failed, and it may have set aside a read that was on its way: read again
                    // at the next opening.
                    self.dictionaryRead = false
                }
                done(outcome, fresh)
            }
        }
    }

    func typingEmojiPanelWillOpen() {
        let names = LocalEngines.shared.unloadAll()
        if !names.isEmpty { note("Emoji panel opening: let go of \(names.joined(separator: ", "))") }
    }

    func typingInsert(_ text: String) { field.insert(text) }
    func typingDeleteBackward() { field.deleteBackward() }
    func typingMoveCursor(by offset: Int) { field.moveCursor(by: offset) }
    func typingSwitchToMicTest() { switchTo(.micTest) }
    func typingHideKeyboard() { dismissKeyboard() }

    func typingOpenApp() {
        appClient.openApp(from: self, host: "keyboard", log: { [weak self] in self?.note("Open the app: \($0)") },
                          done: { [weak self] in self?.note("Open the app: \($0)") })
    }

    /// Beta 25: read each time ⚡ is tapped (a small file), so a change in Mic Test shows at once.
    func typingLoadHotKeys() -> HotKeys? {
        guard hasFullAccess, let store = HotKeyStore.shared() else { return nil }
        return store.load()
    }

    func typingOpen(_ url: URL, done: @escaping (Bool?) -> Void) {
        appClient.open(url, from: self, log: { [weak self] in self?.note("Hot key: \($0)") },
                       done: { [weak self] summary, opened in
                           self?.note("Hot key: \(summary)")
                           // Beta 26: refused here, so the app opens it (the keyboard can always open its own app).
                           guard let self, opened == false, let folder = HotKeyStore.shared()?.folder,
                                 let code = try? HotKeyRelay.issueCode(in: folder),
                                 let relay = HotKeyRelay.url(for: url, code: code) else { return done(opened) }
                           self.appClient.open(relay, from: self, log: { [weak self] in self?.note("Hot key via the app: \($0)") },
                                               done: { [weak self] summary, viaApp in
                                                   self?.note("Hot key via the app: \(summary)")
                                                   done(viaApp)
                                               })
                       })
    }

    func typingPreferredHeightChanged() {
        guard mode == .typing, let typingView else { return }
        heightConstraint?.constant = typingView.preferredHeight
    }

    func typingConfigureGlobe(_ button: UIButton) {
        button.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    }

    /// The summary goes to the report (Insert report on the Mic Test pastes it) and the log; the
    /// details (key frames and every touch point) go to a JSON file next to the logs.
    func typingTestEnded(_ file: TapTestFile) {
        let line = file.summary.line + (file.completed ? "" : " (stopped early)")
        addToReport(line)
        note(line)
        // Without Full Access there's no shared folder: the summary is kept in memory only.
        guard hasFullAccess, let container = MicTestFolders.container() else { return }
        do {
            let url = try file.save(in: MicTestFolders.logs(inContainer: container))
            note("Tap test details saved as \(url.lastPathComponent)")
        } catch {
            note("✗ Tap test details not saved: \(error.localizedDescription)")
        }
    }
}

/// A weak reference, for counting what is still in memory.
final class WeakObject {
    weak var object: AnyObject?
    init(_ object: AnyObject) { self.object = object }
}

/// Samples this process's memory footprint every 0.25 s and keeps the peak.
final class MemorySampler {
    private var timer: Timer?
    private var peakBytes: UInt64 = 0
    private var limitBytes: UInt64?

    deinit {
        timer?.invalidate()
    }

    func start() {
        sample()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.sample() }
        RunLoop.main.add(timer, forMode: .common)   // keeps sampling while the log scrolls
        self.timer = timer
    }

    @discardableResult
    func stop() -> (peakMB: Double, limitMB: Double?) {
        sample()
        timer?.invalidate()
        timer = nil
        return (ProcessMetrics.megabytes(peakBytes), limitBytes.map(ProcessMetrics.megabytes))
    }

    private func sample() {
        guard let footprint = ProcessMetrics.footprintBytes() else { return }
        peakBytes = max(peakBytes, footprint)
        if let available = ProcessMetrics.availableBytes() {
            limitBytes = footprint + available
        }
    }
}
