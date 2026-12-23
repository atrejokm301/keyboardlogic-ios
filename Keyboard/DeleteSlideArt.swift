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
    var traits: UITraitCollection

    /// The band's left end: half a key's height left of the finger (never right of the key).
    var left: CGFloat { max(0, min(fingerX - key.height / 2, key.minX)) }
    /// The words as they read in the text, ends trimmed (line breaks kept).
    var raw: String { words.reversed().joined().trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The same for a one-line label: a line break shows as ↵ (else only the words before it would show).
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
    static func bandPath(_ rect: CGRect, right radius: CGFloat) -> CGPath {
        let r = rect.height / 2, q = min(max(radius, 0), r)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - q, y: rect.minY))
        path.addArc(withCenter: CGPoint(x: rect.maxX - q, y: rect.minY + q), radius: q, startAngle: -.pi / 2, endAngle: 0,
                    clockwise: true)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - q))
        path.addArc(withCenter: CGPoint(x: rect.maxX - q, y: rect.maxY - q), radius: q, startAngle: 0, endAngle: .pi / 2,
                    clockwise: true)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.midY), radius: r, startAngle: .pi / 2,
                    endAngle: 1.5 * .pi, clockwise: true)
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
@MainActor class SlideArt {
    /// How far the band reaches past the keys all round.
    var pad: CGFloat { 4 }
    /// Drawn behind every key, not over the keys it passes.
    var behindKeys: Bool { false }
    /// The band's corners at the key: the key's, `pad` out.
    var corner: CGFloat { KeyboardLook.cornerRadius + pad }
    let under = CALayer()
    let over = UIView()

    init() {
        over.isUserInteractionEnabled = false
    }

    func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        if under.superlayer !== band.layer { band.layer.addSublayer(under) }
        if over.superview !== overlay { overlay.addSubview(over) }
        under.frame = band.bounds
        over.frame = overlay.bounds
    }

    func remove() {
        under.removeFromSuperlayer()
        over.removeFromSuperview()
    }

    /// The usual bubble's height, and its bottom: over the row above delete's.
    func bubbleHeight(_ g: SlideGeometry) -> CGFloat { round(g.key.height * 0.82) }
    func bubbleBottom(_ g: SlideGeometry) -> CGFloat { g.key.minY - pad - 6 }

    /// Puts `bubble` up with `text`, its right edge over the band's.
    @discardableResult
    func show(_ bubble: SlideBubble, _ text: NSAttributedString, _ g: SlideGeometry, leftInset: CGFloat? = nil,
              trail: CGFloat = 0, right: CGFloat? = nil) -> CGRect {
        bubble.isHidden = false
        return bubble.place(text, right: right ?? g.key.maxX + pad, bottom: bubbleBottom(g), height: bubbleHeight(g),
                            minX: g.keyboard.minX + 8, maxX: min(g.keyboard.maxX - 4, right ?? .greatestFiniteMagnitude),
                            leftInset: leftInset, trail: trail)
    }

    func newBubble() -> SlideBubble {
        let bubble = SlideBubble()
        over.addSubview(bubble)
        return bubble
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
        under.addSublayer(fill)
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        fill.fillColor = g.colour(KeyboardLook.slideBand)
        fill.path = UIBezierPath(roundedRect: band.bounds, cornerRadius: band.bounds.height / 2).cgPath
    }
}

