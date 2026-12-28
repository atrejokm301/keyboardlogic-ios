import UIKit
import SpikeKit

/// Settings, over the keys, opened with the bar's circle: dictation, haptics, tap accuracy, key sounds, the user's words and
/// the Mic Test (the rest is in the app). Every change applies at once; Done goes back to typing.
final class KeyboardSettingsView: UIView {
    struct State: Equatable {
        var keySize: KeySize
        var keyTiming: KeyTiming
        var haptics: HapticSettings
        var autocorrect: Bool
        /// Build 14: sliding from letter to letter types the word.
        var swipe: Bool = true
        /// Build 19: the swipe line's shape and how much shows through it.
        var trailShape: SwipeTrailShape = .tapered
        var trailOpacity: SwipeTrailOpacity = .medium
        /// Build 29: the keys in two halves on the Duo's inner screen, and a line about it.
        var splitKeys: SplitKeys = .off
        var splitNote: String = ""
        /// Build 33: how delete's slide looks.
        var slideLook: DeleteSlideLook = .tint
        /// Build 34: guesses for the next word, learning from typing, and a line of counts about what was
        /// learned (or why nothing can be).
        var nextWords: Bool = true
        var learning: Bool = true
        var learnedNote: String = ""
        /// Why the current text field gets no corrections, if it doesn't.
        var autocorrectNote: String?
        var calibrationText: String
        var hasCalibration: Bool
        var backdrop: KeyboardBackdrop
        var build: String
        /// Build 12: which engine dictates, and a line about it (where it runs, whether it's ready).
        var dictation: DictationChoice = .elevenLabs
        var dictationNote: String = ""
        /// Build 15: which languages dictation may write, and what the engine picked does with that.
        var languages: DictationLanguages = .both
        var languagesNote: String = ""
        /// Build 13: the personal dictionary. The word before the cursor that the button would add (nil:
        /// none, or it's in already), and a line about the dictionary.
        var wordToAdd: String?
        var dictionaryNote: String = ""
        /// Redesign beta: the app's changes reach this keyboard (Full Access on). Off: the panel says how to.
        var settingsInApp: Bool = true
        /// Beta 45: the sound the keys make.
        var keySound = KeySoundSetup()
    }

    /// Any setting changed; the typing view saves and applies it.
    var onChange: ((State) -> Void)?
    /// Play one key tap with these haptics, so a change can be felt.
    var onPreviewHaptic: ((HapticSettings) -> Void)?
    /// Beta 45: play what typing sounds like with the sound picked.
    var onPreviewSound: (() -> Void)?
    var onDone: (() -> Void)?
    var onRunTapTest: (() -> Void)?
    var onResetCalibration: (() -> Void)?
    /// Forget the emoji in Frequently Used (build 11).
    var onForgetEmoji: (() -> Void)?
    /// Add this word to the personal dictionary (build 13).
    var onAddWord: ((String) -> Void)?
    /// Forget everything learned from typing (build 34).
    var onForgetLearned: (() -> Void)?
    var onMicTest: (() -> Void)?

    /// Redesign beta: open the app, where the rest of the settings are.
    var onOpenApp: (() -> Void)?
    static let forgetLearnedTitle = "Learned words"
    /// What VoiceOver says for it while it shows `forgetLearnedTitle`.
    private static let forgetLearnedSpoken = "Forget everything learned from your typing"
    /// The app's name on this iPhone, from the keyboard's Info.plist.
    static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "KeyboardLogic"

    /// Beta 42: one short page at a time, behind the round buttons up top, so nothing waits out of sight below.
    enum Page: Int, CaseIterable {
        case dictation, feel, sound, words, more

        var title: String {
            switch self {
            case .dictation: return "Dictation"
            case .feel: return "Feel"
            case .sound: return "Sound"
            case .words: return "Words"
            case .more: return "More"
            }
        }

        var icon: UIImage? {
            switch self {
            case .dictation: return SuggestionBarView.micGlyph
            case .feel: return PanelStyle.symbol("hand.tap.fill")
            case .sound: return PanelStyle.symbol("speaker.wave.2.fill")
            case .words: return PanelStyle.symbol("text.book.closed.fill")
            case .more: return PanelStyle.symbol("ellipsis")
            }
        }
    }

    /// The page it was left on, while the keyboard lives.
    private static var lastPage = Page.dictation
    /// Two groups side by side from here (the Duo's inner screen, either way up); one over the other below it.
    static let sideBySide: CGFloat = KeyboardMetrics.splitMinimumWidth

