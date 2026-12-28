import SpikeKit
import UIKit

// MARK: - Build 32–33: what's drawn while delete slides

/// Where things are while delete slides, all in the keyboard's points.
struct SlideGeometry {
    /// The delete key.
    var key: CGRect
    var fingerX: CGFloat
    /// Where the word steps count from.
    var origin: CGFloat
    var pitch: CGFloat
    /// The middle of the gaps under and over delete's row.
    var gapBelow: CGFloat
    var gapAbove: CGFloat
    /// The other keys on delete's row between the finger and the key.
    var passed: [CGRect]
    /// The words taken, in the order taken (shown, never logged).
    var words: [String]
    var keyboard: CGRect
    /// The keys' light or dark, and that of iOS's panel round them (beta 48: on Black in Light Mode the panel is light, the keys dark).
    var traits: UITraitCollection
    var panel: UITraitCollection

    /// The band's left end: half a key's height left of the finger (never right of the key).
    var left: CGFloat { max(0, min(fingerX - key.height / 2, key.minX)) }
    /// The band, `pad` out from there to the key's right end, but never past the keyboard's edges: iOS cuts off whatever is (beta 48:
    /// beside delete the outlines stood open).
    func band(pad: CGFloat) -> CGRect {
        let from = max(keyboard.minX, left - pad), to = min(keyboard.maxX, key.maxX + pad)
        return CGRect(x: from, y: key.minY - pad, width: to - from, height: key.height + 2 * pad)
    }
    /// The words as they read in the text, for a one-line label: a line break shows as ↵ (else only the words before it would
    /// show).
    var text: String { Self.oneLine(words.reversed().joined()) }
    /// 0–1 toward taking the next word.
    var progress: CGFloat {
        CGFloat(DeleteSlideLook.progress(slidLeft: Double(origin - fingerX), words: words.count, pitch: Double(pitch)))
    }

    /// Where the finger takes each word (x, the nearest first), up to `ahead` words past those taken, while on the
    /// keyboard.
    func steps(ahead: Int) -> [CGFloat] {
        var xs: [CGFloat] = []
        for k in 1...max(1, words.count + ahead) {
            let x = origin - CGFloat(WordDelete.boundary(k, pitch: Double(pitch)))
            guard x >= keyboard.minX + 4 else { break }
            xs.append(x)
        }
        return xs
    }

    func colour(_ colour: UIColor) -> CGColor { colour.resolvedColor(with: traits).cgColor }
    /// For what's drawn in the gap under delete's row: it lies on the panel, not on keys.
    func onPanel(_ colour: UIColor) -> CGColor { colour.resolvedColor(with: panel).cgColor }

    /// `string` on one line, its ends trimmed, each line break shown as ↵.
    static func oneLine(_ string: String) -> String {
        var parts: [String] = []
        for (index, line) in string.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if index > 0 { parts.append("\u{21B5}") }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        return parts.joined(separator: " ")
    }
}

/// Colours, type and shapes the looks share.
@MainActor enum SlideStyle {
    static let red = UIColor.systemRed
    /// A terminal's red, brighter than the system's.
    static let neon = UIColor(red: 1, green: 0.27, blue: 0.23, alpha: 1)
    /// A light or dark face, like a key's.
    static let face = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.17, alpha: 1) : .white }
    /// A terminal's black, in light and dark alike.
    static let panel = UIColor(white: 0.04, alpha: 1)
    static let minus = "\u{2212}"

    static func mono(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// A pill's round end at the finger; at the key, corners that follow the delete key's (a round end there
    /// would bulge past the key).
    static func bandPath(_ rect: CGRect, left: CGFloat = .infinity, right radius: CGFloat) -> CGPath {
        let r = min(max(left, 0), rect.height / 2), q = min(max(radius, 0), rect.height / 2)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - q, y: rect.minY))
        path.addArc(withCenter: CGPoint(x: rect.maxX - q, y: rect.minY + q), radius: q, startAngle: -.pi / 2, endAngle: 0,
                    clockwise: true)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - q))
        path.addArc(withCenter: CGPoint(x: rect.maxX - q, y: rect.maxY - q), radius: q, startAngle: 0, endAngle: .pi / 2,
                    clockwise: true)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .pi / 2, endAngle: .pi,
                    clockwise: true)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi,
                    clockwise: true)
        path.close()
        return path.cgPath
    }

    /// A camera's viewfinder corners: a rounded corner and a short arm each way at each corner of `rect`.
    static func cornerMarks(_ rect: CGRect, radius r: CGFloat, arm: CGFloat) -> CGPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + r + arm))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi,
                 clockwise: true)
        p.addLine(to: CGPoint(x: rect.minX + r + arm, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - r - arm, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(withCenter: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: 1.5 * .pi, endAngle: 0,
                 clockwise: true)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r + arm))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - r - arm))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(withCenter: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: 0, endAngle: .pi / 2,
                 clockwise: true)
        p.addLine(to: CGPoint(x: rect.maxX - r - arm, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + r + arm, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .pi / 2, endAngle: .pi,
                 clockwise: true)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r - arm))
        return p.cgPath
    }

    /// A pattern of thin horizontal lines `every` points apart, for scanlines.
    static func lines(_ colour: UIColor, every: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1, height: every), format: format).image { context in
            colour.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }
}

/// A pill holding a line of text, over the row above delete's.
@MainActor final class SlideBubble: UIView {
    let label = UILabel()
    /// The text last set (the label's own copy may come back with attributes it added: never equal).
    private var shownText: NSAttributedString?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The space between its edge and the text, at `height`.
    static func inset(_ height: CGFloat) -> CGFloat { round(height * 0.38) }

    /// Sized to `text` (`leftInset` before it, if not the usual, and `trail` after), its right edge at `right` (or
    /// its left at `left`, kept on the keyboard), bottom at `bottom`, never past `minX`/`maxX`. Returns the text's
    /// frame in the bubble.
    @discardableResult
    func place(_ text: NSAttributedString, right: CGFloat? = nil, left: CGFloat? = nil, bottom: CGFloat,
               height: CGFloat, minX: CGFloat, maxX: CGFloat, leftInset: CGFloat? = nil, trail: CGFloat = 0) -> CGRect {
        if shownText?.isEqual(to: text) != true {
            shownText = NSAttributedString(attributedString: text)
            label.attributedText = text
        }
        let inset = Self.inset(height), lead = leftInset ?? inset
        let textWidth = ceil(label.intrinsicContentSize.width)
        let width = max(height, min(maxX - minX, lead + textWidth + trail + inset))
        var x = right.map { $0 - width } ?? left ?? minX
        x = max(minX, min(x, maxX - width))
        frame = CGRect(x: x, y: bottom - height, width: width, height: height)
        layer.cornerRadius = height / 2
        let shown = max(0, min(textWidth, width - lead - trail - inset))
        label.frame = CGRect(x: lead, y: 0, width: shown, height: height)
        return label.frame
    }
}

/// One look. Its layers go in `under` (in the band, framed from the finger to the key, `pad` out: over the keys it
/// passes, or behind every key) and its views in `over` (framed like the keyboard, above every key).
/// Beta 44: every slide has a look of its own. It's told when a word goes or comes back, and at the lift it finishes by
/// itself (`finish`): then the words it drew go with it.
@MainActor class SlideArt {
    /// How far the band reaches past the keys all round.
    var pad: CGFloat { 4 }
    /// Drawn behind every key, not over the keys it passes.
    var behindKeys: Bool { false }
    /// The band's corners at the key: the key's, `pad` out.
    var corner: CGFloat { KeyboardLook.cornerRadius + pad }
    let under = CALayer()
    let over = UIView()
    /// Reduce Motion: words just appear, nothing moves by itself, and the lift is a short fade.
    var still = false
    /// The words over the keys, for the looks that show them in a pill.
    private(set) lazy var pill: SlidePill = {
        let pill = SlidePill()
        over.addSubview(pill)
        return pill
    }()
    private(set) var last: SlideGeometry?
    /// The band's own shapes, and how each lies in the band.
    private var shapes: [(layer: CAShapeLayer, path: (CGRect) -> CGPath)] = []
    /// Pictures as wide as the band, `margin` past it, that snap back with it.
    var wides: [(layer: CALayer, margin: CGFloat)] = []
    /// What's drawn along the slide besides those: out at the lift.
    var loose: [CALayer] = []
    private let flash = CAShapeLayer()

    init() {
        over.isUserInteractionEnabled = false
        flash.opacity = 0
    }

    /// The band's own outline (what lights up when a word goes).
    func outline(_ rect: CGRect) -> CGPath { SlideStyle.bandPath(rect, right: corner) }

    /// `shape` lies in the band as `path` says, and snaps back into the key with it.
    final func band(_ shape: CAShapeLayer, _ path: @escaping (CGRect) -> CGPath) {
        under.addSublayer(shape)
        shapes.append((shape, path))
    }

    /// Lays it out for the finger where `g` says, and plays what changed since the last time.
    final func update(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        if under.superlayer !== band.layer { band.layer.addSublayer(under) }
        if over.superview !== overlay { overlay.addSubview(over) }
        under.frame = band.bounds
        over.frame = overlay.bounds
        let before = last?.words.count ?? 0, now = g.words.count
        last = g
        for (layer, path) in shapes { layer.path = path(under.bounds) }
        for (layer, margin) in wides { layer.frame = under.bounds.insetBy(dx: -margin, dy: -margin) }
        draw(g, band: band)
        // A word went: the band lights up for a moment.
        guard !still, now > before else { return }
        if flash.superlayer == nil {
            self.band(flash) { [unowned self] in outline($0) }
            flash.path = outline(under.bounds)
        }
        flash.fillColor = g.colour(SlideStyle.red)
        SlideMotion.play(flash, [SlideMotion.frames("opacity", [0.62, 0])], seconds: 0.3, timing: SlideMotion.easeOut, key: "flash")
    }

    /// The look's own drawing.
    func draw(_ g: SlideGeometry, band: UIView) {}

    /// The finger lifted: what's drawn finishes by itself. Returns how long it takes; then it's all taken away.
    final func finish() -> TimeInterval {
        guard let g = last else { return 0 }
        guard !still else {
            for layer in [under, over.layer] { SlideMotion.play(layer, [SlideMotion.frames("opacity", [1, 0])], seconds: 0.15, hold: true) }
            return 0.15
        }
        for layer in loose { SlideMotion.play(layer, [SlideMotion.frames("opacity", [1, 0])], seconds: 0.1, hold: true) }
        guard !g.words.isEmpty else {
            snap(0.14)   // every word put back: nothing to destroy
            return 0.16
        }
        return destroy(g)
    }