/// A code diff: a red hairline round the keys, the words above as a deleted line, highlighted.
final class DiffArt: SlideArt {
    private static let line = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.17, green: 0.09, blue: 0.1, alpha: 1) : UIColor(red: 1, green: 0.92, blue: 0.914, alpha: 1) }
    private static let word = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor.systemRed.withAlphaComponent(0.42) : UIColor.systemRed.withAlphaComponent(0.22) }
    private let outline = CAShapeLayer()
    private lazy var bubble = newBubble()

    override init() {
        super.init()
        outline.lineWidth = 1
        under.addSublayer(outline)
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        outline.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.06))
        outline.strokeColor = g.colour(SlideStyle.red)
        outline.path = SlideStyle.bandPath(band.bounds.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5)
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = Self.line
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(SlideStyle.red.withAlphaComponent(0.4))
        let text = Self.text("\(SlideStyle.minus)\(g.words.count)  ", SlideStyle.mono(15, .bold), SlideStyle.red)
        text.append(NSAttributedString(string: g.text, attributes: [.font: SlideStyle.mono(15),
                                                                    .foregroundColor: UIColor.label,
                                                                    .backgroundColor: Self.word]))
        show(bubble, text, g)
    }
}

/// A terminal: a neon hairline round the keys, and above, a black pill with `rm …` and a blinking block cursor.
final class TerminalArt: SlideArt {
    private let glowWide = CAShapeLayer(), glowNarrow = CAShapeLayer(), line = CAShapeLayer()
    private lazy var bubble = newBubble()
    private let cursor = UIView()

    override init() {
        super.init()
        for shape in [glowWide, glowNarrow, line] {
            shape.fillColor = nil
            under.addSublayer(shape)
        }
        cursor.backgroundColor = SlideStyle.neon
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let strokes: [(CAShapeLayer, CGFloat, CGFloat)] = [(glowWide, 8, 0.16), (glowNarrow, 4, 0.32), (line, 1.5, 1)]
        for (shape, width, alpha) in strokes {
            shape.lineWidth = width
            shape.strokeColor = g.colour(SlideStyle.neon.withAlphaComponent(alpha))
            shape.path = SlideStyle.bandPath(band.bounds.insetBy(dx: 0.75, dy: 0.75), right: corner - 0.75)
        }
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = SlideStyle.panel
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(SlideStyle.neon.withAlphaComponent(0.6))
        let text = Self.text("rm ", SlideStyle.mono(15), SlideStyle.neon.withAlphaComponent(0.55))
        text.append(Self.text(g.text, SlideStyle.mono(15, .medium), SlideStyle.neon))
        let shown = show(bubble, text, g, trail: 12)
        if cursor.superview !== bubble { bubble.addSubview(cursor) }
        cursor.frame = CGRect(x: shown.maxX + 3, y: (bubble.bounds.height - 17) / 2, width: 9, height: 17)
        if cursor.layer.animation(forKey: "blink") == nil {
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 1, 0, 0]
            blink.keyTimes = [0, 0.5, 0.5, 1]
            blink.duration = 1
            blink.repeatCount = .infinity
            cursor.layer.add(blink, forKey: "blink")
        }
    }
}

/// A HUD: a dashed outline, a ruler under the row with a tick where each word goes (red once taken), and above
/// the key a ring filling toward the next word round the count, the words beside it.
final class HudArt: SlideArt {
    private let dashes = CAShapeLayer()
    private let ruler = CAShapeLayer(), rulerTaken = CAShapeLayer()
    private let badge = UIView(), track = CAShapeLayer(), ring = CAShapeLayer(), count = UILabel()
    private lazy var bubble = newBubble()

    override init() {
        super.init()
        dashes.fillColor = nil
        dashes.lineWidth = 1
        dashes.lineDashPattern = [3, 3]
        under.addSublayer(dashes)
        for shape in [ruler, rulerTaken] {
            shape.fillColor = nil
            shape.lineCap = .round
            over.layer.addSublayer(shape)
        }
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
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        dashes.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.7))
        dashes.path = SlideStyle.bandPath(band.bounds.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5)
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
        ruler.strokeColor = g.colour(.secondaryLabel)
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
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = SlideStyle.face
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(.separator)
        let text = NSAttributedString(string: g.text, attributes: [
            .font: SlideStyle.mono(14), .foregroundColor: UIColor.secondaryLabel,
            .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: SlideStyle.red])
        show(bubble, text, g, right: badge.frame.minX - 6)
    }
}