    private(set) var state: State
    private(set) var page: Page
    private let header = UIView()
    private let tabs = PanelTabs()
    /// Beta 47: hands a button to iOS, which goes to the next keyboard on a tap and shows its list of them on a hold. Nil where iOS
    /// has a globe of its own under the keyboard.
    private let wireGlobe: ((UIButton) -> Void)?
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var pages: [Page: UIStackView] = [:]
    /// Said only where the groups are side by side (folded, the page's own name says it).
    private var wideOnly: [UIView] = []
    private var isWide: Bool?
    /// Redesign beta: Off and the five feels in one place. Strength and the rest are in the app.
    private var hapticRow: ChoiceFlow!
    /// Beta 45: Off and the thirteen sounds. Beta 46: how loud, and the volume they follow (`KeySoundWay`), once one is picked.
    private var soundRow: ChoiceFlow!
    private var levelRow: ChoiceFlow!
    private var wayRow: ChoiceFlow!
    /// Those two, side by side where both fit.
    private var loudness: UIStackView!
    private var loudnessGroup: UIView!
    private let volumeNote = PanelLabel()
    private let learnedNote = PanelLabel()
    private var forgetLearnedButton: UIButton!
    /// "Forget everything" asks for a second tap first (build 34).
    private var forgetLearnedArmed = false
    private let autocorrectNote = PanelLabel()
    private let calibrationLabel = PanelLabel()
    private var resetButton: UIButton!
    private var dictationRow: ChoiceFlow!
    private let dictationNote = PanelLabel()
    private var languagesRow: ChoiceFlow!
    private let languagesNote = PanelLabel()
    private let addWordButton = PanelStyle.action("Add a word", .prominent)
    private let dictionaryNote = PanelLabel()

