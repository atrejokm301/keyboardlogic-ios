import SpikeKit
import UIKit

// MARK: - Beta 44: how the delete looks move

// What the delete slide's looks are made of. A word comes in with a beat of its own, goes back up when it's put back, and
// at the lift the words are destroyed, each look in its own way. The lines stay thin and the type stays monospaced.
//
// Same rules as every look: Core Animation only, no timers or display links, and what moves by itself is a repeating
// animation. Reduce Motion stops all of it (`SlideArt.still`). Nothing here takes a touch.

/// Moves the looks share.
@MainActor enum SlideMotion {
    static let easeIn = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.5)
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.1, 0.6, 0.3, 1)

    /// Moves without a name of their own get a new one each (so none replaces another): `animationKeys()` leaves out those that
    /// have none, and the checks ask it whether anything moves.
    private static var moves = 0
    private static func name() -> String {
        moves &+= 1
        return "move\(moves)"
    }

    /// `layer` seen `offset` away, springing to where it is. On top of any move still going on, so a word taken before the
    /// last one has settled carries on from there.
    static func settle(_ layer: CALayer, _ keyPath: String, from offset: CGFloat, seconds: Double = 0.24, bounce: Double = 0.2) {
        guard abs(offset) > 0.01 else { return }
        let move = CASpringAnimation(perceptualDuration: seconds, bounce: bounce)
        move.keyPath = keyPath
        move.fromValue = offset
        move.toValue = 0
        move.isAdditive = true
        move.duration = move.settlingDuration
        layer.add(move, forKey: name())
    }

    /// `timing` for every step, or `timings`, one for each.
    static func frames(_ keyPath: String, _ values: [Any], at times: [Double]? = nil, timing: CAMediaTimingFunction? = nil,
                       timings: [CAMediaTimingFunction]? = nil, steps: Bool = false, added: Bool = false) -> CAKeyframeAnimation {
        let frames = CAKeyframeAnimation(keyPath: keyPath)
        frames.values = values
        frames.keyTimes = times.map { $0.map { NSNumber(value: $0) } }
        frames.timingFunctions = timings ?? timing.map { Array(repeating: $0, count: max(1, values.count - 1)) }
        if steps { frames.calculationMode = .discrete }
        frames.isAdditive = added
        return frames
    }

    /// Drawn back a little, as something pulled loose is, then pulled `away`, down to `width` × `height` of its size, and gone.
    /// Added to where it is, so a move still going on carries on under it. (Steps, not a timing curve that dips below 0: in a
    /// group that one just stands still until it's past 0.)
    static func pulled(_ away: CGPoint, width: CGFloat, height: CGFloat) -> [CAAnimation] {
        let times = [0, 0.2, 1], timings = [easeOut, easeIn]
        return [frames("position.x", [0, -0.02 * away.x, away.x], at: times, timings: timings, added: true),
                frames("position.y", [0, -4, away.y], at: times, timings: timings, added: true),
                frames("transform.scale.x", [1, 1, width], at: times, timings: timings),
                frames("transform.scale.y", [1, 1.05, height], at: times, timings: timings),
                frames("opacity", [1, 1, 0], at: [0, 0.86, 1])]
    }

    /// Plays `moves` together on `layer`, `delay` from now; until then it looks as they begin, or (`unseen`) as it is.
    /// `hold`: it stays as they leave it (a finish: the layer goes after).
    static func play(_ layer: CALayer, _ moves: [CAAnimation], seconds: Double, delay: Double = 0, unseen: Bool = false,
                     hold: Bool = false, timing: CAMediaTimingFunction? = nil, key: String? = nil) {
        let group = CAAnimationGroup()
        moves.forEach { $0.duration = seconds }
        group.animations = moves
        group.duration = seconds
        group.timingFunction = timing
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        group.fillMode = hold ? (unseen ? .forwards : .both) : (unseen ? .removed : .backwards)
        group.isRemovedOnCompletion = !hold
        layer.add(group, forKey: key ?? name())
    }

    /// Again and again, from now on.
    static func loop(_ layer: CALayer, _ move: CAAnimation, seconds: Double, key: String) {
        move.duration = seconds
        move.repeatCount = .infinity
        layer.add(move, forKey: key)
    }

    /// Old figures out at the top, new ones in from below (or back down).
    static func roll(_ label: UILabel, up: Bool) {
        let push = CATransition()
        push.type = .push
        push.subtype = up ? .fromTop : .fromBottom
        push.duration = 0.18
        push.timingFunction = easeOut
        label.layer.add(push, forKey: "roll")
    }
}

