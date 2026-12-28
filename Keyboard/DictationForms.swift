import SpikeKit
import UIKit

// MARK: - Beta 22, round 3: dictation looks that differ in design, not just colour

// The looks with a design of their own (round 3). They keep the stage of the first four (DictationLooks.swift: the bar
// as a glass capsule, the keys faded almost away), but each has its own shape of light and its own thing the voice
// drives:
// - Charge: the two ends light up red; the voice pushes the light along the edges toward the middle, and the two meet
//   once done is tapped. It grows from the ends and shrinks back; nothing travels round the rim. The only one of the six
//   that lights the rim.
// - Shield: a honeycomb force field in the glass; the voice lights more of its cells, a loud syllable hits it.
// - Nebula: deep space inside the glass; the voice lights more stars, a loud syllable throws a shooting star.
// - Beam: a soft light shines down from the bar over the keys, dust floating in it; the voice widens it.
// - City: blurred city lights drifting past inside the glass, as from a car at night; the voice speeds them up.
// - Vortex: a whirlpool turns under the bar, pulling specks up off the keys; the voice spins it faster.
//
// The bar writes no words, so each look shows the two states itself: the voice pulses it while talking, and done sets
// off a move no syllable makes (the ends snap shut, the honeycomb locks, the clouds gather, the light pulls up, the
// lights streak, the whirlpool shuts), there within 0.15 s, because the text is often written about 0.2 s after done.
//
// Same rules as the other looks: Core Animation only (no timers, display links or emitters; glows are pictures drawn
// once, never live shadows or blurs), a fixed set of layers made at layout, the bar's labels left clear, a surge at most
// once per 0.4 s (`DictationPulse.beatGap`), the still picture alone with Reduce Motion, nothing outside the keyboard
// (the host view clips). The bar's middle is empty under a look, so the looks fill it; if the bar ever draws there again
// (`middleZone`), nothing bright goes behind it: a thin bright thing in that row read as a letter beside the words (beta
// 41: Nebula's clouds, City's lights and Shield's lines would have to be dimmed there first).

/// What the typing view shows while dictating: a round-2 capsule look (`DictationArt`) or a round-3 form.
protocol DictationArtwork: AnyObject {
    /// As big as the typing view, over the keys and under the bar.
    var root: CALayer { get }
    /// The mode it's drawn for (it doesn't change under it: `turnDictationArt`).
    var dark: Bool { get }
    func layout(_ stage: DictationStage)
    /// A new level from the mic (listening only).
    func heard(_ level: Double)
    /// Done was tapped: the mic is off and the text is on its way.
    func startWriting()
    /// The text came (or not): a last flourish while the typing view fades the look out.
    func land(typed: Bool)
    /// Every animation gone at once.
    func stop()
}

extension DictationArt: DictationArtwork {}

enum DictationArtworks {
    /// Nil for the plain look (nothing drawn).
    static func make(_ look: DictationLook, dark: Bool, scale: CGFloat, reduceMotion: Bool) -> DictationArtwork? {
        if let form = DictationForm.make(look, dark: dark, scale: scale, reduceMotion: reduceMotion) { return form }
        return DictationArt(look: look, dark: dark, scale: scale, reduceMotion: reduceMotion)
    }
}

/// A round-3 look: the stage they share (the capsule, the voice, the phases) and the parts they're built from.
class DictationForm: DictationArtwork {
    let root = CALayer()
    let dark: Bool
    let scale: CGFloat
    let reduceMotion: Bool
    private(set) var stage = DictationStage()
    private(set) var pulse = DictationPulse()
    private(set) var writing = false
    /// The capsule: the bar inset as for the round-2 looks.
    private(set) var pill = CGRect.zero
    private(set) var pillPath = CGPath(rect: .zero, transform: nil)
    /// False until the voice has been shown once: the first change is slow, so the look comes up softly.
    private(set) var arrived = false
    /// The checks' seed (`DictationArt.seedForChecks`); random otherwise.
    var random = SplitMix(seed: DictationArt.seedForChecks ?? UInt64.random(in: .min ... .max))

    required init(dark: Bool, scale: CGFloat, reduceMotion: Bool) {
        self.dark = dark
        self.scale = scale
        self.reduceMotion = reduceMotion
        TrailArt.quiet(root)
    }

    /// Nil for the looks that aren't round 3's.
    static func make(_ look: DictationLook, dark: Bool, scale: CGFloat, reduceMotion: Bool) -> DictationForm? {
        let form: DictationForm.Type
        switch look {
        case .plain, .aura, .ice, .cyber, .void: return nil
        case .charge: form = ChargeForm.self
        case .shield: form = ShieldForm.self
        case .nebula: form = NebulaForm.self
        case .beam: form = BeamForm.self
        case .city: form = CityForm.self
        case .vortex: form = VortexForm.self
        }
        return form.init(dark: dark, scale: scale, reduceMotion: reduceMotion)
    }

    /// Laid out again only when something moved (the phone turned, the Duo opened): the look starts over then.
    func layout(_ stage: DictationStage) {
        guard stage != self.stage, stage.bounds.width > 0, stage.bounds.height > 0 else { return }
        self.stage = stage
        root.frame = stage.bounds
        TrailArt.stillDeep(root)
        root.sublayers = nil
        let inset = max(3, min(stage.side - 4, 12))
        pill = CGRect(x: inset, y: stage.bar.minY + 3, width: stage.bounds.width - 2 * inset,
                      height: max(24, stage.bar.height - 6))
        pillPath = UIBezierPath(roundedRect: pill, cornerRadius: pill.height / 2).cgPath
        arrived = false
        build()
        if !reduceMotion { begin() }
        if writing { showWriting() } else { show(level: reduceMotion ? 0.5 : pulse.smooth, beat: false) }
        arrived = true
    }

    func heard(_ level: Double) {
        guard !writing else { return }
        let beat = pulse.add(level)
        guard stage.bounds.width > 0 else { return }
        show(level: pulse.smooth, beat: beat && !reduceMotion)
    }

    func startWriting() {
        guard !writing else { return }
        writing = true
        guard stage.bounds.width > 0 else { return }
        showWriting()
    }

    func land(typed: Bool) {
        guard stage.bounds.width > 0, typed, !reduceMotion else { return }
        landed()
    }

    func stop() {
        TrailArt.stillDeep(root)
    }

    // MARK: What each form does

    /// Makes its layers (the capsule is known). Their resting values are the still picture Reduce Motion shows.
    func build() {}
    /// Its arrival and its loops (not with Reduce Motion).
    func begin() {}
    /// The voice now (`level` eased, 0…1); `beat`: a loud syllable just came.
    func show(level: Double, beat: Bool) {}
    func showWriting() {}
    func landed() {}

    /// How long a change to the voice takes: slow the first time, so the look comes up softly.
    var ease: CFTimeInterval { arrived ? 0.12 : 0.6 }

    // MARK: Parts

    static func c(_ hex: UInt32) -> UIColor { DictationArt.colour(hex) }