    init(state: State, globe: ((UIButton) -> Void)? = nil) {
        self.state = state
        wireGlobe = globe
        page = Self.lastPage
        super.init(frame: .zero)
        // VoiceOver says where it has landed as it comes in: folded, the pages have no headings.
        accessibilityContainerType = .semanticGroup
        accessibilityLabel = "Keyboard settings"
        buildHeader()
        buildContent()
        refresh()
        show(page)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func update(_ newState: State) {
        state = newState
        refresh()
    }

    /// Touches that land between the controls stop here, so they never type a key underneath.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    // MARK: Building

    private func buildHeader() {
        tabs.selected = page
        tabs.onSelect = { [weak self] in self?.turn(to: $0) }
        let done = PanelStyle.done()
        done.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        for view in [header, tabs, done] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        header.addSubview(tabs)
        header.addSubview(done)
        addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Design.minTap + Design.Space.sm),
            // The first button stands where the bar's settings circle was.
            tabs.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: KeyboardMetrics.standardSideInset),
            tabs.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            tabs.heightAnchor.constraint(equalToConstant: Design.minTap),
            done.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -KeyboardMetrics.standardSideInset),
            done.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            done.heightAnchor.constraint(equalToConstant: PanelStyle.barHeight),
        ])
        // Beta 47: the globe, a key in the bottom row until it proved too close to the emoji key. iOS opens its list only for a
        // real button that has the finger from its landing on (holding the emoji key opened nothing, or opened it on a quick tap
        // too), so it has a place of its own, up here: the pages below are in a scroll view, which holds touches back.
        var beside: UIView = done
        if let wireGlobe {
            let globe = PanelStyle.globe()
            wireGlobe(globe)
            // A round button like the pages', but no page: the bar's thin line keeps it apart from them.
            let line = UIView()
            line.backgroundColor = KeyboardLook.divider
            line.isUserInteractionEnabled = false
            for view in [line, globe] as [UIView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                header.addSubview(view)
                view.centerYAnchor.constraint(equalTo: header.centerYAnchor).isActive = true
            }
            NSLayoutConstraint.activate([
                globe.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -Design.Space.md),
                globe.widthAnchor.constraint(equalToConstant: PanelStyle.barHeight),
                globe.heightAnchor.constraint(equalToConstant: PanelStyle.barHeight),
                line.trailingAnchor.constraint(equalTo: globe.leadingAnchor, constant: -Design.Space.sm),
                line.widthAnchor.constraint(equalToConstant: 1),
                line.heightAnchor.constraint(equalToConstant: 25),
            ])
            beside = line
        }
        tabs.trailingAnchor.constraint(lessThanOrEqualTo: beside.leadingAnchor, constant: -Design.Space.sm).isActive = true
    }

    private func buildContent() {
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsVerticalScrollIndicator = true
        addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = Design.Space.md
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            // (From just under the round buttons: a lit pick's glow at night isn't cut off over it.)
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: -Design.Space.xs),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Design.Space.sm),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Design.Space.sm),
            // Under the round buttons, which stand where the keys' edge is.
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: KeyboardMetrics.standardSideInset),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -KeyboardMetrics.standardSideInset),
        ])

        // Why this field gets no corrections comes first on every page, when it doesn't.
        autocorrectNote.font = KeyboardText.font(.footnote, weight: .semibold)
        autocorrectNote.adjustsFontForContentSizeCategory = true
        autocorrectNote.textColor = KeyboardLook.warning
        autocorrectNote.numberOfLines = 0
        stack.addArrangedSubview(autocorrectNote)

        for page in Page.allCases {
            let groups: [UIView]
            switch page {
            case .dictation: groups = [engineGroup(), languagesGroup()]
            case .feel: groups = [hapticsGroup(), tapGroup()]
            case .sound: groups = [soundChoices(), soundLoudness()]
            case .words: groups = [wordsGroup(), forgetGroup()]
            case .more: groups = [appGroup(), testGroup()]
            }
            let row = UIStackView(arrangedSubviews: groups)
            row.isHidden = true
            stack.addArrangedSubview(row)
            pages[page] = row
        }
    }

    /// Dictation engine (build 12): ElevenLabs+, ElevenLabs, Gemini and Transcribe Live, and since beta 31 Parakeet and
    /// Kirinki, both on this iPhone.
    private func engineGroup() -> UIView {
        dictationRow = ChoiceFlow(titles: DictationChoice.offered.map(\.title)) {
            let choice = DictationChoice.offered[$0]
            if choice == .auto { return "Dictate with ElevenLabs, and Parakeet on this iPhone when offline" }
            return "Dictate with \(choice.title)" + (choice.isOnDevice ? ", on this iPhone" : ", in the cloud")
                + (choice == .kirinki ? ", English only" : "")
        }
        dictationRow.onSelect = { [weak self] index in
            guard let self else { return }
            self.state.dictation = DictationChoice.offered[index]
            self.changed()
        }
        let title = PanelStyle.heading("Engine")
        wideOnly.append(title)
        return group([title, dictationRow, PanelStyle.note(dictationNote)])
    }

    /// Dictation languages (build 15).
    private func languagesGroup() -> UIView {
        languagesRow = ChoiceFlow(titles: DictationLanguages.allCases.map(\.title)) {
            "Dictation writes " + DictationLanguages.allCases[$0].name
        }
        languagesRow.onSelect = { [weak self] index in
            guard let self else { return }
            self.state.languages = DictationLanguages.allCases[index]
            self.changed()
        }
        let title = PanelStyle.heading("Languages")
        wideOnly.append(title)   // folded, "EN + ES, English, Spanish, Auto" say it themselves
        return group([title, languagesRow, PanelStyle.note(languagesNote)])
    }

    /// Off or a feel, felt as it's picked.
    private func hapticsGroup() -> UIView {
        let feels = HapticSettings.Feel.allCases
        hapticRow = ChoiceFlow(titles: ["Off"] + feels.map(\.title)) {
            $0 == 0 ? "Haptics off" : "Haptics: \(feels[$0 - 1].title)"
        }
        hapticRow.onSelect = { [weak self] index in
            guard let self else { return }
            self.state.haptics.enabled = index > 0
            if index > 0 { self.state.haptics.feel = feels[index - 1] }
            self.changed(preview: index > 0)
        }
        return group([PanelStyle.heading("Haptics"), hapticRow])
    }

    /// Beta 45: Off or a sound, heard as it's picked, and again when it's tapped again.
    private func soundChoices() -> UIView {
        let sounds = KeySound.allCases
        soundRow = ChoiceFlow(titles: sounds.map(\.title)) { sounds[$0].spoken }
        soundRow.onSelect = { [weak self] index in
            guard let self else { return }
            self.state.keySound.sound = sounds[index]
            self.changed(previewSound: true)
        }
        soundRow.onAgain = { [weak self] in self?.onPreviewSound?() }
        let note = PanelLabel()
        note.text = "Key sounds need Allow Full Access: Settings › Apps › \(Self.appName) › Keyboards."
        note.isHidden = state.settingsInApp
        return group([soundRow, PanelStyle.note(note)])
    }

    /// Beta 46: how loud they are, and the volume they follow. One row of choices each, as wide as its pills.
    private func soundLoudness() -> UIView {
        let levels = KeySoundLevel.allCases, ways = KeySoundWay.allCases
        levelRow = ChoiceFlow(titles: levels.map(\.title)) { levels[$0].spoken }
        levelRow.onSelect = { [weak self] index in
            guard let self else { return }
            self.state.keySound.level = levels[index]
            self.changed(previewSound: true)
        }
        wayRow = ChoiceFlow(titles: ways.map(\.title)) { ways[$0].spoken }
        wayRow.onSelect = { [weak self] index in
            guard let self else { return }
            self.state.keySound.way = ways[index]
            self.changed(previewSound: true)
        }
        for row in [levelRow, wayRow] as [ChoiceFlow] {
            row.onAgain = { [weak self] in self?.onPreviewSound?() }
            let width = row.widthAnchor.constraint(equalToConstant: row.oneRow)
            width.priority = .defaultHigh   // in less room they wrap, as any choices
            width.isActive = true
        }
        loudness = UIStackView(arrangedSubviews: [levelRow, wayRow])
        loudness.alignment = .leading   // one over the other, each stays as wide as its pills
        volumeNote.text = "Keys follow the ringer or media volume. Silent mode mutes both."
        let group = group([loudness, PanelStyle.note(volumeNote)])
        group.alignment = .leading
        group.setCustomSpacing(Design.Space.xs, after: loudness)
        loudnessGroup = group
        return group
    }

    /// Measured on this keyboard, so it stays here.
    private func tapGroup() -> UIView {
        let run = PanelStyle.action("Run tap test", .prominent)
        run.accessibilityLabel = "Run the tap test"
        run.addAction(UIAction { [weak self] _ in self?.onRunTapTest?() }, for: .touchUpInside)
        resetButton = PanelStyle.action("Reset", .destructive)
        resetButton.accessibilityLabel = "Turn the tap fix off for this key size"
        resetButton.addAction(UIAction { [weak self] _ in self?.onResetCalibration?() }, for: .touchUpInside)
        return group([PanelStyle.heading("Tap accuracy"), PanelStyle.note(calibrationLabel), buttonRow([run, resetButton])])
    }

    /// My words (build 13): the word before the cursor goes into the personal dictionary in one
    /// tap.
    private func wordsGroup() -> UIView {
        addWordButton.addAction(UIAction { [weak self] _ in
            guard let self, let word = self.state.wordToAdd else { return }
            self.onAddWord?(word)
        }, for: .touchUpInside)
        return group([PanelStyle.heading("My words"), buttonRow([addWordButton]), PanelStyle.note(dictionaryNote)])
    }

    /// Kept by this keyboard only, so forgotten from here: what it learned (build 34) and recent emoji.
    private func forgetGroup() -> UIView {
        forgetLearnedButton = PanelStyle.action(Self.forgetLearnedTitle, .destructive)
        forgetLearnedButton.accessibilityLabel = Self.forgetLearnedSpoken
        forgetLearnedButton.addAction(UIAction { [weak self] _ in self?.forgetLearnedTapped() }, for: .touchUpInside)
        let forget = PanelStyle.action("Recent emoji", .destructive)
        forget.accessibilityLabel = "Forget the emoji in Frequently Used"
        forget.addAction(UIAction { [weak self, weak forget] _ in
            self?.onForgetEmoji?()
            forget?.configuration?.title = "Forgotten"   // shown even with haptics off
            forget?.accessibilityLabel = "The emoji in Frequently Used are forgotten"
            forget?.isEnabled = false
        }, for: .touchUpInside)
        return group([PanelStyle.heading("Forget"), buttonRow([forgetLearnedButton, forget]), PanelStyle.note(learnedNote)])
    }

    /// Everything else is in the app.
    private func appGroup() -> UIView {
        let more = PanelStyle.action("Open \(Self.appName)", .prominent)
        more.accessibilityLabel = "Open \(Self.appName) for the other settings"
        more.addAction(UIAction { [weak self] _ in self?.onOpenApp?() }, for: .touchUpInside)
        let note = PanelLabel()
        note.text = state.settingsInApp
            ? "Key size, split keys, typing, swipe, learning and every look are in \(Self.appName)."
            : "Key size, typing and the looks are set in \(Self.appName), and reach this keyboard once Allow Full "
                + "Access is on (Settings › Apps › \(Self.appName) › Keyboards)."
        return group([PanelStyle.heading("Everything else"), PanelStyle.note(note), buttonRow([more])])
    }

    private func testGroup() -> UIView {
        let mic = PanelStyle.action("Mic test", .plain)
        mic.accessibilityLabel = "Switch to the microphone test"
        mic.addAction(UIAction { [weak self] _ in self?.onMicTest?() }, for: .touchUpInside)
        let note = PanelLabel()
        note.text = "Checks how this keyboard hears you. Build \(state.build)."
        return group([PanelStyle.heading("Microphone"), PanelStyle.note(note), buttonRow([mic])])
    }

    private func group(_ views: [UIView]) -> UIStackView {
        let group = UIStackView(arrangedSubviews: views)
        group.axis = .vertical
        group.spacing = Design.Space.sm
        // An action's row is as tall as a finger, so part of the gap is in it already; a note belongs to what's over it.
        let besideAction = Design.Space.sm - (Design.minTap - Design.pillHeight) / 2
        for (view, next) in zip(views, views.dropFirst()) {
            if view is UIStackView || next is UIStackView { group.setCustomSpacing(besideAction, after: view) } else if view is ChoiceFlow {
                group.setCustomSpacing(Design.Space.xs, after: view)
            }
        }
        return group
    }

    private func buttonRow(_ buttons: [UIButton]) -> UIView {
        let spacer = UIView()
        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        let row = UIStackView(arrangedSubviews: buttons + [spacer])
        row.spacing = Design.Space.sm
        row.alignment = .center
        // The pills are drawn `Design.pillHeight` tall, centred; a touch outside the row never reaches them, so
        // the row is as tall as their touch area.
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: Design.minTap).isActive = true
        return row
    }

    // MARK: Pages

    override func layoutSubviews() {
        let wide = bounds.width >= Self.sideBySide
        if wide != isWide, bounds.width > 0 {
            isWide = wide
            for (page, row) in pages {
                // Beta 45: the sounds take the whole width, in as few rows as they need.
                let beside = wide && page != .sound
                row.axis = beside ? .horizontal : .vertical
                row.alignment = beside ? .top : .fill
                row.distribution = beside ? .fillEqually : .fill
                row.spacing = wide ? Design.Space.xl : Design.Space.md
            }
            wideOnly.forEach { $0.isHidden = !wide }
        }
        arrangeLoudness()
        super.layoutSubviews()
    }

    /// Beta 46: side by side where both fit. Their note takes a line of its own: where only that line would make the page scroll
    /// (folded, with smaller keys) it goes, rather than show cut in half.
    private func arrangeLoudness() {
        let width = bounds.width - 2 * KeyboardMetrics.standardSideInset
        guard width > 0 else { return }
        let sideBySide = levelRow.oneRow + Design.Space.xl + wayRow.oneRow <= width
        loudness.axis = sideBySide ? .horizontal : .vertical
        loudness.spacing = sideBySide ? Design.Space.xl : Design.Space.md   // more than between a choice's own rows
        func height(_ label: UILabel) -> CGFloat {
            label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        }
        let pills = sideBySide ? ChoiceFlow.diameter : levelRow.height(in: width) + Design.Space.md + wayRow.height(in: width)
        let page = Design.Space.sm + (autocorrectNote.isHidden ? 0 : height(autocorrectNote) + Design.Space.md)
            + soundRow.height(in: width) + (isWide == true ? Design.Space.xl : Design.Space.md) + pills + Design.Space.sm
        let note = Design.Space.xs + height(volumeNote)
        let room = bounds.height - (Design.minTap + Design.Space.sm) + Design.Space.xs   // under the header
        let hidden = page <= room && page + note > room
        if volumeNote.isHidden != hidden { volumeNote.isHidden = hidden }
    }

    private func show(_ page: Page) {
        self.page = page
        Self.lastPage = page
        for (name, row) in pages { row.isHidden = name != page }
    }

    private func turn(to page: Page) {
        guard page != self.page else { return }
        // Laid out before it shows: words given their room inside an animation come in late.
        UIView.performWithoutAnimation {
            show(page)
            scroll.contentOffset = .zero
            layoutIfNeeded()
        }
        guard let row = pages[page] else { return }
        row.alpha = 0
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { row.alpha = 1 }
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// Comes up from under the bar as the keys go; a plain fade with Reduce Motion.
    func arrive() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        scroll.transform = CGAffineTransform(translationX: 0, y: 18)
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) { self.scroll.transform = .identity }
    }

    // MARK: Changes

    private func refresh() {
        hapticRow.selectedIndex = state.haptics.enabled
            ? 1 + (HapticSettings.Feel.allCases.firstIndex(of: state.haptics.feel) ?? 0) : 0
        soundRow.selectedIndex = KeySound.allCases.firstIndex(of: state.keySound.sound) ?? 0
        levelRow.selectedIndex = KeySoundLevel.allCases.firstIndex(of: state.keySound.level) ?? 0
        wayRow.selectedIndex = KeySoundWay.allCases.firstIndex(of: state.keySound.way) ?? 0
        loudnessGroup.isHidden = state.keySound.sound == .off || !state.settingsInApp   // nothing to hear
        learnedNote.text = state.learnedNote
        learnedNote.isHidden = state.learnedNote.isEmpty
        autocorrectNote.text = state.autocorrectNote
        autocorrectNote.isHidden = state.autocorrectNote == nil
        calibrationLabel.text = state.calibrationText
        resetButton.isHidden = !state.hasCalibration
        dictationRow.selectedIndex = DictationChoice.offered.firstIndex(of: state.dictation.withButton) ?? 0
        dictationNote.text = state.dictationNote
        languagesRow.selectedIndex = DictationLanguages.allCases.firstIndex(of: state.languages) ?? 0
        languagesNote.text = state.languagesNote
        if let word = state.wordToAdd {
            addWordButton.configuration?.title = "Add “\(word)”"
            addWordButton.accessibilityLabel = "Add \(word) to my words"
            addWordButton.isEnabled = true
        } else {
            addWordButton.configuration?.title = "Add the word before the cursor"
            addWordButton.accessibilityLabel = nil   // VoiceOver reads the title
            addWordButton.isEnabled = false
        }
        dictionaryNote.text = state.dictionaryNote
    }

    private func changed(preview: Bool = false, previewSound: Bool = false) {
        refresh()
        onChange?(state)
        if preview { onPreviewHaptic?(state.haptics) }
        if previewSound { onPreviewSound?() }
    }

    /// Build 34: "Forget everything" asks for a second tap within 4 seconds, then forgets.
    private func forgetLearnedTapped() {
        guard forgetLearnedArmed else {
            forgetLearnedArmed = true
            forgetLearnedButton.configuration?.title = "Tap again to forget"
            forgetLearnedButton.accessibilityLabel = "Tap again to forget everything learned from your typing"
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, self.forgetLearnedArmed else { return }
                self.forgetLearnedArmed = false
                self.forgetLearnedButton.configuration?.title = Self.forgetLearnedTitle
                self.forgetLearnedButton.accessibilityLabel = Self.forgetLearnedSpoken
            }
            return
        }
        forgetLearnedArmed = false
        onForgetLearned?()
        forgetLearnedButton.configuration?.title = "Forgotten"   // shown even with haptics off
        forgetLearnedButton.accessibilityLabel = "Everything learned from your typing is forgotten"
        forgetLearnedButton.isEnabled = false
    }
}

