import UIKit
import SpikeKit

/// The bar above the keys, Apple-style. Three slots split by thin lines:
/// - left, the word as typed: in quotes when space is about to change it, and tapping it keeps it;
/// - middle, the correction space will make, on a pill, or else the best other word;
/// - right, one more word.
///
/// When no word is being typed the bar is empty except for a settings circle on the left and, where dictation
/// is allowed, the mic on the right (build 20: three bold bars on a pill), plus ⚡ (beta 25) and, on the Duo's
/// inner screen, the circle that splits or joins the keys (beta 38); while typing, both make room so the slots
/// line up over the keys like Apple's.
///
/// Build 34: between words (after a space) the slots can hold guesses for the next word instead: the circle and
/// the mic stay, the best guess sits in the middle, and holding a guess offers to forget it.
final class SuggestionBarView: UIView {
    enum Slot: Int {
        case typed = 0, middle, right
    }

    var onSettings: (() -> Void)?
    var onPick: ((_ word: String, _ slot: Slot) -> Void)?
    var onMic: (() -> Void)?
    /// Build 34: a next-word guess was tapped; a guess was held (the bar then offers to forget it); the
    /// offer was taken.
    var onPickNext: ((_ word: String, _ slot: Slot) -> Void)?
    var onHoldGuess: (() -> Void)?
    var onForget: ((String) -> Void)?
    /// Beta 25: the ⚡ circle (hot keys), and a tap on the bar's note (see `showNote`).
    var onHotKeys: (() -> Void)?
    var onNote: (() -> Void)?
    /// Beta 38: the split circle (keys in two halves, or joined).
    var onSplit: (() -> Void)?
    /// Beta 25: the ⚡ circle shows beside the settings circle (Full Access on: hot keys live in the shared folder).
    var showsHotKeys = false {
        didSet {
            guard showsHotKeys != oldValue else { return }
            hotKeyButton.isHidden = !showsHotKeys || settingsButton.isHidden
            setNeedsLayout()
        }
    }
    /// Beta 38: the split circle shows after the other two (only where the keys can split: the Duo's inner screen).
    var showsSplit = false {
        didSet {
            guard showsSplit != oldValue else { return }
            splitButton.isHidden = !showsSplit || settingsButton.isHidden
            setNeedsLayout()
        }
    }
    /// The keys are in two halves now: the circle joins them, else it splits them.
    var keysAreSplit = false {
        didSet { if keysAreSplit != oldValue { refreshSplitButton() } }
    }
    /// Dictation is allowed here (Full Access on, not a password or code field).
    var showsMic = false {
        didSet {
            guard showsMic != oldValue else { return }
            micButton.isHidden = !showsMic || (!showsNext && words[0] != nil)
            setNeedsLayout()
        }
    }

    private let settingsButton = BarButton(type: .custom)
    private let micButton = BarButton(type: .custom)
    /// Beta 25: hot keys (⚡, then the letter).
    private let hotKeyButton = BarButton(type: .custom)
    /// Beta 38: splits the keys, or joins them.
    private let splitButton = BarButton(type: .custom)
    /// Beta 25: a line across the slots (the hot keys while ⚡ is on, or why there are none).
    private let noteButton = UIButton(type: .custom)
    private(set) var note: String?
    /// What the note says instead when it doesn't fit on one line (nil: it's cut short).
    private var shortNote: String?
    /// The note's line as drawn (the short one when the note doesn't fit).
    var noteShown: String? { noteButton.isHidden ? nil : noteButton.configuration?.title }
    private let slots: [UIButton] = (0..<3).map { _ in UIButton(type: .custom) }
    private let dividers: [UIView] = (0..<2).map { _ in UIView() }
    /// Behind the middle word when space will apply it.
    private let pill = UIView()
    private var words: [String?] = [nil, nil, nil]
    private var hasCorrection = false
    /// Build 34: the slots hold next-word guesses (no word is being typed).
    private(set) var showsNext = false
    /// The guess whose "Forget" offer is showing.
    private var forgetPrompt: String?
    private let forgetButton = UIButton(type: .custom)
    /// Recognizers keep their delegate weakly: the bar keeps it.
    private let holdGate = GuessHoldGate()