    /// The capsule's faint glass outline (every form has it).
    func addGlass() {
        let glass = shape(in: root)
        glass.path = pillPath
        glass.lineWidth = 1
        glass.strokeColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.12 : 0.08).cgColor
    }

    /// A plain layer with no implicit animations.
    @discardableResult
    func layer(in parent: CALayer) -> CALayer {
        let made = CALayer()
        TrailArt.quiet(made)
        made.contentsScale = scale
        parent.addSublayer(made)
        return made
    }

    /// A stroke-only shape as big as its parent.
    func shape(in parent: CALayer) -> CAShapeLayer {
        let made = CAShapeLayer()
        TrailArt.quiet(made)
        made.actions?["strokeStart"] = NSNull()
        made.actions?["strokeEnd"] = NSNull()
        made.contentsScale = scale
        made.frame = parent.bounds
        made.fillColor = nil
        parent.addSublayer(made)
        return made
    }

    /// A layer showing `contents`, `size` points big, centred on `centre`.
    @discardableResult
    func sprite(in parent: CALayer, _ contents: CGImage?, size: CGSize, centre: CGPoint) -> CALayer {
        let made = layer(in: parent)
        made.contents = contents
        made.bounds = CGRect(origin: .zero, size: size)
        made.position = centre
        return made
    }

    /// Moves `keyPath` to `value` over `duration` (at once with Reduce Motion). Additive, from the old value to the new
    /// under a key of its own: a change still on its way carries on underneath, and a surge on the same key path stays on
    /// top. (A plain animation re-added under its key every 0.1 s went last each time and cut the surges short.) With
    /// Reduce Motion only the light follows the voice: places and sizes keep the still picture's (drawn at a middling
    /// voice) until done. Set without easing they jumped ten times a second, worse than moving.
    func follow(_ layer: CALayer, _ keyPath: String, _ value: Any, duration: CFTimeInterval = 0.12) {
        if reduceMotion, arrived, !writing, keyPath != "opacity" { return }
        let old = (layer.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()
        guard !reduceMotion, duration > 0, let old, let new = (value as? NSNumber)?.doubleValue, old != new else { return }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = old - new
        animation.toValue = 0.0
        animation.isAdditive = true
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        follows += 1
        layer.add(animation, forKey: "follow \(follows)")
    }
    private var follows = 0

    /// A repeating animation, unless Reduce Motion is on; `offset` starts it part way, `delay` later.
    func loop(_ layer: CALayer, _ animation: CAAnimation, key: String, offset: CFTimeInterval = 0,
              delay: CFTimeInterval = 0) {
        guard !reduceMotion else { return }
        animation.repeatCount = .infinity
        animation.timeOffset = offset
        if delay > 0 { animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay }
        layer.add(animation, forKey: key)
    }

    /// Once, unless Reduce Motion is on.
    func once(_ layer: CALayer, _ animation: CAAnimation, key: String) {
        guard !reduceMotion else { return }
        layer.add(animation, forKey: key)
    }

    /// `keyPath` up by `amount` and back, on top of whatever it is doing.
    func surge(_ layer: CALayer, _ keyPath: String, by amount: Double, duration: CFTimeInterval = 0.4,
               key: String = "surge") {
        let animation = DictationArt.keyframes(keyPath, [0, amount, 0], times: [0, 0.3, 1], duration: duration)
        animation.isAdditive = true
        once(layer, animation, key: key)
    }

    /// Everything in `layer` runs at `speed` from now on, without a jump.
    func setSpeed(_ layer: CALayer, _ speed: Float) {
        guard !reduceMotion, abs(layer.speed - speed) > 0.01 else { return }
        let now = CACurrentMediaTime()
        let local = layer.convertTime(now, from: nil)
        layer.beginTime = layer.superlayer?.convertTime(now, from: nil) ?? now
        layer.timeOffset = local
        layer.speed = speed
    }

    /// A small picture, drawn once.
    func picture(_ size: CGSize, scale pictureScale: CGFloat = 1, _ draw: (CGContext) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = pictureScale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }.cgImage
    }

    /// Specks drifting by `travel` through `rect`, fading in and out, each on its own loop (hidden with Reduce Motion).
    /// `soft`: out of focus, no hot middle.
    func drift(count: Int, in rect: CGRect, tone: Tone, travel: CGVector, seconds range: ClosedRange<Double>,
               size: ClosedRange<CGFloat>, peak: Double = 0.85, into parent: CALayer, soft: Bool = false) {
        let picture = soft ? Paint.glow(32, tone, core: 0.5, strength: 0.7, skirt: 0.1) : Paint.glow(16, tone, core: 0.2, strength: 2.6, skirt: 0.3, scale: 3)
        for _ in 0..<count {
            let side = between(size.lowerBound, size.upperBound)
            let from = CGPoint(x: between(rect.minX, rect.maxX), y: between(rect.minY, rect.maxY))
            let made = sprite(in: parent, picture, size: CGSize(width: side, height: side), centre: from)
            made.opacity = 0
            let duration = seconds(range)
            let to = CGPoint(x: from.x + travel.dx + between(-6, 6), y: from.y + travel.dy)
            let move = CAAnimationGroup()
            move.animations = [DictationArt.basic("position", from: from, to: to, duration: duration),
                               DictationArt.keyframes("opacity", [0, peak, peak, 0], times: [0, 0.2, 0.75, 1],
                                                      duration: duration)]
            move.duration = duration
            loop(made, move, key: "drift", offset: seconds(0 ... duration))
        }
    }

    // MARK: Light on and round the glass (beta 41)

    /// A new set of clouds.
    func fog() -> Fog { Fog(random.next()) }

    /// A layer as big as the root whose drawing shows only in the glass, dimmed to `keep` under the bar's buttons (lights
    /// passing there tinted them).
    func insideGlass(keep: Float) -> CALayer {
        let made = layer(in: root)
        made.frame = root.bounds
        let mask = CALayer()
        TrailArt.quiet(mask)
        mask.frame = pill
        let edge = Paint.capsule(pill, in: pill), fine = Float(scale)
        let left = Float(stage.buttonsLeft - pill.minX), right = Float(stage.buttonsRight - pill.minX)
        mask.contents = Paint.picture(pill.size, scale: scale) { x, y in
            let clear = min(Paint.ramp(left - 14, left + 22, x), Paint.ramp(right + 14, right - 22, x))
            return Light(repeating: max(0, min(1, 0.5 - edge(x, y) * fine)) * (keep + (1 - keep) * clear))
        }
        made.mask = mask
        return made
    }

    /// How much of a glow is left at `y` (from `top`): it dies out by the keyboard's top edge, where iOS would cut it.
    func roof(from top: CGFloat) -> (Float) -> Float {
        let above = Float(max(2, pill.minY)), top = Float(top)
        return { y in Paint.ramp(0, above * 0.9, top + y) }
    }

    /// The same for the keyboard's sides (beta 48: a glow stood there in a box): how much is left at `x` (from `left`) of the lit line
    /// round the glass, whole where the glass begins, and of the wide glow outside it.
    func walls(from left: CGFloat) -> (Float) -> (line: Float, glow: Float) {
        let near = Float(max(2, pill.minX)), left = Float(left), wide = Float(stage.bounds.width)
        return { x in
            let side = min(left + x, wide - left - x)
            return (Paint.ramp(0, near, side), Paint.ramp(0, Paint.spillFade, side))
        }
    }

    /// The light the glass throws on the keys under it (`Paint.spill`).
    func spill(_ reach: CGFloat, _ colour: (Float) -> (Tone, Float)) -> CALayer {
        let pale: Float = dark ? 1 : 0.6
        let (picture, frame) = Paint.spill(from: pill, width: stage.bounds.width, reach: reach) { share in
            let (tone, strength) = colour(share)
            return (tone, strength * pale)
        }
        return sprite(in: root, picture, size: frame.size, centre: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// The glass's edge lit all round.
    func rimPicture(_ tone: Tone) -> CGImage? {
        let frame = pill.insetBy(dx: -20, dy: -20), edge = Paint.capsule(pill, in: frame), roof = roof(from: frame.minY)
        let walls = walls(from: frame.minX)
        return Paint.picture(frame.size, scale: 2) { x, y in
            let d = edge(x, y), far = abs(d), side = walls(x)
            let line = (1.9 * exp(-far * far / 0.6) + 0.5 * exp(-far / 1.8)) * side.line
            return tone((line + 0.16 * exp(-far / 6) * (d > 0 ? side.glow : 1)) * Paint.ramp(20, 12, d) * roof(y))
        }
    }

    /// Where the bar draws in its middle, across the glass, if it does (the bar's own sums, with or without the ES/EN
    /// pill): nil under a look since 2026-12-18, the bar's middle being empty then.
    var middleZone: ClosedRange<CGFloat>? { stage.middle }

    /// Between the bar's buttons, `margin` clear of them.
    func betweenButtons(margin: CGFloat) -> (start: CGFloat, end: CGFloat) {
        (stage.buttonsLeft + margin, stage.buttonsRight - margin)
    }

    /// The glass from `start` to `end` across, `dy` in from its top and bottom, in two sides: either side of the bar's
    /// middle, `gap` clear of it, if the bar draws one; else its two halves, meeting in the middle.
    func sides(from start: CGFloat, to end: CGFloat, gap: CGFloat, dy: CGFloat = 0) -> [CGRect] {
        let top = pill.minY + dy, height = max(0, pill.height - 2 * dy), centre = (start + end) / 2
        let inner = middleZone.map { ($0.lowerBound - gap, $0.upperBound + gap) } ?? (centre, centre)
        // A side with no room is left out, never put on the middle (measured before the rect: a CGRect's width is
        // never negative).
        return [(start, inner.0), (inner.1, end)].filter { $0.1 - $0.0 >= 1 }
            .map { CGRect(x: $0.0, y: top, width: $0.1 - $0.0, height: height) }
    }

    /// `count` shared out between `rects` by their widths.
    func spread(_ count: Int, over rects: [CGRect]) -> [(rect: CGRect, count: Int)] {
        let total = rects.reduce(0) { $0 + $1.width }
        guard total > 0 else { return [] }
        var left = count
        return rects.enumerated().map { index, rect in
            let share = index == rects.count - 1 ? left : min(left, Int((CGFloat(count) * rect.width / total).rounded()))
            left -= share
            return (rect, share)
        }
    }

    func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { CGFloat.random(in: min(a, b) ... max(a, b), using: &random) }
    func seconds(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &random) }
    func clamp(_ value: Double) -> Double { max(0, min(1, value)) }
}

// MARK: - Charge: the two ends light up and reach for each other

final class ChargeForm: DictationForm {
    private var whole: CALayer!
    /// The rim's light, seen through two soft-ended windows, one from each end: the voice slides them toward the middle, so
    /// the light thins away to nothing at its front (a line with an end looked cut off, a bright front would be a head).
    private var windows: [CALayer] = []
    private var lamp: CALayer!
    /// Per end: threads of current inside the glass, two drawings that take turns.
    private var plumes: [CALayer] = []
    private var threads: [CALayer] = []
    /// Where the two ends meet once done is tapped: a white-hot burst at the glass's bottom, and what flies off it.
    private var burst: CALayer!
    private var sparks: [CALayer] = []