/// Vim: the keys highlighted and underlined like a visual selection; above, a statusline: the mode, the command
/// (`d2b`, delete two words back) and the words.
final class VimArt: SlideArt {
    private static let bar = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.12, alpha: 1) : UIColor(white: 0.95, alpha: 1) }
    private let highlight = CAShapeLayer(), underline = CAShapeLayer()
    private lazy var bubble = newBubble()
    private let mode = UILabel()

    override init() {
        super.init()
        under.addSublayer(highlight)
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
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        highlight.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.16))
        highlight.path = SlideStyle.bandPath(band.bounds, right: corner)
        underline.strokeColor = g.colour(SlideStyle.red)
        let line = UIBezierPath()
        line.move(to: CGPoint(x: g.left + 4, y: g.gapBelow))
        line.addLine(to: CGPoint(x: g.key.maxX - 4, y: g.gapBelow))
        underline.path = line.cgPath
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = Self.bar
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(.separator)
        if mode.superview !== bubble { bubble.addSubview(mode) }
        let height = bubbleHeight(g), modeWidth: CGFloat = 42
        let text = Self.text("d\(g.words.count)b", SlideStyle.mono(15, .bold), .label)
        text.append(Self.text("  " + g.text, SlideStyle.mono(15), .secondaryLabel))
        show(bubble, text, g, leftInset: 5 + modeWidth + 9)
        mode.frame = CGRect(x: 5, y: 5, width: modeWidth, height: height - 10)
        mode.layer.cornerRadius = (height - 10) / 2
    }
}

/// A stack: red behind the keys it passes; each word taken pushed on a stack of frames above the key, the last on
/// top; sliding back pops them.
final class StackArt: SlideArt {
    override var behindKeys: Bool { true }
    private let fill = CAShapeLayer()
    /// The stack's frame: the rows sit on it, so the keys under them don't show between.
    private let panel = UIView()
    private var rows: [SlideBubble] = []
    private var shown = 0
    private var laidOut: (words: [String], key: CGRect, keyboard: CGRect, style: UIUserInterfaceStyle)?

