import SpikeKit
import UIKit

/// Beta 17: the RGB light of Background Black (`KeyboardLights`). One gradient of the wheel's colours, two
/// widths wide, slides across the keyboard and shows only through a mask of thin shapes: the keys' outlines,
/// a line along the top, the keys' bottom edges, rings round space and return, or the letters. One layer and
/// one animation for the whole keyboard (not one per key), and a wider faint copy of each shape in the mask
/// for the glow, so no shadows. It lies over the keys and under the swipe line and the pop-ups.
/// It moves only after `wake()`, and `settle()` holds it where it is (the typing view settles it a few seconds
/// after the last touch, and when it closes); with Reduce Motion it never moves.
/// Beta 19, round 2: Underglow lights the gaps between the keys (the mask is the space round each row of keys,
/// with the keys cut out). Spectrum is Breathe's letters without the breath. Ripple has no sliding gradient: one
/// ring, restarted by each key pressed, lights the outlines round it. Starfield has none either: a few stars
/// (each one key's outline and its glow, in a colour of the wheel) light up and fade in turn. Their animations
/// all sit in `stage`, so settling holds them too; a fixed handful of layers, never one per key.
final class KeyLightsView: UIView {
    /// One key, as the light needs it (in this view's coordinates).
    struct Key {
        var frame: CGRect
        var isSpace = false
        var isReturn = false
        /// Breathe and Spectrum: the letter's shape (nil: the key keeps its own label).
        var glyphs: CGPath?
    }

    /// Starfield: one star, a key's outline and its glow; its layer's opacity lights and fades it.
    final class Star {
        let layer = CALayer()
        let core = CAShapeLayer()
        let glow = CAShapeLayer()
        /// The key it's on (an index into the keys shown), kept when the keys are shown again (shift, a page).
        var key: Int?
    }

    let style: KeyboardLights
    let reduceMotion: Bool
    /// The light is moving now (not settled, not stopped, not Reduce Motion).
    private(set) var isMoving = false
    /// What the light shows through: the shape and its faint glow (white = shown).
    let core = CAShapeLayer()
    let glow = CAShapeLayer()
    /// Light Bar's glow: a soft fade down from the line.
    private let barGlow = CAGradientLayer()
    private let shapes = CALayer()
    /// Paused and resumed as a whole: the gradient and its animations, never the view (whose alpha the dictation
    /// fade sets).
    let stage = CALayer()
    let colours = CAGradientLayer()
    /// Ripple: the one ring, moved to each key pressed and started again (never a second one).
    let ring = CAGradientLayer()
    /// Starfield: the few stars.
    private(set) var stars: [Star] = []
    /// The keys last shown.
    private(set) var keys: [Key] = []
    /// A letter key's width (Ripple's ring runs a few of them).
    private var keyWidth: CGFloat = 40
    /// Starfield: where the stars go and what colour they take: a new pattern each time the light is made (the
    /// checks set `seedForChecks`, so theirs is the same each run).
    private var random = SplitMix(seed: KeyLightsView.seedForChecks ?? UInt64.random(in: .min ... .max))
    /// The checks' seed for the stars; nil on the phone.
    static var seedForChecks: UInt64?
    private var started = false
    /// Woken before it had a size: it starts at its first layout.
    private var wakeWanted = false
    private var laidOutWidth: CGFloat = 0