    override func build() {
        // Its own red (the cyan and pink-red pair is Cyber's).
        // On light keys a thin line's white middle splits it in two, so lines are their own full colour there; only the burst
        // is white-hot (dark, it was a hole, and its sparks drops of blood).
        let red = dark ? Tone(0xFF2438, hot: 0xFFF0EC) : Tone(0xFF1F35, hot: 0xFA0A24)
        addGlass()
        whole = layer(in: root)
        whole.frame = root.bounds
        let around: CGFloat = 30
        let rim = pill.insetBy(dx: -around, dy: -around)
        let glass = Paint.capsule(pill, in: rim), roof = roof(from: rim.minY), walls = walls(from: rim.minX)
        lamp = sprite(in: whole, Paint.picture(rim.size, scale: 2) { [dark] x, y in
            let d = glass(x, y), far = abs(d), side = walls(x)
            let edge = Paint.ramp(0, 10, Float(around) - d)
            let line = (2.6 * exp(-far * far / 0.7) + 0.8 * exp(-far / 1.9)) * side.line
            return red((line + (dark ? 0.34 : 0.22) * exp(-far / 8.5) * (d > 0 ? side.glow : 1)) * edge * roof(y))
        }, size: rim.size, centre: CGPoint(x: rim.midX, y: rim.midY))
        let mask = CALayer()
        TrailArt.quiet(mask)
        mask.frame = lamp.bounds
        // Full, then thinning out, slowly at the last; long enough that its other end never comes into the glass.
        let soft = min(150, rim.width * 0.35), full = rim.width * 1.4
        let window = Paint.picture(CGSize(width: full + soft, height: 2)) { x, _ in
            let gone = Paint.ramp(Float(full), Float(full + soft), x)
            return Light(repeating: (1 - gone) * (1 - gone))
        }
        windows = (0..<2).map { side in
            let made = CALayer()
            TrailArt.quiet(made)
            made.contents = window
            made.bounds = CGRect(x: 0, y: 0, width: full + soft, height: rim.height)
            made.anchorPoint = CGPoint(x: full / (full + soft), y: 0.5)   // where the thinning begins
            if side == 1 { made.transform = CATransform3DMakeScale(-1, 1, 1) }
            made.position = CGPoint(x: side == 0 ? 0 : rim.width, y: rim.height / 2)
            mask.addSublayer(made)
            return made
        }
        lamp.mask = mask

        // The current: long threads lying along the glass, thick past the buttons and gone before the middle. Each end has its
        // own two drawings (mirrored, the ends looked stamped), clear of the buttons it has: the right one may have ES/EN too.
        let reach = CGSize(width: pill.width * 0.44, height: pill.height)
        plumes = []
        threads = []
        let end = Paint.capsule(pill, in: pill), long = Float(reach.width), high = Float(reach.height)
        for (side, buttons) in [stage.buttonsLeft - pill.minX, pill.maxX - stage.buttonsRight].enumerated() {
            let plume = layer(in: whole), clear = Float(max(8, buttons))
            plume.bounds = CGRect(origin: .zero, size: reach)
            plume.anchorPoint = CGPoint(x: 0, y: 0.5)
            plume.position = CGPoint(x: side == 0 ? pill.minX : pill.maxX, y: pill.midY)
            if side == 1 { plume.transform = CATransform3DMakeScale(-1, 1, 1) }
            plumes.append(plume)
            for _ in 0..<2 {
                let fog = fog()
                let picture = Paint.picture(reach, scale: 1.6) { [dark] x, y in
                    let d = end(x, y)
                    guard d < 0 else { return .zero }
                    let along = (0.03 + 0.97 * Paint.ramp(clear * 0.85, clear + 18, x)) * pow(max(0, 1 - x / long), 1.5)
                    let bend = fog(x / 34, y / 26, period: 64, octaves: 2, salt: 9) - 0.5
                    let n = fog(x / 88 + bend * 0.4, y / 13 + bend * 1.5, period: 64, octaves: 3)
                    let near = 1 - abs(2 * n - 1), haze = fog(x / 40, y / 22, period: 64, octaves: 3, salt: 5)
                    // Sharp, red threads on light glass were veins: soft there, and mostly haze.
                    let thread = dark ? 2.6 * (pow(near, 34) + 0.12 * pow(near, 8)) : 0.75 * pow(near, 14)
                    let walls = Paint.ramp(0, 6, -d) * (1 - 0.35 * abs(2 * y / high - 1))
                    return red((thread + (dark ? 0.42 : 0.5) * haze * haze) * along * walls)
                }
                let made = sprite(in: plume, picture, size: reach, centre: CGPoint(x: reach.width / 2, y: reach.height / 2))
                made.opacity = 0.5
                threads.append(made)
            }
        }

        burst = sprite(in: root, Paint.glow(120, dark ? red : Tone(0xFF1F35, hot: 0xFFFFFF), core: 0.12, strength: 3, skirt: 0.8), size: CGSize(width: 120, height: 84),
                       centre: CGPoint(x: pill.midX, y: pill.maxY - 1))
        burst.opacity = 0
        let spark = Paint.glow(14, dark ? Tone(hue: red.hue + (red.hot - red.hue) * 0.25, hot: red.hot) : Tone(0xFF2A44, hot: 0xFF1030),
                               core: 0.24, strength: dark ? 3 : 2, skirt: 0.35)
        sparks = (0..<16).map { _ in
            let side = between(9, 15)
            let made = sprite(in: root, spark, size: CGSize(width: side, height: side), centre: burst.position)
            made.opacity = 0
            return made
        }
    }

    override func begin() {
        // The two poles spark on.
        once(whole, DictationArt.keyframes("opacity", [0, 1, 0.35, 1], times: [0, 0.2, 0.35, 0.6, 1], duration: 0.6,
                                           discrete: true), key: "on")
        for (index, thread) in threads.enumerated() {
            let turn = 0.42 + 0.07 * Double(index % 2)
            loop(thread, DictationArt.keyframes("opacity", [0.1, 1, 0.35, 0.8, 0.1], times: [0, 0.3, 0.5, 0.7, 1], duration: turn * 2),
                 key: "flicker", offset: turn * Double(index % 2) + 0.13 * Double(index / 2))
            loop(thread, DictationArt.basic("position.x", from: thread.position.x - 5, to: thread.position.x + 5,
                                            duration: 1.1 + 0.3 * Double(index), timing: .easeInEaseOut, autoreverses: true), key: "sway")
        }
    }

    /// How far in from its end each window is still full: `share` 0 just past the rounded end, 1 the middle.
    private func reach(_ share: CGFloat, duration: CFTimeInterval) {
        guard let width = lamp?.bounds.width else { return }
        let near = 30 + pill.height * 0.2, front = near + (width / 2 - near) * share
        follow(windows[0], "position.x", front, duration: duration)
        follow(windows[1], "position.x", width - front, duration: duration)
    }

    override func show(level: Double, beat: Bool) {
        reach(CGFloat(0.02 + 0.62 * level), duration: ease)
        for (side, plume) in plumes.enumerated() {
            follow(plume, "transform.scale.x", (side == 0 ? 1 : -1) * (0.5 + 0.5 * level), duration: ease)
            follow(plume, "opacity", Float(0.4 + 0.6 * level), duration: ease)
        }
        guard beat else { return }
        for thread in threads { surge(thread, "opacity", by: 0.8) }
    }

    /// Beta 22 (the bar writes no words, so done must look unlike any syllable): the two ends snap together, faster than
    /// the voice ever pushes them. Beta 41: they hit in a white-hot burst, sparks fly off it and fall over the keys, and
    /// the whole rim hums until the text comes.
    override func showWriting() {
        reach(1.1, duration: 0.1)
        for (side, plume) in plumes.enumerated() {
            follow(plume, "transform.scale.x", side == 0 ? 1.0 : -1.0, duration: 0.1)
            follow(plume, "opacity", Float(1), duration: 0.1)
        }
        guard !reduceMotion else { return }
        once(burst, DictationArt.keyframes("opacity", [0, 0, 1, 0.55, 0], times: [0, 0.1, 0.2, 0.4, 1], duration: 0.55), key: "burst")
        once(burst, DictationArt.keyframes("transform.scale", [0.3, 0.3, 1.15, 1, 0.8], times: [0, 0.1, 0.2, 0.4, 1], duration: 0.55),
             key: "size")
        for spark in sparks { fly(spark) }
        loop(whole, DictationArt.basic("opacity", from: 1, to: 0.72, duration: 0.45, timing: .easeInEaseOut, autoreverses: true),
             key: "hum", delay: 0.35)
    }

    /// Thrown from where the ends met, slowed by nothing but its own weight, burning out on the way down.
    private func fly(_ spark: CALayer) {
        let from = burst.position, life = seconds(0.45 ... 0.85)
        let out = between(60, 330) * (Bool.random(using: &random) ? 1 : -1), up = between(-120, 90), weight: CGFloat = 430
        var places: [NSValue] = []
        for step in 0...10 {
            let t = CGFloat(life) * CGFloat(step) / 10
            places.append(NSValue(cgPoint: CGPoint(x: from.x + out * t, y: from.y + up * t + weight * t * t / 2)))
        }
        let flight = CAAnimationGroup()
        flight.animations = [DictationArt.keyframes("position", places, duration: life),
                             DictationArt.keyframes("opacity", [0, 0, 1, 1, 0.5, 0], times: [0, 0.08, 0.1, 0.5, 0.78, 1], duration: life),
                             DictationArt.basic("transform.scale", from: 1, to: 0.35, duration: life)]
        flight.duration = life
        flight.beginTime = spark.convertTime(CACurrentMediaTime(), from: nil) + 0.07
        once(spark, flight, key: "fly")
    }

    override func landed() {
        whole.removeAnimation(forKey: "hum")
        once(burst, DictationArt.keyframes("opacity", [0, 0.8, 0], times: [0, 0.2, 1], duration: 0.4), key: "burst")
        for thread in threads { surge(thread, "opacity", by: 0.8, duration: 0.35) }
    }
}

// MARK: - Shield: a honeycomb force field in the glass

final class ShieldForm: DictationForm {
    /// The honeycomb, faint, over the whole glass; over it the same lines charged, seen where clouds of energy drift by.
    private var lattice: CALayer!
    private var charged: CALayer!
    private var energy: SlidingSky!
    /// Cells lighting up one after another; three groups the voice turns on (always, a bit loud, loud).
    private var cells: CALayer!
    private var groups: [CALayer] = []
    private var lit: [CALayer] = []
    /// Where a loud syllable hits, the cells round one spot flare, brightest at the spot, each cell by itself. Two, so a hit
    /// can still fade while the next one lands.
    private var hits: [CALayer] = []
    private var nextHit = 0
    /// The whole honeycomb flaring once as the shield comes up; the rim closing once done is tapped.
    private var flash: CALayer!
    private var rim: CALayer!
    private var pool: CALayer!
    /// Cell centres where cells light up: in the glass, clear of the buttons (and of the bar's middle, if it draws one).
    private var places: [CGPoint] = []
    /// A cell's centre to its corner.
    private let radius: CGFloat = 7

