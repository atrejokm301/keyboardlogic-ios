import UIKit
import SpikeKit

/// Swipe typing (build 14): the word list that ships with the keyboard, read once per keyboard process.
///
/// The file (`swipe-words.bin`, made on the Mac from the Android word lists) is mapped, not copied into
/// memory, and checked once, off the main thread.
enum SwipeWords {
    private static let queue = DispatchQueue(label: "swipe-words", qos: .userInitiated)
    private static var loaded: SwipeLexicon?
    private static var waiting: [(SwipeLexicon?, String?) -> Void] = []
    private static var isLoading = false
    private static var failed = false

    /// Calls back on the main thread with the words (nil if the file is missing or damaged) and, the
    /// first time only, a line for the log (counts and times only).
    static func load(_ done: @escaping (SwipeLexicon?, String?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if let loaded { return done(loaded, nil) }
        if failed { return done(nil, nil) }
        waiting.append(done)
        guard !isLoading else { return }
        isLoading = true
        queue.async {
            let began = CACurrentMediaTime()
            var lexicon: SwipeLexicon?
            var note = "Swipe words: the file isn't in the keyboard"
            if let url = Bundle(for: SwipeTrailView.self).url(forResource: "swipe-words", withExtension: "bin") {
                if let data = try? Data(contentsOf: url, options: .alwaysMapped), let read = SwipeLexicon(data: data) {
                    lexicon = read
                    note = "Swipe words: \(read.wordCount) words read in "
                        + String(format: "%.0f ms (%.1f MB file, mapped)", (CACurrentMediaTime() - began) * 1000,
                                 Double(data.count) / 1_048_576)
                } else {
                    note = "Swipe words: the file couldn't be read"
                }
            }
            DispatchQueue.main.async {
                loaded = lexicon
                failed = lexicon == nil
                isLoading = false
                let callbacks = waiting
                waiting = []
                for (index, callback) in callbacks.enumerated() { callback(lexicon, index == 0 ? note : nil) }
            }
        }
    }
}

/// The line that follows a swiping finger. Only the last stretch of the path is drawn, and it's gone a moment
/// after the finger lifts. It takes no touches and says nothing to VoiceOver.
///
/// Builds 14–37: a rainbow that runs along it, the way the lights of a gaming PC cycle. Beta 13: that's one
/// look of fifteen (`SwipeTrailLook`, drawn by `TrailArt` in SwipeTrailLooks.swift); this view keeps the
/// finger's points, cuts the line and fades it, and the look draws it.
final class SwipeTrailView: UIView {
    /// How much of the path stays drawn, in points along it.
    private static let length: CGFloat = 220
    /// The finger's points are kept further back: smoothing cuts corners (a zigzag loses a quarter of its
    /// length), and the line's tail should still be cut from the curve, not be its first point.
    private static let keptBehind: CGFloat = 300

    /// Beta 13: what the line looks like. A new look is made when next needed; the old one goes at once.
    var look: SwipeTrailLook = .standard {
        didSet {
            guard look != oldValue else { return }
            dropArt()
        }
    }
    /// Build 19: thinning toward the tail, or the same width all along (the looks that draw a line).
    var shape: SwipeTrailShape = .tapered {
        didSet { if shape != oldValue, isDrawing { redraw() } }
    }
    /// Build 19: how much shows through.
    var opacity: SwipeTrailOpacity = .medium {
        didSet { stages.forEach { $0.art.alpha = opacity.alpha } }
    }

    /// The look, in a layer that fades when the finger lifts.
    private final class Stage {
        let fader = CALayer()
        let art: TrailArt
        /// How many swipes it has drawn: a fade that ends after it was taken for a new one clears nothing.
        var swipes = 0

        init(_ art: TrailArt) {
            self.art = art
            // No implicit opacity change: a new line shows at once (the fade on lift is its own animation).
            fader.actions = ["bounds": NSNull(), "position": NSNull(), "opacity": NSNull(), "sublayers": NSNull()]
            fader.addSublayer(art.root)
        }
    }
    /// The first is drawing, or drew last. Beta 40: a look with a finish has two and they take turns, so in a sentence
    /// the last word's finish goes on by itself under the next word's line (with one, it flared up again as that began).
    private var stages: [Stage] = []
    private var art: TrailArt? { stages.first?.art }
    /// The finger's points, raw: the curve is drawn through them.
    private var points: [CGPoint] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    var isDrawing: Bool { !points.isEmpty }
    /// For the checks: the look's layers, when one is made.
    var artLayer: CALayer? { art?.root }
    /// For the checks: whether the look was made for dark keys.
    var artIsDark: Bool? { art?.dark }