/// What the panel is made of: the bar's glass for its own buttons, the app's colours (`Palette`) for the rest.
enum PanelStyle {
    static let barHeight = KeyboardLook.barCircle(height: Design.minTap + Design.Space.sm)

    enum Kind { case plain, prominent, destructive }

    static func symbol(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
    }

    /// Every pill's words: the same font, in the configuration's colour or this one.
    static func words(_ colour: UIColor? = nil) -> UIConfigurationTextAttributesTransformer {
        let font = KeyboardText.font(.subheadline, weight: .semibold)
        return UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = font
            if let colour { outgoing.foregroundColor = colour }
            return outgoing
        }
    }

    private static func titled(_ configuration: inout UIButton.Configuration, _ title: String) {
        configuration.title = title
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Design.Space.lg, bottom: 0, trailing: Design.Space.lg)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = words()
    }

    /// A choice, as in the app.
    static func choice(_ title: String, picked: Bool) -> UIButton.Configuration {
        var configuration = surface(picked: picked)
        titled(&configuration, title)
        return configuration
    }

    static func surface(picked: Bool) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = picked ? Palette.picked : Palette.floatingChoice
        configuration.baseForegroundColor = picked ? Palette.onPicked : Palette.ink
        if picked {
            configuration.background.shadowProperties.color = Palette.glow
            configuration.background.shadowProperties.radius = 6
            configuration.background.shadowProperties.opacity = 1
        } else {
            configuration.background.strokeColor = Palette.outline
            configuration.background.strokeWidth = 1
        }
        return configuration
    }

    /// Something to do: `Design.pillHeight` tall, its touch area `Design.minTap`.
    static func action(_ title: String, _ kind: Kind) -> UIButton {
        var configuration = surface(picked: kind == .prominent)
        configuration.background.shadowProperties.opacity = 0
        titled(&configuration, title)
        if kind == .destructive { configuration.baseForegroundColor = Palette.danger }
        let button = BarButton(configuration: configuration)
        button.growsDown = true
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.heightAnchor.constraint(equalToConstant: Design.pillHeight).isActive = true
        let fill = configuration.baseBackgroundColor
        button.configurationUpdateHandler = { button in
            // Nothing to act on: quiet, but words one can still read (UIKit's own grey can't be, on the keyboard's tray).
            let isOff = !button.isEnabled
            button.configuration?.background.backgroundColor = isOff ? Palette.offChoice : fill
            button.configuration?.titleTextAttributesTransformer = words(isOff ? Palette.quietInk : nil)
            // Dimmed under a finger, as the app's own pills (UIKit leaves a colour set by hand as it is).
            button.alpha = button.isHighlighted ? 0.6 : 1
        }
        return button
    }

    /// Back to typing, in the bar's glass.
    static func done() -> UIButton {
        var configuration = KeyboardLook.barGlass(symbol: Palette.ink)
        titled(&configuration, "Done")
        let button = BarButton(configuration: configuration)
        button.growsDown = true
        button.accessibilityLabel = "Done, back to typing"
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    /// Beta 47: to the other keyboards, in the same glass as Done beside it. The panel hands it to iOS (`wireGlobe`).
    static func globe() -> UIButton {
        var configuration = KeyboardLook.barGlass(symbol: Palette.ink)
        configuration.image = symbol("globe")
        let button = BarButton(configuration: configuration)
        button.growsDown = true
        button.accessibilityLabel = "Next keyboard"
        button.accessibilityHint = "Hold for the list of your keyboards"
        return button
    }

    static func heading(_ title: String) -> UILabel {
        let label = PanelLabel()
        label.text = title
        label.font = KeyboardText.font(.footnote, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Palette.ink
        label.accessibilityTraits = .header
        return label
    }

    /// The quiet words under a setting: footnote text that follows the phone's text size (capped).
    static func note(_ label: UILabel) -> UILabel {
        label.font = KeyboardText.font(.footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Palette.quietInk
        label.numberOfLines = 0
        return label
    }
}

/// Words in the panel, starting where a pill's own words do, so everything written stands in one line.
final class PanelLabel: UILabel {
    private static let side = Design.Space.lg

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines lines: Int) -> CGRect {
        super.textRect(forBounds: bounds.insetBy(dx: Self.side, dy: 0), limitedToNumberOfLines: lines).insetBy(dx: -Self.side, dy: 0)
    }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: Self.side, dy: 0)) }
}