/// Made-up numbers, the same for the same seed, so a film can be made twice.
struct SlideDice {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func roll(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return from + (to - from) * CGFloat(z >> 11) / CGFloat(UInt64(1) << 53)
    }
}

/// A word taken, as its look writes it.
@MainActor final class SlideChip: UIView {
    let label = UILabel()
    /// A space stood between it and the word taken before it.
    fileprivate(set) var spaced = true
    /// Always a space there, whatever the text had (bytes).
    var apart = false
    /// Written from right to left (pasted Hebrew).
    fileprivate private(set) lazy var leftward = label.text?.unicodeScalars.first { $0.properties.isAlphabetic }
        .map { (0x590...0x8FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) } ?? false
    /// Behind the letters.
    private(set) lazy var block = made(above: false)
    /// Over the letters.
    private(set) lazy var cover = made(above: true)

    init(_ text: NSAttributedString) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        label.attributedText = text
        label.lineBreakMode = .byClipping
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// A rounded block the size of the word, not seen until something plays on it.
    private func made(above: Bool) -> CALayer {
        let block = CALayer()
        block.opacity = 0
        block.cornerRadius = 3
        block.frame = bounds.insetBy(dx: -2, dy: max(0, (bounds.height - 21) / 2))
        above ? layer.addSublayer(block) : layer.insertSublayer(block, at: 0)
        return block
    }

    /// The letters give off light of their own colour (looks that are lamps: Terminal, CRT). Drawn once, then moved about.
    func glow(_ colour: UIColor, radius: CGFloat, scale: CGFloat) {
        label.layer.shadowColor = colour.cgColor
        label.layer.shadowOpacity = 0.9
        label.layer.shadowRadius = radius
        label.layer.shadowOffset = .zero
        label.layer.shouldRasterize = true
        label.layer.rasterizationScale = max(1, scale)
    }
}

/// The pill over the row above delete's that holds the words taken. Its right end stays over the key; its left end moves out
/// as each word comes in there, behind the `head` (a count, a prompt, a spinner), which rides that end. The words already
/// there stay where they are. Too many to fit: the oldest slide out of sight at the right.
@MainActor final class SlidePill: UIView {
    struct Change {
        var came: [SlideChip] = []
        var went = 0
        var appeared = false
    }

    private struct Place: Equatable {
        var lead: CGFloat = 0, trail: CGFloat = 0, right: CGFloat = 0, bottom: CGFloat = 0, height: CGFloat = 0, minX: CGFloat = 0
    }

    /// The pill itself: its colour, its hairline.
    let back = UIView()
    let head = UIView()
    /// The words, cut to the pill.
    let slot = UIView()
    private let row = UIView()
    /// The first taken first (the rightmost).
    private(set) var chips: [SlideChip] = []
    private var words: [String] = []
    private var place = Place()
    private var beyond: CGFloat = 0
    /// Pill-shaped layers that grow with it, reaching `margin` past it: in `back`, or over the words.
    private var fitted: [(layer: CALayer, margin: CGFloat, over: Bool)] = []
    private lazy var fade: CAGradientLayer = {
        let fade = CAGradientLayer()
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        return fade
    }()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        alpha = 0
        back.layer.cornerCurve = .continuous
        slot.clipsToBounds = true
        head.clipsToBounds = true   // figures roll out at its top
        slot.addSubview(row)
        [back, slot, head].forEach(addSubview)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Where a line of text `width` wide lies in a pill `height` high, on whole points (between two pixels it would blur).
    static func line(_ x: CGFloat, _ width: CGFloat, in height: CGFloat) -> CGRect {
        CGRect(x: x.rounded(), y: (height / 2 - 11).rounded(), width: width, height: 22)
    }

