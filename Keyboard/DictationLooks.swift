import SpikeKit
import UIKit

// MARK: - Beta 22: the dictation's looks, round 2 (Aura, Ice, Cyber, Void)

// The first dictation looks (round 2), all on one glass stage:
// - the bar becomes a glass capsule; light lies along its inside bottom (a thin bright line, its glow fading up fast:
//   about 7% of the capsule's height while talking, 13% while the text is written), wraps up round its rounded ends
//   and fades out up the sides; the top keeps a faint glass line;
// - it holds steady while talking, swells a little with the voice and surges on loud syllables;
// - once done is tapped the whole rim lights and the light thickens and tilts from side to side like a liquid;
// - a few specks of dust drift over the keys, which are faded almost away.
// Aura, Ice, Cyber and Void differ in colour and in one small motion of their own (`DictationTheme`); round 3's looks
// each have their own design (DictationForms.swift).
//
// Rules every look keeps:
// - Core Animation only: no timers, no display link, no emitters (they drew nothing at random in the iOS 27.3
//   simulator, see SwipeTrailLooks), no shadows or blurs; a fixed handful of layers made when the look is laid out.
// - The voice arrives as a level about 10 times a second (`DictationPulse` eases it and finds the loud beats); the
//   look moves toward each new level over the next 0.12 s, and its loops run on their own in between.
// - A surge or flicker at most once per 0.4 s (`DictationPulse.beatGap`), never a strobe.
// - Reduce Motion: nothing loops, drifts or surges; the capsule shows still.
// - Nothing outside the keyboard (the view clips), no colour wheel (the rainbow is the swipe line's own).

/// Where a look draws, in the typing view's points.
struct DictationStage: Equatable {
    var bounds: CGRect = .zero
    /// The dictation bar (cancel, the level bars, done).
    var bar: CGRect = .zero
    /// Everything under the bar.
    var keys: CGRect = .zero
    /// The bar's margin at each end (wider over split keys).
    var side: CGFloat = KeyboardMetrics.standardSideInset
    /// Across the bar, what it draws in its middle, if anything: round 3's looks keep their bright parts off it. Nil
    /// under a look (no level bars, no spinner there), so the looks fill the glass.
    var middle: ClosedRange<CGFloat>? = nil
    /// The inner edges of the bar's buttons: cancel's right; the ES/EN pill's left, or done's without the pill.
    var buttonsLeft: CGFloat = 0
    var buttonsRight: CGFloat = 0
}

/// What makes one look its own: colours, the dust, and one motion.
struct DictationTheme {
    enum Dust { case fall, rise }
    enum Extra {
        case none
        /// Ice: a glint runs along the capsule's bottom edge.
        case glint
        /// Cyber: two colours meet in the middle and push each other back and forth; loud syllables glitch.
        case glitch
        /// Void: loud syllables make the rim crackle.
        case crackle
    }

    /// The light at the capsule's bottom, and toward the top of its glow.
    var liquid: UIColor
    var liquidTop: UIColor
    /// Cyber: the right half's colour (`liquid` is the left's); nil for one colour.
    var right: UIColor? = nil
    /// The bright line along the bottom and round the ends.
    var core: UIColor
    var dust: UIColor
    var dustMotion: Dust
    var extra: Extra

