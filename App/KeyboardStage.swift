import SpikeKit
import SwiftUI
import UIKit

// MARK: - Beta 42: the keyboard in small, playing

/// What the keyboard looks like now, as the small one draws it.
struct StageLook: Equatable {
    var keySize: KeySize = .standard
    var splitKeys: SplitKeys = .off
    var backdrop: KeyboardBackdrop = .standard
    var tint: KeyboardTint = .standard
    var lights: KeyboardLights = .standard
    var trail: SwipeTrailLook = .standard
    var trailShape: SwipeTrailShape = .tapered
    var trailOpacity: SwipeTrailOpacity = .medium
    var slide: DeleteSlideLook = .tint
    var dictation: DictationLook = .standard
    var emblem: SpaceEmblem = .standard
}

/// What it plays, over and over while it's on screen.
enum StageAct: Hashable {
    case swipe, dictate, slide, type
}

/// How much of the keyboard shows.
enum StageCrop: Hashable {
    /// All of it, made smaller to fit.
    case whole
    /// Only the bar over the keys, at its real size, in a pill.
    case bar
}

/// The keyboard as it is with these settings, made of the keyboard's own parts (its layout, keys, bar, lights, swipe line,
/// dictation look and delete slide), so what the app shows is what the keyboard does. It types nowhere and takes no touches.
/// Nothing moves while it's off screen, the app is in the background, or Reduce Motion is on (it then shows one still moment).
final class KeyboardStageView: UIView {
    /// iOS's own keyboard tray, measured from the simulator (iOS 27.3).
    static let tray = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.17, alpha: 1)
                                                               : UIColor(red: 0.89, green: 0.894, blue: 0.914, alpha: 1) }
    /// The keyboard as wide as iOS gives it on the Duo's outer screen (452 of 466 pt), and on the inner one held upright.
    private static let outer: CGFloat = 452, inner: CGFloat = 655
    /// iOS's tray goes this much past the keyboard at each side.
    private static let margin: CGFloat = 7

    private(set) var look = StageLook()
    private(set) var act: StageAct = .swipe
    private(set) var crop: StageCrop = .whole
    /// Asked to play (on screen and in front); it still holds with Reduce Motion.
    var isPlaying = false {
        didSet { if isPlaying != oldValue { isPlaying ? start() : stop() } }
    }
    /// The text typed so far, shown over the keyboard by whoever hosts it.
    var onText: ((String) -> Void)?

    /// The keyboard at its real size, scaled down to fit.
    private let board = UIView()
    private var bar = SuggestionBarView()
    private var dictationBar: DictationBarView?
    private var keys: [String: KeyCapView] = [:]
    private var layoutShown: KeyboardLayout?
    private let trail = SwipeTrailView()
    private var lightsView: KeyLightsView?
    private let slideBand = DeleteSlideView()
    private var art: DictationArtwork?
    private var artView: DictationArtHostView?
    private var text = "" { didSet { if text != oldValue { onText?(text) } } }

    private var link: CADisplayLink?
    private var beats: [Beat] = []
    private var beat = 0
    private var began: CFTimeInterval = 0
    private var round = 0
    private var laidOutFor = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = Self.tray
        layer.cornerCurve = .continuous
        addSubview(board)
        board.addSubview(bar)
        board.addSubview(trail)
        bar.showsMic = true
        bar.showsHotKeys = true
        bar.showNext(Self.guesses)
        // Light or dark changed while it's in front (at sunset, with a Focus): a look is drawn for one of them, and the bar by
        // itself never starts over. Not for the two pictures iOS takes of an app that's put away. On the next turn, because the
        // views inside learn of the change after this one, and a still swipe line (Reduce Motion) is drawn at once.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (stage: KeyboardStageView, _: UITraitCollection) in
            DispatchQueue.main.async { [weak stage] in
                guard let stage, stage.isPlaying, UIApplication.shared.applicationState != .background else { return }
                stage.start()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    deinit { link?.invalidate() }

    private static let guesses = ["hola", "I", "the"]

    /// iOS drops whatever moves on a layer that leaves the screen, and a tab behind another isn't told that it stopped.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else if isPlaying { start() }
    }

    // MARK: Size

    /// The keyboard's own size: the inner screen's with room for it (the outer one's would be drawn bigger than life there),
    /// and for split keys, which only show on that screen.
    private static func metrics(_ look: StageLook, _ crop: StageCrop, width: CGFloat) -> KeyboardMetrics {
        if crop == .bar { return .forSize(look.keySize, width: width, compactHeight: false) }
        let isInner = look.splitKeys != .off || width > outer + 2 * margin
        return .forSize(look.keySize, width: isInner ? inner : outer, compactHeight: false, screenWidth: isInner ? 669 : 466,
                        split: look.splitKeys)
    }

    private var metrics: KeyboardMetrics { Self.metrics(look, crop, width: bounds.width) }

    /// As tall as the keyboard (or its bar) is for its width.
    static func height(for look: StageLook, crop: StageCrop, width: CGFloat) -> CGFloat {
        let m = metrics(look, crop, width: width)
        return crop == .bar ? m.touchTop : ((m.totalHeight + bottom) * width / (m.width + 2 * margin)).rounded()
    }

    /// Under the bottom row, so the tray's round corners clear the keys.
    private static let bottom: CGFloat = 8

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        layOut()
    }

    private func layOut() {
        let m = metrics, scale = crop == .bar ? 1 : bounds.width / (m.width + 2 * Self.margin)
        layer.cornerRadius = crop == .bar ? bounds.height / 2 : 30 * scale + 6
        // From the top left: the bar's crop is the keyboard's top, the rest of it hangs out of sight below.
        let height = crop == .bar ? m.totalHeight : bounds.height / scale
        board.transform = .identity
        board.bounds = CGRect(x: 0, y: 0, width: m.width, height: height)
        board.center = CGPoint(x: bounds.midX, y: height * scale / 2)
        board.transform = CGAffineTransform(scaleX: scale, y: scale)
        bar.frame = CGRect(x: 0, y: 0, width: m.width, height: m.touchTop)
        bar.side = m.isSplit ? m.sideInset : KeyboardMetrics.standardSideInset
        bar.showsSplit = m.width >= KeyboardMetrics.splitMinimumWidth
        bar.keysAreSplit = m.isSplit
        dictationBar?.frame = bar.frame
        trail.frame = board.bounds
        lightsView?.frame = board.bounds
        if layoutShown?.metrics != m { makeKeys(KeyboardLayout(page: .letters, metrics: m, showsGlobe: false)) }
        if laidOutFor != bounds.size {
            laidOutFor = bounds.size
            if isPlaying { start() }
        }
    }

    // MARK: Look

    func show(_ look: StageLook, act: StageAct, crop: StageCrop = .whole) {
        let before = self.look
        guard look != before || act != self.act || crop != self.crop || layoutShown == nil else { return }
        self.look = look
        self.act = act
        self.crop = crop
        applyLook()
        if before.keySize != look.keySize || before.splitKeys != look.splitKeys { laidOutFor = .zero }
        setNeedsLayout()
        layoutIfNeeded()
        if isPlaying { start() }
    }

    /// The same steps as the typing view's (`TypingKeyboardView.applyLook`). Whatever the look, it lies on iOS's own tray.
    private func applyLook() {
        let lit = look.backdrop.hasLights
        KeyboardLook.tint = lit ? .none : look.tint
        KeyboardLook.lights = lit ? look.lights : nil
        KeyboardLook.keysAreBlack = look.backdrop == .black
        for view in [trail, slideBand, slideBand.overlay] { view.overrideUserInterfaceStyle = KeyboardLook.keysStyle }
        updateTraitsIfNeeded()
        bar.refreshKeyColours()
        keys.values.forEach { $0.refreshColours() }
        label()
        trail.look = look.trail
        trail.shape = look.trailShape
        trail.opacity = look.trailOpacity
        trail.dropArt()   // Accent follows the tint
        slideBand.look = look.slide
        lightsView?.removeFromSuperview()
        lightsView = nil
        if lit {
            let made = KeyLightsView(style: look.lights)
            made.overrideUserInterfaceStyle = KeyboardLook.keysStyle
            made.frame = board.bounds
            board.insertSubview(made, belowSubview: trail)
            lightsView = made
            showLights()
        }
    }

    private func makeKeys(_ layout: KeyboardLayout) {
        keys.values.forEach { $0.removeFromSuperview() }
        keys = [:]
        layoutShown = layout
        for key in layout.keys {
            let view = KeyCapView(key: key)
            view.setHint(HoldSymbols.hint(for: key.id))
            board.insertSubview(view, belowSubview: lightsView ?? trail)
            keys[key.id] = view
        }
        label()
        showLights()
    }

    private func label() {
        guard let layoutShown else { return }
        for key in layoutShown.keys {
            guard let view = keys[key.id] else { continue }
            switch key.kind {
            case .character(let character): view.setCharacter(character, capitals: false)
            case .space: view.setEmblem(look.emblem)
            case .returnKey:
                view.isAccent = KeyboardLook.tint != .none || KeyboardLook.lights != nil
                view.setSymbol("return.left")
                view.setHint(symbol: KeyboardLook.emojiSymbol)
            case .shift: view.setSymbol("shift")
            case .delete: view.setSymbol("delete.left")
            case .page: view.setTitle("123", font: KeyboardLook.pageFont)
            case .globe: view.setSymbol("globe")
            case .hide: view.setSymbol(KeyboardLook.hideSymbol)
            }
        }
    }

    private func showLights() {
        guard let lightsView, let layoutShown else { return }
        lightsView.show(layoutShown.keys.compactMap { key in
            guard let view = keys[key.id] else { return nil }
            view.layoutIfNeeded()
            return KeyLightsView.Key(frame: view.frame, isSpace: key.kind == .space, isReturn: key.kind == .returnKey,
                                     glyphs: look.lights.drawsLetters && !view.isAccent ? view.glyphPath() : nil)
        })
        if isPlaying { lightsView.wake() }
    }

    // MARK: Playing

    /// One stretch of the act: `step` gets 0…1 across it.
    private struct Beat {
        var seconds: Double
        var start: () -> Void = {}
        var step: (Double) -> Void = { _ in }
    }

    private func start() {
        stop()
        guard window != nil, bounds.width > 0, layoutShown != nil else { return }
        guard !UIAccessibility.isReduceMotionEnabled else { return showStill() }
        // From their beginning: resumed, they'd stand still if iOS dropped what moved them meanwhile.
        lightsView?.stop()
        lightsView?.wake()
        beats = makeBeats()
        beat = 0
        began = CACurrentMediaTime()
        beats.first?.start()
        let link = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
        beats = []
        trail.clear()
        keys.values.forEach { $0.isPressed = false }
        keys.values.forEach { $0.isBlank = false }
        endDictation(at: once)
        keys.values.forEach { $0.isDestructive = false }
        slideBand.clear()
        lightsView?.settle()
        text = ""
    }

    /// The display link keeps its target: this one lets the view go.
    private final class LinkTarget {
        weak var stage: KeyboardStageView?
        init(_ stage: KeyboardStageView) { self.stage = stage }
        @objc func tick(_ link: CADisplayLink) {
            guard let stage else { return link.invalidate() }
            stage.tick()
        }
    }

    private func tick() {
        guard beats.indices.contains(beat) else { return }
        let now = CACurrentMediaTime()
        let t = beats[beat].seconds > 0 ? (now - began) / beats[beat].seconds : 1
        beats[beat].step(min(1, t))
        guard t >= 1 else { return }
        beat += 1
        if beat == beats.count {
            beat = 0
            round += 1
            beats = makeBeats()
        }
        began = now
        beats[beat].start()
    }

    private func makeBeats() -> [Beat] {
        switch act {
        case .swipe: return swipeBeats()
        case .type: return typeBeats()
        case .dictate: return dictateBeats()
        case .slide: return slideBeats()
        }
    }

    // MARK: Swiping

    private static let sentences = [["hola", "familia"], ["see", "you", "soon"], ["muchas", "gracias"], ["on", "my", "way"]]

    private func swipeBeats() -> [Beat] {
        var beats: [Beat] = [Beat(seconds: 0.4, start: { [weak self] in self?.text = "" })]
        for word in Self.sentences[round % Self.sentences.count] {
            let path = Self.path(for: word, in: layoutShown)
            guard path.count > 1 else { continue }
            beats.append(Beat(seconds: 0.45 + 0.15 * Double(word.count), start: { [weak self] in
                self?.trail.begin(from: path[0], to: path[1])
                self?.lightsView?.wake()
            }, step: { [weak self] t in
                // Slow, fast, slow, as a finger goes.
                let eased = t * t * (3 - 2 * t)
                self?.trail.add(path[min(path.count - 1, Int(eased * Double(path.count - 1)))])
            }))
            beats.append(Beat(seconds: 0.75, start: { [weak self] in
                guard let self else { return }
                self.trail.end()
                self.text += (self.text.isEmpty ? "" : " ") + word
            }))
        }
        beats.append(Beat(seconds: 1.3))
        return beats
    }

    // MARK: Typing (the lights answer each key)

    private func typeBeats() -> [Beat] {
        var beats: [Beat] = [Beat(seconds: 0.5, start: { [weak self] in self?.text = "" })]
        for character in Self.sentences[round % Self.sentences.count].joined(separator: " ") {
            let id = character == " " ? layoutShown?.keys.first { $0.kind == .space }?.id : String(character)
            guard let id, let key = keys[id] else { continue }
            beats.append(Beat(seconds: 0.09, start: { [weak self] in
                key.isPressed = true
                self?.text.append(character)
                self?.lightsView?.wake()
                self?.lightsView?.ripple(around: key.frame)
            }))
            beats.append(Beat(seconds: 0.11, start: { key.isPressed = false }))
        }
        if look.emblem != .plain {
            // Beta 49: the space bar held as the cursor pad: the keys go blank and the emblem lights up.
            func blank(_ blank: Bool) -> () -> Void {
                { [weak self] in UIView.animate(withDuration: 0.15) { self?.keys.values.forEach { $0.isBlank = blank } } }
            }
            beats.append(Beat(seconds: 0.6))
            beats.append(Beat(seconds: 1.2, start: blank(true)))
            beats.append(Beat(seconds: 0, start: blank(false)))
        }
        beats.append(Beat(seconds: 1.8))
        return beats
    }

    /// A finger's way over a word's keys, in small steps: straight between keys, rounded where it turns.
    static func path(for word: String, in layout: KeyboardLayout?) -> [CGPoint] {
        guard let layout else { return [] }
        let stops = word.compactMap { layout.key(id: String($0))?.frame }.map { CGPoint(x: $0.midX, y: $0.midY) }
        guard stops.count > 1 else { return [] }
        var points: [CGPoint] = []
        for index in 0..<(stops.count - 1) {
            let a = stops[max(0, index - 1)], b = stops[index], c = stops[index + 1], d = stops[min(stops.count - 1, index + 2)]
            let count = max(6, Int(hypot(c.x - b.x, c.y - b.y) / 5))
            for step in 0..<count {
                let t = CGFloat(step) / CGFloat(count), t2 = t * t, t3 = t2 * t
                func mix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3)
                }
                points.append(CGPoint(x: mix(a.x, b.x, c.x, d.x), y: mix(a.y, b.y, c.y, d.y)))
            }
        }
        points.append(stops[stops.count - 1])
        return points
    }

    // MARK: Dictating

    private static let said = ["Nos vemos el domingo.", "I'll be there in ten.", "Dios te bendiga."]

    private func dictateBeats() -> [Beat] {
        let said = Self.said[round % Self.said.count]
        var fed = 0.0
        let begins = Beat(seconds: 0.5, start: { [weak self] in
            self?.text = ""
            self?.startDictation()
        })
        let listens = Beat(seconds: 3.4, step: { [weak self] t in
            let seconds = t * 3.4
            guard seconds - fed >= 0.09 || seconds < fed else { return }
            fed = seconds
            self?.hear(Self.voice(at: seconds))
        })
        // The bar by itself (the app's first screen) goes on listening: the look isn't made again each time round.
        if crop == .bar { return dictationBar == nil ? [begins, listens] : [listens] }
        return [
            begins,
            listens,
            Beat(seconds: 0.8, start: { [weak self] in
                self?.dictationBar?.show(phase: .finishing, language: .spanish, level: 0)
                self?.art?.startWriting()
            }),
            Beat(seconds: 1.8, start: { [weak self] in
                self?.text = said
                self?.endDictation(at: nil)
            }),
        ]
    }

    /// A voice's loudness, made up: syllables in groups, with breaths between.
    static func voice(at seconds: Double) -> Double {
        let syllable = abs(sin(seconds * 9.1)) * (0.62 + 0.38 * sin(seconds * 2.7 + 0.6))
        let breath = sin(seconds * 1.9 - 0.4) > -0.72 ? 1.0 : 0.12
        return min(1, max(0.05, syllable * breath))
    }

    private func startDictation() {
        endDictation(at: once)
        let m = metrics
        let bar = DictationBarView(frame: self.bar.frame)
        bar.side = self.bar.side
        bar.hearsBothLanguages = true
        bar.middleEmpty = true
        bar.isUserInteractionEnabled = false
        board.addSubview(bar)
        bar.show(phase: .starting, language: .spanish, level: 0)
        dictationBar = bar
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        if let made = DictationArtworks.make(look.dictation, dark: traitCollection.userInterfaceStyle == .dark, scale: scale,
                                             reduceMotion: UIAccessibility.isReduceMotionEnabled) {
            let host = DictationArtHostView(frame: board.bounds)
            host.layer.addSublayer(made.root)
            board.insertSubview(host, belowSubview: bar)
            let room = DictationBarView.room(width: bar.frame.width, height: bar.frame.height, side: bar.side, showsLanguage: false,
                                             scale: scale)
            made.layout(DictationStage(bounds: board.bounds, bar: bar.frame,
                                       keys: CGRect(x: 0, y: m.touchTop, width: m.width, height: board.bounds.height - m.touchTop),
                                       side: bar.side, middle: nil, buttonsLeft: room.buttonsLeft, buttonsRight: room.buttonsRight))
            art = made
            artView = host
            host.alpha = 0
        }
        let faded = KeyboardLook.dictatingKeyAlpha(underLook: art != nil, on: traitCollection)
        let change = {
            self.bar.alpha = 0
            self.artView?.alpha = 1
            self.keys.values.forEach { $0.alpha = faded }
            self.lightsView?.alpha = faded
        }
        UIAccessibility.isReduceMotionEnabled ? change() : UIView.animate(withDuration: 0.25, animations: change)
    }

    private func hear(_ level: Double) {
        dictationBar?.show(phase: .listening, language: .spanish, level: level)
        art?.heard(level)
    }

    /// `once`: at once, for a stage that's being cleared; otherwise it fades, as on the keyboard.
    private enum Now { case now }
    private var once: Now? { .now }

    private func endDictation(at now: Now?) {
        guard dictationBar != nil || art != nil else { return }
        let art = self.art, view = artView, bar = dictationBar
        self.art = nil
        artView = nil
        dictationBar = nil
        let back = {
            self.bar.alpha = 1
            self.keys.values.forEach { $0.alpha = 1 }
            self.lightsView?.alpha = 1
            view?.alpha = 0
            bar?.alpha = 0
        }
        let gone = {
            art?.stop()
            view?.removeFromSuperview()
            bar?.removeFromSuperview()
        }
        guard now == nil else {
            back()
            return gone()
        }
        art?.land(typed: true)
        UIView.animate(withDuration: 0.3, delay: 0.12, options: .curveEaseOut, animations: back) { _ in gone() }
    }

    // MARK: Sliding on delete

    private static let sentence = ["see", "you", "at", "church", "on", "sunday"]

    private func slideBeats() -> [Beat] {
        guard let layoutShown, let key = layoutShown.key(id: "delete") ?? layoutShown.keys.first(where: { $0.kind == .delete }) else { return [] }
        let m = layoutShown.metrics, words = 3
        let from = key.frame.midX
        let to = from - CGFloat(WordDelete.boundary(words, pitch: Double(m.pitch))) - 6
        return [
            Beat(seconds: 0.9, start: { [weak self] in self?.text = Self.sentence.joined(separator: " ") }),
            Beat(seconds: 1.5, start: { [weak self] in self?.startSlide(on: key) }, step: { [weak self] t in
                self?.slide(to: from + (to - from) * CGFloat(t * t * (3 - 2 * t)), from: from, key: key)
            }),
            Beat(seconds: 0.9),
            Beat(seconds: 1.5, start: { [weak self] in self?.endSlide() }),
        ]
    }

    private func startSlide(on key: LaidOutKey) {
        guard let view = keys[key.id] else { return }
        view.isDestructive = true
        slideBand.clear()
        if slideBand.sitsBehindKeys {
            board.insertSubview(slideBand, at: 0)
        } else {
            board.insertSubview(slideBand, belowSubview: view)
        }
        board.addSubview(slideBand.overlay)
    }

    private func slide(to finger: CGFloat, from: CGFloat, key: LaidOutKey) {
        guard let layoutShown else { return }
        let m = layoutShown.metrics, frame = key.frame
        let taken = WordDelete.words(slidLeft: Double(from - finger), pitch: Double(m.pitch), now: 0)
        let left = max(0, min(finger - frame.height / 2, frame.minX))
        let passed = layoutShown.keys.filter {
            $0.id != key.id && abs($0.frame.midY - frame.midY) < 1 && $0.frame.maxX > left && $0.frame.minX < frame.minX
        }.map(\.frame)
        let gone = Self.sentence.suffix(taken)
        slideBand.update(SlideGeometry(key: frame, fingerX: finger, origin: from, pitch: m.pitch, gapBelow: frame.maxY + m.rowGap / 2,
                                       gapAbove: frame.minY - m.rowGap / 2, passed: passed,
                                       words: gone.reversed().map { " " + $0 }, keyboard: board.bounds,
                                       traits: KeyboardLook.keysTraits(traitCollection), panel: traitCollection))
        text = Self.sentence.dropLast(taken).joined(separator: " ")
    }

    private func endSlide() {
        keys.values.forEach { $0.isDestructive = false }
        slideBand.finish()
    }

    // MARK: Reduce Motion: one moment of the act, held

    private func showStill() {
        switch act {
        case .swipe, .type:
            let path = Self.path(for: "gracias", in: layoutShown)
            guard path.count > 1 else { return }
            trail.begin(from: path[0], to: path[1])
            path.dropFirst(2).forEach(trail.add)
            text = "muchas"
        case .dictate:
            startDictation()
            hear(0.6)
        case .slide:
            guard let layoutShown, let key = layoutShown.keys.first(where: { $0.kind == .delete }) else { return }
            startSlide(on: key)
            let from = key.frame.midX
            slide(to: from - CGFloat(WordDelete.boundary(2, pitch: Double(layoutShown.metrics.pitch))) - 6, from: from, key: key)
        }
    }
}

/// `KeyboardStageView` in SwiftUI, as wide as it's offered and as tall as that makes it.
struct KeyboardStage: UIViewRepresentable {
    var look: StageLook
    var act: StageAct
    var crop = StageCrop.whole
    var isPlaying: Bool
    @Binding var text: String

    func makeUIView(context: Context) -> KeyboardStageView { KeyboardStageView() }

    func updateUIView(_ view: KeyboardStageView, context: Context) {
        view.onText = { typed in
            // Not during SwiftUI's own update.
            DispatchQueue.main.async { if text != typed { text = typed } }
        }
        view.show(look, act: act, crop: crop)
        view.isPlaying = isPlaying
    }

    static func dismantleUIView(_ view: KeyboardStageView, coordinator: ()) { view.isPlaying = false }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyboardStageView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: KeyboardStageView.height(for: look, crop: crop, width: width))
    }
}