    func fit(_ layer: CALayer, margin: CGFloat = 0, over: Bool = false) {
        (over ? self.layer : back.layer).addSublayer(layer)
        fitted.append((layer, margin, over))
    }

    /// Where the words' left end is, in the pill.
    var lead: CGFloat { place.lead }
    /// How wide the words are drawn (what's cut off at the right left out).
    var wide: CGFloat { max(0, bounds.width - place.lead - place.trail - SlideBubble.inset(place.height)) }
    var isUp: Bool { !words.isEmpty }

    /// Holds `words` (the first taken first), written by `write`. `lead`: from the pill's left end to the words; `trail`: kept
    /// free after them. `moves` false (Reduce Motion): all of it just changes.
    @discardableResult
    func show(_ words: [String], lead: CGFloat, trail: CGFloat = 0, right: CGFloat, bottom: CGFloat, height: CGFloat,
              minX: CGFloat, space: CGFloat, moves: Bool, write: (String) -> SlideChip) -> Change {
        var change = Change()
        let place = Place(lead: lead, trail: trail, right: right, bottom: bottom, height: height, minX: minX)
        guard words != self.words || (place != self.place && !words.isEmpty) else { return change }
        let before = self.place, was = self.words, kept = zip(was, words).prefix { $0 == $1 }.count
        self.words = words
        // Words put back go up, to the text they came from.
        for chip in chips.suffix(from: kept) { leave(chip, moves: moves && !words.isEmpty) }
        change.went = chips.count - kept
        chips.removeSubrange(kept...)
        guard !words.isEmpty else {
            alpha = 0
            if moves {
                SlideMotion.play(layer, [SlideMotion.frames("opacity", [1, 0]), SlideMotion.frames("transform.scale", [1, 0.8])],
                                 seconds: 0.12, timing: SlideMotion.easeIn, key: "gone")
            }
            return change
        }
        for index in kept..<words.count {
            let chip = write(words[index])
            chip.spaced = chip.apart || index == 0 || words[index].last?.isWhitespace == true || words[index - 1].first?.isWhitespace == true
            row.addSubview(chip)
            chips.append(chip)
            change.came.append(chip)
        }
        self.place = place
        // The words, from the right.
        let stood = chips.map(\.frame.minX)
        var x: CGFloat = 0, beside: Int?
        for index in asRead {
            let chip = chips[index], width = ceil(chip.label.intrinsicContentSize.width)
            if let beside, chips[max(index, beside)].spaced { x -= space }
            chip.frame = CGRect(x: x - width, y: 0, width: width, height: height)
            chip.label.frame = Self.line(0, width, in: height)
            x -= width
            beside = index
        }
        // The pill round them.
        let inset = SlideBubble.inset(height), wanted = lead - x + trail + inset
        let width = max(height, min(right - minX, wanted)), old = frame, oldBeyond = beyond
        beyond = max(0, wanted - width)
        frame = CGRect(x: right - width, y: bottom - height, width: width, height: height)
        back.frame = bounds
        back.layer.cornerRadius = height / 2
        for (layer, margin, _) in fitted { layer.frame = bounds.insetBy(dx: -margin, dy: -margin) }
        head.frame = CGRect(x: 0, y: 0, width: lead, height: height)
        let spare: CGFloat = 6   // light round the letters, past their own edges
        slot.frame = CGRect(x: lead - spare, y: 0, width: max(0, width - lead - trail - inset) + 2 * spare, height: height)
        row.frame = CGRect(x: slot.bounds.width - spare + beyond, y: 0, width: 0, height: height)
        if beyond > 0 {
            fade.frame = slot.bounds
            fade.locations = [0, NSNumber(value: Double(max(0, 1 - 26 / max(slot.bounds.width, 1)))), 1]
            slot.layer.mask = fade
        } else {
            slot.layer.mask = nil
        }
        alpha = 1
        change.appeared = was.isEmpty
        guard moves, !change.appeared, before.right == right, before.height == height else { return change }
        // How far its left end went out (or, a word put back, in).
        let out = old.minX - frame.minX
        SlideMotion.settle(back.layer, "position.x", from: out / 2)
        SlideMotion.settle(back.layer, "bounds.size.width", from: -out)
        for (layer, _, over) in fitted {
            SlideMotion.settle(layer, "position.x", from: over ? out / 2 : -out / 2)
            SlideMotion.settle(layer, "bounds.size.width", from: -out)
        }
        SlideMotion.settle(head.layer, "position.x", from: out)
        // The words are cut to the pill as it is, not as it will be: a new one shows as the pill opens for it, and one put back
        // is still seen while it goes. (Its own origin moves too, so the words stay where they are.)
        for (path, from) in [("position.x", out / 2), ("bounds.size.width", -out), ("bounds.origin.x", out)] {
            SlideMotion.settle(slot.layer, path, from: from)
        }
        SlideMotion.settle(row.layer, "position.x", from: oldBeyond - beyond)
        for (chip, x) in zip(chips, stood).prefix(kept) { SlideMotion.settle(chip.layer, "position.x", from: x - chip.frame.minX) }
        return change
    }