    static func make(_ look: DictationLook, dark: Bool) -> DictationTheme? {
        let c = DictationArt.colour
        switch look {
        case .plain:
            return nil
        case .charge, .shield, .nebula, .beam, .city, .vortex:
            return nil   // round 3: DictationForms.swift
        case .aura:   // a mint of its own
            return dark ? DictationTheme(liquid: c(0x6FF0A8), liquidTop: c(0x3FD98A), core: c(0xD2FFE6), dust: .white,
                                         dustMotion: .fall, extra: .none)
                        : DictationTheme(liquid: c(0x12B76A), liquidTop: c(0x0A9A57), core: c(0x078A4C), dust: c(0x0A9A57),
                                         dustMotion: .fall, extra: .none)
        case .ice:
            return dark ? DictationTheme(liquid: c(0x5CCBFF), liquidTop: c(0x2F8BFF), core: c(0xE8F8FF), dust: c(0xDDF4FF),
                                         dustMotion: .fall, extra: .glint)
                        : DictationTheme(liquid: c(0x0A84FF), liquidTop: c(0x0060DF), core: c(0x0058CC), dust: c(0x0A84FF),
                                         dustMotion: .fall, extra: .glint)
        case .cyber:
            return dark ? DictationTheme(liquid: c(0x00E5FF), liquidTop: c(0x00B8E6), right: c(0xFF2D55), core: c(0xE9FFFF),
                                         dust: .white, dustMotion: .fall, extra: .glitch)
                        : DictationTheme(liquid: c(0x00A3C4), liquidTop: c(0x0086A8), right: c(0xE0003C), core: c(0x00809A),
                                         dust: c(0x00A3C4), dustMotion: .fall, extra: .glitch)
        case .void:
            return dark ? DictationTheme(liquid: c(0xA673FF), liquidTop: c(0x6B3BFF), core: c(0xF0E6FF), dust: c(0xD6C2FF),
                                         dustMotion: .rise, extra: .crackle)
                        : DictationTheme(liquid: c(0x7B3FF2), liquidTop: c(0x5A22D6), core: c(0x5A22D6), dust: c(0x7B3FF2),
                                         dustMotion: .rise, extra: .crackle)
        }
    }
}

/// One look, drawn in `root` (as big as the typing view, over the keys and under the bar).
final class DictationArt {
    let root = CALayer()
    let theme: DictationTheme
    let dark: Bool
    let scale: CGFloat
    let reduceMotion: Bool
    private(set) var stage = DictationStage()
    private(set) var pulse = DictationPulse()
    /// The phase shown: listening until done is tapped, then writing.
    private(set) var writing = false
    /// The checks' seed; random otherwise.
    static var seedForChecks: UInt64?
    /// The checks' Reduce Motion (the simulator's own otherwise).
    static var reduceMotionForChecks: Bool?
    private var random = SplitMix(seed: DictationArt.seedForChecks ?? UInt64.random(in: .min ... .max))

    /// The capsule.
    private var pill = CGRect.zero
    /// The soft line of light just under it.
    private var bloom: CALayer!
    /// Its light (clipped to it), in containers so each motion has its own: the tilt, the surges.
    private var slosh: CALayer!
    private var surge: CALayer!
    private var band: CALayer!
    /// The lit part of the rim (bright along the bottom) and the rest of it (lit while the text is written).
    private var rim: CALayer!
    private var topRim: CAShapeLayer!
    private var glint: CALayer?
    private var dust: [CALayer] = []
    /// How lit the top of the rim is while talking.
    private let topRimResting: Float = 0.14
    private var arrived = false

    /// Nil for the plain look (nothing drawn).
    init?(look: DictationLook, dark: Bool, scale: CGFloat, reduceMotion: Bool) {
        guard let theme = DictationTheme.make(look, dark: dark) else { return nil }
        self.theme = theme
        self.dark = dark
        self.scale = scale
        self.reduceMotion = reduceMotion
        TrailArt.quiet(root)
    }

    /// Laid out again only when something moved (the phone turned, the Duo opened): the look starts over then.
    func layout(_ stage: DictationStage) {
        guard stage != self.stage, stage.bounds.width > 0, stage.bounds.height > 0 else { return }
        self.stage = stage
        root.frame = stage.bounds
        TrailArt.stillDeep(root)
        arrange()
        if !reduceMotion { started() }
        if writing { showWriting() } else { show(level: reduceMotion ? 0.5 : pulse.smooth, beat: false) }
    }

    /// A new level from the mic (listening only).
    func heard(_ level: Double) {
        guard !writing else { return }
        let beat = pulse.add(level)
        guard stage.bounds.width > 0 else { return }
        show(level: pulse.smooth, beat: beat && !reduceMotion)
    }

    /// Done was tapped: the mic is off and the text is on its way.
    func startWriting() {
        guard !writing else { return }
        writing = true
        guard stage.bounds.width > 0 else { return }
        showWriting()
    }

    /// The text came: a last surge while the typing view fades the look out (the text never waits for it).
    func land(typed: Bool) {
        guard stage.bounds.width > 0, typed, !reduceMotion else { return }
        once(surge, Self.keyframes("transform.scale.y", [1, 1.6, 0.3], times: [0, 0.35, 1], duration: 0.4), key: "land")
        follow(topRim, "opacity", Float(0.9), duration: 0.12)
    }