    override func build() {
        let tone = dark ? Tone(0x00C8F0, hot: 0xE6FDFF) : Tone(0x00A2D2, hot: 0x0082B0)
        pool = spill(15) { _ in (tone, 0.42) }
        addGlass()
        let field = insideGlass(keep: 0.25)
        let middle = CGPoint(x: pill.midX, y: pill.midY)
        let comb = Comb(radius: Float(radius), x: 0, y: 0)
        let strong: Float = dark ? 1 : 0.8
        lattice = sprite(in: field, Paint.picture(pill.size, scale: scale) { x, y in
            let d = comb.cell(x, y).edge
            return tone((0.42 * exp(-d * d / 0.22) + 0.07 * exp(-d / 1.6)) * strong)
        }, size: pill.size, centre: middle)
        lattice.opacity = 0.7
        let bright = Paint.picture(pill.size, scale: 2) { x, y in
            let d = comb.cell(x, y).edge
            return tone((1.7 * exp(-d * d / 0.4) + 0.42 * exp(-d / 1.5) + 0.07) * strong)
        }
        charged = sprite(in: field, bright, size: pill.size, centre: middle)
        charged.opacity = 0.4
        let fog = fog(), tile = CGSize(width: 520, height: pill.height)
        energy = SlidingSky(Paint.picture(tile) { x, y in
            let n = fog(x / 52, y / 34, period: 10, octaves: 3)
            return Light(repeating: Paint.ramp(0.46, 0.74, n))
        }, tile: tile, over: pill.width)
        energy.layer.position = CGPoint(x: pill.width / 2, y: pill.height / 2)
        charged.mask = energy.layer

        let clear = betweenButtons(margin: 24)
        let free = sides(from: clear.start, to: clear.end, gap: radius, dy: 2)
        places = centres().filter { point in free.contains { $0.contains(point) } }
        if places.isEmpty { places = [CGPoint(x: pill.minX + pill.width * 0.25, y: pill.midY)] }
        cells = layer(in: field)
        cells.frame = field.bounds
        let side = radius * 2 + 16, half = Float(side) / 2, wall = Float(radius) * 0.866
        // A lit cell: like glass lit from its edges, clear in the middle, its light spilling a little past them.
        let cell = Paint.picture(CGSize(width: side, height: side), scale: scale) { x, y in
            let d = wall - Comb.reach(x - half, y - half)
            if d < 0 { return tone(0.5 * exp(d / 2.2) * Paint.ramp(-8, -3, d)) }
            return tone((0.42 + 1.5 * exp(-d * d / 0.7) + 0.55 * exp(-d / 2)) * strong)
        }
        groups = (0..<3).map { _ in
            let group = layer(in: cells)
            group.frame = cells.bounds
            group.opacity = 0
            return group
        }
        lit = (0..<21).map { index in
            let made = sprite(in: groups[index % 3], cell, size: CGSize(width: side, height: side), centre: place())
            made.opacity = 0.6   // the still picture
            return made
        }
        // A hit, drawn about a cell's centre, so it lies on the honeycomb wherever it lands.
        let struck = CGSize(width: 150, height: 84), seed = fog
        let about = Comb(radius: Float(radius), x: Float(struck.width) / 2, y: Float(struck.height) / 2)
        hits = (0..<2).map { salt in
            let picture = Paint.picture(struck, scale: 2) { x, y in
                let cell = about.cell(x, y), d = cell.edge
                let far = hypot(cell.x - Float(struck.width) / 2, cell.y - Float(struck.height) / 2)
                let chance = Fog.dot(cell.row, cell.column, seed.seed &+ UInt32(salt))
                let share = exp(-far * far / 900) * (0.45 + 0.9 * chance)
                return tone((0.75 + 2.2 * exp(-d * d / 0.6) + 0.5 * exp(-d / 2)) * share * strong * Paint.ramp(74, 50, far))
            }
            let hit = sprite(in: field, picture, size: struck, centre: places[0])
            hit.opacity = 0
            return hit
        }
        flash = sprite(in: field, bright, size: pill.size, centre: middle)
        flash.opacity = 0
        rim = sprite(in: root, rimPicture(tone), size: pill.insetBy(dx: -20, dy: -20).size, centre: middle)
        rim.opacity = 0
    }

    /// A random place for a cell.
    private func place() -> CGPoint { places[Int.random(in: 0..<places.count, using: &random)] }

    /// The centres of the honeycomb's cells (points up) covering the glass and a little past it.
    private func centres() -> [CGPoint] {
        let comb = Comb(radius: Float(radius), x: Float(pill.minX), y: Float(pill.minY))
        let rows = Int32((pill.height / (1.5 * radius)).rounded(.up)) + 1
        let columns = Int32((pill.width / (sqrt(3) * radius)).rounded(.up)) + 1
        return (-1...rows).flatMap { row in (-1...columns).map { comb.centre(row: row, column: $0) } }
    }

    /// `count` blinks one after another, `cycle` apart, each at a new place.
    private func blinks(_ count: Int, cycle: Double, peak: Double) -> (moves: CAAnimation, light: CAAnimation, total: Double) {
        let total = cycle * Double(count)
        var values: [Any] = [], times: [Double] = []
        for index in 0..<count {
            let start = Double(index) / Double(count), span = 1 / Double(count)
            values += [0, peak, peak * 0.55, 0]
            times += [start, start + span * 0.12, start + span * 0.4, start + span]
        }
        let points = (0..<count).map { _ in NSValue(cgPoint: place()) }
        let steps = (0...count).map { Double($0) / Double(count) }
        return (DictationArt.keyframes("position", points, times: steps, duration: total, discrete: true),
                DictationArt.keyframes("opacity", values, times: times, duration: total), total)
    }

    override func begin() {
        for cell in lit {
            let (moves, light, total) = blinks(6, cycle: seconds(0.9 ... 1.5), peak: 1)
            let blink = CAAnimationGroup()
            blink.animations = [moves, light]
            blink.duration = total
            loop(cell, blink, key: "blink", offset: seconds(0 ... total))
        }
        loop(energy.layer, energy.slide(5.5, per: 260), key: "slide")
        // The shield comes up: the whole honeycomb flares once.
        once(flash, DictationArt.keyframes("opacity", [0, 0.85, 0], times: [0, 0.3, 1], duration: 0.8), key: "up")
    }

    /// The cells round `point` flare.
    private func hit(at point: CGPoint, duration: CFTimeInterval = 0.7) {
        let hit = hits[nextHit % hits.count]
        nextHit += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hit.position = point
        CATransaction.commit()
        once(hit, DictationArt.keyframes("opacity", [0, 1, 0.6, 0], times: [0, 0.1, 0.35, 1], duration: duration), key: "hit")
    }

    override func show(level: Double, beat: Bool) {
        follow(groups[0], "opacity", Float(0.6 + 0.4 * level), duration: ease)
        follow(groups[1], "opacity", Float(clamp((level - 0.12) / 0.2)), duration: ease)
        follow(groups[2], "opacity", Float(clamp((level - 0.34) / 0.22)), duration: ease)
        follow(charged, "opacity", Float(0.35 + 0.65 * level), duration: ease)
        follow(pool, "opacity", Float(0.2 + 0.7 * level), duration: ease)
        guard beat else { return }
        hit(at: place())
        surge(pool, "opacity", by: 0.4)
    }

    /// Beta 22: done locks the shield: the whole honeycomb flares at once (the voice only ever lights a spot) and holds
    /// lit, its cells blinking faster, until the text comes. Beta 41: the rim closes round it.
    override func showWriting() {
        for group in groups { follow(group, "opacity", Float(1), duration: 0.12) }
        follow(charged, "opacity", Float(1), duration: 0.12)
        follow(rim, "opacity", Float(1), duration: 0.1)
        follow(pool, "opacity", Float(1), duration: 0.12)
        guard !reduceMotion else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flash.opacity = 0.35
        CATransaction.commit()
        once(flash, DictationArt.keyframes("opacity", [0, 1, 0.35], times: [0, 0.2, 1], duration: 0.55), key: "up")
        setSpeed(cells, 1.8)
    }

    override func landed() {
        // One last hit each side of the glass's middle.
        let left = places.filter { $0.x < pill.midX }, right = places.filter { $0.x > pill.midX }
        for side in [left, right] where !side.isEmpty {
            hit(at: side[side.count / 2], duration: 0.4)
        }
    }

    /// A honeycomb with a cell centred on (`x`, `y`), its points up.
    struct Comb {
        let radius: Float
        let x: Float, y: Float
        private var across: Float { 1.7320508 * radius }
        private var down: Float { 1.5 * radius }

        init(radius: Float, x: Float, y: Float) {
            (self.radius, self.x, self.y) = (radius, x, y)
        }

        /// How far a place is from a cell's centre, measured to its walls (0.866 of `radius` on a wall).
        @inline(__always)
        static func reach(_ dx: Float, _ dy: Float) -> Float { max(abs(dx), abs(dx) * 0.5 + abs(dy) * 0.8660254) }

        func centre(row: Int32, column: Int32) -> CGPoint {
            let odd: Float = row % 2 == 0 ? 0 : across / 2
            return CGPoint(x: CGFloat(x + Float(column) * across + odd), y: CGFloat(y + Float(row) * down))
        }

        /// The cell a place is in, and how far it is from the nearest wall.
        @inline(__always)
        func cell(_ px: Float, _ py: Float) -> (row: Int32, column: Int32, x: Float, y: Float, edge: Float) {
            let near = ((py - y) / down).rounded()
            var best: (row: Int32, column: Int32, x: Float, y: Float, edge: Float) = (0, 0, 0, 0, -.infinity)
            for step in -1...1 {
                let row = Int32(near) + Int32(step), odd: Float = row % 2 == 0 ? 0 : across / 2
                let column = ((px - x - odd) / across).rounded()
                let cx = x + column * across + odd, cy = y + Float(row) * down
                let edge = 0.8660254 * radius - Comb.reach(px - cx, py - cy)
                if edge > best.edge { best = (row, Int32(column), cx, cy, edge) }
            }
            best.edge = max(0, best.edge)
            return best
        }
    }
}

// MARK: - Nebula: deep space inside the glass

final class NebulaForm: DictationForm {
    /// The clouds, two depths sliding at their own speeds: the far one always there, the near one lit by the voice.
    private var clouds: CALayer!
    private var window: CALayer!
    private var far: SlidingSky!
    private var near: SlidingSky!
    private var dust: SlidingSky!
    /// Stars the voice lights: always, a bit loud, loud.
    private var tiers: [CALayer] = []
    private var stars: [CALayer] = []
    /// Two shooting stars, so one can still burn out while the next comes.
    private var meteors: [CALayer] = []
    private var nextMeteor = 0
    /// Done: the star the clouds fall in on, and its light on the keys.
    private var core: CALayer!
    private var pool: CALayer!
    private var corePool: CALayer!