/// The panel's pages, as the app's tabs inside a screen: the bar's glass circles, the page you're on open into a pill with
/// its name.
final class PanelTabs: UIView {
    var onSelect: ((KeyboardSettingsView.Page) -> Void)?
    var selected = KeyboardSettingsView.Page.dictation {
        didSet { if selected != oldValue { refresh() } }
    }
    private var buttons: [BarButton] = []
    private let circle = PanelStyle.barHeight
    /// Beta 47: what fits of the picked page beside the globe: its picture and its name, only the name (large text), or only the
    /// picture (on a narrow phone too).
    private enum Shown { case both, name, picture }
    private var shown = Shown.both { didSet { if shown != oldValue { refresh() } } }

    init() {
        super.init(frame: .zero)
        accessibilityTraits = .tabBar
        for page in KeyboardSettingsView.Page.allCases {
            let button = BarButton(type: .custom)
            button.growsDown = true
            button.addAction(UIAction { [weak self] _ in self?.pick(page) }, for: .touchUpInside)
            addSubview(button)
            buttons.append(button)
        }
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func pick(_ page: KeyboardSettingsView.Page) {
        guard page != selected else { return }
        selected = page
        let move = { self.layoutIfNeeded() }
        setNeedsLayout()
        if UIAccessibility.isReduceMotionEnabled { move() } else {
            UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                           options: [.allowUserInteraction], animations: move)
        }
        onSelect?(page)
    }