    /// The words are gone for good. Unless a look has its own way: the band snaps back into the key, the words are blotted out,
    /// and the pill is pulled in after the band.
    func destroy(_ g: SlideGeometry) -> TimeInterval {
        snap(0.18)
        guard pill.isUp else {
            key(g).swallow([0.13], end: 0.34)
            return 0.36
        }
        let blotted = blot(g)
        pill.pull(into: CGPoint(x: g.key.midX, y: g.key.midY), delay: blotted - 0.02, seconds: 0.24)
        key(g).swallow([0.12, blotted + 0.19], end: blotted + 0.36)
        return blotted + 0.38
    }

    /// The colour the words are blotted out with.
    var ink: UIColor { SlideStyle.red }
    /// The words made unreadable. Returns how long that takes.
    func blot(_ g: SlideGeometry) -> Double { pill.blot(g.colour(ink)) }

    /// What else a look draws along the slide runs home with the band.
    func home(_ g: SlideGeometry, seconds: Double) {}
    /// `line`, from its left end into its right one (and out: with round ends, a line of no length is still a dot).
    final func runIn(_ line: CAShapeLayer, _ seconds: Double) {
        SlideMotion.play(line, [SlideMotion.frames("strokeStart", [0, 1]), SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.9, 1])],
                         seconds: seconds, hold: true, timing: SlideMotion.easeIn)
    }

    /// The band's left end runs back into the key.
    final func snap(_ seconds: Double, delay: Double = 0) {
        guard let g = last else { return }
        let wide = min(under.bounds.width, g.band(pad: pad).maxX - g.key.minX + pad)
        let home = CGRect(x: under.bounds.width - wide, y: 0, width: wide, height: under.bounds.height)
        for (layer, path) in shapes {
            guard let from = layer.path else { continue }
            SlideMotion.play(layer, [SlideMotion.frames("path", [from, path(home)])], seconds: seconds, delay: delay, hold: true,
                             timing: SlideMotion.easeIn)
        }
        for (layer, margin) in wides {
            SlideMotion.play(layer, [SlideMotion.frames("bounds.size.width", [layer.bounds.width, home.width + 2 * margin]),
                                     SlideMotion.frames("position.x", [layer.position.x, home.midX])],
                             seconds: seconds, delay: delay, hold: true, timing: SlideMotion.easeIn)
        }
        SlideMotion.play(under, [SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.8, 1])], seconds: seconds, delay: delay, hold: true)
        self.home(g, seconds: seconds)
    }

    /// The delete key, red, over the real one.
    final func key(_ g: SlideGeometry) -> SlideKey {
        let key = SlideKey(g.key)
        over.addSubview(key)
        return key
    }

    /// Nothing moving by itself, and everything where it's going (a picture of it that will be held).
    func settle() { Self.settle(under); Self.settle(over.layer) }
    private static func settle(_ layer: CALayer) {
        layer.removeAllAnimations()
        layer.sublayers?.forEach(settle)
        layer.mask.map(settle)
    }

    func remove() {
        under.removeFromSuperlayer()
        over.removeFromSuperview()
    }

    /// The usual bubble's height, and its bottom: over the row above delete's.
    func bubbleHeight(_ g: SlideGeometry) -> CGFloat { round(g.key.height * 0.82) }
    func bubbleBottom(_ g: SlideGeometry) -> CGFloat { g.key.minY - pad - 6 }

    /// The words in the pill, its right end over the band's, `lead` kept free before them for the head.
    @discardableResult
    final func hold(_ g: SlideGeometry, lead: CGFloat, trail: CGFloat = 0, right: CGFloat? = nil, font: UIFont,
                    write: (String) -> SlideChip) -> SlidePill.Change {
        let dots = max(1, g.traits.displayScale)
        func onDots(_ value: CGFloat) -> CGFloat { (value * dots).rounded() / dots }
        let change = pill.show(g.words, lead: ceil(lead), trail: ceil(trail), right: onDots(min(right ?? g.key.maxX + pad, g.keyboard.maxX - 4)),
                               bottom: onDots(bubbleBottom(g)), height: bubbleHeight(g), minX: g.keyboard.minX + 8,
                               space: ceil(Self.width(" ", font)), moves: !still, write: write)
        guard !still else { return change }
        if change.appeared { open(g) }
        if !change.came.isEmpty { arrive(change.came, g) }
        return change
    }

    /// The pill coming up with the first word, and words coming into it: a look may have its own way.
    func open(_ g: SlideGeometry) { pill.pop() }
    func arrive(_ chips: [SlideChip], _ g: SlideGeometry) { pill.arrive(chips, lit: g.colour(SlideStyle.red)) }

    /// A word's text, on one line.
    static func chip(_ word: String, _ font: UIFont, _ colour: UIColor, _ more: [NSAttributedString.Key: Any] = [:]) -> SlideChip {
        let text = Self.text(SlideGeometry.oneLine(word), font, colour)
        text.addAttributes(more, range: NSRange(location: 0, length: text.length))
        return SlideChip(text)
    }

    /// Text in a pill's head that changes: `set` rolls it to the new one.
    static func figure(_ font: UIFont, _ colour: UIColor = SlideStyle.red) -> UILabel {
        let label = UILabel()
        label.font = font
        label.textColor = colour
        label.clipsToBounds = true
        return label
    }
    final func set(_ label: UILabel, _ text: String, at x: CGFloat, height: CGFloat) {
        let up = (Int(text.filter(\.isNumber)) ?? 0) >= (Int((label.text ?? "").filter(\.isNumber)) ?? 0)
        let changed = label.text != text, first = label.text == nil
        label.text = text
        label.frame = SlidePill.line(x, ceil(label.intrinsicContentSize.width), in: height)
        if changed, !first, !still { SlideMotion.roll(label, up: up) }
    }

    static func width(_ text: String, _ font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    static func text(_ string: String, _ font: UIFont, _ colour: UIColor) -> NSMutableAttributedString {
        NSMutableAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour])
    }
}

/// Build 32: a see-through red pill over the keys it passes.
final class TintArt: SlideArt {
    override var pad: CGFloat { 0 }
    private let fill = CAShapeLayer()

    override init() {
        super.init()
        band(fill) { [unowned self] in outline($0) }
    }

    /// Round at both ends.
    override func outline(_ rect: CGRect) -> CGPath { SlideStyle.bandPath(rect, right: rect.height / 2) }

    override func draw(_ g: SlideGeometry, band: UIView) {
        fill.fillColor = g.colour(KeyboardLook.slideBand)
    }
}

/// A code diff: a red hairline round the keys, the words above as a deleted line, highlighted.
final class DiffArt: SlideArt {
    private static let line = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.17, green: 0.09, blue: 0.1, alpha: 1) : UIColor(red: 1, green: 0.92, blue: 0.914, alpha: 1) }
    private static let word = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor.systemRed.withAlphaComponent(0.42) : UIColor.systemRed.withAlphaComponent(0.22) }
    private let outline = CAShapeLayer()
    private let count = SlideArt.figure(SlideStyle.mono(15, .bold))

    override init() {
        super.init()
        outline.lineWidth = 1
        let corner = corner
        band(outline) { SlideStyle.bandPath($0.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5) }
        pill.back.backgroundColor = Self.line
        pill.back.layer.borderWidth = 1
        pill.head.addSubview(count)
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        outline.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.06))
        outline.strokeColor = g.colour(SlideStyle.red)
        pill.back.layer.borderColor = g.colour(SlideStyle.red.withAlphaComponent(0.4))
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), font = SlideStyle.mono(15)
        let figure = "\(SlideStyle.minus)\(g.words.count)"
        hold(g, lead: inset + Self.width(figure + "  ", SlideStyle.mono(15, .bold)), font: font) {
            Self.chip($0, font, .label, [.backgroundColor: Self.word])
        }
        if !g.words.isEmpty { set(count, figure, at: inset, height: height) }
    }
}

/// A terminal: a neon line round the keys, and above, a black pill with `rm …` and a blinking block cursor. Words are typed
/// into it; at the lift the cursor runs back over them, eating them letter by letter, and the neon goes out.
final class TerminalArt: SlideArt {
    private static let font = SlideStyle.mono(15, .medium)
    private let tube = SlideTube(), edge = SlideTube()
    private let prompt = UILabel(), cursor = UIView()

    override init() {
        super.init()
        under.addSublayer(tube.layer)
        wides = [(tube.layer, SlideTube.margin)]
        pill.back.backgroundColor = SlideStyle.panel
        pill.fit(edge.layer, margin: SlideTube.margin)
        edge.layer.opacity = 0.8
        prompt.attributedText = Self.text("rm", SlideStyle.mono(15), SlideStyle.neon.withAlphaComponent(0.6))
        pill.head.addSubview(prompt)
        cursor.backgroundColor = SlideStyle.neon
        cursor.layer.shadowColor = SlideStyle.neon.cgColor
        cursor.layer.shadowOpacity = 0.9
        cursor.layer.shadowRadius = 4
        cursor.layer.shadowOffset = .zero
        cursor.layer.shadowPath = CGPath(rect: CGRect(x: 0, y: 0, width: 9, height: 17), transform: nil)
        pill.addSubview(cursor)
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        let scale = g.traits.displayScale, height = bubbleHeight(g), inset = SlideBubble.inset(height)
        tube.fit(height: under.bounds.height, right: corner, scale: scale)
        edge.fit(height: height, right: height / 2, scale: scale)
        let change = hold(g, lead: inset + Self.width("rm ", Self.font), trail: 12, font: Self.font) {
            let chip = Self.chip($0, Self.font, SlideStyle.neon)
            chip.glow(SlideStyle.neon, radius: 5, scale: scale)
            return chip
        }
        guard !g.words.isEmpty, change.went > 0 || !change.came.isEmpty else { return }
        prompt.frame = SlidePill.line(inset, 30, in: height)
        cursor.frame = CGRect(x: pill.bounds.width - inset - 9, y: (height - 17) / 2, width: 9, height: 17)
        guard !still else { return }
        // Lit while something happens, blinking after, as cursors do.
        SlideMotion.loop(cursor.layer, SlideMotion.frames("opacity", [1, 1, 0, 0], at: [0, 0.5, 0.5, 1]), seconds: 1, key: "blink")
    }