    override func build() {
        // Blue and violet, pink only where the clouds are brightest (much of it, and in light much paler, it was candy).
        let blue = Tone.rgb(dark ? 0x2F62FF : 0x2446C8), violet = Tone.rgb(dark ? 0x8A35FF : 0x5320C4)
        let pink = Tone.rgb(dark ? 0xF5329B : 0xA82486)
        let warm = Tone.rgb(dark ? 0xFFD9F0 : 0xFFF2FA), cool = Tone.rgb(dark ? 0xC9ECFF : 0xEAF6FF)
        // On light glass the sky itself is coloured, all of it: the stars are white there too, and need it behind them.
        let fog = fog()
        // How much light, and which colour, `x` across the sky: shared, so the glow on the keys matches the clouds.
        func hue(_ n: Float) -> SIMD3<Float> {
            n < 0.5 ? blue + (violet - blue) * Paint.ramp(0.3, 0.5, n) : violet + (pink - violet) * Paint.ramp(0.56, 0.8, n)
        }
        // As wide as the glass where that's wider: the same cloud twice in one bar showed.
        let cells = Int32((7 * max(460, pill.width) / 460).rounded()), cellsAcross = Float(cells), wide = 460 * CGFloat(cells) / 7
        let tile = CGSize(width: wide, height: pill.height)
        pool = spill(17) { share in (Tone(hue: hue(0.34 + 0.24 * share), hot: violet), 0.42) }
        corePool = sprite(in: root, Paint.glow(160, Tone(hue: violet, hot: warm), core: 0.3, strength: 0.7, skirt: 0.5, scale: 1),
                          size: CGSize(width: 260, height: 120), centre: CGPoint(x: pill.midX, y: pill.maxY - 4))
        corePool.opacity = 0
        addGlass()
        let sky = insideGlass(keep: 0.3)
        clouds = layer(in: sky)
        clouds.frame = pill
        // Seen through a window that's full across the glass and melts away past it; gathered, it closes in with them.
        window = CALayer()
        TrailArt.quiet(window)
        window.bounds = CGRect(x: 0, y: 0, width: pill.width * 2, height: pill.height)
        window.position = CGPoint(x: pill.width / 2, y: pill.height / 2)
        window.contents = Paint.picture(CGSize(width: 256, height: 2)) { x, _ in
            let out = abs(x - 128) / 128
            return Light(repeating: Paint.ramp(1, 0.32, out) * Paint.ramp(1, 0.32, out))
        }
        clouds.mask = window
        far = SlidingSky(Paint.picture(tile) { [dark] x, y in
            let u = x / Float(wide) * cellsAcross, v = y / 40
            let wx = fog(u, v, period: cells, octaves: 3, salt: 1) - 0.5, wy = fog(u, v + 9, period: cells, octaves: 3, salt: 2) - 0.5
            let n = fog(u + wx * 1.3, v + wy * 1.5, period: cells, octaves: 5)
            // Lanes of dark dust through it.
            let lane = pow(1 - abs(2 * fog(u + wy * 1.2, v * 1.3 + wx, period: cells, octaves: 4, salt: 3) - 1), 6)
            let cloud = Paint.ramp(0.36, 0.72, n) * (1 - 0.8 * lane)
            let own = hue(fog(u, v * 0.4, period: cells, octaves: 2, salt: 4))
            if dark { return Tone(hue: own, hot: cool)(0.13 + 1.15 * cloud) }
            // Its depth is in how deep the colour is there, not in how much of the white shows through: that was candy.
            let deep = own * (0.42 + 0.7 * cloud)
            return Tone(hue: deep, hot: deep)(2.2)
        }, tile: tile, over: pill.width)
        near = SlidingSky(Paint.picture(tile) { [dark] x, y in
            let u = x / Float(wide) * cellsAcross, v = y / 34
            let wx = fog(u, v, period: cells, octaves: 3, salt: 11) - 0.5, wy = fog(u, v + 9, period: cells, octaves: 3, salt: 12) - 0.5
            let n = fog(u + wx * 1.7, v + wy * 1.9, period: cells, octaves: 5, salt: 13)
            let thread = pow(1 - abs(2 * fog(u * 1 + wy, v + wx * 1.4, period: cells, octaves: 4, salt: 14) - 1), 9)
            // Grain in the bright parts: lit evenly they were solid shapes.
            let knot = Paint.ramp(0.46, 0.86, n) * (0.2 + 1.15 * Paint.ramp(0.25, 0.75, fog(u * 5 + wx * 3, v * 4 + wy * 3, period: cells * 5, octaves: 3, salt: 16)))
            let own = hue(0.2 + fog(u, v * 0.5, period: cells, octaves: 2, salt: 15) * 0.8)
            return Tone(hue: own, hot: dark ? warm : own + (warm - own) * 0.5)((1.45 * knot / (1 + 0.25 * knot) + 0.5 * thread * knot))
        }, tile: tile, over: pill.width)
        for sheet in [far!, near!] {
            sheet.layer.position = CGPoint(x: pill.width / 2, y: pill.height / 2)
            clouds.addSublayer(sheet.layer)
        }
        near.layer.opacity = 0.2

        // Far stars: specks too small to twinkle, drifting with the far clouds.
        let hot = UIColor.white
        let field = CGSize(width: 230, height: pill.height)
        dust = SlidingSky(picture(field, scale: scale) { context in
            for _ in 0..<34 {
                let r = between(0.3, 0.75)
                context.setFillColor(hot.withAlphaComponent(between(0.35, 0.95)).cgColor)
                context.fillEllipse(in: CGRect(x: between(2, field.width - 4), y: between(2, field.height - 4), width: r * 2, height: r * 2))
            }
        }, tile: field, over: pill.width)
        dust.layer.position = CGPoint(x: pill.midX, y: pill.midY)
        sky.addSublayer(dust.layer)

        let tones = (dark ? [0x9FB8FF, 0xE0A8FF, 0xFFB0DC] : [0xDCE6FF, 0xF1E2FF, 0xFFE4F3]).map { Tone($0, hot: 0xFFFFFF) }
        let looks = tones.map { Paint.glow(26, $0, core: 0.075, strength: 3.4, skirt: 0.34, scale: scale) }
        let open = betweenButtons(margin: 8)
        let fields = sides(from: open.start, to: open.end, gap: 10, dy: 4)
        stars = []
        tiers = [13, 11, 10].map { count in
            let tier = layer(in: sky)
            tier.frame = sky.bounds
            tier.opacity = 0
            for (field, number) in spread(count, over: fields) {
                for index in 0..<number {
                    // Mostly small ones, a few big: a sky of equal stars looks printed.
                    let side = 9 + 15 * pow(between(0, 1), 3)
                    let star = sprite(in: tier, looks[index % looks.count], size: CGSize(width: side, height: side),
                                      centre: CGPoint(x: between(field.minX, field.maxX), y: between(field.minY, field.maxY)))
                    star.opacity = 0.9
                    stars.append(star)
                    let duration = seconds(0.9 ... 2.6)
                    let twinkle = CAAnimationGroup()
                    twinkle.animations = [DictationArt.keyframes("transform.scale", [0.7, 1.1, 0.7], duration: duration),
                                          DictationArt.keyframes("opacity", [0.25, 1, 0.25], duration: duration)]
                    twinkle.duration = duration
                    loop(star, twinkle, key: "twinkle", offset: seconds(0 ... duration))
                }
            }
            return tier
        }

        let streak = Tone(dark ? 0xB48CFF : 0xE6DAFF, hot: 0xFFFFFF)
        let long: CGFloat = 120, tall: CGFloat = 16
        let tail = Paint.picture(CGSize(width: long, height: tall), scale: 2) { x, y in
            let tip: Float = 110, off = y - Float(tall) / 2, t = min(1, x / tip), past = max(0, x - tip)
            let thin = 0.35 + 0.75 * t, fade = exp(-past * past / 5) * Paint.ramp(0, 0.12, t)
            return streak((3 * pow(t, 2.4) * exp(-off * off / (thin * thin)) + 0.55 * pow(t, 2.6) * exp(-abs(off) / 1.9)
                * Paint.ramp(8, 4, abs(off))) * fade)
        }
        meteors = (0..<2).map { _ in
            let meteor = layer(in: sky)
            meteor.contents = tail
            meteor.anchorPoint = CGPoint(x: 110 / long, y: 0.5)   // its tip leads
            meteor.bounds = CGRect(x: 0, y: 0, width: long, height: tall)
            meteor.opacity = 0
            return meteor
        }
        core = sprite(in: sky, Paint.glow(160, Tone(hue: violet + (pink - violet) * 0.35, hot: warm), core: 0.05, strength: 2.4, skirt: 1.15),
                      size: CGSize(width: pill.height * 3.2, height: pill.height * 3.2), centre: CGPoint(x: pill.midX, y: pill.midY))
        core.opacity = 0
    }

    /// A shooting star down across the glass, clear of the buttons (and of the bar's middle, if it draws one).
    private func shoot(duration: CFTimeInterval) {
        let open = betweenButtons(margin: 16), half = (open.start + open.end) / 2
        let leftEnd = middleZone.map { $0.lowerBound - 12 } ?? open.end, right = middleZone.map { $0.upperBound + 24 } ?? half
        let onLeft = Bool.random(using: &random)
        let travel = min(between(130, 190), max(60, (onLeft ? leftEnd : open.end) - (onLeft ? open.start : right)))
        let start = onLeft ? between(open.start, max(open.start, min(half, leftEnd - travel))) : between(right, max(right, open.end - travel))
        let from = CGPoint(x: start, y: pill.minY + between(5, 10))
        let to = CGPoint(x: start + travel, y: pill.maxY - between(6, 12))
        let meteor = meteors[nextMeteor % meteors.count]
        nextMeteor += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        meteor.position = from
        meteor.setAffineTransform(CGAffineTransform(rotationAngle: atan2(to.y - from.y, to.x - from.x)))
        CATransaction.commit()
        let run = CAAnimationGroup()
        run.animations = [DictationArt.basic("position", from: from, to: to, duration: duration),
                          DictationArt.keyframes("opacity", [0, 1, 1, 0], times: [0, 0.14, 0.55, 1], duration: duration)]
        run.duration = duration
        once(meteor, run, key: "shoot")
    }