    override init() {
        super.init()
        under.addSublayer(fill)
        panel.backgroundColor = SlideStyle.face
        panel.layer.cornerCurve = .continuous
        panel.layer.borderWidth = 1
        over.addSubview(panel)
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        fill.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.3))
        fill.path = SlideStyle.bandPath(band.bounds, right: corner)
        // The stack changes with the words (or the key, the keyboard, light or dark), not with every move.
        let state = (words: g.words, key: g.key, keyboard: g.keyboard, style: g.traits.userInterfaceStyle)
        if let last = laidOut, last == state { return }
        laidOut = state
        let n = g.words.count
        let height = round(g.key.height * 0.6), gap: CGFloat = 3, edge: CGFloat = 4, bottom = bubbleBottom(g) - edge
        let room = max(1, Int((bottom - edge - g.keyboard.minY - 2 + gap) / (height + gap)))
        // Bottom first: every word if they fit, else "… +k" under the newest that do.
        var items: [(text: String, top: Bool, more: Bool)] = []
        let first = n <= room ? 0 : n - (room - 1)
        if first > 0 { items.append(("\u{2026} +\(first)", false, true)) }
        for index in first..<n {
            let word = SlideGeometry.oneLine(g.words[index])   // a line break taken alone: "↵"
            items.append(("[\(index)] \(word)", index == n - 1, false))
        }
        while rows.count < items.count {
            let row = SlideBubble()
            row.layer.borderWidth = 1
            over.addSubview(row)
            rows.append(row)
        }
        let texts = items.map { item -> NSAttributedString in
            let colour: UIColor = item.top ? .white : item.more ? .secondaryLabel : .label
            return Self.text(item.text, SlideStyle.mono(13, item.top ? .bold : .regular), colour)
        }
        let widest = texts.map { ceil($0.size().width) }.max() ?? 0
        let width = min(g.keyboard.width - 12 - 2 * edge, widest + 2 * SlideBubble.inset(height))
        // Its right edge over the band's, kept on the keyboard (the split halves reach nearer its edge).
        let right = min(g.key.maxX + pad, g.keyboard.maxX - 4) - edge
        panel.isHidden = items.isEmpty
        let tall = CGFloat(items.count) * (height + gap) - gap + 2 * edge
        panel.frame = CGRect(x: right - width - edge, y: bottom + edge - tall, width: width + 2 * edge, height: tall)
        panel.layer.cornerRadius = height / 2 + edge
        panel.layer.borderColor = g.colour(.separator)
        for (index, row) in rows.enumerated() {
            guard index < items.count else {
                row.isHidden = true
                continue
            }
            row.isHidden = false
            let item = items[index]
            row.backgroundColor = item.top ? SlideStyle.red : SlideStyle.face
            row.layer.borderColor = g.colour(item.top ? SlideStyle.red : SlideStyle.red.withAlphaComponent(0.45))
            row.place(texts[index], right: right, bottom: bottom - CGFloat(index) * (height + gap),
                      height: height, minX: right - width, maxX: right)
            row.frame.origin.x = right - width
            row.frame.size.width = width
        }
        // A word pushed slides in from below.
        if n > shown, let top = rows.indices.contains(items.count - 1) ? rows[items.count - 1] : nil {
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 8
            rise.toValue = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let push = CAAnimationGroup()
            push.animations = [rise, fade]
            push.duration = 0.14
            push.timingFunction = CAMediaTimingFunction(name: .easeOut)
            top.layer.add(push, forKey: "push")
        }
        shown = n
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
        under.addSublayer(box)
        under.addSublayer(handles)
        dimension.fillColor = nil
        dimension.lineWidth = 1
        over.layer.addSublayer(dimension)
        name.backgroundColor = SlideStyle.red
        size.backgroundColor = SlideStyle.red
        over.addSubview(name)
        over.addSubview(size)
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let rect = band.bounds.insetBy(dx: 0.5, dy: 0.5)
        box.strokeColor = g.colour(SlideStyle.red)
        box.path = UIBezierPath(roundedRect: rect, cornerRadius: corner).cgPath
        let dots = UIBezierPath()
        for point in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                      CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)] {
            dots.append(UIBezierPath(ovalIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)))
        }
        handles.path = dots.cgPath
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
        name.isHidden = false
        name.place(Self.text(g.text, SlideStyle.mono(12, .medium), .white), left: band.frame.minX,
                   bottom: band.frame.minY - 5, height: round(g.key.height * 0.55), minX: g.keyboard.minX + 4,
                   maxX: g.keyboard.maxX - 4)
    }
}

/// A hex dump: viewfinder corners round the keys it passes, and above, the bytes taken (UTF-8) in hex.
final class HexArt: SlideArt {
    private let corners = CAShapeLayer()
    private lazy var bubble = newBubble()

    override init() {
        super.init()
        corners.fillColor = nil
        corners.lineWidth = 2
        corners.lineCap = .round
        corners.lineJoin = .round
        under.addSublayer(corners)
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        corners.strokeColor = g.colour(SlideStyle.red)
        let rect = band.bounds.insetBy(dx: 1, dy: 1)
        corners.path = SlideStyle.cornerMarks(rect, radius: corner - 1, arm: min(10, rect.height * 0.26))
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = SlideStyle.face
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(.separator)
        let bytes = Array(g.raw.utf8)   // a line break is its byte, 0A
        let text = Self.text("\(bytes.count)B ", SlideStyle.mono(13, .bold), SlideStyle.red)
        text.append(Self.text("\u{2502} ", SlideStyle.mono(13), .tertiaryLabel))
        text.append(Self.text(bytes.map { String(format: "%02X", $0) }.joined(separator: " "), SlideStyle.mono(13), .label))
        show(bubble, text, g)
    }
}