    /// Typed: a block over the word gives its letters free one by one.
    override func arrive(_ chips: [SlideChip], _ g: SlideGeometry) {
        for (index, chip) in chips.enumerated() {
            let letters = max(1, chip.label.text?.count ?? 1), cover = chip.cover
            cover.backgroundColor = g.colour(SlideStyle.neon)
            cover.cornerRadius = 0
            cover.anchorPoint = CGPoint(x: 1, y: 0.5)
            cover.frame = CGRect(x: 0, y: (chip.bounds.height - 19) / 2, width: chip.bounds.width, height: 19)
            SlideMotion.play(cover, [SlideMotion.frames("transform.scale.x", (0...letters).map { 1 - CGFloat($0) / CGFloat(letters) }, steps: true),
                                     SlideMotion.frames("opacity", [1, 1])],
                             seconds: min(0.24, 0.08 + 0.022 * Double(letters)), delay: Double(index) * 0.05)
        }
    }

    override func destroy(_ g: SlideGeometry) -> TimeInterval {
        cursor.layer.removeAnimation(forKey: "blink")
        let inset = SlideBubble.inset(pill.bounds.height), cell = Self.width("m", Self.font)
        let run = max(cell, cursor.frame.minX - inset), letters = max(1, Int((run / cell).rounded()))
        let eating = min(0.32, 0.12 + 0.011 * Double(letters))
        // Where the cursor is, a whole letter at a time, faster and faster.
        let frames = 20
        let path = (0...frames).map { frame -> CGFloat in
            let share = pow(CGFloat(frame) / CGFloat(frames), 1.5)
            return frame == frames ? -run : -min(run, (share * CGFloat(letters)).rounded() * cell)
        }
        pill.eat(path, from: cursor.frame.minX, seconds: eating)
        SlideMotion.play(cursor.layer, [SlideMotion.frames("transform.translation.x", path, steps: true)], seconds: eating, hold: true)
        // Back at its prompt, and off.
        SlideMotion.play(pill.layer, [SlideMotion.frames("transform.scale.y", [1, 0.05]), SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.6, 1])],
                         seconds: 0.09, delay: eating + 0.02, hold: true, timing: SlideMotion.easeIn)
        SlideMotion.play(under, [SlideMotion.frames("opacity", [1, 0.25, 1, 0.15, 0.7, 0], at: [0, 0.16, 0.34, 0.5, 0.68, 1])],
                         seconds: 0.3, hold: true)
        key(g).swallow([], end: 0.26)
        return eating + 0.13
    }
}

/// A HUD: a dashed outline, a ruler under the row with a tick where each word goes (red once taken), and above
/// the key a ring filling toward the next word round the count, the words beside it, struck through.
final class HudArt: SlideArt {
    private let dashes = CAShapeLayer()
    private let ruler = CAShapeLayer(), rulerTaken = CAShapeLayer()
    private let badge = UIView(), track = CAShapeLayer(), ring = CAShapeLayer(), count = UILabel()

    override init() {
        super.init()
        dashes.fillColor = nil
        dashes.lineWidth = 1
        dashes.lineDashPattern = [3, 3]
        let corner = corner
        band(dashes) { SlideStyle.bandPath($0.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5) }
        for shape in [ruler, rulerTaken] {
            shape.fillColor = nil
            shape.lineCap = .round
            over.layer.addSublayer(shape)
        }
        loose = [ruler, rulerTaken]
        ruler.lineWidth = 1
        rulerTaken.lineWidth = 2
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = 3
            shape.lineCap = .round
            badge.layer.addSublayer(shape)
        }
        count.textAlignment = .center
        count.font = SlideStyle.mono(15, .bold)
        count.adjustsFontSizeToFitWidth = true   // two digits ("−11") get smaller, inside the ring
        count.minimumScaleFactor = 0.5
        count.baselineAdjustment = .alignCenters
        count.textColor = SlideStyle.red
        badge.addSubview(count)
        badge.backgroundColor = SlideStyle.face
        over.addSubview(badge)
        pill.back.backgroundColor = SlideStyle.face
        pill.back.layer.borderWidth = 1
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        dashes.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.7))
        // The ruler.
        let y = g.gapBelow
        let rest = UIBezierPath(), taken = UIBezierPath()
        let steps = g.steps(ahead: 6)
        for (index, x) in steps.enumerated() {
            let path = index < g.words.count ? taken : rest
            path.move(to: CGPoint(x: x, y: y - 4))
            path.addLine(to: CGPoint(x: x, y: y + 4))
        }
        rest.move(to: CGPoint(x: min(steps.last ?? g.fingerX, g.fingerX), y: y))
        rest.addLine(to: CGPoint(x: g.fingerX, y: y))
        taken.move(to: CGPoint(x: g.fingerX, y: y))
        taken.addLine(to: CGPoint(x: g.key.minX, y: y))
        ruler.strokeColor = g.onPanel(.secondaryLabel)
        rulerTaken.strokeColor = g.colour(SlideStyle.red)
        ruler.path = rest.cgPath
        rulerTaken.path = taken.cgPath
        // The ring.
        let size = bubbleHeight(g)
        badge.frame = CGRect(x: min(g.key.midX - size / 2, g.keyboard.maxX - 4 - size), y: bubbleBottom(g) - size,
                             width: size, height: size)
        badge.layer.cornerRadius = size / 2
        let circle = UIBezierPath(arcCenter: CGPoint(x: size / 2, y: size / 2), radius: size / 2 - 3,
                                  startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        track.path = circle
        ring.path = circle
        track.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.2))
        ring.strokeColor = g.colour(SlideStyle.red)
        ring.strokeEnd = g.progress
        count.frame = badge.bounds.insetBy(dx: 7, dy: 0)   // inside the ring's stroke (3 in, 3 wide), 2.5 clear
        count.text = "\(SlideStyle.minus)\(g.words.count)"
        // The words.
        pill.back.layer.borderColor = g.colour(.separator)
        let font = SlideStyle.mono(14)
        let change = hold(g, lead: SlideBubble.inset(size), right: badge.frame.minX - 6, font: font) {
            Self.chip($0, font, .secondaryLabel)
        }
        for (index, chip) in change.came.enumerated() {
            let strike = CALayer()
            strike.backgroundColor = g.colour(SlideStyle.red)
            strike.anchorPoint = CGPoint(x: 0, y: 0.5)
            strike.frame = CGRect(x: 0, y: size / 2, width: chip.bounds.width, height: 1.5)
            chip.layer.addSublayer(strike)
            guard !still else { continue }
            SlideMotion.play(strike, [SlideMotion.frames("transform.scale.x", [0, 1])], seconds: 0.16, delay: 0.1 + Double(index) * 0.045,
                             timing: SlideMotion.easeOut)
        }
        if !still, !change.came.isEmpty {
            SlideMotion.play(badge.layer, [SlideMotion.frames("transform.scale", [1.16, 1])], seconds: 0.2, timing: SlideMotion.easeOut, key: "beat")
        }
    }

    override func destroy(_ g: SlideGeometry) -> TimeInterval {
        let away = CGPoint(x: g.key.midX - badge.layer.position.x, y: g.key.midY - badge.layer.position.y)
        SlideMotion.play(badge.layer, SlideMotion.pulled(away, width: 0.3, height: 0.3), seconds: 0.18, hold: true)
        return super.destroy(g)
    }
}

/// Vim: the keys highlighted and underlined like a visual selection; above, a statusline: the mode, the command
/// (`d2b`, delete two words back) and the words.
final class VimArt: SlideArt {
    private static let bar = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.12, alpha: 1) : UIColor(white: 0.95, alpha: 1) }
    private let highlight = CAShapeLayer(), underline = CAShapeLayer()
    private let mode = UILabel(), command = SlideArt.figure(SlideStyle.mono(15, .bold), .label)

    override init() {
        super.init()
        let corner = corner
        band(highlight) { SlideStyle.bandPath($0, right: corner) }
        underline.fillColor = nil
        underline.lineWidth = 2.5
        underline.lineCap = .round
        over.layer.addSublayer(underline)
        mode.text = "DEL"
        mode.font = SlideStyle.mono(12, .bold)
        mode.textColor = .white
        mode.textAlignment = .center
        mode.backgroundColor = SlideStyle.red
        mode.clipsToBounds = true
        pill.back.backgroundColor = Self.bar
        pill.back.layer.borderWidth = 1
        pill.head.addSubview(mode)
        pill.head.addSubview(command)
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        highlight.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.16))
        underline.strokeColor = g.colour(SlideStyle.red)
        let line = UIBezierPath()
        line.move(to: CGPoint(x: g.left + 4, y: g.gapBelow))
        line.addLine(to: CGPoint(x: g.key.maxX - 4, y: g.gapBelow))
        underline.path = line.cgPath
        pill.back.layer.borderColor = g.colour(.separator)
        let height = bubbleHeight(g), modeWidth: CGFloat = 42, start = 5 + modeWidth + 9, font = SlideStyle.mono(15)
        let typed = "d\(g.words.count)b"
        hold(g, lead: start + Self.width(typed + "  ", SlideStyle.mono(15, .bold)), font: font) { Self.chip($0, font, .secondaryLabel) }
        guard !g.words.isEmpty else { return }
        mode.frame = CGRect(x: 5, y: 5, width: modeWidth, height: height - 10)
        mode.layer.cornerRadius = (height - 10) / 2
        set(command, typed, at: start, height: height)
    }

    override func home(_ g: SlideGeometry, seconds: Double) { runIn(underline, seconds) }
}

/// A stack: red behind the keys it passes; each word taken falls on a stack of frames above the key, the last on
/// top; sliding back pops them. At the lift the key swallows the frames one after another, from the top.
final class StackArt: SlideArt {
    override var behindKeys: Bool { true }
    private let fill = CAShapeLayer()
    /// The stack's frame: the rows sit on it, so the keys under them don't show between.
    private let panel = UIView()
    /// By the word's place in the order taken.
    private var rows: [Int: SlideBubble] = [:]
    /// "… +2": the words under those that fit.
    private var more: SlideBubble?
    private var laidOut: (words: [String], key: CGRect, keyboard: CGRect, style: UIUserInterfaceStyle)?
    /// The rows from the bottom up.
    private var pile: [SlideBubble] = []

    override init() {
        super.init()
        let corner = corner
        band(fill) { SlideStyle.bandPath($0, right: corner) }
        panel.backgroundColor = SlideStyle.face
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 1
        panel.isHidden = true
        over.addSubview(panel)
    }