    override init(frame: CGRect) {
        super.init(frame: frame)
        holdGate.bar = self
        pill.backgroundColor = KeyboardLook.key
        pill.layer.cornerCurve = .continuous
        pill.isUserInteractionEnabled = false
        pill.isHidden = true
        addSubview(pill)
        for (index, slot) in slots.enumerated() {
            slot.tag = index
            slot.isHidden = true
            slot.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            // Build 34: holding a next-word guess offers to forget it (the hold cancels the tap).
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(slotHeld(_:)))
            hold.minimumPressDuration = 0.5
            hold.delegate = holdGate
            slot.addGestureRecognizer(hold)
            addSubview(slot)
        }
        forgetButton.isHidden = true
        forgetButton.addTarget(self, action: #selector(forgetTapped), for: .touchUpInside)
        addSubview(forgetButton)
        for divider in dividers {
            divider.backgroundColor = KeyboardLook.divider
            divider.isUserInteractionEnabled = false
            divider.isHidden = true
            addSubview(divider)
        }
        var configuration = KeyboardLook.barGlass()
        configuration.image = BarIcon.settings
        settingsButton.configuration = configuration
        settingsButton.accessibilityLabel = "Keyboard settings"
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        addSubview(settingsButton)
        setHotKeysOn(false)
        hotKeyButton.accessibilityLabel = "Hot keys"
        hotKeyButton.isHidden = true
        hotKeyButton.addTarget(self, action: #selector(hotKeysTapped), for: .touchUpInside)
        addSubview(hotKeyButton)
        splitButton.configuration = configuration
        refreshSplitButton()
        splitButton.isHidden = true
        splitButton.addTarget(self, action: #selector(splitTapped), for: .touchUpInside)
        addSubview(splitButton)
        noteButton.isHidden = true
        noteButton.addTarget(self, action: #selector(noteTapped), for: .touchUpInside)
        addSubview(noteButton)
        configuration.image = Self.micGlyph
        micButton.configuration = configuration
        micButton.accessibilityLabel = "Dictate"
        micButton.isHidden = true
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        addSubview(micButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Beta 14: the key colour worked out again, now that the tint is known (this bar is made before the typing
    /// view reads it).
    func refreshKeyColours() {
        pill.backgroundColor = KeyboardLook.key
        for button in [settingsButton, splitButton, micButton] {
            var configuration = KeyboardLook.barGlass()
            configuration.image = button.configuration?.image
            button.configuration = configuration
        }
        setHotKeysOn(hotKeysOn)
    }

    /// Beta 38: the icon shows what a tap gives: a pill in two halves, or its halves back together.
    private func refreshSplitButton() {
        splitButton.configuration?.image = keysAreSplit ? BarIcon.join : BarIcon.split
        splitButton.accessibilityLabel = keysAreSplit ? "Join the keys" : "Split the keys"
    }

    /// Beta 25: ⚡ on (filled in the return key's colour) or off.
    private(set) var hotKeysOn = false
    func setHotKeysOn(_ on: Bool) {
        hotKeysOn = on
        let lit = KeyboardLook.hotKeysOn
        var configuration = on ? KeyboardLook.barGlass(fill: lit.fill, symbol: lit.symbol) : KeyboardLook.barGlass()
        configuration.image = BarIcon.bolt
        hotKeyButton.configuration = configuration
        hotKeyButton.accessibilityValue = on ? "On: tap a letter" : nil
    }

    /// Beta 25: a line in place of the words (nil: the words come back). `tappable`: a tap calls `onNote`;
    /// `short`: shown instead when `text` doesn't fit (VoiceOver still reads `text`).
    func showNote(_ text: String?, tappable: Bool = false, short: String? = nil) {
        note = text
        shortNote = short
        endForgetPrompt()
        var configuration = UIButton.Configuration.plain()
        configuration.title = text
        configuration.titleLineBreakMode = .byTruncatingTail
        // Beta 38: 4 pt a side (about 12 before), as the glass circles took some of its room.
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Design.Space.xs, bottom: 0, trailing: Design.Space.xs)
        configuration.baseForegroundColor = tappable ? KeyboardLook.noteAccent : KeyboardLook.barText
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = KeyboardLook.suggestionFont
            return outgoing
        }
        noteButton.configuration = configuration
        noteButton.accessibilityLabel = text
        // VoiceOver says "button" only when a tap does something.
        noteButton.accessibilityTraits = tappable ? .button : .staticText
        noteButton.isUserInteractionEnabled = tappable
        noteButton.isHidden = text == nil
        for (index, slot) in slots.enumerated() { slot.isHidden = text != nil || words[index] == nil }
        setNeedsLayout()
    }

    /// Shows a new set of suggestions (or none).
    func show(_ strip: SuggestionStrip) {
        let shown = strip.slots
        let newWords = [shown.typed, shown.middle, shown.right]
        let newCorrection = strip.correction != nil
        guard showsNext || forgetPrompt != nil || newWords != words || newCorrection != hasCorrection else { return }
        showsNext = false
        endForgetPrompt()
        words = newWords
        hasCorrection = newCorrection
        for (index, slot) in slots.enumerated() {
            guard let word = words[index] else {
                // Hidden, and holding no word: the title and the spoken label are cleared too.
                slot.isHidden = true
                slot.configuration = Self.slotConfiguration("", emphasized: false)
                slot.accessibilityLabel = nil
                slot.accessibilityHint = nil
                continue
            }
            slot.isHidden = false
            slot.accessibilityHint = nil
            let isCorrection = index == Slot.middle.rawValue && hasCorrection
            let title = index == Slot.typed.rawValue && hasCorrection ? "\u{201C}\(word)\u{201D}" : word
            slot.configuration = Self.slotConfiguration(title, emphasized: isCorrection)
            slot.accessibilityLabel = spokenLabel(word, slot: Slot(rawValue: index) ?? .right)
        }
        settingsButton.isHidden = words[0] != nil
        hotKeyButton.isHidden = !showsHotKeys || words[0] != nil
        splitButton.isHidden = !showsSplit || words[0] != nil
        micButton.isHidden = !showsMic || words[0] != nil
        if note != nil { slots.forEach { $0.isHidden = true } }
        setNeedsLayout()
    }

    /// Build 34: guesses for the next word, best first (up to three): the best goes in the middle, the
    /// second on the left, the third on the right. The settings circle and the mic stay where they are.
    func showNext(_ guesses: [String]) {
        let newWords: [String?] = [guesses.count > 1 ? guesses[1] : nil, guesses.first, guesses.count > 2 ? guesses[2] : nil]
        guard !showsNext || forgetPrompt != nil || newWords != words else { return }
        showsNext = true
        hasCorrection = false
        endForgetPrompt()
        words = newWords
        for (index, slot) in slots.enumerated() {
            guard let word = words[index] else {
                slot.isHidden = true
                slot.configuration = Self.slotConfiguration("", emphasized: false)
                slot.accessibilityLabel = nil
                continue
            }
            slot.isHidden = false
            slot.configuration = Self.slotConfiguration(word, emphasized: false)
            slot.accessibilityLabel = "Next word: \(word)"
            slot.accessibilityHint = "Hold to stop suggesting it"
        }
        settingsButton.isHidden = false
        hotKeyButton.isHidden = !showsHotKeys
        splitButton.isHidden = !showsSplit
        micButton.isHidden = !showsMic
        if note != nil { slots.forEach { $0.isHidden = true } }
        setNeedsLayout()
    }

    /// The "Forget" offer for a held guess, in place of the guesses; it goes by itself after a few seconds.
    private func showForgetPrompt(_ word: String) {
        forgetPrompt = word
        for slot in slots { slot.isHidden = true }
        var configuration = UIButton.Configuration.plain()
        configuration.title = "Forget \u{201C}\(word)\u{201D}"
        configuration.titleLineBreakMode = .byTruncatingMiddle
        configuration.baseForegroundColor = .systemRed
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = KeyboardLook.suggestionFontEmphasized
            return outgoing
        }
        forgetButton.configuration = configuration
        forgetButton.accessibilityLabel = "Stop suggesting \(word)"
        forgetButton.isHidden = false
        setNeedsLayout()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.forgetPrompt == word else { return }
            self.endForgetPrompt()
            for (index, slot) in self.slots.enumerated() { slot.isHidden = self.words[index] == nil }
            self.setNeedsLayout()
        }
    }

    private func endForgetPrompt() {
        forgetPrompt = nil
        forgetButton.isHidden = true
    }

    /// The margin at each end, where the settings circle and the mic sit: the keys' (Apple's 6.5 pt), or
    /// split keys' 2 pt on the Duo's inner screen (build 29), so they sit over the halves' outer keys.
    var side: CGFloat = KeyboardMetrics.standardSideInset {
        didSet { if side != oldValue { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = bounds.height
        let circle = KeyboardLook.barCircle(height: height)
        settingsButton.frame = CGRect(x: side, y: (height - circle) / 2, width: circle, height: circle)
        micButton.frame = CGRect(x: bounds.width - side - KeyboardLook.pillWidth, y: (height - circle) / 2,
                                 width: KeyboardLook.pillWidth, height: circle)
        hotKeyButton.frame = settingsButton.frame.offsetBy(dx: circle + Design.Space.sm, dy: 0)
        // Beta 38: after ⚡, or in its place when it isn't there.
        splitButton.frame = (showsHotKeys ? hotKeyButton : settingsButton).frame.offsetBy(dx: circle + Design.Space.sm, dy: 0)
        // Build 34: next-word guesses sit between the settings circle and the mic, which stay.
        var left = side, right = bounds.width - side
        if showsNext || note != nil {
            left = ([hotKeyButton, splitButton].last { !$0.isHidden } ?? settingsButton).frame.maxX + 4
            if !micButton.isHidden { right = micButton.frame.minX - 4 }
        }
        noteButton.frame = CGRect(x: left, y: 0, width: max(0, right - left), height: height)
        if let note, let shortNote {
            let fits = (note as NSString).size(withAttributes: [.font: KeyboardLook.suggestionFont]).width
                <= noteButton.frame.width - 2 * Design.Space.xs
            let title = fits ? note : shortNote
            if noteButton.configuration?.title != title { noteButton.configuration?.title = title }
        }
        let slotWidth = max(0, right - left) / 3
        for (index, slot) in slots.enumerated() {
            slot.frame = CGRect(x: left + CGFloat(index) * slotWidth, y: 0, width: slotWidth, height: height)
        }
        forgetButton.frame = CGRect(x: left, y: 0, width: max(0, right - left), height: height)
        let lineHeight = min(25, height - 16)
        for (index, divider) in dividers.enumerated() {
            let x = left + CGFloat(index + 1) * slotWidth
            divider.frame = CGRect(x: x - 0.5, y: (height - lineHeight) / 2, width: 1, height: lineHeight)
            // A line only between two words, and none beside the correction's pill.
            divider.isHidden = words[index] == nil || words[index + 1] == nil || hasCorrection || forgetPrompt != nil
                || note != nil
        }
        pill.isHidden = !hasCorrection || words[1] == nil || note != nil
        if !pill.isHidden, let word = words[1] {
            let textWidth = (word as NSString).size(withAttributes: [.font: KeyboardLook.suggestionFontEmphasized]).width
            let pillHeight = min(34, height - 12)
            let pillWidth = min(textWidth + 32, slotWidth - 6)
            let middle = slots[1].frame
            pill.frame = CGRect(x: middle.midX - pillWidth / 2, y: (height - pillHeight) / 2, width: pillWidth, height: pillHeight)
            pill.layer.cornerRadius = pillHeight / 2
        }
    }

    /// The mic (build 20): three bold round bars, the middle one twice as tall. A template, so the bar's
    /// text colour fills it in light and dark.
    static let micGlyph = micGlyph(scale: 1)

    static func micGlyph(scale: CGFloat) -> UIImage {
        let barWidth = 3.8 * scale, gap = 3.4 * scale, tall = 16 * scale
        let heights: [CGFloat] = [0.5, 1, 0.5]
        let size = CGSize(width: CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap, height: tall)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.setFill()
            for (index, share) in heights.enumerated() {
                let height = tall * share
                UIBezierPath(roundedRect: CGRect(x: CGFloat(index) * (barWidth + gap), y: (tall - height) / 2,
                                                 width: barWidth, height: height),
                             cornerRadius: barWidth / 2).fill()
            }
        }.withRenderingMode(.alwaysTemplate)
    }

    private static func slotConfiguration(_ title: String, emphasized: Bool) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.titleLineBreakMode = .byTruncatingMiddle
        configuration.baseForegroundColor = emphasized ? KeyboardLook.keyText : KeyboardLook.barText
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = emphasized ? KeyboardLook.suggestionFontEmphasized : KeyboardLook.suggestionFont
            return outgoing
        }
        return configuration
    }

    private func spokenLabel(_ word: String, slot: Slot) -> String {
        switch slot {
        case .typed: return hasCorrection ? "Keep \(word)" : word
        case .middle: return hasCorrection ? "\(word), replaces your word when you type a space" : word
        case .right: return word
        }
    }

    /// Words are showing (the slots take the bar's taps then, not just the circles).
    var showsWords: Bool { words.contains { $0 != nil } }

    @objc private func slotTapped(_ sender: UIButton) {
        guard let slot = Slot(rawValue: sender.tag), let word = words[sender.tag] else { return }
        if showsNext { onPickNext?(word, slot) } else { onPick?(word, slot) }
    }

    fileprivate func mayHoldGuess(at index: Int) -> Bool {
        showsNext && forgetPrompt == nil && words.indices.contains(index) && words[index] != nil
    }

    @objc private func slotHeld(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, showsNext, forgetPrompt == nil, let view = gesture.view,
              let word = words[view.tag] else { return }
        onHoldGuess?()
        showForgetPrompt(word)
    }

    @objc private func forgetTapped() {
        guard let word = forgetPrompt else { return }
        endForgetPrompt()
        onForget?(word)
    }

    @objc private func hotKeysTapped() {
        onHotKeys?()
    }

    @objc private func splitTapped() {
        onSplit?()
    }

    @objc private func noteTapped() {
        onNote?()
    }

    @objc private func settingsTapped() {
        onSettings?()
    }

    @objc private func micTapped() {
        onMic?()
    }
}

/// Beta 38: the bar's icons, one family with the mic: bold strokes with round ends. Templates, so the button's
/// colour fills them.
enum BarIcon {
    static let settings = draw {
        for (y, knob) in [(CGFloat(6.1), CGFloat(13.2)), (13.9, 8.8)] {
            bar(CGRect(x: 2, y: y - 1.2, width: knob - 6, height: 2.4))
            bar(CGRect(x: knob + 4, y: y - 1.2, width: 16 - knob, height: 2.4))
            let ring = UIBezierPath(ovalIn: CGRect(x: knob - 2.9, y: y - 2.9, width: 5.8, height: 5.8))
            ring.lineWidth = 2.2
            ring.stroke()
        }
    }