    /// The words from the right, by when they were taken: the first taken first, but in a run of right-to-left words (pasted
    /// Hebrew) the other way round, as they read.
    private var asRead: [Int] {
        var order: [Int] = [], run = 0
        for (index, chip) in chips.enumerated() {
            run = chip.leftward ? run + 1 : 0
            order.insert(index, at: order.count - max(0, run - 1))
        }
        return order
    }

    private func leave(_ chip: SlideChip, moves: Bool) {
        guard moves else { return chip.removeFromSuperview() }
        chip.alpha = 0
        CATransaction.begin()
        CATransaction.setCompletionBlock { chip.removeFromSuperview() }
        SlideMotion.play(chip.layer, [SlideMotion.frames("opacity", [1, 0]), SlideMotion.frames("transform.translation.y", [0, -16])],
                         seconds: 0.17, timing: SlideMotion.easeOut)
        CATransaction.commit()
    }

    /// The pill comes up out of the key's corner.
    func pop() {
        SlideMotion.play(layer, [SlideMotion.frames("opacity", [0, 1, 1], at: [0, 0.4, 1])], seconds: 0.18)
        SlideMotion.settle(layer, "position.y", from: 12, seconds: 0.22, bounce: 0.3)
    }

    /// Words come in from below, lit for a moment, one after another when several went at once.
    func arrive(_ chips: [SlideChip], lit colour: CGColor) {
        for (index, chip) in chips.enumerated() {
            let delay = 0.03 + Double(index) * 0.045
            SlideMotion.play(chip.layer, [SlideMotion.frames("opacity", [0, 1, 1], at: [0, 0.5, 1]),
                                          SlideMotion.frames("transform.translation.y", [11, -1.5, 0], at: [0, 0.6, 1], timing: SlideMotion.easeOut)],
                             seconds: 0.2, delay: delay)
            chip.block.backgroundColor = colour
            SlideMotion.play(chip.block, [SlideMotion.frames("opacity", [0.95, 0.95, 0], at: [0, 0.25, 1])], seconds: 0.36, delay: delay)
        }
    }

    /// Whatever is right of `x` goes as `x` runs left by `path`, and the pill's right end follows it.
    func eat(_ path: [CGFloat], from x: CGFloat, seconds: Double) {
        for view in [slot, head] {
            let cut = CALayer()
            cut.backgroundColor = UIColor.black.cgColor
            cut.frame = CGRect(x: x - view.frame.minX - 2000, y: 0, width: 2000, height: bounds.height)
            view.layer.mask = cut
            SlideMotion.play(cut, [SlideMotion.frames("transform.translation.x", path, steps: true)], seconds: seconds, hold: true)
        }
        for layer in [back.layer] + fitted.map(\.layer) {
            SlideMotion.play(layer, [SlideMotion.frames("bounds.size.width", path, added: true),
                                     SlideMotion.frames("position.x", path.map { $0 / 2 }, added: true)], seconds: seconds, hold: true)
        }
    }