    /// Every animation gone at once.
    func stop() {
        TrailArt.stillDeep(root)
    }

    // MARK: The capsule

    private func arrange() {
        root.sublayers = nil
        dust = []
        glint = nil
        arrived = false
        let bar = stage.bar
        let inset = max(3, min(stage.side - 4, 12))
        pill = CGRect(x: inset, y: bar.minY + 3, width: stage.bounds.width - 2 * inset, height: max(24, bar.height - 6))
        let path = UIBezierPath(roundedRect: pill, cornerRadius: pill.height / 2).cgPath

        bloom = layer(in: root)
        // Beta 41: it falls softly on the keys (it was a thin even band, and one colour under Cyber's two).
        let hue = Tone.rgb(theme.liquid), other = Tone.rgb(theme.right ?? theme.liquid)
        let glow = Paint.spill(from: pill, width: stage.bounds.width, reach: 11) { share in
            let here = hue + (other - hue) * Paint.ramp(0.43, 0.57, share)
            return (Tone(hue: here, hot: here), dark ? 0.75 : 0.42)
        }
        bloom.contents = glow.picture
        bloom.frame = glow.frame
        bloom.opacity = 0

        // The light, clipped to the capsule. It reaches below the capsule's bottom so a tilt never shows a gap.
        let clip = layer(in: root)
        clip.frame = stage.bounds
        let mask = CAShapeLayer()
        TrailArt.quiet(mask)
        mask.frame = clip.bounds
        mask.path = path
        clip.mask = mask
        let below: CGFloat = 16
        let size = CGSize(width: pill.width * (theme.right == nil ? 1.25 : 1.5), height: pill.height + below)
        let anchor = CGPoint(x: 0.5, y: pill.height / size.height)
        slosh = container(in: clip, size: size, anchor: anchor, at: CGPoint(x: pill.midX, y: pill.maxY))
        let inside = CGPoint(x: size.width / 2, y: pill.height)
        surge = container(in: slosh, size: size, anchor: anchor, at: inside)
        band = container(in: surge, size: size, anchor: anchor, at: inside)
        band.contents = bandPicture(size)
        band.setValue(0.05, forKeyPath: "transform.scale.y")
        switch theme.extra {
        case .glint:
            let made = layer(in: clip)
            made.contents = glowPicture(CGSize(width: 60, height: 16), colour: theme.core, core: dark ? .white : theme.core)
            made.bounds = CGRect(x: 0, y: 0, width: 34, height: 8)
            made.position = CGPoint(x: pill.minX, y: pill.maxY - 2)
            made.opacity = 0
            glint = made
        case .none, .glitch, .crackle:
            break
        }

        rim = layer(in: root)
        rim.frame = pill.insetBy(dx: -2, dy: -2)
        rim.contents = rimPicture(path: path, frame: rim.frame)
        topRim = shape(in: root)
        topRim.frame = stage.bounds
        topRim.path = path
        topRim.lineWidth = 1.2
        topRim.strokeColor = theme.liquid.cgColor
        topRim.opacity = reduceMotion ? topRimResting : 0

        makeDust()
    }