    override func begin() {
        loop(far.layer, far.slide(26, per: 460), key: "slide")
        loop(near.layer, near.slide(13, per: 460), key: "slide")
        loop(dust.layer, dust.slide(24), key: "slide")
    }

    override func show(level: Double, beat: Bool) {
        follow(tiers[0], "opacity", Float(0.6 + 0.4 * level), duration: ease)
        follow(tiers[1], "opacity", Float(clamp((level - 0.1) / 0.22)), duration: ease)
        follow(tiers[2], "opacity", Float(clamp((level - 0.32) / 0.25)), duration: ease)
        follow(near.layer, "opacity", Float(0.2 + 0.8 * level), duration: ease)
        follow(pool, "opacity", Float(0.3 + 0.7 * level), duration: ease)
        guard beat else { return }
        shoot(duration: 0.55)
        surge(near.layer, "opacity", by: 0.5)
    }

    /// Beta 22: done gathers the nebula: its clouds sweep in toward the middle, and it holds there until the text comes.
    /// Beta 41: the stars fall in with them and a star lights where they meet, breathing while the text is written.
    override func showWriting() {
        // A shooting star still on its way from the last loud syllable would read as more talking.
        for meteor in meteors { meteor.removeAnimation(forKey: "shoot") }
        for tier in tiers { follow(tier, "opacity", Float(1), duration: 0.12) }
        follow(near.layer, "opacity", Float(1), duration: 0.3)   // (0.1 s: it runs three times as fast from here)
        follow(dust.layer, "opacity", Float(0.35), duration: 0.15)
        follow(clouds, "transform.scale.x", 0.62, duration: 0.18)
        follow(window, "transform.scale.x", 0.36, duration: 0.18)
        follow(core, "opacity", Float(1), duration: 0.14)
        follow(pool, "opacity", Float(0.1), duration: 0.2)
        follow(corePool, "opacity", Float(0.9), duration: 0.14)
        for star in stars {
            let shift = CGVector(dx: (pill.midX - star.position.x) * between(0.45, 0.72), dy: (pill.midY - star.position.y) * 0.25)
            if reduceMotion {
                star.position = CGPoint(x: star.position.x + shift.dx, y: star.position.y + shift.dy)
                continue
            }
            // On top of its twinkle, and kept.
            let gather = DictationArt.basic("position", from: CGPoint.zero, to: CGPoint(x: shift.dx, y: shift.dy), duration: seconds(0.14 ... 0.3),
                                            timing: .easeOut)
            gather.isAdditive = true
            gather.fillMode = .forwards
            gather.isRemovedOnCompletion = false
            once(star, gather, key: "gather")
        }
        loop(core, DictationArt.basic("transform.scale", from: 0.92, to: 1.14, duration: 0.55, timing: .easeInEaseOut, autoreverses: true),
             key: "breathe")
        // The sheets, not `clouds`: what a layer does itself runs at its speed too, and the gathering would be over in a third.
        setSpeed(far.layer, 3)
        setSpeed(near.layer, 3)
    }

    /// The star flares, round, and the clouds spring back out past it (run out along the glass it was a lens flare).
    override func landed() {
        once(core, DictationArt.keyframes("transform.scale", [1, 1.7, 0.5], times: [0, 0.3, 1], duration: 0.42), key: "breathe")
        follow(clouds, "transform.scale.x", 1, duration: 0.4)
        follow(window, "transform.scale.x", 0.8, duration: 0.4)
        surge(corePool, "transform.scale", by: 0.5, duration: 0.42)
    }
}

// MARK: - Beam: a soft light shining down over the keys

final class BeamForm: DictationForm {
    private var beam: CALayer!
    /// The rays in it: two drawings swinging against each other, so where they meet the light shimmers.
    private var rays: [CALayer] = []
    /// Where it shines from: a hot line on the bar's bottom edge, thinning away both ways.
    private var source: CALayer!
    private var motes: CALayer!

    override func build() {
        let mint = dark ? Tone(0x3FE694, hot: 0xEFFFF6) : Tone(0x14C274, hot: 0x00B060)
        let mote = dark ? mint : Tone(0x0FA860, hot: 0x0B8A4E)   // (white motes with a green edge were rings on light keys)
        let strong: Float = dark ? 1 : 0.8
        addGlass()
        let top = pill.maxY - 1
        let length = max(40, min(150, stage.keys.maxY - top - 6))
        let size = CGSize(width: pill.width, height: length)
        beam = layer(in: root)
        beam.anchorPoint = CGPoint(x: 0.5, y: 0)
        beam.bounds = CGRect(origin: .zero, size: size)
        beam.position = CGPoint(x: pill.midX, y: top)
        beam.opacity = 0
        let middle = Float(size.width) / 2, long = Float(length), wide = Float(size.width)
        /// The light's shape: where across it a place is (0 the middle, about 1 its soft side), and how strong it is there.
        func shape(_ x: Float, _ y: Float) -> (side: Float, light: Float) {
            let t = y / long, side = (x - middle) / (wide * (0.15 + 0.2 * t))
            return (side, exp(-1.5 * side * side) * exp(-2.1 * t) * (1 - t) * (1 - t * 0.4) * Paint.ramp(wide / 2, wide * 0.4, abs(x - middle)))
        }
        sprite(in: beam, Paint.picture(size) { x, y in mint(0.75 * shape(x, y).light * strong) }, size: size,
               centre: CGPoint(x: size.width / 2, y: length / 2))
        rays = (0..<2).map { index in
            let fog = fog(), fine: Float = index == 0 ? 5.3 : 8.1
            let made = layer(in: beam)
            made.anchorPoint = CGPoint(x: 0.5, y: 0)
            made.bounds = CGRect(origin: .zero, size: size)
            made.position = CGPoint(x: size.width / 2, y: 0)
            made.contents = Paint.picture(size) { [dark] x, y in
                let (side, light) = shape(x, y)
                // Rays spread from the source: the same number all the way down one. Slowly uneven along it, as in haze.
                let n = fog(side * fine + 40, 0.5, period: 256, octaves: 3)
                let haze = 0.65 + 0.7 * fog(side * 2 + 20, y / 46, period: 256, octaves: 2, salt: 6)
                let ray = Paint.ramp(0.4, 0.82, n)
                return mint((dark ? 2.3 : 1.5) * ray * light * haze * strong)
            }
            made.opacity = 0.8
            return made
        }
        // The source: brightest in the middle, no ends to it.
        let line = CGSize(width: pill.width * 0.66, height: 44), half = Float(line.width) / 2
        source = sprite(in: root, Paint.picture(line, scale: 2) { x, y in
            let off = abs(y - 22), across = abs(x - half) / half
            let along = pow(max(0, 1 - across * across), 3)
            return mint((3 * along * exp(-off * off / 0.9) + 0.8 * along * exp(-off / 2.2) + 0.42 * along * along * exp(-off / 7))
                * Paint.ramp(22, 12, off))
        }, size: line, centre: CGPoint(x: pill.midX, y: pill.maxY - 0.5))
        source.opacity = 0
        motes = layer(in: root)
        motes.frame = root.bounds
        let lit = CGRect(x: pill.midX - pill.width * 0.26, y: top + 8, width: pill.width * 0.52, height: length * 0.62)
        drift(count: 18, in: lit, tone: mote, travel: CGVector(dx: 5, dy: 16), seconds: 4 ... 7, size: 5 ... 9, into: motes)
        // A few close to the eye, big and out of focus.
        drift(count: 5, in: lit, tone: mote, travel: CGVector(dx: 14, dy: 26), seconds: 5 ... 8, size: 16 ... 24, peak: 0.3, into: motes,
              soft: true)
    }

    override func begin() {
        // It switches on, reaching down.
        once(beam, DictationArt.basic("transform.scale.y", from: 0.15, to: 1, duration: 0.5, timing: .easeOut), key: "arrive")
        for (index, sheet) in rays.enumerated() {
            let way: Double = index == 0 ? 1 : -1
            loop(sheet, DictationArt.basic("transform.scale.x", from: 1 - 0.1 * way, to: 1 + 0.1 * way, duration: 3.1 + 1.3 * Double(index),
                                           timing: .easeInEaseOut, autoreverses: true), key: "swing")
            loop(sheet, DictationArt.basic("opacity", from: 0.95, to: 0.4, duration: 1.3 + 0.8 * Double(index), timing: .easeInEaseOut,
                                           autoreverses: true), key: "shimmer")
        }
    }

    override func show(level: Double, beat: Bool) {
        follow(beam, "transform.scale.x", 0.62 + 0.68 * level, duration: ease)
        follow(beam, "opacity", Float(0.4 + 0.6 * level), duration: ease)
        follow(source, "opacity", Float(0.55 + 0.45 * level), duration: ease)
        follow(source, "transform.scale.x", 0.7 + 0.45 * level, duration: ease)
        guard beat else { return }
        surge(beam, "opacity", by: 0.4)
        surge(source, "opacity", by: 0.5)
    }