    private func row() -> SlideBubble {
        let row = SlideBubble()
        row.layer.borderWidth = 1
        return row
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        fill.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.3))
        // The stack changes with the words (or the key, the keyboard, light or dark), not with every move.
        let state = (words: g.words, key: g.key, keyboard: g.keyboard, style: g.traits.userInterfaceStyle)
        if let last = laidOut, last == state { return }
        let was = laidOut?.words.count ?? 0
        laidOut = state
        let n = g.words.count
        let height = round(g.key.height * 0.6), gap: CGFloat = 3, edge: CGFloat = 4, bottom = bubbleBottom(g) - edge
        let room = max(1, Int((bottom - edge - g.keyboard.minY - 2 + gap) / (height + gap)))
        // Bottom first: every word if they fit, else "… +k" under the newest that do.
        let first = n <= room ? 0 : n - (room - 1)
        let texts = (first..<max(first, n)).map { index in
            Self.text("[\(index)] \(SlideGeometry.oneLine(g.words[index]))",   // a line break taken alone: "↵"
                      SlideStyle.mono(13, index == n - 1 ? .bold : .regular), index == n - 1 ? .white : .label)
        }
        let rest = first > 0 ? Self.text("\u{2026} +\(first)", SlideStyle.mono(13), .secondaryLabel) : nil
        let widest = (texts + [rest].compactMap { $0 }).map { ceil($0.size().width) }.max() ?? 0
        let width = min(g.keyboard.width - 12 - 2 * edge, widest + 2 * SlideBubble.inset(height))
        // Its right edge over the band's, kept on the keyboard (the split halves reach nearer its edge).
        let right = min(g.key.maxX + pad, g.keyboard.maxX - 4) - edge
        pile = []

        /// `text` in `row`, `place` rows up; where it was before, for moving it from there.
        func put(_ row: SlideBubble, _ text: NSAttributedString, _ place: Int, top: Bool) {
            let old = row.superview == nil ? nil : row.frame
            row.backgroundColor = top ? SlideStyle.red : SlideStyle.face
            if !top { row.layer.removeAnimation(forKey: "lit") }
            row.layer.borderColor = g.colour(top ? SlideStyle.red : SlideStyle.red.withAlphaComponent(0.45))
            row.place(text, right: right, bottom: bottom - CGFloat(place) * (height + gap),
                      height: height, minX: right - width, maxX: right)
            row.frame.origin.x = right - width
            row.frame.size.width = width
            pile.append(row)
            guard !still, let old else { return }
            let wider = width - old.width
            SlideMotion.settle(row.layer, "position.x", from: wider / 2, bounce: 0.1)
            SlideMotion.settle(row.layer, "bounds.size.width", from: -wider, bounce: 0.1)
            SlideMotion.settle(row.layer, "position.y", from: old.midY - row.frame.midY, bounce: 0.1)
        }
        if let rest {
            let row = more ?? self.row()
            put(row, rest, 0, top: false)
            if more == nil { over.insertSubview(row, aboveSubview: panel) }
            more = row
        } else {
            more?.removeFromSuperview()
            more = nil
        }
        for (place, index) in (first..<max(first, n)).enumerated() {
            let made = rows[index] == nil, row = rows[index] ?? self.row()
            put(row, texts[place], place + (first > 0 ? 1 : 0), top: index == n - 1)
            guard made else { continue }
            rows[index] = row
            index >= was ? over.addSubview(row) : over.insertSubview(row, aboveSubview: more ?? panel)
        }
        // The frame round them.
        let tall = CGFloat(pile.count) * (height + gap) - gap + 2 * edge, old = panel.isHidden ? nil : panel.frame
        panel.isHidden = pile.isEmpty
        if !pile.isEmpty {
            panel.frame = CGRect(x: right - width - edge, y: bottom + edge - tall, width: width + 2 * edge, height: tall)
            panel.layer.cornerRadius = height / 2 + edge
            panel.layer.borderColor = g.colour(.separator)
        }
        // Words under those that fit, and words put back.
        for (index, row) in rows where index < first || index >= n {
            rows[index] = nil
            guard !still, index >= n else { row.removeFromSuperview(); continue }
            row.alpha = 0
            CATransaction.begin()
            CATransaction.setCompletionBlock { row.removeFromSuperview() }
            SlideMotion.play(row.layer, [SlideMotion.frames("transform.translation.y", [0, -30]), SlideMotion.frames("transform.rotation.z", [0, 0.1]),
                                         SlideMotion.frames("opacity", [1, 0.9, 0], at: [0, 0.4, 1])], seconds: 0.2, timing: SlideMotion.easeOut)
            CATransaction.commit()
        }
        guard !still else { return }
        if let old, !panel.isHidden {
            for (path, from) in [("bounds.size.height", old.height - panel.frame.height), ("position.y", old.midY - panel.frame.midY),
                                 ("bounds.size.width", old.width - panel.frame.width), ("position.x", old.midX - panel.frame.midX)] {
                SlideMotion.settle(panel.layer, path, from: from, bounce: 0.1)
            }
        } else if !panel.isHidden {
            SlideMotion.play(panel.layer, [SlideMotion.frames("opacity", [0, 1])], seconds: 0.1)
        }
        if n > was { land(from: max(first, was), to: n, red: g.colour(SlideStyle.red)) }
    }

    /// Frames fall on the stack, one after another; each hits it, and it gives a little.
    private func land(from first: Int, to n: Int, red: CGColor) {
        let fall = 0.13
        for (order, index) in (first..<n).enumerated() {
            guard let row = rows[index] else { continue }
            let delay = Double(order) * 0.055
            SlideMotion.play(row.layer, [SlideMotion.frames("transform.translation.y", [-40, 0], timing: SlideMotion.easeIn),
                                         SlideMotion.frames("opacity", [0, 1, 1], at: [0, 0.35, 1])], seconds: fall, delay: delay)
            // The top one lit as it hits (not white: its letters are).
            if index == n - 1 {
                SlideMotion.play(row.layer, [SlideMotion.frames("backgroundColor", [UIColor(red: 1, green: 0.62, blue: 0.58, alpha: 1).cgColor, red])],
                                 seconds: 0.2, delay: delay + fall, unseen: true, timing: SlideMotion.easeOut, key: "lit")
            }
            for under in pile.prefix { $0 !== row }.map(\.layer) + [panel.layer, row.layer] {
                let hit = SlideMotion.frames("transform.translation.y", [0, 4, -1.5, 0], at: [0, 0.25, 0.65, 1], timing: SlideMotion.easeOut, added: true)
                SlideMotion.play(under, [hit], seconds: 0.24, delay: delay + fall)
            }
        }
    }

    override func destroy(_ g: SlideGeometry) -> TimeInterval {
        let apart = 0.055, fall = 0.17, middle = CGPoint(x: g.key.midX, y: g.key.midY)
        for (order, row) in pile.reversed().enumerated() {
            let away = CGPoint(x: middle.x - row.layer.position.x, y: middle.y - row.layer.position.y)
            SlideMotion.play(row.layer, SlideMotion.pulled(away, width: min(1, 26 / max(row.bounds.width, 1)), height: 0.5),
                             seconds: fall, delay: Double(order) * apart, hold: true)
        }
        // The frame goes down after them, a row at a time, once the row is out of it.
        let swallowed = Double(max(0, pile.count - 1)) * apart + fall
        let heights = pile.indices.reversed().map { place -> CGFloat in panel.frame.maxY - pile[place].frame.minY + 4 }
        let less = (heights + [panel.layer.cornerRadius * 2]).map { $0 - panel.frame.height }
        SlideMotion.play(panel.layer, [SlideMotion.frames("bounds.size.height", less, added: true),
                                       SlideMotion.frames("position.y", less.map { -$0 / 2 }, added: true),
                                       SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.75, 1])],
                         seconds: Double(pile.count) * apart, delay: 0.09, hold: true)
        snap(min(0.24, swallowed))
        key(g).swallow((0..<pile.count).map { Double($0) * apart + fall - 0.05 }, end: swallowed + 0.2)
        return swallowed + 0.22
    }
}

/// A design tool's redline: the keys it passes selected (a hairline box with round handles), the words as the
/// selection's name over it, and the slide measured in points under the row.
final class RedlineArt: SlideArt {
    override var pad: CGFloat { 3 }
    private let box = CAShapeLayer(), handles = CAShapeLayer(), dimension = CAShapeLayer()
    private let name = SlideBubble(), size = SlideBubble()

    override init() {
        super.init()
        box.fillColor = nil
        box.lineWidth = 1
        handles.lineWidth = 1.5
        let corner = corner
        band(box) { SlideStyle.bandPath($0.insetBy(dx: 0.5, dy: 0.5), left: corner, right: corner) }
        band(handles) { rect in
            let rect = rect.insetBy(dx: 0.5, dy: 0.5), dots = UIBezierPath()
            for point in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                          CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)] {
                dots.append(UIBezierPath(ovalIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)))
            }
            return dots.cgPath
        }
        dimension.fillColor = nil
        dimension.lineWidth = 1
        over.layer.addSublayer(dimension)
        name.backgroundColor = SlideStyle.red
        name.clipsToBounds = true   // the words are cut to the tag while it grows
        size.backgroundColor = SlideStyle.red
        over.addSubview(name)
        over.addSubview(size)
        loose = [dimension, size.layer]
    }

    /// A box: the same corners at both ends.
    override func outline(_ rect: CGRect) -> CGPath { SlideStyle.bandPath(rect, left: corner, right: corner) }

    override func draw(_ g: SlideGeometry, band: UIView) {
        box.strokeColor = g.colour(SlideStyle.red)
        handles.fillColor = g.colour(SlideStyle.face)
        handles.strokeColor = g.colour(SlideStyle.red)
        // The measure, under the row: from where the finger is to where it landed.
        let y = g.gapBelow, to = max(g.origin, g.fingerX)
        let line = UIBezierPath()
        line.move(to: CGPoint(x: g.fingerX, y: y))
        line.addLine(to: CGPoint(x: to, y: y))
        for x in [g.fingerX, to] {
            line.move(to: CGPoint(x: x, y: y - 4))
            line.addLine(to: CGPoint(x: x, y: y + 4))
        }
        dimension.strokeColor = g.colour(SlideStyle.red)
        dimension.path = line.cgPath
        let points = Self.text("\(Int((to - g.fingerX).rounded())) pt", SlideStyle.mono(11, .medium), .white)
        let tag: CGFloat = 17
        size.place(points, right: nil, left: (g.fingerX + to) / 2 - 24, bottom: y + tag / 2, height: tag,
                   minX: g.keyboard.minX + 4, maxX: g.keyboard.maxX - 4)
        size.frame.origin.x = max(g.keyboard.minX + 4, min((g.fingerX + to - size.frame.width) / 2,
                                                          g.keyboard.maxX - 4 - size.frame.width))
        // The name: the words, over the box's left end.
        guard !g.words.isEmpty else { return name.isHidden = true }
        let shown = !name.isHidden && name.superview != nil && name.bounds.width > 0, old = name.bounds.width
        name.isHidden = false
        name.place(Self.text(g.text, SlideStyle.mono(12, .medium), .white), left: band.frame.minX,
                   bottom: band.frame.minY - 5, height: round(g.key.height * 0.55), minX: g.keyboard.minX + 4,
                   maxX: g.keyboard.maxX - 4)
        guard !still, name.bounds.width != old else { return }
        // Its right end out with the words (its left end is the finger's).
        SlideMotion.settle(name.layer, "bounds.size.width", from: shown ? old - name.bounds.width : -name.bounds.width / 2)
        SlideMotion.settle(name.layer, "position.x", from: (shown ? old - name.bounds.width : -name.bounds.width / 2) / 2)
    }

    override func destroy(_ g: SlideGeometry) -> TimeInterval {
        // The tag is a block already: only its words have to go.
        SlideMotion.play(name.label.layer, [SlideMotion.frames("opacity", [1, 0])], seconds: 0.07, hold: true)
        let away = CGPoint(x: g.key.midX - name.layer.position.x, y: g.key.midY - name.layer.position.y)
        SlideMotion.play(name.layer, SlideMotion.pulled(away, width: min(1, 24 / max(name.bounds.width, 1)), height: 0.4),
                         seconds: 0.24, delay: 0.04, hold: true)
        snap(0.18)
        key(g).swallow([0.12, 0.25], end: 0.42)
        return 0.44
    }
}