/// Python: square brackets round the keys it passes, and above, `del words[-2:]  # vive, amén.`
final class CodeArt: SlideArt {
    private static let editor = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.118, green: 0.118, blue: 0.13, alpha: 1) : .white }
    private let tint = CAShapeLayer(), brackets = CAShapeLayer()
    private lazy var bubble = newBubble()

    override init() {
        super.init()
        brackets.fillColor = nil
        brackets.lineWidth = 2
        brackets.lineCap = .round
        brackets.lineJoin = .round
        under.addSublayer(tint)
        under.addSublayer(brackets)
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let rect = band.bounds.insetBy(dx: 1, dy: 1), serif: CGFloat = 7
        tint.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.06))
        tint.path = UIBezierPath(rect: rect).cgPath
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX + serif, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + serif, y: rect.maxY))
        path.move(to: CGPoint(x: rect.maxX - serif, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - serif, y: rect.maxY))
        brackets.strokeColor = g.colour(SlideStyle.red)
        brackets.path = path.cgPath
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = Self.editor
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(.separator)
        let font = SlideStyle.mono(14), bold = SlideStyle.mono(14, .bold)
        let text = Self.text("del", bold, SlideStyle.red)
        text.append(Self.text(" words[", font, .label))
        text.append(Self.text("-\(g.words.count)", bold, SlideStyle.red))
        text.append(Self.text(":]", font, .label))
        text.append(Self.text("  # " + g.text, font, .secondaryLabel))
        show(bubble, text, g)
    }
}

/// A Mac power user's: each key it passes outlined, and above, the shortcut that deletes a word (⌥⌫) times the
/// words, and the words.
final class KeycapsArt: SlideArt {
    private let outlines = CAShapeLayer()
    private lazy var bubble = newBubble()
    /// ⌥ ⌫ as keycaps, per light/dark: the same attachments every move, so an unchanged bubble isn't drawn again.
    private var shortcut: [UIUserInterfaceStyle: NSAttributedString] = [:]

    override init() {
        super.init()
        outlines.fillColor = nil
        outlines.lineWidth = 1.5
        over.layer.addSublayer(outlines)
    }

    /// A small keycap (a pill) with `glyph` on it, in the light or dark look.
    private func cap(_ glyph: String, _ traits: UITraitCollection) -> UIImage {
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

    private func shortcut(_ traits: UITraitCollection, _ font: UIFont) -> NSAttributedString {
        if let made = shortcut[traits.userInterfaceStyle] { return made }
        let text = NSMutableAttributedString()
        for glyph in ["\u{2325}", "\u{232B}"] {
            let image = cap(glyph, traits), attachment = NSTextAttachment(image: image)
            attachment.bounds = CGRect(x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width,
                                       height: image.size.height)
            text.append(NSAttributedString(attachment: attachment))
            text.append(Self.text(" ", SlideStyle.mono(6), .label))
        }
        shortcut[traits.userInterfaceStyle] = text
        return text
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let path = UIBezierPath()
        for rect in g.passed + [g.key] {
            path.append(UIBezierPath(roundedRect: rect.insetBy(dx: -2.5, dy: -2.5), cornerRadius: KeyboardLook.cornerRadius + 2.5))
        }
        outlines.strokeColor = g.colour(SlideStyle.red)
        outlines.path = path.cgPath
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        bubble.backgroundColor = SlideStyle.face
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(.separator)
        let font = SlideStyle.mono(14)
        let text = NSMutableAttributedString(attributedString: shortcut(g.traits, font))
        text.append(Self.text("\u{00D7}\(g.words.count)  ", SlideStyle.mono(14, .bold), SlideStyle.red))
        text.append(Self.text(g.text, font, .secondaryLabel))
        show(bubble, text, g)
    }
}

/// A command line's progress: the steps marked on the band; above, a spinner (`|/-\`), a bar filling toward the
/// next word, the count and the words.
final class ProgressArt: SlideArt {
    private static let frames = Array("|/-\\")
    private let outline = CAShapeLayer(), marks = CAShapeLayer(), marksTaken = CAShapeLayer()
    private lazy var bubble = newBubble()
    private let spinner = UILabel(), track = CAShapeLayer(), bar = CAShapeLayer()
    private var spin = 0
    private var spunAt: CGFloat?

