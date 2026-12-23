import UIKit
import SpikeKit

/// The bar while dictating, in place of the suggestions: cancel on the left; the middle empty (it had level bars
/// moving with the voice, see below); on the right, the language and done. Circles and a pill, like the settings
/// circle it replaces.
///
/// Beta 22: no words in the middle any more. The light and its pulse say that something is being heard, and another
/// movement that it's being written; the words are still there for VoiceOver. With a dictation look on (`middleEmpty`)
/// the look alone shows it all, and with Plain the middle is empty as well. The level bars and the spinner stay here:
/// `middleEmpty` false brings them back.
final class DictationBarView: UIView {
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onLanguage: (() -> Void)?

    private let cancelButton = DictationBarView.circle(symbol: "xmark", spoken: "Cancel dictation", filled: false)
    private let doneButton = DictationBarView.circle(symbol: "checkmark", spoken: "Done: type what you said", filled: true)
    private let languageButton = BarButton(type: .custom)
    /// What's happening, for VoiceOver only (beta 22: nothing is written there).
    private let status = UILabel()
    /// Build 20: seven thin bars fading toward the ends; the voice ripples out from the middle.
    private let levelBars: [UIView] = (0..<ListeningBars.count).map { _ in UIView() }
    private var bars = ListeningBars()
    /// Where the bars start, worked out with the words beside them.
    private var barsLeft: CGFloat = 0
    /// Before rounding to whole pixels (2.33 and 2 pt on a 3× screen), so the seven bars are evenly sharp.
    private static let barWidth: CGFloat = 2.2, barGap: CGFloat = 2
    /// The middle bar's height in silence and at full voice; the others follow the shape.
    private static let restHeight: Double = 8, tallest: Double = 22
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var phase: DictationSession.Phase = .starting
    /// What's drawn now, so the level's 10 updates a second only move the bars.
    private var shownPhase: DictationSession.Phase?
    private var shownLanguage: DictationLanguage?
    /// The engine hears Spanish and English at once (ElevenLabs): no ES/EN pill then.
    var hearsBothLanguages = false {
        didSet {
            languageButton.isHidden = hearsBothLanguages
            setNeedsLayout()
        }
    }
    /// Nothing in the middle (no level bars, no spinner): set for every dictation since 2026-12-18, with a look (it shows
    /// what's happening) and with Plain (nothing does).
    var middleEmpty = false {
        didSet {
            guard middleEmpty != oldValue else { return }
            let writing = phase == .finishing || phase == .ended
            levelBars.forEach { $0.isHidden = writing || middleEmpty }
            if writing && !middleEmpty { spinner.startAnimating() } else { spinner.stopAnimating() }
            if !middleEmpty { setNeedsLayout() }
        }
    }
    /// For the simulator checks.
    var showsLanguage: Bool { !languageButton.isHidden }
    /// For the simulator checks (beta 22): the middle as drawn (the level bars or the spinner; never words), and the
    /// buttons' inner edges.
    var drawnMiddle: CGRect {
        var middle = CGRect.null
        for bar in levelBars where !bar.isHidden { middle = middle.union(bar.frame) }
        if spinner.isAnimating { middle = middle.union(spinner.frame) }
        if !(status.text ?? "").isEmpty { middle = middle.union(status.frame) }
        return middle
    }
    /// For the simulator checks: how lit the bars are (1 once the mic is on), and what VoiceOver says.
    var barsLit: CGFloat { levelBars.isEmpty ? 0 : levelBars[ListeningBars.count / 2].alpha / CGFloat(ListeningBars.alphas[ListeningBars.count / 2]) }
    var spokenState: String? { status.accessibilityLabel }
    var buttonEdges: (left: CGFloat, right: CGFloat) {
        (cancelButton.frame.maxX, (languageButton.isHidden ? doneButton : languageButton).frame.minX)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        languageButton.addTarget(self, action: #selector(languageTapped), for: .touchUpInside)
        status.isAccessibilityElement = true
        status.accessibilityTraits = .updatesFrequently
        for (index, bar) in levelBars.enumerated() {
            bar.backgroundColor = KeyboardLook.keyText
            bar.alpha = CGFloat(ListeningBars.alphas[index]) * Self.waiting   // the ends fade, in light and dark alike
            bar.isUserInteractionEnabled = false
            addSubview(bar)
        }
        spinner.color = KeyboardLook.barText
        spinner.hidesWhenStopped = true
        [cancelButton, doneButton, languageButton, status, spinner].forEach(addSubview)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func show(phase: DictationSession.Phase, language: DictationLanguage, level: Double) {
        // A new level while listening (nothing else changed): the bars move on, and only they move, easing
        // to their new heights between the level's 10 updates a second (at once with Reduce Motion).
        if phase == .listening, shownPhase == .listening, language == shownLanguage {
            bars.add(level)
            guard !middleEmpty else { return }
            guard !UIAccessibility.isReduceMotionEnabled else { return layBars() }
            UIView.animate(withDuration: 0.1, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
                self.layBars()
            }
            return
        }
        self.phase = phase
        // The first sound comes with the change to listening: the bars start with it.
        if phase == .listening { bars.add(level) }
        setNeedsLayout()
        if phase != shownPhase {
            shownPhase = phase
            status.accessibilityLabel = Self.spoken(phase)
            let writing = phase == .finishing || phase == .ended
            if writing && !middleEmpty { spinner.startAnimating() } else { spinner.stopAnimating() }
            levelBars.forEach { $0.isHidden = writing || middleEmpty }
            // Dim while the mic opens, lit once it hears (at once with Reduce Motion).
            let lit = phase == .listening ? 1 : Self.waiting
            let light = { for (index, bar) in self.levelBars.enumerated() { bar.alpha = CGFloat(ListeningBars.alphas[index]) * lit } }
            if UIAccessibility.isReduceMotionEnabled || writing { light() } else {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction],
                               animations: light)
            }
            languageButton.isEnabled = !writing
            doneButton.isEnabled = !writing
        }
        guard language != shownLanguage else { return }
        shownLanguage = language
        var configuration = KeyboardLook.barGlass()   // beta 38: glass, as the bar it stands in for
        configuration.title = language.short
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 15, weight: .semibold)
            return outgoing
        }
        languageButton.configuration = configuration
        languageButton.accessibilityLabel = "Dictation language: \(language.name). Tap for \(language.other.name)."
    }

    /// The margin at each end, as the suggestion bar's (build 29: 2 pt over split keys).
    var side: CGFloat = KeyboardMetrics.standardSideInset {
        didSet { if side != oldValue { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let indicatorWidth = Self.indicatorWidth(scale: traitCollection.displayScale)
        let plan = Plan(width: bounds.width, height: bounds.height, side: side, showsLanguage: !hearsBothLanguages,
                        indicatorWidth: indicatorWidth)
        cancelButton.frame = plan.cancel
        doneButton.frame = plan.done
        languageButton.frame = plan.language
        spinner.center = CGPoint(x: plan.indicatorX + indicatorWidth / 2, y: bounds.height / 2)
        barsLeft = pixels(plan.indicatorX)
        levelBars.forEach { $0.layer.cornerRadius = pixels(Self.barWidth) / 2 }
        layBars()
        status.frame = plan.middle   // for VoiceOver: what's happening, between the buttons
    }

    /// Where the bar's parts go across it, from sizes alone: the bar is laid out with it, and beta 22's dictation
    /// looks find its buttons with it (`room`), before the bar is first laid out.
    struct Plan {
        let cancel: CGRect, language: CGRect, done: CGRect
        /// Between the buttons, 8 points clear of them.
        let middle: CGRect
        /// Where the level bars (or the spinner) start: centred between the buttons.
        let indicatorX: CGFloat

        init(width: CGFloat, height: CGFloat, side: CGFloat, showsLanguage: Bool, indicatorWidth: CGFloat) {
            let circle = KeyboardLook.barCircle(height: height)
            let top = (height - circle) / 2
            cancel = CGRect(x: side, y: top, width: circle, height: circle)
            done = CGRect(x: width - side - circle, y: top, width: circle, height: circle)
            language = CGRect(x: done.minX - 8 - KeyboardLook.pillWidth, y: top, width: KeyboardLook.pillWidth, height: circle)
            let left = cancel.maxX + 8
            let right = (showsLanguage ? language.minX : done.minX) - 8
            middle = CGRect(x: left, y: 0, width: max(0, right - left), height: height)
            indicatorX = left + max(0, (right - left - indicatorWidth) / 2)
        }
    }

    /// Across the bar: where its middle is drawn when it is (the level bars, or the spinner in their place: the same in
    /// every phase; empty since 2026-12-18, `middleEmpty`), and, for the dictation looks (beta 22), the buttons' inner
    /// edges (cancel's right; the ES/EN pill's left, or done's without it). A look fills the empty middle.
    static func room(width: CGFloat, height: CGFloat, side: CGFloat, showsLanguage: Bool, scale: CGFloat)
        -> (middle: ClosedRange<CGFloat>, buttonsLeft: CGFloat, buttonsRight: CGFloat) {
        let wide = indicatorWidth(scale: scale)
        let plan = Plan(width: width, height: height, side: side, showsLanguage: showsLanguage, indicatorWidth: wide)
        let from = pixels(plan.indicatorX, scale: scale)
        return (from ... from + wide, plan.cancel.maxX, showsLanguage ? plan.language.minX : plan.done.minX)
    }

    /// How lit the bars are while the mic opens (and the dictation hasn't heard anything yet).
    private static let waiting: CGFloat = 0.35

    /// What's happening, for VoiceOver.
    private static func spoken(_ phase: DictationSession.Phase) -> String {
        switch phase {
        case .starting: return "Starting the mic"
        case .listening: return "Listening"
        case .finishing, .ended: return "Writing"
        }
    }

    /// The seven bars side by side, each on whole pixels.
    private static func indicatorWidth(scale: CGFloat) -> CGFloat {
        let count = CGFloat(ListeningBars.count)
        return count * pixels(barWidth, scale: scale) + (count - 1) * pixels(barGap, scale: scale)
    }

    /// The bars at their heights now: in silence their resting shape, small; growing with the
    /// voice.
    private func layBars() {
        let heights = bars.heights(rest: Self.restHeight, tallest: Self.tallest)
        let middle = bounds.height / 2
        let width = pixels(Self.barWidth), step = width + pixels(Self.barGap)
        for (index, bar) in levelBars.enumerated() {
            let height = pixels(max(width, CGFloat(heights[index])))
            bar.frame = CGRect(x: barsLeft + CGFloat(index) * step, y: pixels(middle - height / 2), width: width, height: height)
        }
    }

    /// On whole pixels of this screen: bars between pixels come out blurred, each a little differently.
    private func pixels(_ points: CGFloat) -> CGFloat {
        Self.pixels(points, scale: traitCollection.displayScale)
    }

    private static func pixels(_ points: CGFloat, scale: CGFloat) -> CGFloat {
        let scale = scale > 0 ? scale : 3
        return (points * scale).rounded() / scale
    }

    private static func circle(symbol: String, spoken: String, filled: Bool) -> BarButton {
        var configuration = filled ? KeyboardLook.barGlass(fill: .systemBlue, symbol: .white) : KeyboardLook.barGlass()
        configuration.image = UIImage(systemName: symbol,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))
        let button = BarButton(configuration: configuration)
        button.accessibilityLabel = spoken
        return button
    }

    @objc private func cancelTapped() {
        onCancel?()
    }

    @objc private func doneTapped() {
        onDone?()
    }

    @objc private func languageTapped() {
        onLanguage?()
    }
}

/// Over the keys while dictating, clear (build 20: the keys fade themselves, `updateKeyFade`): touches stop
/// here (UIView would pass them on to the keyboard), so the keys themselves need no check for dictation.
final class KeyCoverView: UIView {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