    /// Beta 22: done pulls the light back up into the bar, fast (the voice only widens it): what was said goes up to
    /// the text. Beta 41: the dust goes up with it, and it draws together under the source, which breathes until the
    /// text comes (run out into a long bright line it was a lens flare).
    override func showWriting() {
        // Done while it is still reaching down: it pulls up from where it has got to, not from its full length.
        if beam.animation(forKey: "arrive") != nil,
           let reached = (beam.presentation()?.value(forKeyPath: "transform.scale.y") as? NSNumber)?.doubleValue {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            beam.setValue(reached, forKeyPath: "transform.scale.y")
            CATransaction.commit()
        }
        beam.removeAnimation(forKey: "arrive")
        follow(beam, "transform.scale.y", 0.3, duration: 0.16)
        follow(beam, "transform.scale.x", 0.5, duration: 0.18)
        follow(source, "opacity", Float(1), duration: 0.12)
        follow(source, "transform.scale.x", 0.55, duration: 0.18)
        follow(motes, "opacity", Float(0), duration: 0.22)
        follow(motes, "transform.translation.y", -Double(beam.bounds.height) * 0.55, duration: 0.24)
        loop(source, DictationArt.basic("opacity", from: 1, to: 0.62, duration: 0.5, timing: .easeInEaseOut, autoreverses: true),
             key: "breathe", delay: 0.2)
    }

    override func landed() {
        source.removeAnimation(forKey: "breathe")
        surge(source, "transform.scale.y", by: 0.9, duration: 0.35)
    }
}

// MARK: - City: blurred lights drifting past in the glass

final class CityForm: DictationForm {
    /// Everything that drifts (the voice speeds it up, like a car picking up speed), and its reflection on the wet road
    /// under the bar.
    private var traffic: CALayer!
    private var road: CALayer!
    private var lane: CALayer!
    /// The big, close lights a loud syllable flashes.
    private var near: [CALayer] = []
    private var lights: [(layer: CALayer, side: CGFloat, seconds: Double, reflection: CALayer?)] = []
    /// Done: the lights drawn out into long trails, as in a photo with the shutter left open.
    private var trails: CALayer!
    private var streaks: [CALayer] = []

    override func build() {
        // Its own magenta (Void and Nebula are violet, Shield cyan), with some violet. No white: on the dark glass
        // white lights looked like more grey buttons.
        let tones = dark ? [Tone(0xE03CFF, hot: 0xF08CFF), Tone(0xFF2E93, hot: 0xFF82BC), Tone(0x6B3DFF, hot: 0x9C80FF)]
                         : [Tone(0xD028F5, hot: 0xC400F0), Tone(0xFF2B8A, hot: 0xFF0A76), Tone(0x6A40FF, hot: 0x5626FF)]
        let strong: Float = dark ? 1 : 0.75
        road = layer(in: root)
        road.frame = CGRect(x: pill.minX, y: pill.minY, width: pill.width, height: pill.height + 80)
        road.opacity = 0.5
        // Fading out at both ends: past the glass's round corners the reflections hung in the air.
        let ends = CALayer(), across = Float(pill.width)
        TrailArt.quiet(ends)
        ends.frame = road.bounds
        ends.contents = Paint.picture(CGSize(width: pill.width, height: 1)) { x, _ in Light(repeating: Paint.ramp(4, 34, min(x, across - x))) }
        road.mask = ends
        addGlass()
        // Dimmer under the buttons at both ends: lights passing under them tinted them.
        lane = insideGlass(keep: 0.25)
        lane.opacity = 0.75
        traffic = layer(in: lane)
        traffic.frame = pill
        let width = pill.width, height = pill.height
        // Three depths: far lights are sharp points, small and slow; the middle ones round, out of focus; near ones big,
        // melted into the dark, and quick.
        let points = tones.map { Paint.glow(24, $0, core: 0.13, strength: 2.4 * strong, skirt: 0.45) }
        let discs = tones.map { bokeh($0, soft: 0.42, strength: 1.2 * strong) }
        let blurs = tones.map { bokeh($0, soft: 0.7, strength: 1.15 * strong) }
        let smears = tones.map(reflection)
        let depths: [(count: Int, looks: [CGImage?], size: ClosedRange<CGFloat>, rows: ClosedRange<CGFloat>, alpha: ClosedRange<CGFloat>,
                      seconds: ClosedRange<Double>)] = [
            (15, points, 9 ... 15, 0.24 ... 0.66, 0.6 ... 1, 6 ... 8),
            (8, discs, 15 ... 24, 0.26 ... 0.74, 0.55 ... 0.95, 3.4 ... 4.4),
            (5, blurs, 62 ... 84, 0.2 ... 0.8, 0.4 ... 0.62, 1.9 ... 2.6)]
        lights = []
        near = []
        for (depth, row) in depths.enumerated() {
            for index in 0..<row.count {
                let side = between(row.size.lowerBound, row.size.upperBound), hue = (index + depth) % tones.count
                let at = CGPoint(x: between(0, width), y: height * between(row.rows.lowerBound, row.rows.upperBound))
                let made = sprite(in: traffic, row.looks[hue], size: CGSize(width: side, height: side), centre: at)
                made.opacity = Float(between(row.alpha.lowerBound, row.alpha.upperBound))
                var mirrored: CALayer?
                if depth > 0 || index % 3 == 0 {
                    let smear = layer(in: road)
                    smear.contents = smears[hue]
                    smear.anchorPoint = CGPoint(x: 0.5, y: 0)
                    smear.bounds = CGRect(x: 0, y: 0, width: side * [1.1, 1.3, 0.75][depth], height: [46, 58, 74][depth])
                    smear.position = CGPoint(x: at.x, y: height + 1)
                    smear.opacity = made.opacity * [0.6, 0.85, 0.7][depth]
                    mirrored = smear
                }
                lights.append((made, side, seconds(row.seconds), mirrored))
                if depth == 2 { near.append(made) }
            }
        }
        // The city's own glow, low in the glass behind them all.
        let haze = Tone(hue: tones[0].hue + (tones[2].hue - tones[0].hue) * 0.4, hot: tones[0].hot), high = Float(height)
        let sky = layer(in: lane)
        sky.frame = pill
        sky.contents = Paint.picture(CGSize(width: 64, height: height)) { _, y in haze(0.26 * strong * exp(-(high - y) / 9)) }
        lane.insertSublayer(sky, at: 0)
        trails = layer(in: lane)
        trails.frame = pill
        trails.opacity = 0
        let drawn = tones.map(trail)
        streaks = (0..<15).map { index in
            let share = CGFloat(index) / 14
            let made = sprite(in: trails, drawn[index % drawn.count], size: CGSize(width: between(150, 280), height: between(9, 16)),
                              centre: CGPoint(x: between(0, width), y: height * (0.14 + 0.72 * share)))
            made.opacity = Float(between(0.55, 1))
            return made
        }
    }

    /// A light out of focus: an even disc (a bright rim made them read as soap bubbles) whose edge melts, with a little of
    /// its light round it. `soft`: how far in from its edge the melting starts.
    private func bokeh(_ tone: Tone, soft: Float, strength: Float) -> CGImage? {
        Paint.picture(CGSize(width: 56, height: 56), scale: 2) { x, y in
            let r = hypot(x - 28, y - 28) / 28
            guard r < 1 else { return .zero }
            let disc = Paint.ramp(0.74, 0.74 * (1 - soft), r)
            return tone(strength * disc + 0.2 * exp(-3.2 * r) * (1 - r) + 0.12 * Paint.ramp(1, 0.5, r))
        }
    }

    /// A light on the wet road: drawn out toward the viewer, broken up by the ripples.
    private func reflection(_ tone: Tone) -> CGImage? {
        let fog = fog(), strong: Float = dark ? 0.85 : 0.5
        return Paint.picture(CGSize(width: 40, height: 72)) { x, y in
            let t = y / 72, sway = (fog(3.5, y / 7, period: 64, octaves: 2) - 0.5) * 7
            let off = (x - 20 + sway * t * 2) / (7 + 4 * t)
            let ripple = 0.35 + 1.1 * Paint.ramp(0.35, 0.68, fog(x / 26 + 4, y / 4.6, period: 64, octaves: 2, salt: 3))
            return tone(strong * exp(-off * off) * exp(-2.6 * t) * (1 - t) * ripple * Paint.ramp(20, 14, abs(x - 20)) * Paint.ramp(-1, 6, y))
        }
    }

    /// A light trail: a thread of light, thinning away at both ends, its glow round it.
    private func trail(_ tone: Tone) -> CGImage? {
        Paint.picture(CGSize(width: 200, height: 14), scale: 2) { [dark] x, y in
            let t = x / 200, off = abs(y - 7)
            let along = Paint.ramp(0, 0.18, t) * pow(1 - t, 1.3) * 1.5
            return tone(along * (1.9 * exp(-off * off / 0.8) + (dark ? 0.6 : 0.4) * exp(-off / 1.6)) * Paint.ramp(7, 4, off))
        }
    }

    override func begin() {
        let width = traffic.bounds.width
        for light in lights {
            let offset = seconds(0 ... light.seconds)
            for part in [light.layer, light.reflection].compactMap({ $0 }) {
                loop(part, DictationArt.basic("position.x", from: width + light.side, to: -light.side, duration: light.seconds),
                     key: "drift", offset: offset)
            }
        }
    }

    override func show(level: Double, beat: Bool) {
        let speed = Float(0.55 + 1.2 * level)
        if abs(traffic.speed - speed) > 0.08 { pace(speed) }
        follow(lane, "opacity", Float(0.7 + 0.3 * level), duration: ease)
        follow(road, "opacity", Float(0.3 + 0.7 * level), duration: ease * Double(road.speed))   // in the road's own time
        guard beat else { return }
        surge(road, "opacity", by: 0.4)
        for light in near {
            surge(light, "opacity", by: 0.35)
            once(light, DictationArt.keyframes("transform.scale", [1, 1.15, 1], times: [0, 0.3, 1], duration: 0.4),
                 key: "pop")
        }
    }

    /// The lights and their reflections, in step.
    private func pace(_ speed: Float) {
        setSpeed(traffic, speed)
        setSpeed(road, speed)
    }