    override init() {
        super.init()
        outline.lineWidth = 1
        marks.lineWidth = 1
        marksTaken.lineWidth = 1.5
        for shape in [outline, marks, marksTaken] { under.addSublayer(shape) }
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        outline.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.07))
        outline.strokeColor = g.colour(SlideStyle.red)
        outline.path = SlideStyle.bandPath(band.bounds.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5)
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
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        if spunAt.map({ abs(g.fingerX - $0) >= 5 }) ?? true {
            spin += 1
            spunAt = g.fingerX
        }
        bubble.backgroundColor = SlideStyle.face
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(.separator)
        if spinner.superview !== bubble {
            spinner.font = SlideStyle.mono(15, .bold)
            spinner.textColor = SlideStyle.red
            spinner.textAlignment = .center
            bubble.addSubview(spinner)
            for shape in [track, bar] {
                shape.lineWidth = 4
                shape.lineCap = .round
                bubble.layer.addSublayer(shape)
            }
        }
        // The spinner and a bar filling toward the next word, then the count and the words.
        let height = bubbleHeight(g), inset = SlideBubble.inset(height), spinWidth: CGFloat = 10, barWidth: CGFloat = 54
        let text = Self.text("\(SlideStyle.minus)\(g.words.count)", SlideStyle.mono(14, .bold), SlideStyle.red)
        text.append(Self.text("  " + g.text, SlideStyle.mono(14), .label))
        show(bubble, text, g, leftInset: inset + spinWidth + 8 + barWidth + 10)
        spinner.text = String(Self.frames[spin % Self.frames.count])
        spinner.frame = CGRect(x: inset - 2, y: 0, width: spinWidth + 4, height: height)
        let start = inset + spinWidth + 8 + 2, end = start + barWidth - 4
        let line = UIBezierPath()
        line.move(to: CGPoint(x: start, y: height / 2))
        line.addLine(to: CGPoint(x: end, y: height / 2))
        track.path = line.cgPath
        bar.path = line.cgPath
        track.strokeColor = g.colour(.quaternaryLabel)
        bar.strokeColor = g.colour(SlideStyle.red)
        bar.strokeEnd = max(0.02, g.progress)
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
    private lazy var bubble = newBubble()
    private let lit = CAShapeLayer(), unlit = CAShapeLayer()

    override init() {
        super.init()
        for shape in [glow, dots] {
            shape.fillColor = nil
            shape.lineCap = .round
            shape.lineDashPattern = [0, 7]
            under.addSublayer(shape)
        }
        glow.lineWidth = 7
        dots.lineWidth = 3.2
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let path = SlideStyle.bandPath(band.bounds.insetBy(dx: 2, dy: 2), right: corner - 2)
        glow.path = path
        dots.path = path
        glow.strokeColor = g.colour(SlideStyle.neon.withAlphaComponent(0.22))
        dots.strokeColor = g.colour(SlideStyle.neon)
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        if lit.superlayer !== bubble.layer {
            bubble.layer.addSublayer(unlit)
            bubble.layer.addSublayer(lit)
        }
        bubble.backgroundColor = SlideStyle.panel
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = g.colour(SlideStyle.neon.withAlphaComponent(0.35))
        let figures = Array("-\(g.words.count)")
        let step: CGFloat = 3.3, dot: CGFloat = 2.7
        let matrixWidth = CGFloat(figures.count * 6 - 1) * step
        let height = bubbleHeight(g), inset = SlideBubble.inset(height)
        show(bubble, Self.text(g.text, SlideStyle.mono(14, .medium), SlideStyle.neon), g, leftInset: inset + matrixWidth + 10)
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
    }
}