    override func layoutSubviews() {
        super.layoutSubviews()
        stages.forEach(layOut)
    }

    private func layOut(_ stage: Stage) {
        stage.fader.frame = bounds
        stage.art.layout(bounds)
    }

    /// The look, made the first time it's needed (its small pictures with it).
    private func makeArt() {
        // Beta 13: made for the keyboard's dark or light keys; made again when that changes.
        let dark = traitCollection.userInterfaceStyle == .dark
        if let art, art.dark == dark { return }
        stages.forEach { $0.fader.removeFromSuperlayer() }
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        let made = look.hasFinish ? TrailArt.pair(look, length: Self.length, scale: scale, dark: dark)
                                  : [TrailArt.make(look, length: Self.length, scale: scale, dark: dark)]
        stages = made.map(Stage.init)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stage in stages {
            stage.art.alpha = opacity.alpha
            layer.addSublayer(stage.fader)
            layOut(stage)
        }
        CATransaction.commit()
    }

    /// The look and its pictures let go (a new look picked, or iOS short of memory); made again when next needed.
    func dropArt() {
        clear()
        stages.forEach { $0.fader.removeFromSuperlayer() }
        stages = []
    }

    /// A finger turned into a swipe at `point`, having come from `start`.
    func begin(from start: CGPoint, to point: CGPoint) {
        points = [start, point]
        isHidden = false
        makeArt()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if stages.count > 1 {
            // The other one's turn, on top; clean, should it still be finishing the word before the last.
            stages.append(stages.removeFirst())
            stages[0].art.clear()
            layer.addSublayer(stages[0].fader)
        }
        let stage = stages[0]
        stage.swipes += 1
        stage.fader.removeAllAnimations()
        stage.fader.opacity = 1
        stage.art.begin(reduceMotion: UIAccessibility.isReduceMotionEnabled)
        CATransaction.commit()
        redraw()
    }

    func add(_ point: CGPoint) {
        guard isDrawing else { return }
        // A finger hardly moving: the head follows it without piling up points on the same spot. Measured
        // from the point before the head, so a slow curve can't become one long straight piece.
        if points.count > 1, hypot(point.x - points[points.count - 2].x, point.y - points[points.count - 2].y) < 1 {
            points[points.count - 1] = point
        } else {
            points.append(point)
        }
        // Only the last stretch is kept.
        var kept: CGFloat = 0
        var first = points.count - 1
        while first > 0, kept < Self.keptBehind {
            kept += hypot(points[first].x - points[first - 1].x, points[first].y - points[first - 1].y)
            first -= 1
        }
        if first > 0 { points.removeFirst(first) }
        redraw()
    }

    /// The finger lifted (or the swipe was given up): the line fades out, or just goes with Reduce
    /// Motion. Either way everything stops once it's gone: nothing animates on an idle keyboard.
    func end() {
        guard isDrawing, let stage = stages.first else { return }
        points = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.art.end()
        CATransaction.commit()
        guard !UIAccessibility.isReduceMotionEnabled, window != nil else { return clear() }
        let swipe = stage.swipes
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak stage] in
            // It may have been taken for a new swipe while this one faded.
            guard let self, let stage, stage.swipes == swipe else { return }
            self.rest(stage)
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = look.linger
        fade.timingFunction = CAMediaTimingFunction(name: look.hasFinish ? .easeIn : .easeOut)
        stage.fader.opacity = 0
        stage.fader.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    /// Faded out: its path goes, and the view with it unless the other stage is still at work.
    private func rest(_ stage: Stage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.art.clear()
        CATransaction.commit()
        stage.fader.removeAllAnimations()
        if !isDrawing, !stages.contains(where: { $0.fader.animation(forKey: "fade") != nil }) { isHidden = true }
    }

    /// Gone at once, the path with it (the keyboard is closing, or the fade is over): a path is a word,
    /// so none of it stays in memory.
    func clear() {
        points = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stages.forEach { $0.art.clear() }
        CATransaction.commit()
        stages.forEach { $0.fader.removeAllAnimations() }
        isHidden = true
    }

    /// Build 19: a smooth curve through the finger's points instead of straight lines between them, its last
    /// stretch cut exactly (the tail slides instead of jumping). The look draws it.
    private func redraw() {
        guard let art else { return }
        let line = SwipeTrailGeometry.lastStretch(SwipeTrailGeometry.smoothed(points), length: Self.length)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        art.draw(line, shape: shape)
        CATransaction.commit()
    }
}