/// A hex dump: viewfinder corners round the keys it passes, and above, the bytes taken (UTF-8) in hex.
final class HexArt: SlideArt {
    private let corners = CAShapeLayer()
    private let count = SlideArt.figure(SlideStyle.mono(13, .bold)), rule = SlideArt.figure(SlideStyle.mono(13), .tertiaryLabel)

    override init() {
        super.init()
        corners.fillColor = nil
        corners.lineWidth = 2
        corners.lineCap = .round
        corners.lineJoin = .round
        let corner = corner
        band(corners) { SlideStyle.cornerMarks($0.insetBy(dx: 1, dy: 1), radius: corner - 1, arm: min(10, $0.height * 0.26)) }
        pill.back.backgroundColor = SlideStyle.face
        pill.back.layer.borderWidth = 1
        pill.head.addSubview(count)
        pill.head.addSubview(rule)
        rule.text = "\u{2502}"
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        corners.strokeColor = g.colour(SlideStyle.red)
        pill.back.layer.borderColor = g.colour(.separator)
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), font = SlideStyle.mono(13), cell = Self.width(" ", font)
        let size = "\(g.words.reduce(0) { $0 + $1.utf8.count })B", from = inset + Self.width(size + " ", SlideStyle.mono(13, .bold))
        hold(g, lead: from + 2 * cell, font: font) { word in
            // A line break is its byte, 0A.
            let bytes = Array(word.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            let chip = SlideChip(Self.text(bytes, font, .label))
            chip.apart = true
            return chip
        }
        guard !g.words.isEmpty else { return }
        set(count, size, at: inset, height: height)
        rule.frame = SlidePill.line(from, cell + 1, in: height)
    }

    /// Overwritten with zeros, byte after byte, as a disk is wiped.
    override func blot(_ g: SlideGeometry) -> Double {
        let seen = pill.seen, apart = 0.06 / Double(max(1, seen.count))
        for (index, chip) in seen.enumerated() {
            let bytes = ((chip.label.text?.count ?? 0) + 1) / 3
            guard bytes > 0 else { continue }
            let zeros = UILabel(frame: chip.label.frame), wiped = CALayer()
            zeros.attributedText = Self.text(Array(repeating: "00", count: bytes).joined(separator: " "), SlideStyle.mono(13), SlideStyle.red)
            zeros.backgroundColor = SlideStyle.face
            wiped.backgroundColor = UIColor.black.cgColor
            wiped.anchorPoint = CGPoint(x: 0, y: 0.5)
            wiped.frame = zeros.bounds
            zeros.layer.mask = wiped
            chip.addSubview(zeros)
            SlideMotion.play(wiped, [SlideMotion.frames("transform.scale.x", (0...bytes).map { CGFloat($0) / CGFloat(bytes) }, steps: true)],
                             seconds: 0.08, delay: Double(index) * apart, hold: true)
        }
        return 0.16
    }
}

/// Python: square brackets round the keys it passes, and above, `del words[-2:]  # vive, amén.`
final class CodeArt: SlideArt {
    private static let editor = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.118, green: 0.118, blue: 0.13, alpha: 1) : .white }
    private let tint = CAShapeLayer(), brackets = CAShapeLayer()
    private let start = UILabel(), count = SlideArt.figure(SlideStyle.mono(14, .bold)), end = UILabel()

    override init() {
        super.init()
        brackets.fillColor = nil
        brackets.lineWidth = 2
        brackets.lineCap = .round
        brackets.lineJoin = .round
        band(tint) { CGPath(rect: $0.insetBy(dx: 1, dy: 1), transform: nil) }
        band(brackets) {
            let rect = $0.insetBy(dx: 1, dy: 1), serif: CGFloat = 7, path = UIBezierPath()
            path.move(to: CGPoint(x: rect.minX + serif, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + serif, y: rect.maxY))
            path.move(to: CGPoint(x: rect.maxX - serif, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX - serif, y: rect.maxY))
            return path.cgPath
        }
        pill.back.backgroundColor = Self.editor
        pill.back.layer.borderWidth = 1
        let font = SlideStyle.mono(14)
        let text = Self.text("del", SlideStyle.mono(14, .bold), SlideStyle.red)
        text.append(Self.text(" words[", font, .label))
        start.attributedText = text
        let close = Self.text(":]", font, .label)
        close.append(Self.text("  #", font, .secondaryLabel))
        end.attributedText = close
        [start, count, end].forEach(pill.head.addSubview)
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        tint.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.06))
        brackets.strokeColor = g.colour(SlideStyle.red)
        pill.back.layer.borderColor = g.colour(.separator)
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), font = SlideStyle.mono(14)
        let figure = "-\(g.words.count)", from = inset + ceil(start.intrinsicContentSize.width)
        let close = from + ceil(Self.width(figure, SlideStyle.mono(14, .bold)))
        hold(g, lead: close + ceil(end.intrinsicContentSize.width) + Self.width(" ", font), font: font) { Self.chip($0, font, .secondaryLabel) }
        guard !g.words.isEmpty else { return }
        start.frame = SlidePill.line(inset, from - inset, in: height)
        set(count, figure, at: from, height: height)
        end.frame = SlidePill.line(close, ceil(end.intrinsicContentSize.width), in: height)
    }
}

/// A Mac power user's: each key it passes outlined, and above, the shortcut that deletes a word (⌥⌫) times the
/// words, and the words. The two keycaps go down once for each word.
final class KeycapsArt: SlideArt {
    private let outlines = CAShapeLayer()
    private let caps = [UIImageView(), UIImageView()], times = SlideArt.figure(SlideStyle.mono(14, .bold))
    private var drawn: UIUserInterfaceStyle?

    override init() {
        super.init()
        outlines.fillColor = nil
        outlines.lineWidth = 1.5
        over.layer.addSublayer(outlines)
        pill.back.backgroundColor = SlideStyle.face
        pill.back.layer.borderWidth = 1
        caps.forEach(pill.head.addSubview)
        pill.head.addSubview(times)
    }

    /// The two keycaps, drawn once (for light or dark), not for each slide.
    private static var made: (style: UIUserInterfaceStyle, caps: [UIImage])?
    private static func made(_ traits: UITraitCollection) -> [UIImage] {
        if let made, made.style == traits.userInterfaceStyle { return made.caps }
        let caps = ["\u{2325}", "\u{232B}"].map { cap($0, traits) }
        made = (traits.userInterfaceStyle, caps)
        return caps
    }

    /// A small keycap (a pill) with `glyph` on it, in the light or dark look.
    private static func cap(_ glyph: String, _ traits: UITraitCollection) -> UIImage {
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        let label = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: UIColor.label.resolvedColor(with: traits)])
        let size = CGSize(width: max(26, ceil(label.size().width) + 14), height: 22)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let pill = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 10.5)
            UIColor.tertiarySystemFill.resolvedColor(with: traits).setFill()
            pill.fill()
            UIColor.separator.resolvedColor(with: traits).setStroke()
            pill.lineWidth = 1
            pill.stroke()
            label.draw(at: CGPoint(x: (size.width - label.size().width) / 2, y: (size.height - label.size().height) / 2))
        }
        return image
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        let path = UIBezierPath()
        for rect in g.passed + [g.key] {
            path.append(UIBezierPath(roundedRect: rect.insetBy(dx: -2.5, dy: -2.5), cornerRadius: KeyboardLook.cornerRadius + 2.5))
        }
        outlines.strokeColor = g.colour(SlideStyle.red)
        outlines.path = path.cgPath
        guard !g.words.isEmpty else { _ = hold(g, lead: 0, font: SlideStyle.mono(14)) { Self.chip($0, SlideStyle.mono(14), .label) }; return }
        if drawn != g.traits.userInterfaceStyle {
            drawn = g.traits.userInterfaceStyle
            for (view, image) in zip(caps, Self.made(g.traits)) { view.image = image }
        }
        pill.back.layer.borderColor = g.colour(.separator)
        let height = bubbleHeight(g), font = SlideStyle.mono(14), figure = "\u{00D7}\(g.words.count)"
        var x = SlideBubble.inset(height)
        for view in caps {
            let size = view.image?.size ?? .zero
            view.bounds = CGRect(origin: .zero, size: size)
            view.center = CGPoint(x: x + size.width / 2, y: height / 2)
            x += size.width + 4
        }
        let change = hold(g, lead: x + Self.width(figure + "  ", SlideStyle.mono(14, .bold)), font: font) { Self.chip($0, font, .secondaryLabel) }
        set(times, figure, at: x, height: height)
        guard !still, !change.came.isEmpty else { return }
        press()
    }

    private func press() {
        for view in caps {
            SlideMotion.play(view.layer, [SlideMotion.frames("transform.scale", [1, 0.78, 1.06, 1], at: [0, 0.3, 0.7, 1])], seconds: 0.2, key: "press")
        }
    }

    /// The shortcut pressed once more.
    override func blot(_ g: SlideGeometry) -> Double {
        press()
        return super.blot(g)
    }

    /// The outlines go one after another, toward the key.
    override func home(_ g: SlideGeometry, seconds: Double) {
        let left = CALayer()
        left.backgroundColor = UIColor.black.cgColor
        left.frame = CGRect(x: g.left - 6, y: 0, width: g.keyboard.width, height: g.keyboard.height)
        outlines.mask = left
        SlideMotion.play(left, [SlideMotion.frames("transform.translation.x", [0, g.key.maxX - g.left + 12])], seconds: seconds, hold: true,
                         timing: SlideMotion.easeIn)
    }
}