/// A circuit board: a trace under the row lit from the finger to the key, a via where each word goes (filled once
/// taken); above, the words on a chip with pins and a pin-1 dot.
final class CircuitArt: SlideArt {
    private let dead = CAShapeLayer(), live = CAShapeLayer(), vias = CAShapeLayer(), viasTaken = CAShapeLayer()
    private let probe = CAShapeLayer(), probeGlow = CAShapeLayer()
    private lazy var bubble = newBubble()
    private let pins = CAShapeLayer(), pinOne = CAShapeLayer()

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
        vias.lineWidth = 1.5
        viasTaken.lineWidth = 1.5
        pins.lineWidth = 1.5
        pins.fillColor = nil
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let y = g.gapBelow, steps = g.steps(ahead: 6)
        let off = UIBezierPath(), on = UIBezierPath()
        off.move(to: CGPoint(x: min(steps.last ?? g.fingerX, g.fingerX), y: y))
        off.addLine(to: CGPoint(x: g.fingerX, y: y))
        on.move(to: CGPoint(x: g.fingerX, y: y))
        on.addLine(to: CGPoint(x: g.key.midX, y: y))
        dead.strokeColor = g.colour(.tertiaryLabel)
        live.strokeColor = g.colour(SlideStyle.red)
        dead.path = off.cgPath
        live.path = on.cgPath
        let open = UIBezierPath(), filled = UIBezierPath()
        for (index, x) in steps.enumerated() {
            (index < g.words.count ? filled : open).append(UIBezierPath(ovalIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)))
        }
        vias.fillColor = g.colour(SlideStyle.face)
        vias.strokeColor = g.colour(.tertiaryLabel)
        viasTaken.fillColor = g.colour(SlideStyle.red)
        viasTaken.strokeColor = g.colour(SlideStyle.red)
        vias.path = open.cgPath
        viasTaken.path = filled.cgPath
        probe.fillColor = g.colour(SlideStyle.red)
        probe.path = UIBezierPath(ovalIn: CGRect(x: g.fingerX - 4.5, y: y - 4.5, width: 9, height: 9)).cgPath
        probeGlow.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.25))
        probeGlow.path = UIBezierPath(ovalIn: CGRect(x: g.fingerX - 8, y: y - 8, width: 16, height: 16)).cgPath
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        if pins.superlayer !== bubble.layer {
            bubble.layer.insertSublayer(pins, at: 0)
            bubble.layer.addSublayer(pinOne)
        }
        bubble.backgroundColor = SlideStyle.panel
        let height = bubbleHeight(g), inset = SlideBubble.inset(height)
        let text = Self.text("DEL\(SlideStyle.minus)\(g.words.count)  ", SlideStyle.mono(13, .bold), SlideStyle.neon)
        text.append(Self.text(g.text, SlideStyle.mono(13), UIColor(white: 0.86, alpha: 1)))
        show(bubble, text, g, leftInset: inset + 9)
        let legs = UIBezierPath(), w = bubble.bounds.width
        var x = height / 2
        while x <= w - height / 2 {
            legs.move(to: CGPoint(x: x, y: -3.5))
            legs.addLine(to: CGPoint(x: x, y: 0))
            legs.move(to: CGPoint(x: x, y: height))
            legs.addLine(to: CGPoint(x: x, y: height + 3.5))
            x += 7
        }
        pins.strokeColor = g.colour(UIColor(white: 0.62, alpha: 1))
        pins.path = legs.cgPath
        pinOne.fillColor = g.colour(SlideStyle.neon)
        pinOne.path = UIBezierPath(ovalIn: CGRect(x: inset - 2, y: height / 2 - 2.5, width: 5, height: 5)).cgPath
    }
}