    /// The light inside: brightest at the capsule's bottom (and below it), fading up fast.
    private func bandPicture(_ size: CGSize) -> CGImage? {
        let height = pill.height
        let bottom = pill.height   // the capsule's bottom, from the picture's top
        // Beta 41: a tight bright foot and a long faint skirt, as light falls off (one steep slope ended in a visible edge,
        // most of all tilted, while the text is written).
        func alpha(_ d: CGFloat) -> CGFloat { 0.68 * exp(-d / (0.09 * height)) + 0.27 * exp(-d / (0.3 * height)) }
        func colour(_ d: CGFloat) -> UIColor {
            let edge = 0.04 * height
            if d < edge { return Self.mix(theme.core, theme.liquid, d / edge) }
            return Self.mix(theme.liquid, theme.liquidTop, min(1, (d - edge) / (0.4 * height)))
        }
        let shares: [CGFloat] = [1, 0.85, 0.7, 0.58, 0.48, 0.38, 0.3, 0.24, 0.18, 0.14, 0.1, 0.07, 0.045, 0.025, 0.01, 0]
        var colours: [CGColor] = []
        var locations: [CGFloat] = []
        for share in shares {
            let d = share * height
            colours.append(colour(d).withAlphaComponent(alpha(d) * min(1, (1 - share) * 4)).cgColor)
            locations.append((bottom - d) / size.height)
        }
        colours.append(theme.liquid.withAlphaComponent(0.95).cgColor)
        locations.append(1)
        return picture(size, scale: 1) { context in
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray,
                                            locations: locations) else { return }
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            if let right = theme.right { tintRight(context, right, width: size.width, middle: size.width / 2) }
        }
    }

    /// Cyber: the right half takes the second colour, keeping the light's shape (a soft meeting in the middle).
    private func tintRight(_ context: CGContext, _ right: UIColor, width: CGFloat, middle: CGFloat) {
        context.setBlendMode(.sourceAtop)
        let colours = [right.withAlphaComponent(0).cgColor, right.cgColor] as CFArray
        guard let split = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) else { return }
        context.drawLinearGradient(split, start: CGPoint(x: middle - width * 0.07, y: 0),
                                   end: CGPoint(x: middle + width * 0.07, y: 0), options: [.drawsAfterEndLocation])
        context.setBlendMode(.normal)
    }

    /// The rim: a faint glass line all round, and over it the lit part, brightest along the bottom and round the
    /// lower half of each end, fading out up the sides.
    private func rimPicture(path: CGPath, frame: CGRect) -> CGImage? {
        picture(frame.size, scale: min(scale, 2)) { context in
            context.translateBy(x: -frame.minX, y: -frame.minY)
            context.addPath(path)
            context.setLineWidth(1)
            context.setStrokeColor((dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.12 : 0.08).cgColor)
            context.strokePath()
            context.addPath(path)
            context.setLineWidth(1.6)
            context.replacePathWithStrokedPath()
            context.clip()
            let colours = [theme.liquid.withAlphaComponent(0).cgColor, theme.liquid.withAlphaComponent(0.85).cgColor,
                           theme.core.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours,
                                            locations: [0.3, 0.68, 1]) else { return }
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: pill.minY), end: CGPoint(x: 0, y: pill.maxY), options: [])
            if let right = theme.right { tintRight(context, right, width: pill.width, middle: pill.midX) }
        }
    }

    private func makeDust() {
        let count = theme.dustMotion == .fall ? 9 : 8
        let speck = glowPicture(CGSize(width: 12, height: 12), colour: theme.dust,
                                core: dark ? Self.mix(theme.dust, .white, 0.6) : theme.dust)
        for _ in 0..<count {
            let made = layer(in: root)
            made.contents = speck
            let size = number(2.6 ... 3.8)
            made.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            made.opacity = 0
            dust.append(made)
        }
    }

    // MARK: Motion

    /// The loops: the light's slow tilt, the dust, the look's own motion.
    private func started() {
        loop(slosh, Self.basic("transform.rotation.z", from: -0.012, to: 0.012, duration: 1.3, timing: .easeInEaseOut,
                               autoreverses: true), key: "slosh")
        // It arrives with the whole rim lit, settling to the bottom.
        if !writing {
            once(topRim, Self.keyframes("opacity", [0, 0.85, topRimResting], times: [0, 0.25, 1], duration: 0.9), key: "arrive")
        }
        topRim.opacity = topRimResting
        let keys = stage.keys
        for speck in dust where keys.width > 24 && keys.height > 16 {   // (no room, no dust: never an empty range)
            let x = number(keys.minX + 10 ... keys.maxX - 10)
            let falls = theme.dustMotion == .fall
            let y = falls ? number(keys.minY + 4 ... keys.midY) : number(keys.midY ... keys.maxY - 6)
            let travel = number(26 ... 64) * (falls ? 1 : -1)
            let duration = seconds(4.5 ... 7)
            drift(speck, from: CGPoint(x: x, y: y), to: CGPoint(x: x + number(-8 ... 8), y: y + travel),
                  duration: duration, opacity: [0, 0.8, 0.8, 0], times: [0, 0.2, 0.75, 1])
        }
        switch theme.extra {
        case .glint: runGlint(seconds: 3.2)
        case .glitch: runSlide(seconds: 2.4)
        case .none, .crackle: break
        }
    }

    private func drift(_ speck: CALayer, from: CGPoint, to: CGPoint, duration: CFTimeInterval, opacity: [Float],
                       times: [Double]) {
        speck.position = from
        let move = CAAnimationGroup()
        move.animations = [Self.basic("position", from: from, to: to, duration: duration),
                           Self.keyframes("opacity", opacity, times: times, duration: duration)]
        move.duration = duration
        loop(speck, move, key: "drift", offset: seconds(0 ... duration))
    }

    private func runGlint(seconds: CFTimeInterval) {
        guard let glint else { return }
        let run = CAAnimationGroup()
        run.animations = [Self.basic("position.x", from: pill.minX + pill.height / 2, to: pill.maxX - pill.height / 2,
                                     duration: seconds, timing: .easeInEaseOut),
                          Self.keyframes("opacity", [0, 1, 1, 0], times: [0, 0.15, 0.85, 1], duration: seconds)]
        run.duration = seconds
        loop(glint, run, key: "run")
    }

    /// Cyber: where the two colours meet moves back and forth.
    private func runSlide(seconds: CFTimeInterval) {
        let middle = band.position.x, reach = pill.width * 0.1
        loop(band, Self.basic("position.x", from: middle - reach, to: middle + reach, duration: seconds / 2,
                              timing: .easeInEaseOut, autoreverses: true), key: "slide")
    }

    /// The voice now (`level` eased, 0…1); `beat`: a loud syllable just came.
    private func show(level: Double, beat: Bool) {
        follow(band, "transform.scale.y", 0.48 + 0.3 * level, duration: arrived ? 0.12 : 0.45)
        follow(bloom, "opacity", Float((dark ? 0.3 : 0.2) + (dark ? 0.4 : 0.3) * level))
        arrived = true
        guard beat else { return }
        once(surge, Self.keyframes("transform.scale.y", [1, 1.5, 1], times: [0, 0.3, 1], duration: 0.4), key: "surge")
        once(topRim, Self.keyframes("opacity", [topRimResting, 0.6, topRimResting], times: [0, 0.3, 1], duration: 0.4),
             key: "surge")
        switch theme.extra {
        case .crackle: crackle()
        case .glitch: glitch()
        default: break
        }
    }

    private func crackle() {
        once(rim, Self.keyframes("opacity", [1, 0.3, 1, 0.5, 1], duration: 0.22, discrete: true), key: "crackle")
        once(topRim, Self.keyframes("opacity", [0.95, 0.2, 0.8, 0.3, topRimResting], duration: 0.22, discrete: true),
             key: "crackle")
    }

    private func glitch() {
        let jump = Self.keyframes("position.x", [0, 8, -6, 3, 0], duration: 0.16, discrete: true)
        jump.isAdditive = true
        once(surge, jump, key: "glitch")
    }

    private func showWriting() {
        follow(band, "transform.scale.y", 1, duration: 0.35)
        follow(topRim, "opacity", Float(0.5), duration: 0.3)
        // Its arrival and a last syllable's surge outlast that: gone, so they can't show again once it's done.
        topRim.removeAnimation(forKey: "arrive")
        topRim.removeAnimation(forKey: "surge")
        follow(bloom, "opacity", Float(dark ? 0.75 : 0.55), duration: 0.3)
        arrived = true
        loop(slosh, Self.basic("transform.rotation.z", from: -0.04, to: 0.04, duration: 0.9, timing: .easeInEaseOut,
                               autoreverses: true), key: "slosh")
        switch theme.extra {
        case .glint: runGlint(seconds: 1.4)
        case .glitch:
            runSlide(seconds: 1.2)
            let every = Self.keyframes("position.x", [0, 0, 8, -6, 0], times: [0, 0.78, 0.84, 0.92, 1], duration: 0.9,
                                       discrete: true)
            every.isAdditive = true
            loop(surge, every, key: "glitch")
        case .crackle:
            loop(rim, Self.keyframes("opacity", [1, 1, 0.35, 1, 0.55, 1], times: [0, 0.7, 0.76, 0.82, 0.88, 1], duration: 1.1,
                                     discrete: true), key: "crackle")
        case .none: break
        }
    }

    // MARK: Parts

    /// A plain layer with no implicit animations.
    private func layer(in parent: CALayer) -> CALayer {
        let made = CALayer()
        TrailArt.quiet(made)
        made.contentsScale = scale
        parent.addSublayer(made)
        return made
    }

    private func shape(in parent: CALayer) -> CAShapeLayer {
        let made = CAShapeLayer()
        TrailArt.quiet(made)
        made.contentsScale = scale
        made.fillColor = nil
        parent.addSublayer(made)
        return made
    }

    /// A layer of `size` turning and stretching about `anchor` (a share of its size), placed with that point at `at`.
    private func container(in parent: CALayer, size: CGSize, anchor: CGPoint, at point: CGPoint) -> CALayer {
        let made = layer(in: parent)
        made.bounds = CGRect(origin: .zero, size: size)
        made.anchorPoint = anchor
        made.position = point
        return made
    }

    /// Moves `keyPath` to `value` over `duration` from wherever it is now (at once with Reduce Motion).
    private func follow(_ layer: CALayer, _ keyPath: String, _ value: Any, duration: CFTimeInterval = 0.12) {
        // Beta 41: with Reduce Motion only the light follows the voice; the band's height, set without easing, jumped.
        if reduceMotion, arrived, !writing, keyPath != "opacity" { return }
        let from = layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()
        guard !reduceMotion, duration > 0 else { return }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = value
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "follow " + keyPath)
    }

    /// A repeating animation, unless Reduce Motion is on.
    private func loop(_ layer: CALayer, _ animation: CAAnimation, key: String, offset: CFTimeInterval = 0) {
        guard !reduceMotion else { return }
        animation.repeatCount = .infinity
        animation.timeOffset = offset
        layer.add(animation, forKey: key)
    }

    /// Once, unless Reduce Motion is on.
    private func once(_ layer: CALayer, _ animation: CAAnimation, key: String) {
        guard !reduceMotion else { return }
        layer.add(animation, forKey: key)
    }

    static func keyframes(_ keyPath: String, _ values: [Any], times: [Double]? = nil, duration: CFTimeInterval,
                          discrete: Bool = false) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times?.map { NSNumber(value: $0) }
        animation.duration = duration
        if discrete { animation.calculationMode = .discrete }
        return animation
    }

    static func basic(_ keyPath: String, from: Any, to: Any, duration: CFTimeInterval,
                      timing: CAMediaTimingFunctionName = .linear, autoreverses: Bool = false) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        animation.autoreverses = autoreverses
        return animation
    }

    /// A small picture, drawn once.
    private func picture(_ size: CGSize, scale pictureScale: CGFloat? = nil, _ draw: (CGContext) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = pictureScale ?? scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }.cgImage
    }

    /// A soft round glow, `core` in the middle fading out through `colour` (stretched to the size).
    private func glowPicture(_ size: CGSize, colour: UIColor, core: UIColor) -> CGImage? {
        picture(size, scale: 1) { context in
            let colours = [core.cgColor, colour.withAlphaComponent(0.55).cgColor, colour.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours,
                                            locations: [0, 0.35, 1]) else { return }
            context.scaleBy(x: 1, y: size.height / size.width)
            let middle = CGPoint(x: size.width / 2, y: size.width / 2)
            context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                       endRadius: size.width / 2, options: [])
        }
    }

    private func number(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &random) }
    private func seconds(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &random) }

    static func colour(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// `a` moved `share` of the way to `b`.
    static func mix(_ a: UIColor, _ b: UIColor, _ share: CGFloat) -> UIColor {
        var (ar, ag, ab, aa): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let t = max(0, min(1, share))
        return UIColor(red: ar + (br - ar) * t, green: ag + (bg - ag) * t, blue: ab + (bb - ab) * t, alpha: aa + (ba - aa) * t)
    }
}

/// Holds a look's layers; touches go through it (the key cover and the bar take them).
final class DictationArtHostView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true   // nothing drawn over the app above the keyboard
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}