    static let bolt = draw {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 12.6, y: 2.6))
        for (x, y) in [(6, 11), (10.4, 11), (9.4, 17.4), (16, 9), (11.6, 9)] as [(CGFloat, CGFloat)] {
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = 2
        path.fill()
        path.stroke()
    }

    /// A pill cut in two, its halves apart.
    static let split = draw { halves(gap: 4.4) }
    /// The same halves, back together.
    static let join = draw { halves(gap: 1.2) }

    private static let size = CGSize(width: 22, height: 20)

    private static func halves(gap: CGFloat) {
        let half = CGSize(width: 8.2, height: 11.6), corner = CGSize(width: half.height / 2, height: half.height / 2)
        for left in [true, false] {
            let frame = CGRect(x: size.width / 2 + (left ? -gap / 2 - half.width : gap / 2), y: (size.height - half.height) / 2,
                               width: half.width, height: half.height)
            UIBezierPath(roundedRect: frame, byRoundingCorners: left ? [.topLeft, .bottomLeft] : [.topRight, .bottomRight],
                         cornerRadii: corner).fill()
        }
    }

    private static func bar(_ frame: CGRect) {
        UIBezierPath(roundedRect: frame, cornerRadius: min(frame.width, frame.height) / 2).fill()
    }

    private static func draw(_ shapes: () -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.set()
            shapes()
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// Build 34: a hold starts only on a next-word guess (to forget it). On a word being typed it never
/// starts, so a slow tap still picks that word, as before. (A separate object: UIView has a method of
/// the delegate's name, which the bar would otherwise override for every recognizer on it.)
private final class GuessHoldGate: NSObject, UIGestureRecognizerDelegate {
    weak var bar: SuggestionBarView?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let bar, let slot = gestureRecognizer.view else { return false }
        return bar.mayHoldGuess(at: slot.tag)
    }
}