/// A command line's progress: the steps marked on the band; above, a spinner (`|/-\`), a bar of blocks filling toward the
/// next word, the count and the words. At the lift the bar runs full, goes on across the pill, and what it passes blows
/// away in blocks.
final class ProgressArt: SlideArt {
    private static let blocks = 10
    private let outline = CAShapeLayer(), marks = CAShapeLayer(), marksTaken = CAShapeLayer()
    private let spinner = CALayer(), count = SlideArt.figure(SlideStyle.mono(14, .bold))
    private let bar = (0..<blocks).map { _ in CALayer() }
    private var lit = 0
    private var barStart: CGFloat = 0

    override init() {
        super.init()
        outline.lineWidth = 1
        let corner = corner
        band(outline) { SlideStyle.bandPath($0.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5) }
        marks.lineWidth = 1
        marksTaken.lineWidth = 1.5
        for shape in [marks, marksTaken] { under.addSublayer(shape) }
        loose = [marks, marksTaken]
        pill.back.backgroundColor = SlideStyle.face
        pill.back.layer.borderWidth = 1
        spinner.contentsRect = CGRect(x: 0, y: 0, width: 0.25, height: 1)
        pill.head.layer.addSublayer(spinner)
        for block in bar {
            block.cornerRadius = 1.4
            pill.head.layer.addSublayer(block)
        }
        pill.head.addSubview(count)
    }

    /// The spinner's four frames in a row, drawn once (for light or dark), not for each slide.
    private static var frames: (style: UIUserInterfaceStyle, scale: CGFloat, picture: CGImage?)?
    private static func frames(_ traits: UITraitCollection) -> CGImage? {
        let scale = max(1, traits.displayScale)
        if let frames, frames.style == traits.userInterfaceStyle, frames.scale == scale { return frames.picture }
        let size = CGSize(width: 16, height: 20), format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let picture = UIGraphicsImageRenderer(size: CGSize(width: size.width * 4, height: size.height), format: format).image { _ in
            for (index, glyph) in ["|", "/", "\u{2013}", "\\"].enumerated() {
                let text = Self.text(glyph, SlideStyle.mono(16, .bold), SlideStyle.red.resolvedColor(with: traits))
                let box = text.size()
                text.draw(at: CGPoint(x: size.width * (CGFloat(index) + 0.5) - box.width / 2, y: (size.height - box.height) / 2))
            }
        }.cgImage
        frames = (traits.userInterfaceStyle, scale, picture)
        return picture
    }

    private func turn(_ g: SlideGeometry) {
        guard spinner.contents == nil else { return }
        spinner.contentsScale = max(1, g.traits.displayScale)
        spinner.contents = Self.frames(g.traits)
        guard !still else { return }
        SlideMotion.loop(spinner, SlideMotion.frames("contentsRect", (0..<4).map {
            NSValue(cgRect: CGRect(x: CGFloat($0) / 4, y: 0, width: 0.25, height: 1))
        }, steps: true), seconds: 0.36, key: "spin")
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        outline.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.07))
        outline.strokeColor = g.colour(SlideStyle.red)
        let rest = UIBezierPath(), taken = UIBezierPath(), h = band.bounds.height
        for (index, x) in g.steps(ahead: 6).enumerated() {
            let bx = x - band.frame.minX
            guard bx > h / 2, bx < band.bounds.maxX - 4 else { continue }
            let path = index < g.words.count ? taken : rest
            path.move(to: CGPoint(x: bx, y: 0.5))
            path.addLine(to: CGPoint(x: bx, y: 6))
            path.move(to: CGPoint(x: bx, y: h - 6))
            path.addLine(to: CGPoint(x: bx, y: h - 0.5))
        }
        marks.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.4))
        marksTaken.strokeColor = g.colour(SlideStyle.red)
        marks.path = rest.cgPath
        marksTaken.path = taken.cgPath
        pill.back.layer.borderColor = g.colour(.separator)
        // The spinner and a bar filling toward the next word, then the count and the words.
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), font = SlideStyle.mono(14)
        let block = CGSize(width: 4.6, height: 12), step: CGFloat = 6.2
        barStart = inset + 10 + 8
        let from = barStart + step * CGFloat(Self.blocks) + 8, figure = "\(SlideStyle.minus)\(g.words.count)"
        let change = hold(g, lead: from + Self.width(figure + "  ", SlideStyle.mono(14, .bold)), font: font) { Self.chip($0, font, .label) }
        guard !g.words.isEmpty else { return }
        turn(g)
        set(count, figure, at: from, height: height)
        spinner.frame = CGRect(x: inset - 3, y: (height - 20) / 2, width: 16, height: 20)
        let now = min(Self.blocks, Int((g.progress * CGFloat(Self.blocks) + 0.35).rounded(.down)))
        let on = g.colour(SlideStyle.red), off = g.colour(.quaternaryLabel), beat = !change.came.isEmpty
        for (index, layer) in bar.enumerated() {
            layer.frame = CGRect(x: barStart + CGFloat(index) * step, y: (height - block.height) / 2, width: block.width, height: block.height)
            layer.backgroundColor = index < now ? on : off
            guard !still else { continue }
            if beat {
                // Full, and it starts again: the blocks go out one after another.
                let share = 0.35 + 0.05 * Double(index)
                SlideMotion.play(layer, [SlideMotion.frames("backgroundColor", [g.colour(Self.hot), on, on, index < now ? on : off], at: [0, 0.3, share, min(1, share + 0.15)]),
                                         SlideMotion.frames("transform.scale.y", [1.5, 1, 1], at: [0, 0.4, 1])], seconds: 0.16, key: "beat")
            } else if index >= lit, index < now {
                SlideMotion.play(layer, [SlideMotion.frames("backgroundColor", [g.colour(Self.hot), on]),
                                         SlideMotion.frames("transform.scale.y", [1.6, 1])], seconds: 0.2, timing: SlideMotion.easeOut, key: "pop")
            }
        }
        lit = now
    }

    /// Lit so hot it's nearly white (on light keys, deep red instead: white would vanish there).
    private static let hot = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.86, blue: 0.83, alpha: 1)
        : UIColor(red: 0.72, green: 0.05, blue: 0.05, alpha: 1) }

    /// A solid block the size of the word, which shrinks away from its letters.
    override func arrive(_ chips: [SlideChip], _ g: SlideGeometry) {
        for (index, chip) in chips.enumerated() {
            let cover = chip.cover
            cover.backgroundColor = g.colour(SlideStyle.red)
            cover.cornerRadius = 2
            cover.anchorPoint = CGPoint(x: 0, y: 0.5)
            cover.frame = CGRect(x: 0, y: (chip.bounds.height - 18) / 2, width: chip.bounds.width, height: 18)
            SlideMotion.play(cover, [SlideMotion.frames("transform.scale.x", [1, 1, 0], at: [0, 0.3, 1], timing: SlideMotion.easeIn),
                                     SlideMotion.frames("opacity", [1, 1])], seconds: 0.2, delay: Double(index) * 0.05)
        }
    }

    override func destroy(_ g: SlideGeometry) -> TimeInterval {
        let hot = g.colour(Self.hot), full = 0.08, sweep = 0.13 + 0.1 * Double(min(1, pill.bounds.width / 420))
        for (index, layer) in bar.enumerated() {
            SlideMotion.play(layer, [SlideMotion.frames("backgroundColor", [layer.backgroundColor ?? hot, hot]),
                                     SlideMotion.frames("transform.scale.y", [1, 1.5])],
                             seconds: 0.05, delay: Double(index) * full / Double(Self.blocks) * 0.5, hold: true)
        }
        // The edge that eats the pill, left to right.
        let wide = pill.bounds.width, path = (0...12).map { CGFloat(SlideBlocks.edge(Double($0) / 12)) * wide }
        let left = CALayer()
        left.backgroundColor = UIColor.black.cgColor
        left.frame = pill.bounds.insetBy(dx: 0, dy: -4)
        pill.layer.mask = left
        SlideMotion.play(left, [SlideMotion.frames("transform.translation.x", path)], seconds: sweep, delay: full, hold: true)
        let edge = CALayer()
        edge.backgroundColor = hot
        edge.cornerRadius = 1.5
        edge.shadowColor = SlideStyle.red.cgColor
        edge.shadowOpacity = 1
        edge.shadowRadius = 5
        edge.shadowOffset = .zero
        edge.frame = CGRect(x: pill.frame.minX - 1.5, y: pill.frame.minY - 3, width: 3, height: pill.bounds.height + 6)
        edge.opacity = 0
        over.layer.addSublayer(edge)
        SlideMotion.play(edge, [SlideMotion.frames("transform.translation.x", path), SlideMotion.frames("opacity", [0, 1, 1, 0], at: [0, 0.12, 0.9, 1])],
                         seconds: sweep, delay: full)
        let red = g.colour(SlideStyle.red)
        SlideBlocks.scatter(pill.frame, in: over.layer, start: full, sweep: sweep, colours: [red, red, red, hot], seed: UInt64(g.words.count))
        snap(sweep, delay: full)
        key(g).swallow([full + sweep - 0.04], end: full + sweep + 0.18)
        return full + sweep + SlideBlocks.life
    }
}

/// LEDs: the band a strip of red LEDs; above, the count on a dot-matrix display beside the words.
final class LedArt: SlideArt {
    /// 5 × 7 dot-matrix figures, a row a number (bit 4 the left dot).
    private static let figures: [Character: [UInt8]] = [
        "0": [14, 17, 19, 21, 25, 17, 14], "1": [4, 12, 4, 4, 4, 4, 14], "2": [14, 17, 1, 2, 4, 8, 31],
        "3": [31, 2, 4, 2, 1, 17, 14], "4": [2, 6, 10, 18, 31, 2, 2], "5": [31, 16, 30, 1, 1, 17, 14],
        "6": [6, 8, 16, 30, 17, 17, 14], "7": [31, 1, 2, 4, 8, 8, 8], "8": [14, 17, 17, 14, 17, 17, 14],
        "9": [14, 17, 17, 15, 1, 2, 12], "-": [0, 0, 0, 31, 0, 0, 0],
    ]
    private let glow = CAShapeLayer(), dots = CAShapeLayer()
    private let lit = CAShapeLayer(), unlit = CAShapeLayer()