    private func width(_ page: KeyboardSettingsView.Page, _ shown: Shown) -> CGFloat {
        guard page == selected, shown != .picture else { return circle }
        let font = KeyboardText.font(.subheadline, weight: .semibold)
        return (page.title as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
            + (shown == .both ? (page.icon?.size.width ?? 0) + 7 : 0) + 2 * 14
    }

    override var intrinsicContentSize: CGSize {
        let pages = KeyboardSettingsView.Page.allCases
        // (With picture and name, whatever room there is: `layoutSubviews` makes do with less.)
        return CGSize(width: pages.map { width($0, .both) }.reduce(0, +) + Design.Space.sm * CGFloat(pages.count - 1),
                      height: Design.minTap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pages = KeyboardSettingsView.Page.allCases, gaps = CGFloat(pages.count - 1)
        func widths(_ shown: Shown) -> [CGFloat] { pages.map { width($0, shown) } }
        shown = [.both, .name].first { widths($0).reduce(0, +) + Design.Space.xs * gaps <= bounds.width + 0.5 } ?? .picture
        let widths = widths(shown)
        let gap = max(Design.Space.xs, min(Design.Space.sm, (bounds.width - widths.reduce(0, +)) / gaps))
        var x: CGFloat = 0
        for (button, wide) in zip(buttons, widths) {
            button.frame = CGRect(x: x, y: (bounds.height - circle) / 2, width: wide, height: circle)
            x += wide + gap
        }
    }

    private func refresh() {
        for (button, page) in zip(buttons, KeyboardSettingsView.Page.allCases) {
            let isOn = page == selected
            // The picked one as the choices below (glass filled with a colour picks its own words' colour, unreadable on ours).
            var configuration = isOn ? PanelStyle.surface(picked: true) : KeyboardLook.barGlass(symbol: Palette.ink)
            configuration.cornerStyle = .capsule
            configuration.contentInsets = .zero
            configuration.image = isOn && shown == .name ? nil : page.icon
            if isOn, shown != .picture {
                configuration.title = page.title
                configuration.imagePadding = 7
                configuration.titleLineBreakMode = .byClipping
                configuration.titleTextAttributesTransformer = PanelStyle.words()
            }
            button.configuration = configuration
            button.accessibilityLabel = page.title
            button.accessibilityTraits = isOn ? [.button, .selected] : .button
        }
        invalidateIntrinsicContentSize()
    }
}

/// Choices where one is picked. Each choice is a circle when its title fits in one, otherwise a pill as wide as
/// its title; all are the same height, and they wrap onto another line when the row is full.
final class ChoiceFlow: UIView {
    static let diameter = Design.chip
    private static let spacing = Design.Space.sm

    /// The width a choice takes: the circle's when the title fits inside it, else the title's and a gap each side.
    static func width(of title: String) -> CGFloat {
        let text = (title as NSString).size(withAttributes: [.font: KeyboardText.font(.subheadline, weight: .semibold)]).width
        return Design.fitsInCircle(textWidth: text) ? diameter : text.rounded(.up) + 2 * Design.Space.lg
    }

    var onSelect: ((Int) -> Void)?
    /// Beta 45: the one that's picked was tapped again.
    var onAgain: (() -> Void)?
    var selectedIndex = -1 {
        didSet { if selectedIndex != oldValue { refresh() } }
    }

    private let titles: [String]
    private let spoken: (Int) -> String
    private var buttons: [UIButton] = []
    private let widths: [CGFloat]
    private var height = ChoiceFlow.diameter

    init(titles: [String], spoken: @escaping (Int) -> String) {
        self.titles = titles
        self.spoken = spoken
        widths = titles.map(Self.width(of:))
        super.init(frame: .zero)
        for index in titles.indices {
            let button = BarButton(type: .custom)
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                guard self.selectedIndex != index else { self.onAgain?(); return }
                self.selectedIndex = index
                self.onSelect?(index)
            }, for: .touchUpInside)
            addSubview(button)
            buttons.append(button)
        }
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// How wide all of them are in one row, and how tall in the rows they need in a width.
    var oneRow: CGFloat { widths.reduce(0, +) + Self.spacing * CGFloat(max(0, widths.count - 1)) }
    func height(in width: CGFloat) -> CGFloat {
        let rows = Design.rows(widths: widths, spacing: Self.spacing, within: width).count
        return CGFloat(rows) * (Self.diameter + Self.spacing) - Self.spacing
    }

    /// Drawn as a circle (for the checks).
    func isCircle(_ index: Int) -> Bool { widths[index] == Self.diameter }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let rows = Design.rows(widths: widths, spacing: Self.spacing, within: bounds.width)
        var y: CGFloat = 0
        for row in rows {
            var x: CGFloat = 0
            for index in row {
                buttons[index].frame = CGRect(x: x, y: y, width: min(widths[index], bounds.width), height: Self.diameter)
                x += widths[index] + Self.spacing
            }
            y += Self.diameter + Self.spacing
        }
        let needed = max(0, y - Self.spacing)
        if needed != height {
            height = needed
            invalidateIntrinsicContentSize()
        }
    }

    private func refresh() {
        for (index, button) in buttons.enumerated() {
            let selected = index == selectedIndex
            var configuration = PanelStyle.choice(titles[index], picked: selected)
            if isCircle(index) { configuration.contentInsets = .zero }
            button.configuration = configuration
            button.accessibilityLabel = spoken(index)
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }
}