    /// Beta 22: done stretches the lights into streaks as the traffic speeds away, a long exposure (the voice only speeds
    /// it a little), until the text comes. Beta 41: real light trails, threads the length of half the bar.
    override func showWriting() {
        for light in near { light.removeAnimation(forKey: "pop") }   // a last syllable's pop would hold the streak back
        for light in lights {
            follow(light.layer, "transform.scale.x", 6.0, duration: 0.15)
            follow(light.layer, "opacity", light.layer.opacity * 0.28, duration: 0.15)
            if let mirrored = light.reflection { follow(mirrored, "transform.scale.x", 3.0, duration: 0.15) }
        }
        follow(lane, "opacity", Float(1), duration: 0.1)
        follow(road, "opacity", Float(0.9), duration: 0.12 * 3.2)
        follow(trails, "opacity", Float(1), duration: 0.1)
        pace(3.2)
        let width = trails.bounds.width
        for streak in streaks {
            let long = streak.bounds.width, duration = seconds(0.45 ... 0.95)
            loop(streak, DictationArt.basic("position.x", from: width + long / 2, to: -long / 2, duration: duration), key: "pass",
                 offset: seconds(0 ... duration))
        }
    }

    override func landed() {
        for light in near { surge(light, "opacity", by: 0.45, duration: 0.35) }
        surge(road, "opacity", by: 0.4, duration: 0.35)
    }
}

// MARK: - Vortex: a whirlpool under the bar

final class VortexForm: DictationForm {
    /// Everything that turns: the whirlpool and the specks it pulls in (the voice speeds it up).
    private var spin: CALayer!
    /// The whirlpool, squashed to be seen from the side: a wide slow disc and a small quick one, as water turns faster
    /// nearer the hole.
    private var disc: CALayer!
    private var wide: CALayer!
    private var inner: CALayer!
    private var specks: [CALayer] = []
    private var paths: [CGPath] = []
    private var swell: CALayer!
    private var sink: CALayer!
    private var pool: CALayer!
    private static let squash: CGFloat = 0.27

    override func build() {
        let ice = dark ? Tone(0x4FB4FF, hot: 0xF2FBFF) : Tone(0x1C8CFF, hot: 0x0F6BE6)
        let deep = dark ? Tone(0x2468F0, hot: 0xBFE6FF) : Tone(0x2F6BFF, hot: 0x1C55E0)
        addGlass()
        let target = CGPoint(x: pill.midX, y: pill.maxY + 2)
        let side = min(310, pill.width * 0.5)
        // Its light on the glass above and the keys below.
        pool = sprite(in: root, Paint.glow(180, deep, core: 0.4, strength: 0.5, skirt: 0.35, scale: 1),
                      size: CGSize(width: side * 1.5, height: side * 0.62), centre: target)
        pool.opacity = 0.4
        spin = layer(in: root)
        spin.frame = root.bounds
        disc = layer(in: spin)
        disc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        disc.position = target
        disc.transform = CATransform3DMakeScale(1, Self.squash, 1)
        let middle = CGPoint(x: side / 2, y: side / 2)
        wide = sprite(in: disc, water(side, arms: 2, turns: 0.42, tone: deep, strength: dark ? 1.5 : 1.1), size: CGSize(width: side, height: side),
                      centre: middle)
        let small = side * 0.6
        inner = sprite(in: disc, water(small, arms: 3, turns: 0.36, tone: ice, strength: dark ? 2.4 : 1.7), size: CGSize(width: small, height: small),
                       centre: middle)
        // Specks off the keys, swirling in (plain round ones: with tails they could read as something swimming).
        let keys = stage.keys
        let dot = Paint.glow(20, dark ? ice : Tone(0x1477F0, hot: 0x0F62D0), core: 0.16, strength: 2.8, skirt: 0.35, scale: 3)
        specks = []
        paths = []
        for _ in 0..<26 {
            let start = CGPoint(x: between(keys.minX + 14, keys.maxX - 14),
                                y: between(keys.minY + keys.height * 0.14, keys.minY + keys.height * 0.72))
            let side = 7 + 8 * pow(between(0, 1), 2)
            let made = sprite(in: spin, dot, size: CGSize(width: side, height: side), centre: start)
            made.opacity = 0
            specks.append(made)
            paths.append(swirl(from: start, to: target, rim: disc.bounds.width * 0.42))
        }
        swell = layer(in: root)
        swell.bounds = CGRect(x: 0, y: 0, width: 110, height: 44)
        swell.position = target
        sink = sprite(in: swell, Paint.glow(110, ice, core: 0.12, strength: dark ? 1.9 : 1.2, skirt: 0.6), size: swell.bounds.size,
                      centre: CGPoint(x: 55, y: 22))
        sink.opacity = 0
    }

    /// Turning water from above: arms winding in, torn into threads that wind with them, brighter toward the middle.
    private func water(_ side: CGFloat, arms: Float, turns: Float, tone: Tone, strength: Float) -> CGImage? {
        let fog = fog(), middle = Float(side) / 2
        return Paint.picture(CGSize(width: side, height: side), scale: 1.5) { x, y in
            let dx = x - middle, dy = y - middle, r = hypot(dx, dy) / middle
            guard r < 1, r > 0.01 else { return .zero }
            // Along an arm this stays the same: the arm trails behind the turning as it goes out.
            let along = atan2(dy, dx) / (2 * .pi) + 1 - turns * log(r)
            let arm = 0.5 + 0.5 * cos(2 * .pi * arms * along)
            let threads = fog(along * 12, log(r) * 2.2 + 30, period: 12, octaves: 4)
            let torn = Paint.ramp(0.34, 0.72, threads)
            let fall = exp(-2.3 * r) * (1 - r) * Paint.ramp(0, 0.12, r)
            return tone(strength * (0.16 + 0.95 * arm * arm) * (0.2 + 1.25 * torn) * fall)
        }
    }

    /// In to the whirlpool's rim the way it turns, then round with it and down the middle. Never up into the bar before
    /// it's on the whirlpool: specks among the bar's words once read as full stops.
    private func swirl(from start: CGPoint, to end: CGPoint, rim: CGFloat) -> CGPath {
        let dx = start.x - end.x, dy = max(4, start.y - end.y)
        let far = hypot(dx, dy), begins = atan2(dy, dx)   // 0...π: below the whirlpool
        let path = CGMutablePath()
        path.move(to: start)
        let steps = 34, inward = min(rim, far * 0.8)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            // The first half brings it to the rim, turning no further than the whirlpool's side; the second round and in.
            let near = min(1, t / 0.5), round = max(0, (t - 0.5) / 0.5)
            let reach = t < 0.5 ? far + (inward - far) * near : inward * (1 - round * 0.94)
            let angle = begins * (1 - 0.72 * near) - round * round * 2.6 * .pi - round * 0.9
            let flat = 1 + (Self.squash - 1) * near * near
            path.addLine(to: CGPoint(x: end.x + cos(angle) * reach, y: end.y + sin(angle) * reach * flat))
        }
        return path
    }

    override func begin() {
        loop(wide, DictationArt.basic("transform.rotation.z", from: 0, to: -2 * Double.pi, duration: 4.6), key: "turn")
        loop(inner, DictationArt.basic("transform.rotation.z", from: 0, to: -2 * Double.pi, duration: 1.9), key: "turn")
        for (index, speck) in specks.enumerated() where index < paths.count {
            let duration = seconds(2.2 ... 3.4)
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = paths[index]
            move.calculationMode = .cubicPaced
            move.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.85, 0.6)
            move.duration = duration
            let pull = CAAnimationGroup()
            pull.animations = [move, DictationArt.keyframes("opacity", [0, 0.8, 1, 0], times: [0, 0.18, 0.88, 1], duration: duration),
                               DictationArt.keyframes("transform.scale", [1.1, 1, 0.45], times: [0, 0.5, 1], duration: duration)]
            pull.duration = duration
            loop(speck, pull, key: "pull", offset: seconds(0 ... duration))
        }
    }

    override func show(level: Double, beat: Bool) {
        follow(sink, "opacity", Float(0.5 + 0.5 * level), duration: ease)
        follow(pool, "opacity", Float(0.3 + 0.7 * level), duration: ease)
        let speed = Float(0.5 + 1.4 * level)
        if abs(spin.speed - speed) > 0.08 { setSpeed(spin, speed) }
        let own = ease * Double(spin.speed)   // the disc is inside `spin`, in its time
        follow(disc, "opacity", Float(0.65 + 0.35 * level), duration: own)
        follow(disc, "transform.scale.x", 0.86 + 0.24 * level, duration: own)
        follow(disc, "transform.scale.y", Double(Self.squash) * (0.86 + 0.24 * level), duration: own)
        guard beat else { return }
        surge(sink, "opacity", by: 0.6)
        once(swell, DictationArt.keyframes("transform.scale", [1, 1.5, 1], times: [0, 0.3, 1], duration: 0.4), key: "surge")
    }

    /// Beta 22: done snaps the whirlpool shut (the voice only swells it and spins it faster): it closes on what it pulled in, its
    /// core lit, still turning, until the text comes. Beta 41: its arms still show, wound tight round a breathing light.
    override func showWriting() {
        swell.removeAnimation(forKey: "surge")   // a last syllable's swell
        let own = 2.6   // in `spin`'s time, sped up below
        follow(disc, "opacity", Float(1), duration: 0.1 * own)
        follow(disc, "transform.scale.x", 0.56, duration: 0.15 * own)
        follow(disc, "transform.scale.y", Double(Self.squash) * 0.62, duration: 0.15 * own)
        follow(sink, "opacity", Float(1), duration: 0.12)
        follow(pool, "opacity", Float(1), duration: 0.12)
        follow(pool, "transform.scale.x", 0.75, duration: 0.15)
        surge(pool, "opacity", by: 0.6, duration: 0.5)
        loop(swell, DictationArt.keyframes("transform.scale", [1.15, 1.4, 1.15], duration: 0.8), key: "breathe")
        setSpeed(spin, 2.6)
    }

    override func landed() {
        swell.removeAnimation(forKey: "breathe")
        once(swell, DictationArt.keyframes("transform.scale", [1.2, 2, 0.6], times: [0, 0.3, 1], duration: 0.35), key: "surge")
    }
}