    override init() {
        super.init()
        let corner = corner
        for shape in [glow, dots] {
            shape.fillColor = nil
            shape.lineCap = .round
            shape.lineDashPattern = [0, 7]
            band(shape) { SlideStyle.bandPath($0.insetBy(dx: 2, dy: 2), right: corner - 2) }
        }
        glow.lineWidth = 7
        dots.lineWidth = 3.2
        pill.back.backgroundColor = SlideStyle.panel
        pill.back.layer.borderWidth = 1
        pill.head.layer.addSublayer(unlit)
        pill.head.layer.addSublayer(lit)
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        glow.strokeColor = g.colour(SlideStyle.neon.withAlphaComponent(0.22))
        dots.strokeColor = g.colour(SlideStyle.neon)
        pill.back.layer.borderColor = g.colour(SlideStyle.neon.withAlphaComponent(0.35))
        let figures = Array("-\(g.words.count)")
        let step: CGFloat = 3.3, dot: CGFloat = 2.7
        let matrixWidth = CGFloat(figures.count * 6 - 1) * step
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), font = SlideStyle.mono(14, .medium)
        let change = hold(g, lead: inset + matrixWidth + 10, font: font) { Self.chip($0, font, SlideStyle.neon) }
        guard !g.words.isEmpty, change.went > 0 || !change.came.isEmpty else { return }
        let on = UIBezierPath(), off = UIBezierPath()
        let top = (height - 7 * step) / 2
        for (column, figure) in figures.enumerated() {
            let rows = Self.figures[figure] ?? Self.figures["-"]!
            for (row, bits) in rows.enumerated() {
                for dotIndex in 0..<5 {
                    let rect = CGRect(x: inset + CGFloat(column * 6 + dotIndex) * step + (step - dot) / 2,
                                      y: top + CGFloat(row) * step + (step - dot) / 2, width: dot, height: dot)
                    (bits >> (4 - dotIndex) & 1 == 1 ? on : off).append(UIBezierPath(ovalIn: rect))
                }
            }
        }
        lit.fillColor = g.colour(SlideStyle.neon)
        unlit.fillColor = g.colour(SlideStyle.neon.withAlphaComponent(0.14))
        lit.path = on.cgPath
        unlit.path = off.cgPath
        guard !still else { return }
        SlideMotion.play(lit, [SlideMotion.frames("opacity", [0.1, 1, 0.5, 1], at: [0, 0.3, 0.55, 1])], seconds: 0.2, key: "beat")
    }

    override var ink: UIColor { SlideStyle.neon }
    /// Its letters are the block's own red: a dim block, or they can't be read.
    override func arrive(_ chips: [SlideChip], _ g: SlideGeometry) { pill.arrive(chips, lit: g.colour(SlideStyle.neon.withAlphaComponent(0.35))) }
}

/// A circuit board: a trace under the row lit from the finger to the key, a via where each word goes (filled once
/// taken); above, the words on a chip with pins and a pin-1 dot.
final class CircuitArt: SlideArt {
    private let dead = CAShapeLayer(), live = CAShapeLayer(), vias = CAShapeLayer(), viasTaken = CAShapeLayer()
    private let probe = CAShapeLayer(), probeGlow = CAShapeLayer()
    private let pins = CAShapeLayer(), pinOne = CAShapeLayer()
    private let count = SlideArt.figure(SlideStyle.mono(13, .bold), SlideStyle.neon)

    override init() {
        super.init()
        for shape in [dead, live] {
            shape.fillColor = nil
            shape.lineCap = .round
            over.layer.addSublayer(shape)
        }
        dead.lineWidth = 2
        live.lineWidth = 2.5
        for shape in [vias, viasTaken, probeGlow, probe] { over.layer.addSublayer(shape) }
        loose = [dead, vias, viasTaken, probeGlow, probe]
        vias.lineWidth = 1.5
        viasTaken.lineWidth = 1.5
        pins.lineWidth = 1.5
        pins.fillColor = nil
        pill.layer.insertSublayer(pins, at: 0)
        pill.back.backgroundColor = SlideStyle.panel
        pill.head.layer.addSublayer(pinOne)
        pill.head.addSubview(count)
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        let y = g.gapBelow, steps = g.steps(ahead: 6)
        let off = UIBezierPath(), on = UIBezierPath()
        off.move(to: CGPoint(x: min(steps.last ?? g.fingerX, g.fingerX), y: y))
        off.addLine(to: CGPoint(x: g.fingerX, y: y))
        on.move(to: CGPoint(x: g.fingerX, y: y))
        on.addLine(to: CGPoint(x: g.key.midX, y: y))
        dead.strokeColor = g.onPanel(.tertiaryLabel)
        live.strokeColor = g.colour(SlideStyle.red)
        dead.path = off.cgPath
        live.path = on.cgPath
        let open = UIBezierPath(), filled = UIBezierPath()
        for (index, x) in steps.enumerated() {
            (index < g.words.count ? filled : open).append(UIBezierPath(ovalIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)))
        }
        vias.fillColor = g.onPanel(SlideStyle.face)
        vias.strokeColor = g.onPanel(.tertiaryLabel)
        viasTaken.fillColor = g.colour(SlideStyle.red)
        viasTaken.strokeColor = g.colour(SlideStyle.red)
        vias.path = open.cgPath
        viasTaken.path = filled.cgPath
        probe.fillColor = g.colour(SlideStyle.red)
        probe.path = UIBezierPath(ovalIn: CGRect(x: g.fingerX - 4.5, y: y - 4.5, width: 9, height: 9)).cgPath
        probeGlow.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.25))
        probeGlow.path = UIBezierPath(ovalIn: CGRect(x: g.fingerX - 8, y: y - 8, width: 16, height: 16)).cgPath
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), font = SlideStyle.mono(13)
        let figure = "DEL\(SlideStyle.minus)\(g.words.count)", had = pill.bounds.width
        let change = hold(g, lead: inset + 9 + Self.width(figure + "  ", SlideStyle.mono(13, .bold)), font: font) {
            Self.chip($0, font, UIColor(white: 0.86, alpha: 1))
        }
        guard !g.words.isEmpty, change.went > 0 || !change.came.isEmpty else { return }
        set(count, figure, at: inset + 9, height: height)
        // Pins from its right end on, so those there stay where they are as it grows.
        let legs = UIBezierPath(), w = pill.bounds.width
        var x = w - height / 2
        while x >= height / 2 {
            legs.move(to: CGPoint(x: x, y: -3.5))
            legs.addLine(to: CGPoint(x: x, y: 0))
            legs.move(to: CGPoint(x: x, y: height))
            legs.addLine(to: CGPoint(x: x, y: height + 3.5))
            x -= 7
        }
        pins.strokeColor = g.colour(UIColor(white: 0.62, alpha: 1))
        pins.path = legs.cgPath
        pinOne.fillColor = g.colour(SlideStyle.neon)
        pinOne.path = UIBezierPath(ovalIn: CGRect(x: inset - 2, y: height / 2 - 2.5, width: 5, height: 5)).cgPath
        guard !still, w > had else { return }
        SlideMotion.play(pins, [SlideMotion.frames("strokeEnd", [change.appeared ? 0 : had / w, 1])], seconds: 0.2, timing: SlideMotion.easeOut, key: "beat")
    }

    override var ink: UIColor { SlideStyle.neon }
    override func arrive(_ chips: [SlideChip], _ g: SlideGeometry) { pill.arrive(chips, lit: g.colour(SlideStyle.neon)) }

    /// Unplugged.
    override func blot(_ g: SlideGeometry) -> Double {
        SlideMotion.play(pins, [SlideMotion.frames("strokeEnd", [1, 0])], seconds: 0.1, hold: true, timing: SlideMotion.easeIn)
        return super.blot(g)
    }

    /// The lit trace is drawn into the key.
    override func home(_ g: SlideGeometry, seconds: Double) { runIn(live, seconds) }
}

/// A CRT: the band glows red with scanlines over the keys it passes; above, a phosphor screen with the words in
/// capitals, scanlines and a flicker. It switches on with the first word, each word tears the picture as it comes in, and
/// at the lift it's switched off: the picture falls into a bright line, the line into a dot.
final class CrtArt: SlideArt {
    private static let font = SlideStyle.mono(15, .bold)
    private static let redLines = SlideStyle.lines(UIColor.systemRed.withAlphaComponent(0.35), every: 3)
    private static let darkLines = SlideStyle.lines(UIColor.black.withAlphaComponent(0.45), every: 3)
    private let glow = CAShapeLayer(), fill = CAShapeLayer(), scan = CALayer(), scanMask = CAShapeLayer(), edge = CAShapeLayer()
    private let screenLines = CALayer(), bloom = CALayer()
    private let prompt = UILabel(), caret = UILabel()

    override init() {
        super.init()
        glow.fillColor = nil
        glow.lineWidth = 6
        edge.fillColor = nil
        edge.lineWidth = 1
        let corner = corner
        for layer in [glow, fill] { band(layer) { SlideStyle.bandPath($0.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5) } }
        scan.backgroundColor = UIColor(patternImage: Self.redLines).cgColor
        scan.mask = scanMask
        under.addSublayer(scan)
        loose = [scan]
        band(edge) { SlideStyle.bandPath($0.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5) }
        pill.back.backgroundColor = SlideStyle.panel
        prompt.attributedText = Self.text(">", Self.font, SlideStyle.neon)
        caret.attributedText = Self.text("_", Self.font, SlideStyle.neon)
        for label in [prompt, caret] { lamp(label) }
        pill.head.addSubview(prompt)
        pill.addSubview(caret)
        screenLines.backgroundColor = UIColor(patternImage: Self.darkLines).cgColor
        screenLines.masksToBounds = true
        bloom.opacity = 0
        bloom.masksToBounds = true
        pill.fit(screenLines, over: true)
        pill.fit(bloom, over: true)
    }

    private func lamp(_ label: UILabel) {
        label.layer.shadowColor = SlideStyle.neon.cgColor
        label.layer.shadowOpacity = 0.9
        label.layer.shadowRadius = 4
        label.layer.shadowOffset = .zero
    }