    /// The words from the left, the last taken first, and no more of them than can be seen.
    var seen: [SlideChip] { chips.suffix(24).reversed() }

    /// Each word becomes a solid block, one after another: nothing left to read. Returns how long that takes.
    func blot(_ colour: CGColor) -> Double {
        let seen = seen, apart = 0.05 / Double(max(1, seen.count))
        for (index, chip) in seen.enumerated() {
            let cover = chip.cover
            cover.backgroundColor = colour
            cover.anchorPoint = CGPoint(x: 0, y: 0.5)
            cover.frame = CGRect(x: -2, y: (chip.bounds.height - 19) / 2, width: chip.bounds.width + 4, height: 19)
            SlideMotion.play(cover, [SlideMotion.frames("transform.scale.x", [0, 1]), SlideMotion.frames("opacity", [1, 1])],
                             seconds: 0.05, delay: Double(index) * apart, unseen: true, hold: true, timing: SlideMotion.easeOut)
        }
        return 0.07
    }

    /// Pulled into the key, words and all.
    func pull(into key: CGPoint, delay: Double, seconds: Double) {
        let away = CGPoint(x: key.x - layer.position.x, y: key.y - layer.position.y)
        SlideMotion.play(layer, SlideMotion.pulled(away, width: max(0.04, 24 / max(bounds.width, 1)), height: 0.35),
                         seconds: seconds, delay: delay, hold: true)
    }
}

/// The delete key as it looks while it slides, red, laid over the real one for the finish: the real key is back to normal the
/// moment the finger lifts, ready for the next press.
@MainActor final class SlideKey: UIView {
    init(_ frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = SlideStyle.red
        layer.cornerRadius = KeyboardLook.cornerRadius
        layer.cornerCurve = .continuous
        let glyph = UIImageView(image: UIImage(systemName: "delete.left", withConfiguration: KeyboardLook.symbolConfiguration))
        glyph.tintColor = .white
        glyph.contentMode = .center
        glyph.frame = bounds
        addSubview(glyph)
        alpha = 0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Red until `end`, swelling as each thing goes in (at `gulps`, from now), more each time, then gone.
    func swallow(_ gulps: [Double], end: Double) {
        let fade = 0.12
        SlideMotion.play(layer, [SlideMotion.frames("opacity", [1, 1, 0], at: [0, max(0, (end - fade) / end), 1])], seconds: end)
        guard !gulps.isEmpty else { return }
        // One move for them all: a gulp that begins before the last is over goes on from there.
        var sizes: [CGFloat] = [1], times = [0.0]
        func to(_ size: CGFloat, at time: Double) {
            guard time > times[times.count - 1] + 0.002 else { return }
            sizes.append(size)
            times.append(time)
        }
        for (index, at) in gulps.enumerated() {
            let size = sizes[sizes.count - 1], since = at - times[times.count - 1], sinks = 0.1
            if since > sinks { to(1, at: at - since + sinks) }
            to(size - (size - 1) * CGFloat(min(1, max(0, since) / sinks)), at: at)
            to(1 + 0.16 * CGFloat(index + 1) / CGFloat(gulps.count), at: at + 0.055)
        }
        let last = times[times.count - 1]
        to(0.97, at: last + 0.07)
        to(1, at: last + 0.125)
        SlideMotion.play(layer, [SlideMotion.frames("transform.scale", sizes, at: times.map { $0 / (last + 0.125) }, timing: SlideMotion.easeOut)],
                         seconds: last + 0.125)
    }
}

/// A thin line round a pill that gives off light, drawn once: only its middle stretches as the pill grows, so following the
/// finger costs nothing but a new width.
@MainActor final class SlideTube {
    let layer = CALayer()
    /// How far its light reaches past the pill.
    static let margin: CGFloat = 13
    private var made: [CGFloat] = []
    /// Drawn once for each size, not for each slide. Let go with the look (`DeleteSlideView`).
    private static var drawn: [[CGFloat]: CGImage] = [:]
    static func forget() { drawn = [:] }

    init() {
        layer.contentsGravity = .resize
    }