/// A CRT: the band glows red with scanlines over the keys it passes; above, a phosphor screen with the words in
/// capitals, scanlines and a flicker.
final class CrtArt: SlideArt {
    private static let redLines = SlideStyle.lines(UIColor.systemRed.withAlphaComponent(0.35), every: 3)
    private static let darkLines = SlideStyle.lines(UIColor.black.withAlphaComponent(0.45), every: 3)
    private let glow = CAShapeLayer(), fill = CAShapeLayer(), scan = CALayer(), scanMask = CAShapeLayer(), edge = CAShapeLayer()
    private lazy var bubble = newBubble()
    private let screenLines = CALayer()

    override init() {
        super.init()
        glow.fillColor = nil
        glow.lineWidth = 6
        edge.fillColor = nil
        edge.lineWidth = 1
        scan.backgroundColor = UIColor(patternImage: Self.redLines).cgColor
        scan.mask = scanMask
        for layer in [glow, fill, scan, edge] { under.addSublayer(layer) }
        screenLines.backgroundColor = UIColor(patternImage: Self.darkLines).cgColor
        screenLines.masksToBounds = true
    }

    override func layout(_ g: SlideGeometry, band: UIView, overlay: UIView) {
        super.layout(g, band: band, overlay: overlay)
        let path = SlideStyle.bandPath(band.bounds.insetBy(dx: 0.5, dy: 0.5), right: corner - 0.5)
        glow.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.22))
        fill.fillColor = g.colour(SlideStyle.red.withAlphaComponent(0.08))
        edge.strokeColor = g.colour(SlideStyle.red.withAlphaComponent(0.85))
        glow.path = path
        fill.path = path
        edge.path = path
        scan.frame = band.bounds
        scanMask.frame = scan.bounds
        scanMask.path = path
        guard !g.words.isEmpty else { return bubble.isHidden = true }
        if screenLines.superlayer !== bubble.layer {
            bubble.layer.addSublayer(screenLines)
            bubble.label.layer.shadowColor = SlideStyle.neon.cgColor
            bubble.label.layer.shadowOpacity = 0.9
            bubble.label.layer.shadowRadius = 4
            bubble.label.layer.shadowOffset = .zero
            bubble.label.layer.shouldRasterize = true
            bubble.label.layer.rasterizationScale = max(1, g.traits.displayScale)
        }
        bubble.backgroundColor = SlideStyle.panel
        show(bubble, Self.text("> " + g.text.uppercased() + "_", SlideStyle.mono(15, .bold), SlideStyle.neon), g)
        screenLines.frame = bubble.bounds
        screenLines.cornerRadius = bubble.bounds.height / 2
        if bubble.label.layer.animation(forKey: "flicker") == nil {
            let flicker = CAKeyframeAnimation(keyPath: "opacity")
            flicker.values = [1, 0.88, 1, 0.94, 1]
            flicker.keyTimes = [0, 0.08, 0.16, 0.55, 1]
            flicker.duration = 0.45
            flicker.repeatCount = .infinity
            bubble.label.layer.add(flicker, forKey: "flicker")
        }
    }
}

/// Build 32–33: what's drawn while delete slides, in the look picked. The view itself is the band, from the
/// finger to the key (under the key: over the keys it passes, or behind every key); `overlay`, framed like the
/// keyboard and put above every key, holds the rest.
final class DeleteSlideView: UIView {
    var look: DeleteSlideLook = .tint {
        didSet {
            guard look != oldValue else { return }
            art?.remove()
            art = nil
        }
    }
    let overlay = UIView()
    private var art: SlideArt?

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
        art = made
        return made
    }

    /// Lets the look and all it drew go (the words with it): after a slide, and before the next, so each slide
    /// starts fresh (a stack from no words, a spinner from its first frame).
    func clear() {
        art?.remove()
        art = nil
    }

    /// Lays the look out for the finger where `g` says.
    func update(_ g: SlideGeometry) {
        let art = current, pad = art.pad
        frame = CGRect(x: g.left - pad, y: g.key.minY - pad, width: g.key.maxX - g.left + 2 * pad,
                       height: g.key.height + 2 * pad)
        overlay.frame = g.keyboard
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        art.layout(g, band: self, overlay: overlay)
        CATransaction.commit()
    }
}