    override func draw(_ g: SlideGeometry, band: UIView) {
        glow.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.22))
        fill.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.08))
        edge.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.85))
        scan.frame = under.bounds
        scanMask.frame = scan.bounds
        scanMask.path = fill.path
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), scale = g.traits.displayScale
        let change = hold(g, lead: inset + Self.width("> ", Self.font), trail: Self.width("_", Self.font), font: Self.font) { word in
            let chip = SlideChip(Self.text(SlideGeometry.oneLine(word).uppercased(), Self.font, SlideStyle.neon))
            chip.glow(SlideStyle.neon, radius: 4, scale: scale)
            return chip
        }
        guard !g.words.isEmpty, change.went > 0 || !change.came.isEmpty else { return }
        bloom.backgroundColor = SlideStyle.neon.cgColor   // the phosphor's own red: a paler one over black turns brown
        for layer in [screenLines, bloom] { layer.cornerRadius = height / 2 }
        prompt.frame = SlidePill.line(inset, 12, in: height)
        caret.frame = SlidePill.line(pill.bounds.width - inset - ceil(Self.width("_", Self.font)), 12, in: height)
        guard !still else { return }
        SlideMotion.play(bloom, [SlideMotion.frames("opacity", [change.appeared ? 0.9 : 0.4, 0])], seconds: 0.26, timing: SlideMotion.easeOut, key: "beat")
        if pill.slot.layer.animation(forKey: "flicker") == nil {
            SlideMotion.loop(pill.slot.layer, SlideMotion.frames("opacity", [1, 0.84, 1, 0.93, 1], at: [0, 0.08, 0.16, 0.55, 1]), seconds: 0.45, key: "flicker")
        }
    }

    /// Switched on: a line opens into the picture.
    override func open(_ g: SlideGeometry) {
        SlideMotion.play(pill.layer, [SlideMotion.frames("transform.scale.y", [0.05, 0.05, 1.12, 1], at: [0, 0.2, 0.7, 1]),
                                      SlideMotion.frames("transform.scale.x", [0.3, 1, 1], at: [0, 0.3, 1])],
                         seconds: 0.22, timing: SlideMotion.easeOut)
    }

    /// The word comes in with its colours apart, and the picture tears sideways for a moment.
    override func arrive(_ chips: [SlideChip], _ g: SlideGeometry) {
        for (index, chip) in chips.enumerated() {
            let delay = Double(index) * 0.045
            for (colour, side) in [(UIColor(red: 0.1, green: 0.95, blue: 1, alpha: 1), CGFloat(1)), (UIColor(red: 1, green: 0.1, blue: 0.75, alpha: 1), -1)] {
                let ghost = UILabel(frame: chip.label.frame)
                ghost.attributedText = Self.text(chip.label.text ?? "", Self.font, colour)
                ghost.alpha = 0
                chip.insertSubview(ghost, belowSubview: chip.label)
                CATransaction.begin()
                CATransaction.setCompletionBlock { ghost.removeFromSuperview() }
                SlideMotion.play(ghost.layer, [SlideMotion.frames("transform.translation.x", [4, -2, 3, 1.5, 0].map { $0 * side }, steps: true),
                                               SlideMotion.frames("opacity", [0.95, 0.9, 0.8, 0], at: [0, 0.4, 0.75, 1])], seconds: 0.16, delay: delay)
                CATransaction.commit()
            }
            SlideMotion.play(chip.label.layer, [SlideMotion.frames("opacity", [0, 0.6, 0.2, 1], steps: true)], seconds: 0.12, delay: delay)
        }
        SlideMotion.play(pill.slot.layer, [SlideMotion.frames("transform.translation.x", [0, -4, 3, -1, 0], steps: true)], seconds: 0.15)
    }

    override func destroy(_ g: SlideGeometry) -> TimeInterval {
        let fall = 0.11
        // The two pictures fall into their lines…
        SlideMotion.play(pill.layer, [SlideMotion.frames("transform.scale.y", [1, 1.1, 0.03], at: [0, 0.25, 1]),
                                      SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.9, 1])], seconds: fall, hold: true, timing: SlideMotion.easeIn)
        // The phosphor's red swallows the words as the picture gets thinner; white-hot only at the very end (sooner, it's a
        // dusty pink).
        let red = SlideStyle.neon.cgColor
        SlideMotion.play(bloom, [SlideMotion.frames("opacity", [0, 0.8, 1], at: [0, 0.6, 1]),
                                 SlideMotion.frames("backgroundColor", [red, red, UIColor(red: 1, green: 0.72, blue: 0.68, alpha: 1).cgColor], at: [0, 0.85, 1])],
                         seconds: fall, hold: true)
        SlideMotion.play(under, [SlideMotion.frames("transform.scale.y", [1, 0.03]), SlideMotion.frames("opacity", [1, 1, 0], at: [0, 0.9, 1])],
                         seconds: fall, hold: true, timing: SlideMotion.easeIn)
        key(g).swallow([], end: 0.24)
        // … and the lines into a dot: the screen's own middle, and the key.
        let band = under.superlayer.map { CGRect(origin: $0.frame.origin, size: under.bounds.size) } ?? g.key
        let light = g.traits.userInterfaceStyle != .dark
        beam(over: pill.frame, to: pill.frame.midX, after: fall, light: light)
        beam(over: band, to: g.key.midX, after: fall, light: light)
        return 0.46
    }

    /// The line and the dot: white-hot, or on light keys (where white wouldn't show) a deep red.
    private struct Beam {
        let line, dot: CGImage?
        init(_ tone: Tone) {
            line = Paint.picture(CGSize(width: 60, height: 32), scale: 2) { x, y in
                let d = abs(y - 16), end = min(x, 60 - x)
                return tone((2.8 * exp(-(d * d) / 1.7) + 0.75 * exp(-d / 3.6)) * Paint.ramp(0, 24, end) * Paint.ramp(16, 9, d))
            }
            dot = Paint.glow(84, tone, core: 0.09, strength: 3, skirt: 0.62)
        }
        static let dark = Beam(Tone(0xFF3B30, hot: 0xFFFFFF)), light = Beam(Tone(0xFF3B30, hot: 0xB00014))
    }

    /// The bright line a picture leaves, drawn together into a dot at `x` that glows on for a moment.
    private func beam(over rect: CGRect, to x: CGFloat, after fall: Double, light: Bool) {
        let line = CALayer(), dot = CALayer(), shrink = 0.15, beam = light ? Beam.light : Beam.dark
        line.contents = beam.line
        line.contentsScale = 2
        line.contentsCenter = CGRect(x: 0.48, y: 0, width: 0.04, height: 1)
        line.frame = CGRect(x: rect.minX - 8, y: rect.midY - 16, width: rect.width + 16, height: 32)
        dot.contents = beam.dot
        dot.frame = CGRect(x: x - 42, y: rect.midY - 42, width: 84, height: 84)
        for layer in [line, dot] {
            layer.opacity = 0
            over.layer.addSublayer(layer)
        }
        let wide = line.bounds.width
        SlideMotion.play(line, [SlideMotion.frames("bounds.size.width", [wide, wide, 44], at: [0, 0.35, 1], timing: SlideMotion.easeIn),
                                SlideMotion.frames("position.x", [line.position.x, line.position.x, x], at: [0, 0.35, 1], timing: SlideMotion.easeIn),
                                SlideMotion.frames("opacity", [0, 1, 1, 0], at: [0, 0.15, 0.92, 1])], seconds: shrink + 0.07, delay: fall - 0.04)
        SlideMotion.play(dot, [SlideMotion.frames("opacity", [0, 1, 0.9, 0], at: [0, 0.2, 0.5, 1]),
                               SlideMotion.frames("transform.scale", [0.4, 1.1, 0.7, 0.2], at: [0, 0.2, 0.5, 1])], seconds: 0.2, delay: fall + shrink - 0.02)
    }
}

/// Build 32–33: what's drawn while delete slides, in the look picked. The view itself is the band, from the
/// finger to the key (under the key: over the keys it passes, or behind every key); `overlay`, framed like the
/// keyboard and put above every key, holds the rest.
final class DeleteSlideView: UIView {
    var look: DeleteSlideLook = .tint {
        didSet {
            guard look != oldValue else { return }
            clear()
            SlideTube.forget()
        }
    }
    let overlay = UIView()
    private var art: SlideArt?
    /// Beta 44: the last slide's, finishing by itself after the lift.
    private var leaving: SlideArt?
    static var reduceMotionForChecks: Bool?

    /// Drawn behind every key, not over the keys it passes.
    var sitsBehindKeys: Bool { current.behindKeys }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        overlay.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private var current: SlideArt {
        if let art { return art }
        let made: SlideArt
        switch look {
        case .tint: made = TintArt()
        case .diff: made = DiffArt()
        case .terminal: made = TerminalArt()
        case .hud: made = HudArt()
        case .vim: made = VimArt()
        case .stack: made = StackArt()
        case .redline: made = RedlineArt()
        case .hex: made = HexArt()
        case .code: made = CodeArt()
        case .keycaps: made = KeycapsArt()
        case .progress: made = ProgressArt()
        case .led: made = LedArt()
        case .circuit: made = CircuitArt()
        case .crt: made = CrtArt()
        }
        made.still = Self.reduceMotionForChecks ?? UIAccessibility.isReduceMotionEnabled
        art = made
        return made
    }

    /// Everything goes at once, a finish still playing too, and the words with it: before the next slide (each starts
    /// fresh: a stack from no words, a spinner from its first frame), and when the keyboard closes or its keys change.
    func clear() {
        leaving?.remove()
        leaving = nil
        art?.remove()
        art = nil
        removeFromSuperview()
        overlay.removeFromSuperview()
    }

    /// Lays the look out for the finger where `g` says.
    func update(_ g: SlideGeometry) {
        let art = current
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = g.band(pad: art.pad)
        overlay.frame = g.keyboard
        art.update(g, band: self, overlay: overlay)
        CATransaction.commit()
    }

    /// The finger lifted: the look finishes by itself (the words are destroyed, the band runs back into the key), then all it
    /// drew goes, the words with it.
    func finish() {
        guard let art, art.last != nil else { return clear() }
        self.art = nil
        leaving?.remove()
        leaving = art
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let seconds = art.finish()
        CATransaction.commit()
        drop(art, after: seconds)
    }

    /// A key was pressed while the last slide still finishes: out of its way.
    func hurry() {
        guard let leaving, leaving.over.layer.animation(forKey: "hurry") == nil else { return }
        for layer in [leaving.under, leaving.over.layer] {
            // From what's left of it: its finish may have faded it already.
            let left = layer.presentation()?.opacity ?? 1
            SlideMotion.play(layer, [SlideMotion.frames("opacity", [left, 0])], seconds: 0.1, hold: true, key: "hurry")
        }
        drop(leaving, after: 0.1)
    }

    private func drop(_ art: SlideArt, after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self, weak art] in
            guard let self, let art, self.leaving === art else { return }
            self.clear()
        }
    }

    /// Everything where it's going and nothing moving, for a picture that will be held (the app's tiles).
    func settle() { art?.settle() }
}