    /// `height` of the pill, the corners' radius at its `right` end (the left end is round).
    func fit(height: CGFloat, right: CGFloat, scale: CGFloat) {
        let key = [height, right, scale]
        guard made != key else { return }
        made = key
        let m = Self.margin, r = height / 2, wide = r + max(r, right) + 6
        let size = CGSize(width: wide + 2 * m, height: height + 2 * m)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, scale)
        format.opaque = false
        let path = SlideStyle.bandPath(CGRect(x: m, y: m, width: wide, height: height).insetBy(dx: 0.75, dy: 0.75), right: right - 0.75)
        layer.contentsScale = format.scale
        layer.contentsCenter = CGRect(x: (m + r + 2) / size.width, y: 0, width: 2 / size.width, height: 1)
        if let picture = Self.drawn[key] { return layer.contents = picture }
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            for (blur, alpha, width) in [(12, 0.75, 2.2), (4.5, 0.9, 1.8)] as [(CGFloat, CGFloat, CGFloat)] {
                cg.setShadow(offset: .zero, blur: blur, color: SlideStyle.neon.withAlphaComponent(alpha).cgColor)
                cg.setStrokeColor(SlideStyle.neon.cgColor)
                cg.setLineWidth(width)
                cg.addPath(path)
                cg.strokePath()
            }
            // The gas inside: nearly white.
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            cg.setStrokeColor(UIColor(red: 1, green: 0.8, blue: 0.76, alpha: 0.9).cgColor)
            cg.setLineWidth(0.8)
            cg.addPath(path)
            cg.strokePath()
        }.cgImage
        if Self.drawn.count > 5 { Self.drawn = [:] }
        Self.drawn[key] = picture
        layer.contents = picture
    }
}

/// Something broken into little squares that blow away, each let go as the edge eating it goes by.
@MainActor enum SlideBlocks {
    /// How far across the edge is after a share of its time: slow, then fast.
    static func edge(_ time: Double) -> Double { pow(time, 1.45) }
    private static func when(_ share: Double) -> Double { pow(share, 1 / 1.45) }

    /// The squares of `rect`, let go from left to right from `start` (from now) over `sweep` seconds. Gone after `life` more.
    static let life = 0.4
    static func scatter(_ rect: CGRect, in host: CALayer, start: Double, sweep: Double, colours: [CGColor], seed: UInt64) {
        var dice = SlideDice(seed)
        let rows = 4, cell = rect.height / CGFloat(rows), columns = max(1, Int(rect.width / cell))
        let share = min(1, 100 / CGFloat(rows * columns))   // enough to read as the whole pill, few enough to be cheap
        // The same for every square: shrinking, then gone.
        let shrink = SlideMotion.frames("transform.scale", [1.2, 0.95, 0.15], at: [0, 0.45, 1])
        let vanish = SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.55, 1])
        for column in 0..<columns {
            for line in 0..<rows where dice.roll(0, 1) <= share {
                let at = CGPoint(x: rect.minX + (CGFloat(column) + 0.5) * cell, y: rect.minY + (CGFloat(line) + 0.5) * cell)
                let side = cell * dice.roll(0.5, 1)
                let square = CALayer()
                square.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                square.cornerRadius = 1
                square.position = at
                square.backgroundColor = colours[min(colours.count - 1, Int(dice.roll(0, CGFloat(colours.count))))]
                square.opacity = 0
                host.addSublayer(square)
                let to = CGPoint(x: at.x + dice.roll(8, 52), y: at.y + dice.roll(-44, 12))
                let seconds = life * Double(dice.roll(0.6, 1))
                let fly = CABasicAnimation(keyPath: "position"), turn = CABasicAnimation(keyPath: "transform.rotation.z")
                fly.fromValue = at
                fly.toValue = to
                fly.timingFunction = SlideMotion.easeOut
                turn.fromValue = 0
                turn.toValue = dice.roll(-2.2, 2.2)
                SlideMotion.play(square, [fly, turn, shrink, vanish],
                                 seconds: seconds, delay: start + sweep * when(Double((at.x - rect.minX) / rect.width)), unseen: true)
            }
        }
    }
}