    init(style: KeyboardLights, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) {
        self.style = style
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        colours.startPoint = CGPoint(x: 0, y: 0.5)
        colours.endPoint = CGPoint(x: 1, y: 0.5)
        switch style {
        case .ripple:
            ring.type = .radial
            ring.startPoint = CGPoint(x: 0.5, y: 0.5)
            ring.endPoint = CGPoint(x: 1, y: 1)
            ring.locations = [0, 0.5, 0.82, 1]
            ring.opacity = 0
            stage.addSublayer(ring)
        case .starfield:
            stars = (0..<KeyboardLights.starCount).map { _ in Star() }
            for star in stars {
                star.layer.opacity = 0
                star.core.fillColor = nil
                star.core.lineWidth = 1.2
                star.glow.fillColor = nil
                star.glow.lineWidth = 6
                star.glow.lineJoin = .round
                star.glow.opacity = 0.28
                star.layer.addSublayer(star.glow)
                star.layer.addSublayer(star.core)
                stage.addSublayer(star.layer)
            }
        default:
            stage.addSublayer(colours)
        }
        layer.addSublayer(stage)
        let white = UIColor.white.cgColor
        let filled = style == .lightBar || style == .underglow || style.drawsLetters
        core.fillColor = filled ? white : nil
        core.strokeColor = filled ? nil : white
        core.lineWidth = style == .prism ? 2 : (style == .halo ? 1.5 : 1.2)
        core.lineCap = .round
        core.opacity = style == .underglow ? Float(KeyboardLights.underglowStrength) : 1
        glow.fillColor = nil
        glow.strokeColor = white
        glow.lineJoin = .round
        glow.lineCap = .round
        glow.lineWidth = style == .breathe ? 2 : 6
        glow.opacity = style == .breathe ? 0.25 : 0.28
        if style == .lightBar {
            barGlow.colors = [UIColor(white: 1, alpha: 0.5).cgColor, UIColor(white: 1, alpha: 0).cgColor]
            shapes.addSublayer(barGlow)
        } else if style != .spectrum && style != .underglow {   // Spectrum's letters are crisp; Underglow fills
            shapes.addSublayer(glow)
        }
        shapes.addSublayer(core)
        // The stars draw themselves; every other light shows through its shapes.
        layer.mask = style == .starfield ? nil : shapes
        // Underglow reaches the panel's edges: cut to its round corners (the same as the panel's).
        if style == .underglow {
            layer.cornerRadius = KeyboardLook.blackCorner
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
        }
        // No implicit fades when the shapes change (a page change, shift), a ring moves or a star goes to
        // another key: the light follows at once.
        let still: [String: CAAction] = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "frame": NSNull(),
                                         "opacity": NSNull(), "transform": NSNull(), "colors": NSNull(),
                                         "strokeColor": NSNull(), "sublayers": NSNull()]
        ([core, glow, shapes, barGlow, colours, stage, ring] + stars.flatMap { [$0.layer, $0.core, $0.glow] as [CALayer] }).forEach { $0.actions = still }
        applyAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (lights: KeyLightsView, _: UITraitCollection) in
            lights.applyAppearance()
        }
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        applyAppearance()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyAppearance()
    }

    /// Beta 29: on dark keys (Background Black, or Background RGB in Dark Mode), Breathe and Spectrum lift their
    /// colours toward white so violet and blue read; on white keys (Background RGB in Light Mode), they use
    /// `KeyboardLights.lightWheel` so amber and green read cleanly against white too.
    func applyAppearance() {
        let light = !effectiveAppearanceIsDark
        let stops: [(red: Double, green: Double, blue: Double)]
        if style.drawsLetters && light {
            stops = KeyboardLights.lightWheel.map { KeyboardLights.shaded($0, by: style.lightShade) }
        } else {
            stops = KeyboardLights.wheel.map { KeyboardLights.lifted($0, by: style.lift) }
        }
        let wheel = stops.map { Self.colour($0).cgColor }
        colours.colors = wheel + wheel + [wheel[0]]   // two turns of the wheel: sliding one width loops seamlessly
        let glowAlpha: Float = light ? 0.35 : 0.28
        if style != .breathe { glow.opacity = glowAlpha }
        for star in stars { star.glow.opacity = glowAlpha }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    static func colour(_ rgb: (red: Double, green: Double, blue: Double), alpha: CGFloat = 1) -> UIColor {
        UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shapes.frame = bounds
        stage.frame = bounds
        core.frame = bounds
        glow.frame = bounds
        for star in stars {
            star.layer.frame = bounds
            star.core.frame = bounds
            star.glow.frame = bounds
        }
        guard bounds.width != laidOutWidth else { return }
        laidOutWidth = bounds.width
        let wasMoving = isMoving
        let wasStarted = started
        stop()
        colours.frame = CGRect(x: 0, y: 0, width: bounds.width * 2, height: bounds.height)
        if wasStarted {
            wake()
            if !wasMoving { settle() }
        } else if wakeWanted {
            wake()
        }
    }

    /// The shapes the light shows through, for these keys.
    func show(_ keys: [Key]) {
        self.keys = keys
        let widths = keys.filter { !$0.isSpace && !$0.isReturn }.map(\.frame.width).sorted()
        if !widths.isEmpty { keyWidth = widths[widths.count / 2] }
        let path = CGMutablePath()
        let radius = KeyboardLook.cornerRadius
        switch style {
        case .edge, .ripple:
            for key in keys { path.addPath(UIBezierPath(roundedRect: key.frame.insetBy(dx: 0.6, dy: 0.6), cornerRadius: radius).cgPath) }
        case .halo:
            for key in keys where key.isSpace || key.isReturn {
                path.addPath(UIBezierPath(roundedRect: key.frame.insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius).cgPath)
            }
        case .prism:
            // The bottom edge, round its corners.
            for key in keys {
                let edge = key.frame.insetBy(dx: 1, dy: 1)
                let corner = min(radius, edge.width / 2)
                path.move(to: CGPoint(x: edge.minX, y: edge.maxY - corner))
                path.addQuadCurve(to: CGPoint(x: edge.minX + corner, y: edge.maxY), control: CGPoint(x: edge.minX, y: edge.maxY))
                path.addLine(to: CGPoint(x: edge.maxX - corner, y: edge.maxY))
                path.addQuadCurve(to: CGPoint(x: edge.maxX, y: edge.maxY - corner), control: CGPoint(x: edge.maxX, y: edge.maxY))
            }
        case .lightBar:
            // Clear of the black panel's round corners.
            let inset = KeyboardLook.blackCorner
            path.addRect(CGRect(x: inset, y: 0, width: max(bounds.width - 2 * inset, 0), height: 2))
            barGlow.frame = CGRect(x: inset, y: 0, width: max(bounds.width - 2 * inset, 0), height: 22)
        case .breathe, .spectrum:
            for key in keys { if let glyphs = key.glyphs { path.addPath(glyphs) } }
        case .underglow:
            path.addPath(Self.underglow(keys.map(\.frame), in: bounds, radius: radius))
        case .starfield:
            showStars()
        }
        core.path = path
        glow.path = style == .lightBar || style == .spectrum || style == .underglow ? nil : path
    }

    /// Underglow: the light under the whole keyboard, seen wherever there's no key: one piece from half a row's gap
    /// above the top row to the bottom, out to both sides (beta 19: no band per row). The keys are cut out, so it
    /// never shows through a key, even a faded one. With split keys the space between the halves lights too (halves
    /// lit apart had ragged inner edges). The view's own round corners (the black panel's) clip it
    /// at the bottom.
    static func underglow(_ frames: [CGRect], in bounds: CGRect, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard !frames.isEmpty, bounds.width > 0, bounds.height > 0 else { return path }
        // Rows: keys whose middles line up.
        var rows: [[CGRect]] = []
        for frame in frames.sorted(by: { $0.midY < $1.midY }) {
            if let first = rows.last?.first, abs(first.midY - frame.midY) < first.height / 2 {
                rows[rows.count - 1].append(frame)
            } else {
                rows.append([frame])
            }
        }
        rows = rows.map { $0.sorted { $0.minX < $1.minX } }
        func middle(_ values: [CGFloat], or fallback: CGFloat) -> CGFloat {
            let sorted = values.filter { $0 > 0 }.sorted()
            return sorted.isEmpty ? fallback : sorted[sorted.count / 2]
        }
        let rowGap = middle(zip(rows, rows.dropFirst()).map { upper, lower in
            (lower.map(\.minY).min() ?? 0) - (upper.map(\.maxY).max() ?? 0)
        }, or: 11)
        let top = max(bounds.minY, (frames.map(\.minY).min() ?? bounds.minY) - rowGap / 2)
        let height = bounds.maxY - top
        guard height > 0 else { return path }
        path.addPath(UIBezierPath(rect: CGRect(x: bounds.minX, y: top, width: bounds.width, height: height)).cgPath)
        // Drawn the other way round, each key cancels the light where it lies (the shape fills by winding).
        for frame in frames { path.addPath(UIBezierPath(roundedRect: frame, cornerRadius: radius).reversing().cgPath) }
        return path
    }

    /// Moving: started the first time, resumed from where it settled after that. Nothing with Reduce Motion.
    func wake() {
        guard !reduceMotion else { return }
        guard bounds.width > 0 else { wakeWanted = true; return }
        wakeWanted = false
        if !started {
            started = true
            switch style {
            case .ripple:
                break   // its ring starts at a key, when one is pressed
            case .starfield:
                // Staggered, so the stars come one after another.
                for index in stars.indices {
                    twinkle(index, after: KeyboardLights.starSeconds * Double(index) / Double(stars.count))
                }
            default:
                let travel = CABasicAnimation(keyPath: "position.x")
                travel.fromValue = bounds.width
                travel.toValue = 0
                travel.duration = style.period
                travel.repeatCount = .infinity
                travel.timingFunction = CAMediaTimingFunction(name: .linear)
                colours.add(travel, forKey: "travel")
            }
            if style == .breathe {
                let breath = CABasicAnimation(keyPath: "opacity")
                breath.fromValue = 1
                breath.toValue = KeyboardLights.breathLow
                breath.duration = KeyboardLights.breathPeriod / 2
                breath.autoreverses = true
                breath.repeatCount = .infinity
                breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                colours.add(breath, forKey: "breath")
            }
        } else if stage.speed == 0 {
            let pausedAt = stage.timeOffset
            stage.speed = 1
            stage.timeOffset = 0
            stage.beginTime = 0
            stage.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) - pausedAt
        }
        isMoving = true
    }

    /// Held where it is (nothing moves on a keyboard nobody is typing on).
    func settle() {
        wakeWanted = false
        guard started, stage.speed != 0 else { isMoving = false; return }
        let now = stage.convertTime(CACurrentMediaTime(), from: nil)
        stage.speed = 0
        stage.timeOffset = now
        isMoving = false
    }

    /// Back to the start, not moving (a new size, or the light taken away).
    func stop() {
        colours.removeAllAnimations()
        clearRipple()
        if !reduceMotion {   // with Reduce Motion the stars stand still, lit (`showStars`)
            for star in stars {
                star.layer.removeAllAnimations()
                star.layer.opacity = 0
            }
        }
        stage.speed = 1
        stage.timeOffset = 0
        stage.beginTime = 0
        started = false
        isMoving = false
    }

    /// Animations on the light now (for the checks).
    var animationCount: Int { colours.animationKeys()?.count ?? 0 }

    // MARK: Ripple

    /// Ripple: a ring of light runs out from this key (its frame, in this view) over the outlines round it and
    /// dies away; a ring already running starts again here. With Reduce Motion the key's outline lights and
    /// fades where it is. Its colour is the wheel's at that spot, turning slowly as the other lights do.
    func ripple(around frame: CGRect) {
        guard style == .ripple, bounds.width > 0 else { return }
        let turn = Double(frame.midX / bounds.width) + stage.convertTime(CACurrentMediaTime(), from: nil) / style.period
        let colour = KeyboardLights.wheelColour(at: turn)
        // Faint inside, brightest near the front, nothing past it.
        ring.colors = [0, 0.25, 1, 0].map { Self.colour(colour, alpha: $0).cgColor }
        let reach = reduceMotion ? hypot(frame.width, frame.height) / 2 + 4 : CGFloat(KeyboardLights.rippleReach) * keyWidth
        ring.bounds = CGRect(x: 0, y: 0, width: reach * 2, height: reach * 2)
        ring.position = CGPoint(x: frame.midX, y: frame.midY)
        ring.removeAnimation(forKey: "ripple")
        ring.opacity = 0   // where it ends
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let run = CAAnimationGroup()
        if reduceMotion {
            run.animations = [fade]
            run.duration = KeyboardLights.rippleStillSeconds
        } else {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.15
            grow.toValue = 1
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            run.animations = [fade, grow]
            run.duration = KeyboardLights.rippleSeconds
        }
        ring.add(run, forKey: "ripple")
    }

    /// Ripple: no ring left half-run (the keyboard closing).
    func clearRipple() {
        ring.removeAllAnimations()
        ring.opacity = 0
    }

    /// Ripple: a ring is running.
    var isRippling: Bool { ring.animation(forKey: "ripple") != nil }

    // MARK: Starfield

    /// Keys a star may light: not space or return (long outlines that read as Halo).
    private func starKeys(besides star: Int) -> [Int] {
        let taken = Set(stars.enumerated().compactMap { $0.offset == star ? nil : $0.element.key })
        return keys.indices.filter { !keys[$0].isSpace && !keys[$0].isReturn && !taken.contains($0) }
    }

    /// Starfield: each star on its key again, for the keys now shown (the same keys, where they still exist).
    /// With Reduce Motion the stars stand still, lit.
    private func showStars() {
        for (index, star) in stars.enumerated() {
            if let key = star.key, key < keys.count, !keys[key].isSpace, !keys[key].isReturn {
                place(star, on: key)
            } else if let key = starKeys(besides: index).randomElement(using: &random) {
                place(star, on: key)
                colour(star)
            } else {
                star.key = nil
            }
            if reduceMotion { star.layer.opacity = star.key == nil ? 0 : 1 }
        }
        // Woken before there were keys to light: the stars start now.
        if started, isMoving {
            for index in stars.indices where stars[index].layer.animation(forKey: "twinkle") == nil {
                twinkle(index, after: 0)
            }
        }
    }

    private func place(_ star: Star, on key: Int) {
        star.key = key
        let outline = UIBezierPath(roundedRect: keys[key].frame.insetBy(dx: 0.6, dy: 0.6), cornerRadius: KeyboardLook.cornerRadius).cgPath
        star.core.path = outline
        star.glow.path = outline
    }

    /// A colour of the wheel, picked at random (each star its own).
    private func colour(_ star: Star) {
        let colour = Self.colour(KeyboardLights.wheelColour(at: Double.random(in: 0..<1, using: &random))).cgColor
        star.core.strokeColor = colour
        star.glow.strokeColor = colour
    }

    /// Starfield: this star goes to another key, lights up and fades, then rests and goes on (`StarStep`).
    fileprivate func twinkle(_ index: Int, after delay: Double) {
        guard started, !reduceMotion, stars.indices.contains(index) else { return }
        let star = stars[index]
        guard let key = starKeys(besides: index).randomElement(using: &random) else { star.key = nil; return }
        place(star, on: key)
        colour(star)
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, 1, 1, 0]
        light.keyTimes = [0, 0.3, 0.45, 1]
        light.duration = KeyboardLights.starSeconds
        light.beginTime = star.layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        light.fillMode = .backwards   // dark while it waits
        light.delegate = StarStep(view: self, star: index)
        star.layer.add(light, forKey: "twinkle")
    }

    /// The next star, after a rest of up to `starRestMost`.
    fileprivate func twinkled(_ index: Int) {
        twinkle(index, after: Double.random(in: 0...KeyboardLights.starRestMost, using: &random))
    }

    /// Starfield: stars lighting up or fading now (or waiting to).
    var twinklingStars: Int { stars.filter { $0.layer.animation(forKey: "twinkle") != nil }.count }
}

/// Starfield: when a star has faded, the next one (only when it ran to its end: a light stopped or taken away
/// goes no further). The animation keeps its delegate; this keeps the view weakly.
private final class StarStep: NSObject, CAAnimationDelegate {
    weak var view: KeyLightsView?
    let star: Int

    init(view: KeyLightsView, star: Int) {
        self.view = view
        self.star = star
    }

    func animationDidStop(_ animation: CAAnimation, finished: Bool) {
        if finished { view?.twinkled(star) }
    }
}

/// A small seeded random source (SplitMix64): with the checks' seed the stars fall the same way each run.
struct SplitMix: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
