import SpikeKit
import UIKit

// MARK: - Beta 13: the swipe line's looks

// Beta 13: the looks of the swipe line. `SwipeTrailView` keeps the finger's points and cuts the line; a look only
// draws it.
//
// Rules every look keeps:
// - Nothing moves once the line is gone: `clear()` stops every animation and drops every path (a path is a word).
//   Layers are made once per look, never per touch. No emitters (see `Drops`).
// - Code characters are random, never the letters passed over.
// - With Reduce Motion nothing runs or flies: what's left is a plain line (or nothing).
// - Pictures (code characters, stars, hearts, bursts, drips, comic words, gold circles, sparks) are drawn once when
//   the look is first used, small.

/// One look. Its layers sit in `root`, whose opacity is the see-through picked in the settings.
class TrailArt {
    let root = CALayer()
    /// The length of line the view keeps (points along it).
    let length: CGFloat
    let scale: CGFloat
    /// Dark keyboard or light: some looks change colours to stay seen on light keys.
    let dark: Bool
    private(set) var reduceMotion = false

    init(length: CGFloat, scale: CGFloat, dark: Bool) {
        self.length = length
        self.scale = scale
        self.dark = dark
        Self.quiet(root)
    }

    var alpha: CGFloat = 0.7 {
        didSet { root.opacity = Float(alpha) }
    }

    func layout(_ bounds: CGRect) {
        root.frame = bounds
        // Not `frame`: a layer that jumps about (Glitch) has a transform, and `frame` is undefined then.
        root.sublayers?.forEach {
            $0.bounds = CGRect(origin: .zero, size: bounds.size)
            $0.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    /// The key of a finish that holds its last frame (a look gone dark or shut), taken off by `clear()`, or by the
    /// next swipe when it starts before the last one has faded (looks drawn by one stage: `SwipeTrailView`).
    static let finish = "finish"

    /// A swipe started, perhaps while the last one was still finishing.
    func begin(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        root.sublayers?.forEach(Self.unfinish)
    }

    private static func unfinish(_ layer: CALayer) {
        layer.removeAnimation(forKey: finish)
        layer.sublayers?.forEach(unfinish)
    }
    /// The line: smooth, cut to its last stretch, tail to head (its last point is under the finger).
    func draw(_ line: [CGPoint], shape: SwipeTrailShape) {}
    /// The finger lifted: what's flying finishes while the view fades (`linger`); some looks add a last flourish.
    func end() {}
    /// Gone at once: no path, no position, nothing animating.
    func clear() { Self.stillDeep(root) }

    /// No implicit animation on the keys the looks change.
    static func quiet(_ layer: CALayer) { layer.actions = still }
    private static let still: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(), "contents": NSNull(),
        "contentsRect": NSNull(), "hidden": NSNull(), "lineWidth": NSNull(), "lineCap": NSNull(), "colors": NSNull(),
        "locations": NSNull(), "backgroundColor": NSNull(), "transform": NSNull(), "sublayers": NSNull(), "frame": NSNull(),
        "strokeColor": NSNull(), "fillColor": NSNull(), "lineDashPhase": NSNull(), "zPosition": NSNull(), "cornerRadius": NSNull()]

    /// Every animation in the tree removed.
    static func stillDeep(_ layer: CALayer) {
        layer.removeAllAnimations()
        layer.sublayers?.forEach(stillDeep)
        layer.mask.map(stillDeep)
    }

    /// A repeating animation, unless Reduce Motion is on.
    func loop(_ layer: CALayer, _ animation: CAAnimation, key: String) {
        guard !reduceMotion else { return }
        animation.repeatCount = .infinity
        layer.add(animation, forKey: key)
    }

    /// A small picture, drawn once. Soft ones (clouds) need fewer dots per point than the screen has.
    func picture(_ size: CGSize, scale own: CGFloat? = nil, _ draw: (CGContext) -> Void) -> CGImage? {
        if let page = Self.album?.next, let kept = Self.album?.pictures, page < kept.count {
            Self.album?.next = page + 1
            return kept[page]
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = own ?? scale
        format.opaque = false
        let made = UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }.cgImage
        Self.album?.pictures.append(made)
        return made
    }

    /// Beta 40: while a look is made twice, the pictures of the first in the order they were asked for, and which one the
    /// second asks for next (nil while the first is being made). Main thread only, like every layer here.
    private static var album: (pictures: [CGImage?], next: Int?)?

    /// The look twice over, with one set of pictures: one draws the word, the other is still finishing the word before.
    static func pair(_ look: SwipeTrailLook, length: CGFloat, scale: CGFloat, dark: Bool) -> [TrailArt] {
        album = ([], nil)
        defer { album = nil }
        let first = make(look, length: length, scale: scale, dark: dark)
        album?.next = 0
        return [first, make(look, length: length, scale: scale, dark: dark)]
    }

    static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha).cgColor
    }

    static func make(_ look: SwipeTrailLook, length: CGFloat, scale: CGFloat, dark: Bool) -> TrailArt {
        switch look {
        case .rainbow: return RainbowArt(length: length, scale: scale, dark: dark)
        case .matrixRain: return MatrixRainArt(length: length, scale: scale, dark: dark)
        case .neon: return NeonArt(length: length, scale: scale, dark: dark)
        case .glitter: return GlitterArt(length: length, scale: scale, dark: dark)
        case .lightning: return LightningArt(length: length, scale: scale, dark: dark)
        case .hearts: return HeartsArt(length: length, scale: scale, dark: dark)
        case .galaxy: return GalaxyArt(length: length, scale: scale, dark: dark)
        case .glitch: return GlitchArt(length: length, scale: scale, dark: dark)
        case .pixel: return PixelArt(length: length, scale: scale, dark: dark)
        case .fireworks: return FireworksArt(length: length, scale: scale, dark: dark)
        case .graffiti: return GraffitiArt(length: length, scale: scale, dark: dark)
        case .comic: return ComicArt(length: length, scale: scale, dark: dark)
        case .slash: return SlashArt(length: length, scale: scale, dark: dark)
        case .magic: return MagicArt(length: length, scale: scale, dark: dark)
        case .aura: return AuraArt(length: length, scale: scale, dark: dark)
        case .accent: return AccentArt(length: length, scale: scale, dark: dark)
        }
    }
}

// MARK: - Parts the looks are made of

/// The line's shape as pieces of stroke, each its own width when it tapers (build 19's way): used as a mask,
/// so where two pieces overlap nothing shows twice.
final class TaperedLine {
    let layer = CALayer()
    private let pieces: [CAShapeLayer]
    private let fullWidth: CGFloat
    private let length: CGFloat
    /// Short enough that the steps between widths don't show.
    private static let pieceLength: CGFloat = 6

    init(fullWidth: CGFloat, length: CGFloat) {
        self.fullWidth = fullWidth
        self.length = length
        let count = Int((length / Self.pieceLength).rounded(.up)) + 1
        pieces = (0..<count).map { _ in
            let piece = CAShapeLayer()
            piece.fillColor = nil
            piece.strokeColor = UIColor.black.cgColor   // only its shape counts
            piece.lineWidth = fullWidth
            piece.lineCap = .butt   // pieces meet end to end; only the line's two ends are round
            piece.lineJoin = .round
            TrailArt.quiet(piece)
            return piece
        }
        TrailArt.quiet(layer)
        pieces.forEach(layer.addSublayer)
    }

    func layout(_ bounds: CGRect) {
        layer.frame = bounds
        pieces.forEach { $0.frame = bounds }
    }

    func update(_ line: [CGPoint], shape: SwipeTrailShape) {
        let parts = SwipeTrailGeometry.pieces(line, pieceLength: Self.pieceLength, overlap: 1)
        for (index, piece) in pieces.enumerated() {
            guard index < parts.count else {
                piece.path = nil
                continue
            }
            let path = CGMutablePath()
            path.addLines(between: parts[index].points)
            piece.path = path
            // Round at the finger and at the tail; flat where pieces meet, so a wider piece's cap doesn't
            // bulge over its thinner neighbour.
            piece.lineCap = index == 0 || index == parts.count - 1 ? .round : .butt
            piece.lineWidth = SwipeTrailGeometry.width(fromHead: parts[index].fromHead, full: fullWidth,
                                                       length: length, shape: shape)
        }
    }

    func clear() { pieces.forEach { $0.path = nil } }
}

/// Colours cut to the line: a strip wider than the keyboard slides sideways for ever behind it, so the colours
/// depend on where the line is and keep moving while the finger rests, at the cost of one moving layer.
final class StripFill {
    let layer = CALayer()
    private let strip = CAGradientLayer()
    private let taper: TaperedLine
    private let colors: [CGColor]
    /// Where each colour sits along one period (0...1, the last colour = the first, for a seamless loop).
    private let stops: [CGFloat]
    private let period: CGFloat
    private let cycle: CFTimeInterval
    private var laidFor: CGSize = .zero

    init(colors: [CGColor], stops: [CGFloat], period: CGFloat, cycle: CFTimeInterval, fullWidth: CGFloat, length: CGFloat) {
        self.colors = colors
        self.stops = stops
        self.period = period
        self.cycle = cycle
        taper = TaperedLine(fullWidth: fullWidth, length: length)
        strip.startPoint = CGPoint(x: 0, y: 0.5)
        strip.endPoint = CGPoint(x: 1, y: 0.5)
        TrailArt.quiet(strip)
        TrailArt.quiet(layer)
        layer.addSublayer(strip)
        layer.mask = taper.layer
    }

    /// As wide as the view plus one period, so sliding it left by one period shows the same picture again.
    func layout(_ bounds: CGRect) {
        layer.frame = bounds
        taper.layout(bounds)
        guard bounds.width > 0, bounds.size != laidFor else { return }
        laidFor = bounds.size
        let repeats = Int((bounds.width / period).rounded(.up)) + 1
        var all: [CGColor] = [], locations: [NSNumber] = []
        for lap in 0..<repeats {
            for (index, stop) in stops.enumerated() where lap == 0 || index > 0 {
                all.append(colors[index])
                locations.append(NSNumber(value: Double((CGFloat(lap) + stop) / CGFloat(repeats))))
            }
        }
        strip.colors = all
        strip.locations = locations
        strip.frame = CGRect(x: 0, y: 0, width: CGFloat(repeats) * period, height: bounds.height)
    }

    func run(in art: TrailArt) {
        guard cycle > 0 else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = 0
        slide.toValue = -period
        slide.duration = cycle
        slide.timingFunction = CAMediaTimingFunction(name: .linear)
        art.loop(strip, slide, key: "run")
    }

    func update(_ line: [CGPoint], shape: SwipeTrailShape) { taper.update(line, shape: shape) }
    func clear() { taper.clear() }
}

/// One stroke along the line (or any path), the same width all along.
final class Stroke {
    let layer = CAShapeLayer()

    init(width: CGFloat, color: CGColor, cap: CAShapeLayerLineCap = .round) {
        layer.fillColor = nil
        layer.strokeColor = color
        layer.lineWidth = width
        layer.lineCap = cap
        layer.lineJoin = .round
        TrailArt.quiet(layer)
    }

    /// The line's newest `share` of its length (1 = all of it).
    func update(_ line: [CGPoint], share: CGFloat = 1, length: CGFloat) {
        let kept = share >= 1 ? line : SwipeTrailGeometry.lastStretch(line, length: length * share)
        guard kept.count > 1 else { layer.path = nil; return }
        let path = CGMutablePath()
        path.addLines(between: kept)
        layer.path = path
    }

    func clear() { layer.path = nil }
}

/// A fixed set of small layers placed along the line (pixels).
final class Stamps {
    let layer = CALayer()
    let items: [CALayer]

    init(count: Int, size: CGSize) {
        items = (0..<count).map { _ in
            let item = CALayer()
            item.bounds = CGRect(origin: .zero, size: size)
            item.isHidden = true
            TrailArt.quiet(item)
            return item
        }
        TrailArt.quiet(layer)
        items.forEach(layer.addSublayer)
    }

    func layout(_ bounds: CGRect) { layer.frame = bounds }

    func clear() {
        for item in items {
            item.isHidden = true
            item.position = .zero
        }
    }
}

/// Small things dropped at the finger as it moves, each flying off on its own (falling, rising, popping out)
/// and gone by itself: a fixed set of layers, each given one animation group that the render server runs.
/// Not an emitter: in the simulator (2026-12-15) emitters drew nothing at random, fresh ones included, for
/// Hearts, Matrix rain and Glitter, while their settings read right, so no check could see it.
final class Drops {
    let layer = CALayer()
    let items: [CALayer]
    private let gap: CGFloat
    private var next = 0
    private var travelled: CGFloat = 0
    private var lastHead: CGPoint?

    init(count: Int, size: CGSize, gap: CGFloat, scale: CGFloat) {
        self.gap = gap
        items = (0..<count).map { _ in
            let item = CALayer()
            item.bounds = CGRect(origin: .zero, size: size)
            item.opacity = 0   // seen only while its animation runs
            item.isHidden = true
            item.contentsScale = scale
            item.contentsGravity = .resizeAspect
            TrailArt.quiet(item)
            return item
        }
        TrailArt.quiet(layer)
        items.forEach(layer.addSublayer)
    }

    func begin() {
        travelled = gap   // one drops at once
        lastHead = nil
    }

    /// The finger moved to `head`: one more thing every `gap` points it travels (two at most per move).
    func moved(to head: CGPoint, reduceMotion: Bool, launch: (CALayer, CGPoint) -> CAAnimation) {
        if let lastHead { travelled += hypot(head.x - lastHead.x, head.y - lastHead.y) }
        lastHead = head
        guard !reduceMotion else { return }
        var dropped = 0
        while travelled >= gap, dropped < 2 {
            travelled -= gap
            dropped += 1
            let item = items[next]
            next = (next + 1) % items.count
            item.removeAllAnimations()
            item.position = head
            item.isHidden = false
            item.add(launch(item, head), forKey: "drop")
        }
        travelled = min(travelled, gap)
    }

    /// `count` at once at `point`: a look's finish as the finger lifts (`end()`, never with Reduce Motion).
    func burst(_ count: Int, at point: CGPoint, launch: (CALayer, CGPoint) -> CAAnimation) {
        for _ in 0..<min(count, items.count) {
            let item = items[next]
            next = (next + 1) % items.count
            item.removeAllAnimations()
            item.position = point
            item.isHidden = false
            item.add(launch(item, point), forKey: "drop")
        }
    }

    func clear() {
        for item in items {
            item.removeAllAnimations()
            item.isHidden = true
            item.position = .zero
        }
        lastHead = nil
    }

    /// One flight: from `start` by `move`, turning, growing or shrinking, its opacity going through `fade`.
    static func flight(from start: CGPoint, by move: CGVector, duration: CFTimeInterval,
                       timing: CAMediaTimingFunctionName = .easeOut, turn: CGFloat = 0,
                       scale: (from: CGFloat, to: CGFloat) = (1, 1), fade: [NSNumber] = [1, 0.9, 0],
                       also: [CAAnimation] = []) -> CAAnimation {
        let fly = CABasicAnimation(keyPath: "position")
        fly.fromValue = NSValue(cgPoint: start)
        fly.toValue = NSValue(cgPoint: CGPoint(x: start.x + move.dx, y: start.y + move.dy))
        fly.timingFunction = CAMediaTimingFunction(name: timing)
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = turn
        let size = CABasicAnimation(keyPath: "transform.scale")
        size.fromValue = scale.from
        size.toValue = scale.to
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = fade
        let group = CAAnimationGroup()
        group.animations = [fly, spin, size, opacity] + also
        group.duration = duration
        return group
    }
}

// MARK: - The looks

/// Builds 14–37's rainbow, as it was.
final class RainbowArt: TrailArt {
    private let fill: StripFill

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let hues: [CGFloat] = [0, 1.0 / 6, 2.0 / 6, 3.0 / 6, 4.0 / 6, 5.0 / 6, 1]
        fill = StripFill(colors: hues.map { UIColor(hue: $0.truncatingRemainder(dividingBy: 1), saturation: 1, brightness: 1,
                                                    alpha: 1).cgColor },
                         stops: hues, period: 240, cycle: 1.6, fullWidth: 14, length: length)
        super.init(length: length, scale: scale, dark: dark)
        root.addSublayer(fill.layer)
    }

    override func layout(_ bounds: CGRect) { root.frame = bounds; fill.layout(bounds) }
    override func begin(reduceMotion: Bool) { super.begin(reduceMotion: reduceMotion); fill.run(in: self) }
    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) { fill.update(line, shape: shape) }
    override func clear() { super.clear(); fill.clear() }
}

/// Code characters (Matrix rain): half-width katakana and digits, drawn once, mirrored as on the film's screens,
/// with their glow drawn into the picture (a live shadow would cost a pass per character per frame).
private enum CodeGlyphs {
    /// None that reads as a symbol of its own, white-hot in its glow: + ｵ ｷ ﾁ ﾅ ﾎ ﾓ are left out.
    static let characters = Array("ｱｲｳｴｶｸｹｺｻｼｽﾀﾂﾃﾆﾇﾈﾊﾋﾌﾍﾏﾐﾑﾒﾔﾕﾗﾘﾜ0123456789Z:=*<>")
    /// One place on the screen of code: the characters stand in columns and rows, never over each other.
    static let cell = CGSize(width: 14, height: 16)
    /// Round each place, room for the glow.
    static let margin: CGFloat = 7

    /// `picks` under each other; `glow` twice, so it's strong close to them.
    static func column(in art: TrailArt, _ picks: ArraySlice<Character>, color: UInt32, glow: UInt32, blur: CGFloat,
                       size: CGFloat = 15) -> CGImage? {
        let font = UIFont.monospacedSystemFont(ofSize: size, weight: art.dark ? .bold : .heavy)
        let high = cell.height * CGFloat(picks.count) + margin * 2
        return art.picture(CGSize(width: cell.width + margin * 2, height: high)) { context in
            UIGraphicsPushContext(context)
            context.translateBy(x: cell.width + margin * 2, y: 0)
            context.scaleBy(x: -1, y: 1)
            for (row, character) in picks.enumerated() {
                let text = NSAttributedString(string: String(character), attributes: [
                    .font: font, .foregroundColor: UIColor(cgColor: TrailArt.color(color))])
                let measured = text.size()
                let at = CGPoint(x: margin + (cell.width - measured.width) / 2,
                                 y: margin + (CGFloat(row) + 0.5) * cell.height - measured.height / 2)
                for (spread, alpha) in [(blur, CGFloat(0.9)), (blur * 0.45, CGFloat(1))] {
                    context.saveGState()
                    context.setShadow(offset: .zero, blur: spread, color: TrailArt.color(glow, alpha))
                    text.draw(at: at)
                    context.restoreGState()
                }
                text.draw(at: at)   // the character, sharp on top
            }
            UIGraphicsPopContext()
        }
    }
}

/// Matrix rain: columns of green code running down from where the finger goes, as on the film's screens: the characters
/// stand still, and a white-hot one runs down each column, lighting them; they die down behind it. Over a soft green
/// line. On lift the end of the line lets go at once. Redrawn in beta 40 (single characters fell off the finger, over
/// each other).
final class MatrixRainArt: TrailArt {
    /// The most characters in a column, and for how many steps of the bright one each stays lit.
    private static let tallest = 9
    private static let lit: Double = 6

    /// One column: its characters, a layer each (a mask over them all would cost the phone a pass per column), and the
    /// bright one that runs down them.
    private final class Column {
        let layer = CALayer(), head = CALayer()
        let characters = (0..<MatrixRainArt.tallest).map { _ in CALayer() }
        /// Its last way down; nil once the line is gone.
        var run: Run?
    }
    /// A column's way down the screen of code: where, how tall, and when its bright one is where.
    private struct Run {
        let x: Int, top: CGFloat, row: CGFloat, tall: Int, start: CFTimeInterval, step: CFTimeInterval

        /// When the bright one comes to the place of `other`'s character `index`; nil = it never does.
        func comes(to index: Int, of other: Run) -> CFTimeInterval? {
            let from = other.top + CGFloat(index) * other.row
            guard from + other.row > top + 1, from < top + CGFloat(tall) * row - 1 else { return nil }
            return start + step * Double(max(0, ((from + 1 - top) / row).rounded(.down)))
        }
    }
    private let halo: TrailHalo
    private let line = CAShapeLayer()
    private let rain = CALayer()
    private let columns: [Column]
    private var next = 0
    private var codes: [CGImage] = []
    /// Each row's piece of a column's picture.
    private let rows: [CGRect]
    /// The code the last column got: the next gets another, or neighbours show the same text.
    private var code = 0
    private var heads: [CGImage] = []
    /// The place the last column started from.
    private var place: (x: Int, y: Int)?
    /// Straight up or down only one column is crossed: its neighbours rain too, by turns (0, 1, -1).
    private var beside = 0
    private var last: [CGPoint] = []

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let glow = TrailArt(length: length, scale: scale, dark: dark).softGlow(76, dark ? 0x18E05A : 0x22C55E)
        halo = TrailHalo(pictures: [glow], size: 76, gap: 13, length: length, scale: scale)
        columns = (0..<56).map { _ in Column() }
        let cell = CodeGlyphs.cell, margin = CodeGlyphs.margin
        let whole = cell.height * CGFloat(Self.tallest) + margin * 2
        rows = (0..<Self.tallest).map { row in
            CGRect(x: 0, y: (margin + CGFloat(row) * cell.height) / whole, width: 1, height: cell.height / whole)
        }
        super.init(length: length, scale: scale, dark: dark)
        codes = (0..<6).compactMap { _ in
            CodeGlyphs.column(in: self, CodeGlyphs.characters.shuffled().prefix(Self.tallest), color: dark ? 0x35FF6B : 0x00913A,
                              glow: dark ? 0x00D944 : 0x86EFAC, blur: dark ? 5 : 3)
        }
        // All different: a few on the screen at once showed the same one again and again.
        let bright = CodeGlyphs.characters.shuffled()
        heads = (0..<18).compactMap { pick in
            CodeGlyphs.column(in: self, bright[pick...pick], color: dark ? 0xF2FFF5 : 0x00642A,
                              glow: dark ? 0x4DFF88 : 0x16A34A, blur: dark ? 9 : 4, size: 16.5)
        }
        line.fillColor = TrailArt.color(dark ? 0xC9FFD6 : 0x15803D, dark ? 0.9 : 0.8)
        line.shadowColor = TrailArt.color(dark ? 0x1BFF62 : 0x22C55E)
        line.shadowOffset = .zero
        line.shadowRadius = 5
        line.shadowOpacity = 1
        for column in columns {
            for (row, character) in column.characters.enumerated() {
                character.bounds = CGRect(x: 0, y: 0, width: cell.width + margin * 2, height: cell.height)
                character.position = CGPoint(x: 0, y: (CGFloat(row) + 0.5) * cell.height)
            }
            column.head.bounds = CGRect(x: 0, y: 0, width: cell.width + margin * 2, height: cell.height + margin * 2)
            for layer in column.characters + [column.head] {
                TrailArt.quiet(layer)
                layer.contentsScale = scale
                layer.opacity = 0   // seen only while its animation runs
                layer.isHidden = true
                column.layer.addSublayer(layer)
            }
            TrailArt.quiet(column.layer)
            column.layer.allowsGroupOpacity = false   // nothing in it overlaps: dimmed piece by piece, no extra pass
            rain.addSublayer(column.layer)
        }
        [line, rain].forEach(TrailArt.quiet)
        root.addSublayer(halo.layer)
        root.addSublayer(line)
        root.addSublayer(rain)
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        place = nil
    }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        last = points
        let ruler = TrailRuler(points)
        halo.update(ruler, length: length * 0.8, strength: { 0.42 * (1 - $0) })
        let stretch = SwipeTrailGeometry.lastStretch(points, length: length * 0.6), path = CGMutablePath()
        TrailArt.addSliver(stretch, from: 0.3, to: 2.6, on: path)
        line.path = path
        guard let head = points.last, !reduceMotion else { return }
        // A column wherever the finger enters one, and again a few rows further on in the same one.
        let now = Self.cell(at: head)
        guard let from = place else { place = now; return drop(at: now) }
        if now.x != from.x {
            let steps = min(4, abs(now.x - from.x)), way = now.x > from.x ? 1 : -1
            for step in 1...steps {
                let x = now.x - way * (steps - step)
                drop(at: (x, from.y + (now.y - from.y) * step / steps))
            }
            place = now
        } else if abs(now.y - from.y) > 2 {
            place = now
            beside = beside == 1 ? -1 : beside + 1
            drop(at: (now.x + beside, now.y))
        }
    }

    /// The place on the screen of code under a point.
    private static func cell(at point: CGPoint) -> (x: Int, y: Int) {
        (Int((point.x / CodeGlyphs.cell.width).rounded(.down)), Int((point.y / CodeGlyphs.cell.height).rounded(.down)))
    }

    /// One column of code let go at a place on the screen.
    private func drop(at place: (x: Int, y: Int), after delay: CFTimeInterval = 0) {
        guard !codes.isEmpty, !heads.isEmpty else { return }
        let column = columns[next], cell = CodeGlyphs.cell
        next = (next + 1) % columns.count
        // Some hang further back: smaller, dimmer and slower.
        let far = Int.random(in: 0..<10) < 3, size: CGFloat = far ? 0.72 : 1
        let tall = Int.random(in: far ? 3...6 : 5...Self.tallest)
        let step = CFTimeInterval.random(in: far ? 0.06...0.085 : 0.036...0.06)
        column.layer.position = CGPoint(x: (CGFloat(place.x) + 0.5) * cell.width, y: CGFloat(place.y) * cell.height)
        column.layer.setAffineTransform(CGAffineTransform(scaleX: size, y: size))
        column.layer.opacity = far ? 0.5 : 1
        // Another code than the last column's, from any of its rows on (6 codes, 9 rows: 54 different columns).
        code = (code + Int.random(in: 1..<max(2, codes.count))) % codes.count
        let first = Int.random(in: 0..<rows.count), start = CACurrentMediaTime() + delay
        let run = Run(x: place.x, top: CGFloat(place.y) * cell.height, row: cell.height * size, tall: tall, start: start, step: step)
        for other in columns where other !== column { giveWay(other, to: run) }
        column.run = run
        // Each lit as the bright one leaves it, then dying down.
        let glow = CAKeyframeAnimation(keyPath: "opacity")
        glow.values = [1, 0.8, 0.45, 0.2, 0]
        glow.duration = step * Self.lit
        for (row, character) in column.characters.enumerated() {
            character.removeAllAnimations()
            character.isHidden = row >= tall
            guard row < tall else { continue }
            character.contents = codes[code]
            character.contentsRect = rows[(first + row) % rows.count]
            glow.beginTime = start + step * Double(row + 1)
            character.add(glow, forKey: "drop")   // it takes its own copy
        }
        let fall = CAKeyframeAnimation(keyPath: "position.y"), change = CAKeyframeAnimation(keyPath: "contents")
        fall.values = (0..<tall).map { (CGFloat($0) + 0.5) * cell.height }
        change.values = (0..<tall).map { _ in heads[Int.random(in: 0..<heads.count)] }
        [fall, change].forEach { $0.calculationMode = .discrete }
        let shown = CABasicAnimation(keyPath: "opacity")
        shown.fromValue = 1
        shown.toValue = 1
        let lead = CAAnimationGroup()
        lead.animations = [fall, change, shown]
        lead.duration = step * Double(tall)
        lead.beginTime = start
        column.head.removeAllAnimations()
        column.head.isHidden = false
        column.head.add(lead, forKey: "lead")
    }

    /// A place on the screen holds one character: where a new column's bright one comes by, the old column ends.
    private func giveWay(_ old: Column, to new: Run) {
        guard let run = old.run, run.x == new.x else { return }
        var caught: CFTimeInterval?
        for index in 0..<run.tall {
            guard let comes = new.comes(to: index, of: run) else { continue }
            let there = run.start + run.step * Double(index)   // the old bright one stands here for one step
            if caught == nil, comes < there + run.step { caught = max(comes, there) }
            Self.cut(old.characters[index], "drop", at: comes)
        }
        if let caught { Self.cut(old.head, "lead", at: caught) }
    }

    /// An animation that began at a set time, ended early.
    private static func cut(_ layer: CALayer, _ key: String, at time: CFTimeInterval) {
        guard let running = layer.animation(forKey: key), time < running.beginTime + running.duration else { return }
        layer.removeAnimation(forKey: key)
        guard time > running.beginTime, let whole = running.copy() as? CAAnimation else { return }
        whole.beginTime = 0
        let part = CAAnimationGroup()   // a group cuts off what's longer than itself
        part.animations = [whole]
        part.beginTime = running.beginTime
        part.duration = time - running.beginTime
        layer.add(part, forKey: key)
    }

    /// The line lets go: a column from every place its last stretch crosses, one just after another from the finger back.
    override func end() {
        guard !reduceMotion, last.count > 2 else { return }
        let ruler = TrailRuler(last)
        var seen = Set<Int>(), row = Int.max / 2
        var fromHead: CGFloat = 0
        while fromHead < min(ruler.length, length * 0.75) {
            let place = Self.cell(at: ruler.spot(fromHead).at)
            // Its own column, or going straight up or down, one beside it every few rows.
            let near = abs(place.y - row) > 2 ? [place.x, place.x + 1, place.x - 1] : [place.x]
            if let x = near.first(where: { !seen.contains($0) }) {
                seen.insert(x)
                row = place.y
                drop(at: (x, place.y), after: Double(fromHead) * 0.0009)
            }
            fromHead += 7
        }
        line.path = nil
    }

    override func clear() {
        super.clear()
        halo.clear()
        line.path = nil
        for column in columns {
            (column.characters + [column.head]).forEach { $0.isHidden = true }
            column.layer.position = .zero
            column.run = nil
        }
        last = []
        place = nil
    }
}

/// Neon: a hot pink tube with a white core and a cyan glow, flickering now and then like a sign. Beta 40: its light is
/// real light (it was two flat bands round the tube).
final class NeonArt: TrailArt {
    private let tube = CALayer()
    private let glow: TrailHalo
    private let light: LitLine
    private let body: StripFill
    private let core = LitLine(width: 2.5, color: TrailArt.color(0xFFFFFF, 0.95), blur: 0)

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let pink = TrailArt.color(0xFF2BD6)
        body = StripFill(colors: [pink, pink], stops: [0, 1], period: 200, cycle: 0, fullWidth: 8, length: length)
        let cyan = TrailArt(length: length, scale: scale, dark: dark).softGlow(84, dark ? 0x00C8FF : 0x67E8F9)
        glow = TrailHalo(pictures: [cyan], size: 84, gap: 12, length: length, scale: scale)
        light = LitLine(width: 7, color: pink, blur: dark ? 9 : 6)
        super.init(length: length, scale: scale, dark: dark)
        TrailArt.quiet(tube)
        root.addSublayer(tube)
        [glow.layer, light.layer, body.layer, core.layer].forEach(tube.addSublayer)
    }

    override func layout(_ bounds: CGRect) {
        root.frame = bounds
        tube.frame = bounds
        [glow.layer, light.layer, core.layer].forEach { $0.frame = bounds }
        body.layout(bounds)
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        let flicker = CAKeyframeAnimation(keyPath: "opacity")
        flicker.values = [1, 1, 0.45, 1, 0.75, 1, 1]
        flicker.keyTimes = [0, 0.55, 0.57, 0.6, 0.62, 0.65, 1]
        flicker.calculationMode = .discrete
        flicker.duration = 2.4
        loop(tube, flicker, key: "flicker")
    }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        glow.update(TrailRuler(line), length: length, strength: { 0.75 * pow(1 - $0, 0.8) }, width: { 1 - 0.3 * $0 })
        light.update(line, shape: shape)
        body.update(line, shape: shape)
        core.update(SwipeTrailGeometry.lastStretch(line, length: length * 0.75), shape: .tapered)
    }

    override func end() { if !reduceMotion { core.burnOut(within: SwipeTrailLook.neon.linger) } }

    override func clear() { super.clear(); glow.clear(); light.clear(); core.clear(); body.clear() }
}

/// Glitter: a gold line throwing off twinkling four-point stars.
final class GlitterArt: TrailArt {
    private let line = Stroke(width: 4, color: TrailArt.color(0xFFD166, 0.9))
    private let sparks: Drops
    private var stars: [CGImage] = []

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        sparks = Drops(count: 40, size: CGSize(width: 16, height: 16), gap: 6, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        let tints: [UIColor] = dark
            ? [UIColor(red: 1, green: 0.84, blue: 0.4, alpha: 1), .white, UIColor(red: 1, green: 0.55, blue: 0.85, alpha: 1)]
            : [UIColor(red: 0.92, green: 0.62, blue: 0, alpha: 1), UIColor(red: 1, green: 0.3, blue: 0.65, alpha: 1),
               UIColor(red: 0.6, green: 0.35, blue: 1, alpha: 1)]
        if !dark { line.layer.strokeColor = TrailArt.color(0xDB9A00, 0.95) }
        stars = tints.compactMap { tint in
            picture(CGSize(width: 24, height: 24)) { context in
                let c = CGPoint(x: 12, y: 12)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: c.x, y: 1))
                path.addQuadCurve(to: CGPoint(x: 23, y: c.y), control: c)
                path.addQuadCurve(to: CGPoint(x: c.x, y: 23), control: c)
                path.addQuadCurve(to: CGPoint(x: 1, y: c.y), control: c)
                path.addQuadCurve(to: CGPoint(x: c.x, y: 1), control: c)
                context.setShadow(offset: .zero, blur: 3, color: tint.cgColor)
                context.addPath(path)
                context.setFillColor(tint.cgColor)
                context.fillPath()
            }
        }
        root.addSublayer(line.layer)
        root.addSublayer(sparks.layer)
    }

    override func begin(reduceMotion: Bool) { super.begin(reduceMotion: reduceMotion); sparks.begin() }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        line.update(points, share: 0.7, length: length)
        guard let head = points.last, !stars.isEmpty else { return }
        sparks.moved(to: head, reduceMotion: reduceMotion) { item, head in
            item.contents = stars[Int.random(in: 0..<stars.count)]
            let angle = CGFloat.random(in: 0..<(2 * .pi)), reach = CGFloat.random(in: 12...34)
            return Drops.flight(from: head, by: CGVector(dx: cos(angle) * reach, dy: sin(angle) * reach),
                                duration: .random(in: 0.45...0.7), turn: .random(in: -2...2),
                                scale: (.random(in: 0.7...1.2), 0.2), fade: [1, 1, 0])
        }
    }

    override func clear() { super.clear(); line.clear(); sparks.clear() }
}

/// Lightning: a white-hot bolt in a blue glow, striking afresh about 18 times a second: big kinks with small ones on
/// them, forks thrown ahead, a thin second arc winding round it, the last strike still fading behind the new one, and
/// sparks. On lift it discharges once, brighter, and its white-hot middle is the last to go. Redrawn in beta 40 (it was
/// a flat blue band round a line).
final class LightningArt: TrailArt {
    /// Strikes ready at a time: every move draws all of them along the new line, and Core Animation shows one after
    /// another, so the bolt crackles while the finger rests too, with no timer.
    private static let strikes = 6
    private static let strikeTime: CFTimeInterval = 0.055
    /// How bright and thick each strike is: uneven, as real ones are.
    private static let power: [CGFloat] = [1, 0.8, 1.3, 0.85, 1.05, 0.7]
    /// Kinks along the bolt: a small one every `fine` points, on top of a big one every `coarse`.
    private static let fine: CGFloat = 8, coarse: CGFloat = 31

    private let halo: TrailHalo
    private let bolt = CALayer()
    /// The strike before, dim, for a moment.
    private let ghost = CAShapeLayer()
    private let outer = CAShapeLayer()
    private let inner = CAShapeLayer()
    private let core = CAShapeLayer()
    private let sparks: Drops
    private var noise = TrailNoise()
    /// How far the finger has gone: kinks keep about the same place on the keys while the line grows past them.
    private var travelled: CGFloat = 0
    private var lastHead: CGPoint?
    private var began: CFTimeInterval = 0
    /// The line last drawn, for the discharge on lift; let go in `clear()`.
    private var last: [CGPoint] = []

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let glow = TrailArt(length: length, scale: scale, dark: dark).softGlow(96, dark ? 0x3F6BFF : 0x4C8DFF)
        halo = TrailHalo(pictures: [glow], size: 96, gap: 13, length: length, scale: scale)
        sparks = Drops(count: 18, size: CGSize(width: 12, height: 12), gap: 24, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        TrailArt.quiet(bolt)
        // Real blur (a shadow) round thin shapes: the wide one lights the keys, the tight one is the bolt's own edge. Every
        // shape is filled and thins to nothing: a stroke as wide all along ended each fork in a blunt stub, like a twig.
        let lights: [(CAShapeLayer, CGColor, CGColor, CGFloat)] = dark
            ? [(ghost, TrailArt.color(0x6C7BFF, 0.7), TrailArt.color(0x5B5BFF), 4),
               (outer, TrailArt.color(0x2E62FF), TrailArt.color(0x2E62FF), 11),
               (inner, TrailArt.color(0x6CC6FF), TrailArt.color(0x3FA2FF), 4)]
            : [(ghost, TrailArt.color(0x7C8CFF, 0.6), TrailArt.color(0x818CF8), 3),
               (outer, TrailArt.color(0x3B82F6), TrailArt.color(0x3B82F6), 8),
               (inner, TrailArt.color(0x2563EB), TrailArt.color(0x3B82F6), 3)]
        for (layer, colour, light, blur) in lights {
            layer.fillColor = colour
            layer.shadowColor = light
            layer.shadowOffset = .zero
            layer.shadowRadius = blur
            layer.shadowOpacity = 1
        }
        core.fillColor = UIColor.white.cgColor
        [ghost, outer, inner, core].forEach {
            TrailArt.quiet($0)
            bolt.addSublayer($0)
        }
        let spark = picture(CGSize(width: 12, height: 12)) { context in
            context.setShadow(offset: .zero, blur: 4, color: TrailArt.color(dark ? 0x4FB3FF : 0x2563EB))
            context.setFillColor(TrailArt.color(dark ? 0xFFFFFF : 0x2563EB))
            for _ in 0..<2 { context.fillEllipse(in: CGRect(x: 4.6, y: 4.6, width: 2.8, height: 2.8)) }
        }
        sparks.items.forEach { $0.contents = spark }
        root.addSublayer(halo.layer)
        root.addSublayer(bolt)
        root.addSublayer(sparks.layer)
    }

    override func layout(_ bounds: CGRect) {
        super.layout(bounds)
        [ghost, outer, inner, core].forEach { $0.frame = bounds }
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        noise = TrailNoise()
        travelled = 10_000   // far from 0, so places along the line never go negative
        lastHead = nil
        began = CACurrentMediaTime()
        sparks.begin()
        let flicker = CAKeyframeAnimation(keyPath: "opacity")
        flicker.values = Self.power.map { min(1, 0.45 + 0.55 * $0) }
        strike(halo.layer, flicker, key: "flicker")
        // The strike before, fading within each strike's time.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.8
        fade.toValue = 0.1
        fade.duration = Self.strikeTime
        fade.beginTime = began
        loop(ghost, fade, key: "fade")
    }

    /// One value per strike, in step with the bolt whenever it's added.
    private func strike(_ layer: CALayer, _ animation: CAKeyframeAnimation, key: String) {
        animation.calculationMode = .discrete
        animation.duration = Self.strikeTime * Double(Self.strikes)
        animation.beginTime = began
        loop(layer, animation, key: key)
    }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        guard let head = line.last else { return }
        if let lastHead { travelled += hypot(head.x - lastHead.x, head.y - lastHead.y) }
        lastHead = head
        last = line
        let ruler = TrailRuler(line)
        halo.update(ruler, length: length, strength: { 0.62 * pow(1 - $0, 0.8) }, width: { 1 - 0.35 * $0 })
        let drawn = (0..<(reduceMotion ? 1 : Self.strikes)).map { strikePaths(ruler, strike: $0, power: Self.power[$0]) }
        guard let first = drawn.first else { return }
        show(first)
        guard !reduceMotion else { return }
        ghost.path = first.solid
        let edges = drawn.map(\.edge), solids = drawn.map(\.solid)
        let shown = [(outer, edges), (inner, edges), (core, solids),
                     (ghost, solids.indices.map { solids[($0 + Self.strikes - 1) % Self.strikes] })]
        for (layer, paths) in shown {
            let run = CAKeyframeAnimation(keyPath: "path")
            run.values = paths
            strike(layer, run, key: "strike")
        }
        sparks.moved(to: head, reduceMotion: reduceMotion) { _, head in Self.spark(from: head) }
    }

    /// One strike: its blue edge and its white-hot middle, both filled.
    private typealias Strike = (edge: CGPath, solid: CGPath)

    private func show(_ strike: Strike) {
        outer.path = strike.edge
        inner.path = strike.edge
        core.path = strike.solid
    }

    private func strikePaths(_ ruler: TrailRuler, strike: Int, power: CGFloat, reach: CGFloat = 1) -> Strike {
        let edge = CGMutablePath(), solid = CGMutablePath()
        let whole = ruler.length, salt = strike * 11
        guard whole > 6 else { return (edge, solid) }
        /// A length of bolt, its blue edge `rim` wider than its white.
        func add(_ points: [CGPoint], from: CGFloat, to: CGFloat, rim: (from: CGFloat, to: CGFloat)) {
            TrailArt.addSliver(points, from: from, to: to, on: solid)
            TrailArt.addSliver(points, from: from + rim.from, to: to + rim.to, on: edge)
        }
        /// Pinned at the finger and at the tail, free between.
        func free(_ fromHead: CGFloat) -> CGFloat { min(1, fromHead / 24) * min(1, (whole - fromHead) / 18 + 0.15) }
        var main: [CGPoint] = [], ways: [CGVector] = [], places: [(joint: Int, fromHead: CGFloat)] = []
        var joint = Int(((travelled - whole) / Self.fine).rounded(.up))
        while true {
            let along = CGFloat(joint) * Self.fine + noise(joint, 1) * 2.4
            let fromHead = travelled - along
            if fromHead < 3 { break }
            if fromHead < whole {
                let spot = ruler.spot(fromHead)
                let push = (noise.between(along / Self.coarse, salt + 2) * 9.5 + noise(joint, salt + 3) * 3.6) * free(fromHead)
                main.append(CGPoint(x: spot.at.x - spot.way.dy * push, y: spot.at.y + spot.way.dx * push))
                ways.append(spot.way)
                places.append((joint, fromHead))
            }
            joint += 1
        }
        if let tail = ruler.line.first { main.insert(tail, at: 0) }
        if let head = ruler.line.last { main.append(head) }
        add(main, from: 0.9, to: 3.1 * power, rim: (1.4, 2.4))
        // Forks: thrown ahead of the bolt to either side, thinning to nothing, some with a fork of their own.
        for (index, place) in places.enumerated() where place.fromHead > 14 {
            let roll = noise(place.joint, salt + 4)
            guard abs(roll) > 0.74 else { continue }
            let young = 1 - place.fromHead / max(whole, length)
            let long = (15 + 30 * abs(noise(place.joint, salt + 5))) * (0.45 + 0.75 * young) * reach
            let side: CGFloat = roll > 0 ? 1 : -1
            var turn = side * (0.55 + 0.45 * abs(noise(place.joint, salt + 6)))
            var at = main[index + 1]
            var fork = [at]
            let way = ways[index], parts = 4
            for part in 1...parts {
                turn += noise(place.joint * 8 + part, salt + 7) * 0.55
                let dx = way.dx * cos(turn) - way.dy * sin(turn), dy = way.dx * sin(turn) + way.dy * cos(turn)
                at = CGPoint(x: at.x + dx * long / CGFloat(parts), y: at.y + dy * long / CGFloat(parts))
                fork.append(at)
                if part == 2, abs(noise(place.joint, salt + 8)) > 0.5 {
                    let bend = turn + side * 0.8
                    let twig = CGPoint(x: at.x + (way.dx * cos(bend) - way.dy * sin(bend)) * long * 0.4,
                                       y: at.y + (way.dx * sin(bend) + way.dy * cos(bend)) * long * 0.4)
                    add([at, twig], from: 0.8, to: 0.1, rim: (1.2, 0.3))
                }
            }
            add(fork, from: 1.7 * power, to: 0.1, rim: (2.1, 0.3))
        }
        // A thin second arc winding round the bolt.
        if whole > 60 {
            var arc: [CGPoint] = []
            var fromHead = min(whole, length * 0.85)
            while fromHead > 0 {
                let along = travelled - fromHead, kink = noise.between(along / 23, salt + 9)
                // Tied to the bolt at both ends.
                let free = sin(.pi * min(1, fromHead / min(whole, length * 0.85)))
                let push = (kink * 19 + noise(Int(along), salt + 10) * 2.5) * free
                let spot = ruler.spot(fromHead)
                arc.append(CGPoint(x: spot.at.x - spot.way.dy * push, y: spot.at.y + spot.way.dx * push))
                fromHead -= 11.5
            }
            TrailArt.addSliver(arc, from: 0.7, to: 1.1, on: solid)
            TrailArt.addSliver(arc, from: 1.4, to: 2, on: edge)
        }
        return (edge, solid)
    }

    /// Thrown up and out, then falling.
    private static func spark(from head: CGPoint) -> CAAnimation {
        let out = CGFloat.random(in: -34...34), up = CGFloat.random(in: 8...30), down = CGFloat.random(in: 14...40)
        let arc = CGMutablePath()
        arc.move(to: head)
        arc.addQuadCurve(to: CGPoint(x: head.x + out, y: head.y + down), control: CGPoint(x: head.x + out * 0.55, y: head.y - up))
        let fly = CAKeyframeAnimation(keyPath: "position")
        fly.path = arc
        fly.calculationMode = .paced
        let size = CABasicAnimation(keyPath: "transform.scale")
        size.fromValue = CGFloat.random(in: 0.9...1.5)
        size.toValue = 0.3
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0.5, 1, 0]
        let group = CAAnimationGroup()
        group.animations = [fly, size, fade]
        group.duration = .random(in: 0.35...0.6)
        return group
    }

    /// The discharge: one last strike, thicker and with longer forks. It flashes twice; then its light goes, and what's
    /// left is a thin hot thread, the last to cool. (Left thick, it was a flat blue shape, like a branch.)
    override func end() {
        guard !reduceMotion, last.count > 2, let head = last.last else { return }
        let ruler = TrailRuler(last)
        let final = strikePaths(ruler, strike: Self.strikes + 1, power: 1.7, reach: 1.5)
        let thread = strikePaths(ruler, strike: Self.strikes + 1, power: 0.35, reach: 1.5)
        [ghost, outer, inner, core].forEach { $0.removeAnimation(forKey: "strike") }
        ghost.path = nil
        show(final)
        halo.layer.removeAnimation(forKey: "flicker")
        let flash = CAKeyframeAnimation(keyPath: "opacity")
        flash.values = [1, 1, 0.3, 0.3, 1, 1]
        flash.keyTimes = [0, 0.16, 0.17, 0.27, 0.28, 1]
        flash.duration = SwipeTrailLook.lightning.linger
        bolt.add(flash, forKey: Self.finish)
        let out = CAKeyframeAnimation(keyPath: "opacity")
        out.values = [1, 1, 0, 0]
        out.keyTimes = [0, 0.3, 0.7, 1]
        let thin = CAKeyframeAnimation(keyPath: "path"), cool = CAKeyframeAnimation(keyPath: "fillColor")
        thin.values = [final.solid, final.solid, thread.solid, thread.solid]   // the same places, so one turns into the other
        thin.keyTimes = [0, 0.28, 0.5, 1]
        let white = TrailArt.color(0xFFFFFF)
        cool.values = [white, white, TrailArt.color(dark ? 0xCFE6FF : 0x2563EB), TrailArt.color(dark ? 0x6FA4FF : 0x3B82F6)]
        // On light keys white until it's thin (blue and still thick, it was a twig); on dark ones white would go grey.
        cool.keyTimes = dark ? [0, 0.3, 0.5, 1] : [0, 0.5, 0.65, 1]
        let cooling = CAAnimationGroup()
        cooling.animations = [thin, cool]
        let ending: [(CALayer, CAAnimation)] = [(outer, out), (inner, out), (halo.layer, out), (core, cooling)]
        for (layer, animation) in ending {
            animation.duration = SwipeTrailLook.lightning.linger
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false   // `clear()` takes it off
            layer.add(animation, forKey: Self.finish)
        }
        sparks.burst(7, at: head) { _, head in Self.spark(from: head) }
    }

    override func clear() {
        super.clear()
        halo.clear()
        [ghost, outer, inner, core].forEach { $0.path = nil }
        sparks.clear()
        last = []
        lastHead = nil
    }
}

/// Hearts: pink hearts floating up from where the finger goes, over a thin pink line.
final class HeartsArt: TrailArt {
    private let line = Stroke(width: 3.5, color: TrailArt.color(0xFF5FA2, 0.75))
    private let hearts: Drops
    private var pictures: [CGImage] = []

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        hearts = Drops(count: 26, size: CGSize(width: 20, height: 18), gap: 14, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        let tints: [UIColor] = [UIColor(red: 1, green: 0.3, blue: 0.6, alpha: 1), UIColor(red: 1, green: 0.55, blue: 0.75, alpha: 1),
                                UIColor(red: 0.85, green: 0.45, blue: 1, alpha: 1)]
        pictures = tints.compactMap { tint in
            picture(CGSize(width: 24, height: 22)) { context in
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 12, y: 21))
                path.addCurve(to: CGPoint(x: 1, y: 7), control1: CGPoint(x: 6, y: 16), control2: CGPoint(x: 1, y: 12))
                path.addCurve(to: CGPoint(x: 12, y: 5), control1: CGPoint(x: 1, y: 1), control2: CGPoint(x: 9, y: 0))
                path.addCurve(to: CGPoint(x: 23, y: 7), control1: CGPoint(x: 15, y: 0), control2: CGPoint(x: 23, y: 1))
                path.addCurve(to: CGPoint(x: 12, y: 21), control1: CGPoint(x: 23, y: 12), control2: CGPoint(x: 18, y: 16))
                context.addPath(path)
                context.setFillColor(tint.cgColor)
                context.fillPath()
            }
        }
        root.addSublayer(line.layer)
        root.addSublayer(hearts.layer)
    }

    override func begin(reduceMotion: Bool) { super.begin(reduceMotion: reduceMotion); hearts.begin() }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        line.update(points, share: 0.6, length: length)
        guard let head = points.last, !pictures.isEmpty else { return }
        hearts.moved(to: head, reduceMotion: reduceMotion) { item, head in
            item.contents = pictures[Int.random(in: 0..<pictures.count)]
            return Drops.flight(from: head, by: CGVector(dx: .random(in: -18...18), dy: .random(in: -60 ... -35)),
                                duration: .random(in: 0.8...1.0), turn: .random(in: -0.5...0.5),
                                scale: (0.6, .random(in: 0.95...1.25)), fade: [1, 0.9, 0])
        }
    }

    override func clear() { super.clear(); line.clear(); hearts.clear() }
}

/// Galaxy: a soft tear into deep space along the line: clouds of violet, pink and blue drifting behind it, stars at two
/// depths sliding past at their own speeds, and a haze round it. Stars blink off it, and now and then one shoots away.
/// On lift it bursts into stars. Redrawn in beta 40 (it was a flat ribbon with dots). A cloud, never a body: puffs that
/// stay where the finger left them, with no head, no tail and no outline (nor a line down the middle: a spine). Letters
/// show through it.
final class GalaxyArt: TrailArt {
    private let haze: TrailHalo
    /// What's seen through the tear, cut to its shape.
    private let space = CALayer()
    private let tear: TrailPuffs
    private let clouds: TrailTile
    private let farStars: TrailTile
    private let nearStars: TrailTile
    private let stars: Drops
    private let shooting: Drops
    /// The line last drawn, for the burst on lift; let go in `clear()`.
    private var last: [CGPoint] = []

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let artist = TrailArt(length: length, scale: scale, dark: dark)
        let hues: [UInt32] = dark ? [0xFF3D9A, 0x9B4DFF, 0x3D6BFF] : [0xF472B6, 0xA78BFA, 0x93C5FD]
        haze = TrailHalo(pictures: hues.map { artist.softGlow(88, $0) }, size: 88, gap: 13, length: length, scale: scale)
        tear = TrailPuffs(pictures: (0..<5).map { _ in artist.puff(64) }, size: 64, gap: 10, length: length)
        clouds = TrailTile(picture: Self.clouds(artist), size: CGSize(width: 240, height: 140), cycle: 4.6)
        farStars = TrailTile(picture: Self.stars(artist, CGSize(width: 150, height: 110), count: 46, radius: 0.4...0.9, glow: 0),
                             size: CGSize(width: 150, height: 110), cycle: 3.6)
        nearStars = TrailTile(picture: Self.stars(artist, CGSize(width: 190, height: 130), count: 24, radius: 0.9...1.7, glow: 3),
                              size: CGSize(width: 190, height: 130), cycle: 2.6)
        stars = Drops(count: 40, size: CGSize(width: 14, height: 14), gap: 9, scale: scale)
        shooting = Drops(count: 4, size: CGSize(width: 30, height: 6), gap: 150, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        // White-hot in dark; on light keys only their colours show.
        let tints: [(hot: UInt32, glow: UInt32)] = dark
            ? [(0xFFFFFF, 0x9FB4FF), (0xFFFFFF, 0xFF8AD1), (0xFFFFFF, 0xC79BFF), (0xFFF6DA, 0xFFC86B)]
            : [(0x3B5BFF, 0x7C9BFF), (0xE11D8F, 0xFF7AC4), (0x6D28D9, 0xA78BFA), (0x4338CA, 0x818CF8)]
        let blinking = tints.compactMap { tint in
            picture(CGSize(width: 14, height: 14)) { context in
                context.setFillColor(TrailArt.color(tint.hot))
                for blur in [5.0, 2.5, 0] {
                    context.setShadow(offset: .zero, blur: blur, color: TrailArt.color(tint.glow))
                    context.fillEllipse(in: CGRect(x: 5.4, y: 5.4, width: 3.2, height: 3.2))
                }
            }
        }
        for (index, star) in stars.items.enumerated() where !blinking.isEmpty { star.contents = blinking[index % blinking.count] }
        let streak = streakPicture(26, thick: 1.8, margin: 2, hot: dark ? 0xFFFFFF : 0x6D28D9, colour: dark ? 0xB9A2FF : 0xA78BFA)
        shooting.items.forEach { $0.contents = streak }
        TrailArt.quiet(space)
        [clouds, farStars, nearStars].forEach { space.addSublayer($0.layer) }
        space.mask = tear.layer
        [haze.layer, space, stars.layer, shooting.layer].forEach(root.addSublayer)
    }

    /// Clouds of light on the dark of space, running on past every edge into the next tile. Soft, so few dots will do.
    private static func clouds(_ artist: TrailArt) -> CGImage? {
        let size = CGSize(width: 240, height: 140)
        return artist.picture(size, scale: 1) { context in
            // Bright, for it's thin: letters show through it. (On light keys, as dark as space it looked like a solid thing.)
            context.setFillColor(TrailArt.color(artist.dark ? 0x4A1FE0 : 0x4C1FC4))
            context.fill(CGRect(origin: .zero, size: size))
            context.setBlendMode(.screen)
            let hues: [UInt32] = [0x7B2FF7, 0xF72585, 0x4361EE, 0xFF3D9A, 0x9D2BFF, 0x2E7BFF, 0xF72585, 0x35C9FF]
            for cloud in 0..<44 {
                let bright = cloud >= 30   // small hot knots over the wide clouds
                let reach = bright ? CGFloat.random(in: 8...18) : CGFloat.random(in: 18...36)
                let hue = bright ? (cloud % 3 == 0 ? 0x9FE8FF : 0xFFC4F0) : hues[cloud % hues.count]
                let full: CGFloat = bright ? 0.9 : artist.dark ? 0.9 : 0.7
                let colours = [full, full * 0.4, 0].map { TrailArt.color(hue, $0) }
                guard let gradient = TrailArt.gradient(colours, [0, 0.5, 1]) else { return }
                let at = CGPoint(x: .random(in: 0..<size.width), y: .random(in: 0..<size.height))
                for x in [-size.width, 0, size.width] {
                    for y in [-size.height, 0, size.height] {
                        let middle = CGPoint(x: at.x + x, y: at.y + y)
                        context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                                   endRadius: reach, options: [])
                    }
                }
            }
        }
    }

    /// Stars on nothing, clear of the tile's edges so none is cut.
    private static func stars(_ artist: TrailArt, _ size: CGSize, count: Int, radius: ClosedRange<CGFloat>,
                              glow: CGFloat) -> CGImage? {
        artist.picture(size) { context in
            context.setShadow(offset: .zero, blur: glow, color: glow > 0 ? TrailArt.color(0xFFC2F0) : nil)
            for _ in 0..<count {
                let r = CGFloat.random(in: radius)
                context.setFillColor(UIColor(white: 1, alpha: .random(in: 0.55...1)).cgColor)
                context.fillEllipse(in: CGRect(x: .random(in: 4...(size.width - 8)), y: .random(in: 4...(size.height - 8)),
                                               width: r * 2, height: r * 2))
            }
        }
    }

    override func layout(_ bounds: CGRect) {
        super.layout(bounds)
        tear.layer.frame = bounds
        [clouds, farStars, nearStars].forEach { $0.layout(bounds) }
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        [clouds, farStars, nearStars].forEach { $0.run(in: self) }
        [stars, shooting].forEach { $0.begin() }
    }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        guard let head = line.last else { return }
        last = line
        let ruler = TrailRuler(line)
        let wide: (CGFloat) -> CGFloat = { [length] share in
            SwipeTrailGeometry.width(fromHead: share * length, full: 1, length: length, shape: shape)
        }
        haze.update(ruler, length: length, strength: { [dark] in (dark ? 0.36 : 0.3) * pow(1 - $0, 0.6) },
                    width: { 0.45 + 0.55 * wide($0) })
        tear.update(ruler, shape: shape, strength: dark ? 0.62 : 0.5, stray: 8)
        stars.moved(to: head, reduceMotion: reduceMotion) { _, head in
            Self.blink(from: CGPoint(x: head.x + .random(in: -9...9), y: head.y + .random(in: -9...9)), reach: 10...28)
        }
        shooting.moved(to: head, reduceMotion: reduceMotion) { _, head in
            let from = CGPoint(x: head.x + .random(in: -14...14), y: head.y + .random(in: -16...4))
            let angle = Bool.random() ? CGFloat.random(in: 0.25...0.65) : .pi - CGFloat.random(in: 0.25...0.65)
            let far = CGFloat.random(in: 80...130), turned = CATransform3DMakeRotation(angle, 0, 0, 1)
            let grow = CAKeyframeAnimation(keyPath: "transform")
            grow.values = [0.2, 1.7, 1.2, 0.3].map { NSValue(caTransform3D: CATransform3DScale(turned, $0, 1, 1)) }
            let fly = Drops.flight(from: from, by: CGVector(dx: cos(angle) * far, dy: sin(angle) * far),
                                   duration: 0.5, fade: [0, 1, 1, 0])
            return Self.group([grow], in: fly)
        }
    }

    /// `parts` played with a flight, in place of its own turning and growing.
    private static func group(_ parts: [CAAnimation], in flight: CAAnimation) -> CAAnimation {
        guard let group = flight as? CAAnimationGroup else { return flight }
        let rest = (group.animations ?? []).filter { !(($0 as? CAPropertyAnimation)?.keyPath ?? "").hasPrefix("transform") }
        group.animations = rest + parts
        return group
    }

    /// A star drifting off, twinkling as it goes out.
    private static func blink(from start: CGPoint, reach: ClosedRange<CGFloat>) -> CAAnimation {
        let angle = CGFloat.random(in: 0..<(2 * .pi)), far = CGFloat.random(in: reach), size = CGFloat.random(in: 0.45...1.35)
        return Drops.flight(from: start, by: CGVector(dx: cos(angle) * far, dy: sin(angle) * far),
                            duration: .random(in: 0.7...1.25), scale: (size, size * 0.5), fade: [0, 1, 0.35, 1, 0.5, 0.95, 0])
    }

    /// It comes apart into stars, from all along the line.
    override func end() {
        guard !reduceMotion, last.count > 2 else { return }
        let ruler = TrailRuler(last)
        stars.burst(24, at: .zero) { _, _ in
            Self.blink(from: ruler.spot(.random(in: 0...max(1, ruler.length))).at, reach: 22...64)
        }
        let close = CABasicAnimation(keyPath: "opacity")
        close.fromValue = 1
        close.toValue = 0
        close.duration = SwipeTrailLook.galaxy.linger * 0.6
        close.fillMode = .forwards
        close.isRemovedOnCompletion = false   // `clear()` takes it off
        [space, haze.layer].forEach { $0.add(close, forKey: Self.finish) }
    }

    override func clear() {
        super.clear()
        haze.clear()
        tear.clear()
        [stars, shooting].forEach { $0.clear() }
        last = []
    }
}

/// Glitch: red and cyan copies of the line jumping out of step around a white one, like a broken screen.
final class GlitchArt: TrailArt {
    private let red = Stroke(width: 6, color: TrailArt.color(0xFF2E63, 0.9))
    private let cyan = Stroke(width: 6, color: TrailArt.color(0x08D9D6, 0.9))
    private let white = Stroke(width: 4, color: TrailArt.color(0xFFFFFF))

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        super.init(length: length, scale: scale, dark: dark)
        if !dark { white.layer.strokeColor = TrailArt.color(0x111111) }
        [red.layer, cyan.layer, white.layer].forEach(root.addSublayer)
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        red.layer.setAffineTransform(CGAffineTransform(translationX: -3, y: 0))
        cyan.layer.setAffineTransform(CGAffineTransform(translationX: 3, y: 0))
        for (layer, side) in [(red.layer, CGFloat(-1)), (cyan.layer, CGFloat(1)), (white.layer, CGFloat(0))] {
            let jump = CAKeyframeAnimation(keyPath: "transform.translation")
            jump.values = (0..<8).map { step -> NSValue in
                let still = step % 3 != 0   // mostly in place, then a jump
                let x = side * 3 + (still ? 0 : CGFloat.random(in: -7...7))
                let y = still ? 0 : CGFloat.random(in: -3...3)
                return NSValue(cgSize: CGSize(width: x, height: y))
            }
            jump.calculationMode = .discrete
            jump.duration = Double.random(in: 0.45...0.7)
            loop(layer, jump, key: "glitch")
        }
    }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        red.update(line, share: 0.85, length: length)
        cyan.update(line, share: 0.85, length: length)
        white.update(line, share: 0.7, length: length)
    }

    override func clear() {
        super.clear()
        [red, cyan, white].forEach { $0.clear(); $0.layer.setAffineTransform(.identity) }
    }
}

/// Pixel: squares on a grid under the line, in 8-bit colours, fading in steps toward the tail.
final class PixelArt: TrailArt {
    private static let cell: CGFloat = 10
    private static let palette: [UInt32] = [0xFF3B5C, 0xFF9F1C, 0xFFE14D, 0x3DDC84, 0x29B6F6, 0x7C4DFF, 0xFF6EC7]
    /// On light keys: deeper colours that fade less (the bright ones washed out on white keys).
    private static let lightPalette: [UInt32] = [0xE11D48, 0xEA580C, 0xD49B00, 0x16A34A, 0x0284C7, 0x6D28D9, 0xDB2777]
    private let stamps: Stamps

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        stamps = Stamps(count: Int(length / Self.cell) * 2 + 4, size: CGSize(width: Self.cell - 2, height: Self.cell - 2))
        super.init(length: length, scale: scale, dark: dark)
        root.addSublayer(stamps.layer)
    }

    override func layout(_ bounds: CGRect) { root.frame = bounds; stamps.layout(bounds) }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        // Every grid square the line crosses, the finger's first, each once.
        let parts = SwipeTrailGeometry.pieces(line, pieceLength: Self.cell / 2)
        var seen = Set<Int>()
        var squares: [(x: Int, y: Int, fromHead: CGFloat)] = []
        for part in parts {
            guard let at = part.points.last else { continue }
            let x = Int((at.x / Self.cell).rounded(.down)), y = Int((at.y / Self.cell).rounded(.down))
            if seen.insert(x &* 4096 &+ y).inserted { squares.append((x, y, part.fromHead)) }
        }
        for (index, item) in stamps.items.enumerated() {
            guard index < squares.count else {
                item.isHidden = true
                continue
            }
            let square = squares[index]
            item.isHidden = false
            item.position = CGPoint(x: (CGFloat(square.x) + 0.5) * Self.cell, y: (CGFloat(square.y) + 0.5) * Self.cell)
            let palette = dark ? Self.palette : Self.lightPalette
            let colour = palette[((square.x &* 7 &+ square.y &* 3) % palette.count + palette.count) % palette.count]
            item.backgroundColor = TrailArt.color(colour)
            // Four steps, like an old screen.
            let step = min(3, Int(square.fromHead / (length / 4)))
            let steps: [Float] = dark ? [1, 0.75, 0.5, 0.25] : [1, 0.85, 0.65, 0.45]
            item.opacity = steps[step]
        }
    }

    override func clear() { super.clear(); stamps.clear() }
}

// MARK: - Round 3: bold looks

extension TrailArt {
    /// A soft round glow, `core` in the middle fading out through `colour`: drawn once.
    func glowPicture(_ size: CGFloat, colour: UIColor, core: UIColor) -> CGImage? {
        picture(CGSize(width: size, height: size)) { context in
            let colours = [core.cgColor, colour.withAlphaComponent(0.6).cgColor, colour.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours,
                                            locations: [0, 0.3, 1]) else { return }
            let middle = CGPoint(x: size / 2, y: size / 2)
            context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                       endRadius: size / 2, options: [])
        }
    }

    /// The line moved sideways at every point (positive = to the right of the way the finger goes).
    static func sideways(_ line: [CGPoint], by distance: CGFloat) -> [CGPoint] {
        guard line.count > 1, distance != 0 else { return line }
        return line.indices.map { index in
            let before = line[max(0, index - 1)], after = line[min(line.count - 1, index + 1)]
            let run = max(hypot(after.x - before.x, after.y - before.y), 0.001)
            return CGPoint(x: line[index].x - (after.y - before.y) / run * distance,
                           y: line[index].y + (after.x - before.x) / run * distance)
        }
    }

    /// Across the line at the finger (unit length, to the right of the way it goes); nil while it's still a dot.
    static func across(_ line: [CGPoint]) -> CGVector? {
        guard let head = line.last, let back = SwipeTrailGeometry.lastStretch(line, length: 10).first else { return nil }
        let run = hypot(head.x - back.x, head.y - back.y)
        guard run > 0.5 else { return nil }
        return CGVector(dx: -(head.y - back.y) / run, dy: (head.x - back.x) / run)
    }

    /// A colour `share` of the way from one to the other.
    static func mixed(_ from: UInt32, _ to: UInt32, _ share: CGFloat, alpha: CGFloat = 1) -> CGColor {
        func part(_ hex: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((hex >> shift) & 0xFF) / 255 }
        let t = min(max(share, 0), 1)
        return UIColor(red: part(from, 16) + (part(to, 16) - part(from, 16)) * t,
                       green: part(from, 8) + (part(to, 8) - part(from, 8)) * t,
                       blue: part(from, 0) + (part(to, 0) - part(from, 0)) * t, alpha: alpha).cgColor
    }

    /// `count` key times spread evenly from `start` to the end.
    static func times(from start: Double, count: Int) -> [NSNumber] {
        (0..<count).map { NSNumber(value: start + (1 - start) * Double($0) / Double(max(1, count - 1))) }
    }
}

extension Stroke {
    /// Any line, as it is.
    func set(_ points: [CGPoint]) {
        guard points.count > 1 else { layer.path = nil; return }
        let path = CGMutablePath()
        path.addLines(between: points)
        layer.path = path
    }
}

/// Fireworks: a lit fuse, white-hot at the finger and spitting sparks, throwing shells off the line as it goes. Each
/// bursts in a flash that lights the keys into sparks of its own: thrown out fast, slowed by the air, falling, and
/// crackling out one by one. On lift, three more go off together. Redrawn in beta 40 (a burst was one picture growing,
/// every ray alike: it read as a dandelion).
final class FireworksArt: TrailArt {
    private static let gap: CGFloat = 105
    private static let sparksEach = 26
    /// Out from the line to where it bursts.
    private static let rise: CFTimeInterval = 0.1

    /// One shell: the comet that carries it out from the line, and where it bursts a layer with all that flies from there.
    private final class Shell {
        let comet = CALayer(), burst = CALayer()
        let light = CALayer(), flash = CALayer()
        let sparks = (0..<FireworksArt.sparksEach).map { _ in CALayer() }
        var bursting: [CALayer] { [light] + sparks + [flash] }
    }
    private struct Colour { let light: CGImage?, spark: CGImage?, inner: CGImage? }
    /// How far the sparks of a worked-out burst get; a shell is grown or shrunk from there.
    private static let reach: CGFloat = 46

    private let warmth: TrailHalo
    private let fuse = CAShapeLayer()
    /// Full size (the base layout sizes it), so what moves with the finger in it keeps its own size.
    private let holder = CALayer()
    private let hand = CALayer()
    private let sizzle: [CALayer]
    private let embers: Drops
    private let sky = CALayer()
    private let shells = (0..<11).map { _ in Shell() }
    private var colours: [Colour] = []
    /// Bursts worked out ahead, one flight for each of a shell's layers: working them out as one goes off took over 1 ms.
    private let bursts = (0..<6).map { _ in FireworksArt.burst() }
    private var next = 0
    private var shot = 0
    private var lastBurst = 0
    private var side: CGFloat = 1
    private var travelled: CGFloat = 0
    private var lastHead: CGPoint?
    /// The line last drawn, for the finale on lift; let go in `clear()`.
    private var last: [CGPoint] = []

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let artist = TrailArt(length: length, scale: scale, dark: dark)
        warmth = TrailHalo(pictures: [artist.softGlow(72, dark ? 0xFF8A1F : 0xFDBA74)], size: 72, gap: 12, length: length * 0.6,
                           scale: scale)
        sizzle = (0..<14).map { _ in CALayer() }
        embers = Drops(count: 26, size: CGSize(width: 8, height: 8), gap: 12, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        // Each shell's own colour, with a second one in its middle (no yellow in the pink one: that's a flower).
        let pairs: [(hot: UInt32, outer: UInt32, inner: UInt32)] = dark
            ? [(0xFFF7DC, 0xFFB01F, 0xFF5A36), (0xFFE9FB, 0xFF3DB8, 0xA66BFF), (0xE6FBFF, 0x2FA8FF, 0xF4FBFF),
               (0xF3FFE0, 0x57E33B, 0xFFD84A), (0xF6EAFF, 0xA64DFF, 0x4FD8FF), (0xFFE9E2, 0xFF4B3D, 0xFFE08A)]
            : [(0xB45309, 0xF59E0B, 0xEA580C), (0xBE185D, 0xEC4899, 0x8B5CF6), (0x1D4ED8, 0x3B82F6, 0x06B6D4),
               (0x15803D, 0x22C55E, 0xEAB308), (0x6D28D9, 0xA855F7, 0x0EA5E9), (0xB91C1C, 0xEF4444, 0xF59E0B)]
        colours = pairs.map { pair in
            // (Thinner on light keys, where the same sparks looked like nails.)
            Colour(light: softGlow(60, pair.outer),
                   spark: streakPicture(20, thick: dark ? 1.9 : 1.5, margin: 3, hot: pair.hot, colour: pair.outer),
                   inner: streakPicture(20, thick: dark ? 1.6 : 1.3, margin: 3, hot: pair.hot, colour: pair.inner))
        }
        let flash = softGlow(60, dark ? 0xFFE3A8 : 0xFDBA74, core: dark ? 0xFFFFFF : 0xFFF7ED, coreShare: 0.35)
        let gold = streakPicture(20, thick: 1.8, margin: 3, hot: dark ? 0xFFFFFF : 0xC2410C, colour: dark ? 0xFFB648 : 0xF97316)
        for shell in shells {
            for spark in shell.sparks + [shell.comet] {
                spark.bounds = CGRect(x: 0, y: 0, width: 26, height: 8)
                spark.anchorPoint = CGPoint(x: 0.85, y: 0.5)   // its tip
            }
            shell.comet.contents = gold
            shell.flash.contents = flash
            [shell.flash, shell.light].forEach { $0.bounds = CGRect(x: 0, y: 0, width: 30, height: 30) }
            for layer in shell.bursting + [shell.comet] {
                TrailArt.quiet(layer)
                layer.contentsScale = scale
                layer.opacity = 0   // seen only while its animation runs
                layer.isHidden = true
            }
            TrailArt.quiet(shell.burst)
            shell.bursting.forEach(shell.burst.addSublayer)
            [shell.burst, shell.comet].forEach(sky.addSublayer)
        }
        fuse.fillColor = TrailArt.color(dark ? 0xFFF4D6 : 0xC2410C)
        fuse.shadowColor = TrailArt.color(dark ? 0xFF8A1F : 0xFB923C)
        fuse.shadowOffset = .zero
        fuse.shadowRadius = 5
        fuse.shadowOpacity = 1
        hand.bounds = CGRect(x: 0, y: 0, width: 28, height: 28)
        hand.contents = softGlow(28, dark ? 0xFFB04A : 0xFB923C, core: dark ? 0xFFFFFF : 0xEA580C, coreShare: 0.4)
        hand.contentsScale = scale
        hand.isHidden = true
        for spit in sizzle {
            spit.bounds = CGRect(x: 0, y: 0, width: 26, height: 8)
            spit.contents = gold
            spit.contentsScale = scale
            spit.position = CGPoint(x: 14, y: 14)
            spit.opacity = 0
            TrailArt.quiet(spit)
            hand.addSublayer(spit)
        }
        let ember = picture(CGSize(width: 8, height: 8)) { context in
            context.setShadow(offset: .zero, blur: 3, color: TrailArt.color(dark ? 0xFF8A1F : 0xF97316))
            context.setFillColor(TrailArt.color(dark ? 0xFFE2A0 : 0xEA580C))
            for _ in 0..<2 { context.fillEllipse(in: CGRect(x: 3, y: 3, width: 2, height: 2)) }
        }
        embers.items.forEach { $0.contents = ember }
        [fuse, holder, hand, sky].forEach(TrailArt.quiet)
        holder.addSublayer(hand)
        [warmth.layer, sky, fuse, embers.layer, holder].forEach(root.addSublayer)
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        embers.begin()
        travelled = Self.gap * 0.6   // the first goes off soon
        lastHead = nil
        // Spitting all round the finger, also while it rests: each spark four ways in turn, out past the fingertip.
        for spit in sizzle {
            let turns = 4
            var ways: [NSValue] = [], lights: [NSNumber] = [], times: [NSNumber] = []
            for turn in 0..<turns {
                let angle = CGFloat.random(in: 0..<(2 * .pi)), far = CGFloat.random(in: 22...44)
                for (reach, size) in [(CGFloat(6), CGFloat(0.3)), (far, 0.75)] {
                    let out = CATransform3DMakeTranslation(cos(angle) * reach, sin(angle) * reach, 0)
                    let turned = CATransform3DRotate(out, angle, 0, 0, 1)
                    ways.append(NSValue(caTransform3D: CATransform3DScale(turned, size, 0.8, 1)))
                }
                lights += [1, 0]
                times += [NSNumber(value: Double(turn) / Double(turns)), NSNumber(value: Double(turn + 1) / Double(turns))]
            }
            let fly = CAKeyframeAnimation(keyPath: "transform"), fade = CAKeyframeAnimation(keyPath: "opacity")
            fly.values = ways
            fade.values = lights
            [fly, fade].forEach { $0.keyTimes = times }
            let group = CAAnimationGroup()
            group.animations = [fly, fade]
            group.duration = .random(in: 0.9...1.3)
            group.timeOffset = .random(in: 0...1)
            loop(spit, group, key: "spit")
        }
        let fizz = CAKeyframeAnimation(keyPath: "transform.scale")
        fizz.values = [0.9, 1.3, 1, 1.2, 0.85, 1.35, 0.95]
        fizz.calculationMode = .discrete
        fizz.duration = 0.3
        loop(hand, fizz, key: "fizz")
    }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        guard let head = points.last else { return }
        last = points
        let ruler = TrailRuler(points)
        warmth.update(ruler, length: length * 0.6, strength: { [dark] in (dark ? 0.62 : 0.5) * pow(1 - $0, 1.2) },
                      width: { 1 - 0.4 * $0 })
        let path = CGMutablePath()
        TrailArt.addSliver(SwipeTrailGeometry.lastStretch(points, length: length * 0.5), from: 0.2, to: 3, on: path)
        fuse.path = path
        hand.position = head
        hand.isHidden = false
        embers.moved(to: head, reduceMotion: reduceMotion) { _, head in
            Drops.flight(from: CGPoint(x: head.x + .random(in: -3...3), y: head.y + .random(in: -3...3)),
                         by: CGVector(dx: .random(in: -14...14), dy: .random(in: 22...52)), duration: .random(in: 0.45...0.8),
                         timing: .easeIn, scale: (.random(in: 0.8...1.5), 0.4), fade: [1, 1, 0.4, 0.9, 0.2, 0.6, 0])
        }
        if let lastHead { travelled += hypot(head.x - lastHead.x, head.y - lastHead.y) }
        lastHead = head
        guard !reduceMotion, travelled >= Self.gap else { return }
        travelled = 0
        side = -side
        // Thrown off the line, to one side then the other, and up.
        let across = TrailArt.across(points) ?? CGVector(dx: 0, dy: -1), out = CGFloat.random(in: 16...38) * side
        fire(from: head, to: CGPoint(x: head.x + across.dx * out + .random(in: -10...10),
                                     y: head.y + across.dy * out - .random(in: 6...18)), reach: .random(in: 36...54))
    }

    /// Moments of a spark's life at which its place is worked out, close together while it's fast.
    private static let moments: [CGFloat] = [0, 0.05, 0.11, 0.19, 0.29, 0.42, 0.58, 0.78, 1]

    private static func keys(_ path: String, _ values: [Any], _ times: [Double]? = nil) -> CAKeyframeAnimation {
        let run = CAKeyframeAnimation(keyPath: path)
        run.values = values
        run.keyTimes = times?.map { NSNumber(value: $0) }
        return run
    }

    private static func played(_ parts: [CAAnimation], for duration: CFTimeInterval) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        group.animations = parts
        group.duration = duration
        return group
    }

    /// A burst round (0, 0), a flight for each layer of `Shell.bursting`: the light it throws on the keys, the sparks,
    /// the flash. The sparks are thrown out fast, slowed by the air and pulled down, then crackle out. They're seen once
    /// they're clear of the flash: close together, for a moment, they were the petals of a small flower.
    private static func burst() -> [CAAnimationGroup] {
        let light = played([keys("transform.scale", [3, reach / 7, reach / 7.5], [0, 0.2, 1]),
                            keys("opacity", [0.2, 0.8, 0], [0, 0.12, 1])], for: 0.7)
        let flash = played([keys("transform.scale", [0.6, 3.2, 1.6], [0, 0.25, 1]),
                            keys("opacity", [1, 1, 0], [0, 0.2, 1])], for: 0.26)
        let drag: CGFloat = 5.2, fall: CGFloat = 210
        let sparks = (0..<sparksEach).map { index -> CAAnimationGroup in
            let angle = (CGFloat(index) + .random(in: -0.6...0.6)) / CGFloat(sparksEach) * 2 * .pi
            let speed = reach * drag * (isInner(index) ? .random(in: 0.35...0.62) : .random(in: 0.72...1.16))
            let life = CGFloat.random(in: 0.7...1.15), turned = CATransform3DMakeRotation(angle, 0, 0, 1)
            var places: [NSValue] = [], shapes: [NSValue] = []
            for moment in moments {
                let t = moment * life
                let gone = (1 - exp(-drag * t)) / drag, before = (1 - exp(-drag * max(0, t - 0.15))) / drag
                places.append(NSValue(cgPoint: CGPoint(x: cos(angle) * speed * gone,
                                                       y: sin(angle) * speed * gone + fall * (t - gone) / drag)))
                // As long as the way it came in the last moment: a long streak, then a dot (thinner too, or it's a dart).
                let long = max(0.2, min(1.8, (gone - before) * speed / 20))
                shapes.append(NSValue(caTransform3D: CATransform3DScale(turned, long, min(1, max(0.55, long * 1.9)), 1)))
            }
            let times = moments.map { Double($0) }, seen = 0.055 / Double(life)
            let crackle = keys("opacity", [0, 0, 1, 1, 0.9, 0.25, 1, 0.15, 0.85, 0.1, 0.5, 0],
                               [0, seen, seen + 0.02, 0.42, 0.55, 0.62, 0.68, 0.75, 0.81, 0.87, 0.93, 1])
            return played([keys("position", places, times), keys("transform", shapes, times), crackle], for: Double(life))
        }
        return [light] + sparks + [flash]
    }

    /// Every fourth spark makes a second, smaller burst inside, in the shell's other colour.
    private static func isInner(_ spark: Int) -> Bool { spark % 4 == 3 }

    /// One shell: a comet out from the line to `point`, bursting there `reach` points wide each way.
    private func fire(from start: CGPoint, to point: CGPoint, reach: CGFloat, after delay: CFTimeInterval = 0) {
        guard !colours.isEmpty else { return }
        let shell = shells[next], colour = colours[shot % colours.count]
        next = (next + 1) % shells.count
        shot += 1
        let begins = CACurrentMediaTime() + delay
        shell.comet.removeAllAnimations()
        shell.comet.isHidden = false
        shell.comet.transform = CATransform3DMakeRotation(atan2(point.y - start.y, point.x - start.x), 0, 0, 1)
        let rise = Self.played([Self.keys("position", [NSValue(cgPoint: start), NSValue(cgPoint: point)]),
                                Self.keys("opacity", [1, 1, 0.6])], for: Self.rise)
        rise.beginTime = begins
        shell.comet.add(rise, forKey: "rise")
        // Six bursts, each also the other way round, never the same one twice in a row.
        lastBurst = (lastBurst + .random(in: 1..<bursts.count)) % bursts.count
        shell.burst.position = point
        let size = reach / Self.reach
        shell.burst.transform = CATransform3DMakeScale(Bool.random() ? size : -size, size, 1)
        shell.light.contents = colour.light
        for (index, spark) in shell.sparks.enumerated() { spark.contents = Self.isInner(index) ? colour.inner : colour.spark }
        for (layer, flight) in zip(shell.bursting, bursts[lastBurst]) {
            layer.removeAllAnimations()
            layer.isHidden = false
            flight.beginTime = begins + Self.rise   // the layer takes its own copy
            layer.add(flight, forKey: "drop")
        }
    }

    /// The finale: a big one at the finger and two more back along the line.
    override func end() {
        guard !reduceMotion, let head = last.last, last.count > 2 else { return }
        let ruler = TrailRuler(last)
        fire(from: head, to: CGPoint(x: head.x, y: head.y - 10), reach: 64)
        for (index, share) in [0.4, 0.8].enumerated() where ruler.length > 90 {
            let at = ruler.spot(min(ruler.length, length) * share).at
            fire(from: at, to: CGPoint(x: at.x + .random(in: -14...14), y: at.y - .random(in: 14...30)), reach: 46,
                 after: 0.05 * Double(index + 1))
        }
        fuse.path = nil
        hand.isHidden = true
    }

    override func clear() {
        super.clear()
        warmth.clear()
        fuse.path = nil
        hand.isHidden = true
        hand.position = .zero
        embers.clear()
        for shell in shells {
            (shell.bursting + [shell.comet]).forEach { $0.isHidden = true }
            shell.burst.position = .zero
        }
        last = []
        lastHead = nil
    }
}

/// Graffiti: a fat spray-paint line in a new can colour each word, with a soft overspray edge, speckles, a 3D
/// shadow, a shine, and paint drips running down off it. No lime can: with drips it read as slime.
final class GraffitiArt: TrailArt {
    private static let cans: [UInt32] = [0xFF2E97, 0x2DE2FF, 0xFF8A00, 0xB45CFF]
    private static let lightCans: [UInt32] = [0xE6007E, 0x0093CC, 0xE86A00, 0x8A2BE2]
    /// Speckles: dotted lines beside the paint, spaced unevenly so they read as spray, not as rows.
    private static let specks: [(offset: CGFloat, width: CGFloat, dashes: [NSNumber])] = [
        (-11, 2.1, [0.01, 3.1, 0.01, 6.3, 0.01, 4.2]), (11, 1.9, [0.01, 5.2, 0.01, 2.7, 0.01, 7.4]),
        (-15.5, 1.5, [0.01, 6.8, 0.01, 4.4, 0.01, 9.1]), (15.5, 1.6, [0.01, 8.3, 0.01, 3.6, 0.01, 5.9])]
    private let haze = Stroke(width: 30, color: TrailArt.color(0xFFFFFF, 0))
    private let mist = Stroke(width: 21, color: TrailArt.color(0xFFFFFF, 0))
    private let shadow = Stroke(width: 15, color: TrailArt.color(0x000000, 0))
    private let paint = Stroke(width: 15, color: TrailArt.color(0xFFFFFF, 0))
    private let shine = Stroke(width: 2.6, color: TrailArt.color(0xFFFFFF, 0.75))
    private let speckles: [Stroke]
    private let drips: Drops
    private var dripPictures: [[CGImage]] = []
    private var can = -1

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        speckles = Self.specks.map { speck in
            let stroke = Stroke(width: speck.width, color: TrailArt.color(0xFFFFFF, 0))
            stroke.layer.lineDashPattern = speck.dashes
            return stroke
        }
        drips = Drops(count: 16, size: CGSize(width: 6, height: 28), gap: 44, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        drips.items.forEach { $0.anchorPoint = CGPoint(x: 0.5, y: 0) }   // they run down from the paint
        dripPictures = (dark ? Self.cans : Self.lightCans).map { hex in
            [CGFloat(18), 26].compactMap { long in
                picture(CGSize(width: 6, height: 28)) { context in
                    // A run of paint narrowing a little, ending in a round drop.
                    context.setFillColor(TrailArt.color(hex))
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: 1, y: 0))
                    path.addLine(to: CGPoint(x: 5, y: 0))
                    path.addLine(to: CGPoint(x: 4.1, y: long - 4))
                    path.addLine(to: CGPoint(x: 1.9, y: long - 4))
                    path.closeSubpath()
                    context.addPath(path)
                    context.fillPath()
                    context.fillEllipse(in: CGRect(x: 0.4, y: long - 5.6, width: 5.2, height: 5.2))
                }
            }
        }
        shadow.layer.setAffineTransform(CGAffineTransform(translationX: 2.5, y: 3))
        shine.layer.setAffineTransform(CGAffineTransform(translationX: -1.5, y: -3.5))
        [haze, mist, shadow].forEach { root.addSublayer($0.layer) }
        speckles.forEach { root.addSublayer($0.layer) }
        root.addSublayer(drips.layer)
        [paint, shine].forEach { root.addSublayer($0.layer) }
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        drips.begin()
        // A new can each word.
        let cans = dark ? Self.cans : Self.lightCans
        can = (can + 1) % cans.count
        let hex = cans[can]
        haze.layer.strokeColor = TrailArt.color(hex, dark ? 0.12 : 0.1)
        mist.layer.strokeColor = TrailArt.color(hex, dark ? 0.3 : 0.25)
        paint.layer.strokeColor = TrailArt.color(hex)
        shadow.layer.strokeColor = TrailArt.mixed(hex, 0x000000, dark ? 0.55 : 0.4, alpha: 0.9)
        for (index, stroke) in speckles.enumerated() { stroke.layer.strokeColor = TrailArt.color(hex, index < 2 ? 0.9 : 0.65) }
    }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        for stroke in [haze, mist, shadow, paint] { stroke.update(points, length: length) }
        shine.update(points, share: 0.8, length: length)
        for (speck, stroke) in zip(Self.specks, speckles) { stroke.set(TrailArt.sideways(points, by: speck.offset)) }
        guard let head = points.last, dripPictures.indices.contains(can), !dripPictures[can].isEmpty else { return }
        let runs = dripPictures[can]
        drips.moved(to: head, reduceMotion: reduceMotion) { item, head in
            item.contents = runs[Int.random(in: 0..<runs.count)]
            item.position = CGPoint(x: head.x + .random(in: -4...4), y: head.y + 5.5)
            // Running down from the paint, then staying on it until it fades.
            let long = CGFloat.random(in: 0.55...1)
            let run = CAKeyframeAnimation(keyPath: "transform.scale.y")
            run.values = [0.05, long, long]
            run.keyTimes = [0, 0.5, 1]
            run.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear)]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.75, 1]
            let group = CAAnimationGroup()
            group.animations = [run, fade]
            group.duration = .random(in: 0.8...1.0)
            return group
        }
    }

    override func clear() {
        super.clear()
        ([haze, mist, shadow, paint, shine] + speckles).forEach { $0.clear() }
        drips.clear()
    }
}

/// Comic: a yellow ink line with a thick black outline and halftone dots, and "POW!" bursts popping off it.
final class ComicArt: TrailArt {
    private static let words = ["POW!", "BAM!", "ZAP!", "BOOM!", "WHAM!", "KAPOW!", "BANG!", "WOW!"]
    /// Halftone: rows of dots inside the ink (offset from the middle, dot size, where the dots start).
    private static let rows: [(offset: CGFloat, width: CGFloat, phase: CGFloat)] = [(-3, 1.9, 2.4), (0, 2.6, 0), (3, 1.9, 2.4)]
    private let outline = Stroke(width: 15, color: TrailArt.color(0x111111))
    private let ink = Stroke(width: 10, color: TrailArt.color(0xFFE135))
    private let dots: [Stroke]
    private let bursts: Drops
    private var pictures: [CGImage] = []
    private var side: CGFloat = 1

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        dots = Self.rows.map { row in
            let stroke = Stroke(width: row.width, color: TrailArt.color(0xFF3B30, 0.9))
            stroke.layer.lineDashPattern = [0.01, 4.8]
            stroke.layer.lineDashPhase = row.phase
            return stroke
        }
        // Pictures 76 x 56 points in 30 x 22-point layers grown by a transform.
        bursts = Drops(count: 8, size: CGSize(width: 30, height: 22), gap: 90, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        // Strong fills only: a white one went grey on dark keys.
        let fills: [(burst: UInt32, word: UInt32)] = [(0xFFE135, 0xE8202A), (0x2EC5FF, 0xFFE135), (0xFF4F9A, 0xFFF3B0),
                                                      (0xFF7A1A, 0xFFE135)]
        pictures = Self.words.enumerated().compactMap { index, word in
            let fill = fills[index % fills.count]
            return picture(CGSize(width: 76, height: 56)) { context in
                // A jagged burst, a little uneven like a hand-drawn one.
                let path = CGMutablePath()
                let spikes = 16
                for point in 0..<(spikes * 2) {
                    let angle = CGFloat(point) / CGFloat(spikes * 2) * 2 * .pi
                    let reach: CGFloat = point % 2 == 0 ? .random(in: 0.9...1) : 0.68
                    let at = CGPoint(x: 38 + cos(angle) * 35 * reach, y: 28 + sin(angle) * 25.5 * reach)
                    if point == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
                path.closeSubpath()
                context.addPath(path)
                context.setFillColor(TrailArt.color(fill.burst))
                context.setStrokeColor(TrailArt.color(0x111111))
                context.setLineWidth(2.4)
                context.setLineJoin(.miter)
                context.drawPath(using: .fillStroke)
                UIGraphicsPushContext(context)
                let base = UIFont.systemFont(ofSize: word.count > 4 ? 14 : 17, weight: .black)
                let font = base.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: 0) } ?? base
                let text = NSAttributedString(string: word, attributes: [
                    .font: font, .foregroundColor: UIColor(cgColor: TrailArt.color(fill.word)),
                    .strokeColor: UIColor(white: 0.07, alpha: 1), .strokeWidth: -4])
                let size = text.size()
                text.draw(at: CGPoint(x: 38 - size.width / 2, y: 28 - size.height / 2))
                UIGraphicsPopContext()
            }
        }
        root.addSublayer(outline.layer)
        root.addSublayer(ink.layer)
        dots.forEach { root.addSublayer($0.layer) }
        root.addSublayer(bursts.layer)
    }

    override func begin(reduceMotion: Bool) { super.begin(reduceMotion: reduceMotion); bursts.begin() }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        outline.update(points, share: 0.9, length: length)
        ink.update(points, share: 0.9, length: length)
        let kept = SwipeTrailGeometry.lastStretch(points, length: length * 0.88)
        for (row, stroke) in zip(Self.rows, dots) { stroke.set(TrailArt.sideways(kept, by: row.offset)) }
        guard let head = points.last, !pictures.isEmpty else { return }
        let across = TrailArt.across(points) ?? CGVector(dx: 0, dy: -1)
        bursts.moved(to: head, reduceMotion: reduceMotion) { item, head in
            side = -side
            item.position = CGPoint(x: head.x + across.dx * 24 * side, y: head.y + across.dy * 24 * side - 4)
            item.contents = pictures[Int.random(in: 0..<pictures.count)]
            let tilt = CGFloat.random(in: -0.35...0.35)
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [0.2, 3.0, 2.25, 2.6, 2.5, 2.5, 2.75]
            pop.keyTimes = [0, 0.1, 0.17, 0.23, 0.28, 0.8, 1]
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = tilt - 0.2
            turn.toValue = tilt
            turn.duration = 0.2
            turn.fillMode = .forwards
            turn.isRemovedOnCompletion = false
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.78, 1]
            let group = CAAnimationGroup()
            group.animations = [pop, turn, fade]
            group.duration = 0.85
            return group
        }
    }

    override func clear() {
        super.clear()
        ([outline, ink] + dots).forEach { $0.clear() }
        bursts.clear()
    }
}

/// Slash: an anime blade finisher: a crescent blade, white-hot in a blue edge glow (black ink with a blue edge on
/// light keys), sparks flying off ahead of it and a glint at the tip. (Streak sparks on both sides read as a
/// centipede's legs: dots now, thrown forward.)
final class SlashArt: TrailArt {
    private let outer = CAShapeLayer()
    private let inner = CAShapeLayer()
    private let core = CAShapeLayer()
    /// Full size (the base layout sizes it), so the glint in it keeps its own size.
    private let holder = CALayer()
    private let glint = CALayer()
    private let sparks: Drops
    private var side: CGFloat = 1

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        sparks = Drops(count: 26, size: CGSize(width: 8, height: 8), gap: 13, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        let fills: [(CAShapeLayer, CGColor)] = dark
            ? [(outer, TrailArt.color(0x3B82F6, 0.36)), (inner, TrailArt.color(0x7DD3FC, 0.88)), (core, TrailArt.color(0xFFFFFF))]
            : [(outer, TrailArt.color(0x6366F1, 0.26)), (inner, TrailArt.color(0x0EA5E9, 0.75)), (core, TrailArt.color(0x0B1020))]
        for (layer, colour) in fills {
            layer.fillColor = colour
            layer.strokeColor = nil
            TrailArt.quiet(layer)
            root.addSublayer(layer)
        }
        let edge = TrailArt.color(dark ? 0x60A5FA : 0x4F46E5)
        let fleck: CGImage?
        if dark {
            fleck = picture(CGSize(width: 8, height: 8)) { context in
                // A spark: a white-hot dot in a blue glow.
                context.setShadow(offset: .zero, blur: 3, color: edge)
                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: CGRect(x: 2.3, y: 2.3, width: 3.4, height: 3.4))
            }
        } else {
            fleck = picture(CGSize(width: 8, height: 8)) { context in
                // A fleck of ink.
                context.setFillColor(TrailArt.color(0x0B1020, 0.92))
                context.fillEllipse(in: CGRect(x: 1.6, y: 1.6, width: 4.6, height: 4.6))
            }
        }
        sparks.items.forEach { $0.contents = fleck }
        glint.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
        glint.contentsScale = scale
        glint.contents = picture(CGSize(width: 30, height: 30)) { context in
            // A four-pointed star.
            let path = CGMutablePath()
            for point in 0..<8 {
                let angle = CGFloat(point) * .pi / 4 - .pi / 2
                let reach: CGFloat = point % 2 == 0 ? 14 : 2.8
                let at = CGPoint(x: 15 + cos(angle) * reach, y: 15 + sin(angle) * reach)
                if point == 0 { path.move(to: at) } else { path.addLine(to: at) }
            }
            path.closeSubpath()
            context.setShadow(offset: .zero, blur: 3, color: edge)
            context.addPath(path)
            context.setFillColor(dark ? UIColor.white.cgColor : TrailArt.color(0x312E81))
            context.fillPath()
        }
        glint.isHidden = true
        TrailArt.quiet(glint)
        TrailArt.quiet(holder)
        holder.addSublayer(glint)
        root.addSublayer(sparks.layer)
        root.addSublayer(holder)
    }

    /// The line as a blade: sharp at both ends, widest two thirds of the way to the finger.
    private static func blade(_ line: [CGPoint], halfWidth: CGFloat) -> CGPath? {
        guard line.count > 2 else { return nil }
        var along: [CGFloat] = [0]
        for index in 1..<line.count {
            along.append(along[index - 1] + hypot(line[index].x - line[index - 1].x, line[index].y - line[index - 1].y))
        }
        guard let total = along.last, total > 4 else { return nil }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for index in line.indices {
            let before = line[max(0, index - 1)], after = line[min(line.count - 1, index + 1)]
            let run = max(hypot(after.x - before.x, after.y - before.y), 0.001)
            let normal = CGVector(dx: -(after.y - before.y) / run, dy: (after.x - before.x) / run)
            let width = halfWidth * sin(.pi * pow(along[index] / total, 1.94))
            left.append(CGPoint(x: line[index].x + normal.dx * width, y: line[index].y + normal.dy * width))
            right.append(CGPoint(x: line[index].x - normal.dx * width, y: line[index].y - normal.dy * width))
        }
        let path = CGMutablePath()
        path.addLines(between: left + right.reversed())
        path.closeSubpath()
        return path
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        sparks.begin()
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = CGFloat.pi / 2
        turn.duration = 0.45
        loop(glint, turn, key: "turn")
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 0.7
        pulse.toValue = 1.3
        pulse.duration = 0.16
        pulse.autoreverses = true
        loop(glint, pulse, key: "pulse")
    }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        outer.path = Self.blade(line, halfWidth: 17)
        inner.path = Self.blade(line, halfWidth: 8.5)
        core.path = Self.blade(line, halfWidth: 4)
        guard let head = line.last else { return }
        glint.position = head
        glint.isHidden = false
        let across = TrailArt.across(line) ?? CGVector(dx: 0, dy: -1)
        let forward = CGVector(dx: across.dy, dy: -across.dx)   // the way the finger goes
        sparks.moved(to: head, reduceMotion: reduceMotion) { _, head in
            // Thrown ahead of the blade in a fan, dropping a little.
            side = -side
            let turn = CGFloat.random(in: 0.25...1.2) * side, reach = CGFloat.random(in: 20...44)
            let way = CGVector(dx: forward.dx * cos(turn) + across.dx * sin(turn),
                               dy: forward.dy * cos(turn) + across.dy * sin(turn))
            return Drops.flight(from: head, by: CGVector(dx: way.dx * reach, dy: way.dy * reach + .random(in: 6...14)),
                                duration: .random(in: 0.3...0.45), scale: (1.3, 0.4), fade: [1, 1, 0])
        }
    }

    override func clear() {
        super.clear()
        [outer, inner, core].forEach { $0.path = nil }
        sparks.clear()
        glint.isHidden = true
        glint.position = .zero
    }
}

/// Magic: a golden line, glowing gold circles of made-up marks popping open along it, turning, then fading where
/// they stand. No star or real sign anywhere, and no growing as they fade, so they never read as round 2's Ripples.
final class MagicArt: TrailArt {
    private let glow = Stroke(width: 12, color: TrailArt.color(0xFFA51F, 0.3))
    private let core = Stroke(width: 2.6, color: TrailArt.color(0xFFE7A3))
    private let rings: Drops
    private let hubs: Drops
    /// How big each circle opens (3.2 = the picture's own 96 points): a mix, so they don't read as a chain.
    private static let sizes: [CGFloat] = [3.2, 2.6, 2.95, 2.4]
    private var ringsCast = 0
    private var hubsCast = 0

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        // Pictures 96 points wide in 30-point layers grown by a transform: the layers stay small.
        let size = CGSize(width: 30, height: 30)
        rings = Drops(count: 8, size: size, gap: 125, scale: scale)
        hubs = Drops(count: 8, size: size, gap: 125, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        let gold = TrailArt.color(dark ? 0xFFC53D : 0xB45309)
        let halo = TrailArt.color(dark ? 0xFF9F1C : 0xF59E0B)
        let thick: CGFloat = dark ? 1 : 1.3
        if !dark {
            glow.layer.strokeColor = TrailArt.color(0xF59E0B, 0.3)
            core.layer.strokeColor = TrailArt.color(0xB45309)
        }
        let ring = picture(CGSize(width: 96, height: 96)) { context in
            context.setShadow(offset: .zero, blur: 3.5, color: halo)
            context.setStrokeColor(gold)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // Two rings with a band of made-up marks between them, and a third inside.
            for (radius, width) in [(CGFloat(45), CGFloat(1.8)), (37, 1.1), (29, 1.4)] {
                context.setLineWidth(width * thick)
                context.strokeEllipse(in: CGRect(x: 48 - radius, y: 48 - radius, width: radius * 2, height: radius * 2))
            }
            for mark in 0..<14 {
                let angle = CGFloat(mark) / 14 * 2 * .pi
                context.saveGState()
                context.translateBy(x: 48 + cos(angle) * 41, y: 48 + sin(angle) * 41)
                context.rotate(by: angle + .pi / 2)
                context.setLineWidth(1.1 * thick)
                context.addPath(Self.mark(mark % 6))
                context.strokePath()
                context.restoreGState()
            }
            for tick in 0..<36 {
                let angle = CGFloat(tick) / 36 * 2 * .pi
                let from: CGFloat = tick % 3 == 0 ? 22 : 25
                context.setLineWidth((tick % 3 == 0 ? 1.2 : 0.8) * thick)
                context.move(to: CGPoint(x: 48 + cos(angle) * from, y: 48 + sin(angle) * from))
                context.addLine(to: CGPoint(x: 48 + cos(angle) * 28, y: 48 + sin(angle) * 28))
                context.strokePath()
            }
        }
        let hub = picture(CGSize(width: 96, height: 96)) { context in
            context.setShadow(offset: .zero, blur: 3.5, color: halo)
            context.setStrokeColor(gold)
            context.setLineCap(.round)
            // Three broken arcs (turning the other way to the rings) round a small ring and a bright middle.
            context.setLineWidth(2 * thick)
            for arc in 0..<3 {
                let from = CGFloat(arc) * 2 * .pi / 3
                context.addArc(center: CGPoint(x: 48, y: 48), radius: 19, startAngle: from, endAngle: from + 1.5,
                               clockwise: false)
                context.strokePath()
            }
            context.setLineWidth(1.2 * thick)
            context.strokeEllipse(in: CGRect(x: 38, y: 38, width: 20, height: 20))
            context.setFillColor(dark ? TrailArt.color(0xFFF4CC) : gold)
            context.fillEllipse(in: CGRect(x: 44.5, y: 44.5, width: 7, height: 7))
        }
        rings.items.forEach { $0.contents = ring }
        hubs.items.forEach { $0.contents = hub }
        [glow.layer, core.layer, rings.layer, hubs.layer].forEach(root.addSublayer)
    }

    /// A small made-up mark about 6 points across, centred on the origin. Curves only, so it reads as a made-up
    /// script and never as a real rune, letter or sign.
    private static func mark(_ kind: Int) -> CGPath {
        let path = CGMutablePath()
        switch kind {
        case 0:   // a small spiral
            path.move(to: .zero)
            for step in 1...16 {
                let angle = CGFloat(step) / 16 * 2.5 * .pi, reach = 2.8 * CGFloat(step) / 16
                path.addLine(to: CGPoint(x: cos(angle) * reach, y: sin(angle) * reach))
            }
        case 1:   // a cup with a dot over it
            path.addArc(center: CGPoint(x: 0, y: 0.2), radius: 2.3, startAngle: 0, endAngle: .pi, clockwise: false)
            path.addEllipse(in: CGRect(x: -0.6, y: -3.2, width: 1.2, height: 1.2))
        case 2:   // a wave
            path.move(to: CGPoint(x: -3, y: 0))
            path.addQuadCurve(to: .zero, control: CGPoint(x: -1.5, y: -2.6))
            path.addQuadCurve(to: CGPoint(x: 3, y: 0), control: CGPoint(x: 1.5, y: 2.6))
        case 3:   // two curves back to back
            path.addArc(center: CGPoint(x: -3.4, y: 0), radius: 2.6, startAngle: -0.9, endAngle: 0.9, clockwise: false)
            path.move(to: CGPoint(x: 3.4 + 2.6 * cos(.pi - 0.9), y: 2.6 * sin(.pi - 0.9)))
            path.addArc(center: CGPoint(x: 3.4, y: 0), radius: 2.6, startAngle: .pi - 0.9, endAngle: .pi + 0.9,
                        clockwise: false)
        case 4:   // a ring over a bar
            path.addEllipse(in: CGRect(x: -1.6, y: -3, width: 3.2, height: 3.2))
            path.move(to: CGPoint(x: -2.6, y: 2.4))
            path.addLine(to: CGPoint(x: 2.6, y: 2.4))
        default:  // two small rings side by side
            path.addEllipse(in: CGRect(x: -3, y: -1.3, width: 2.6, height: 2.6))
            path.addEllipse(in: CGRect(x: 0.4, y: -1.3, width: 2.6, height: 2.6))
        }
        return path
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        rings.begin()
        hubs.begin()
        ringsCast = 0
        hubsCast = 0
    }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        glow.update(points, share: 0.85, length: length)
        core.update(points, share: 0.85, length: length)
        guard let head = points.last else { return }
        // Rings and hubs drop together (same gap, same start): the same count picks the same size for both.
        rings.moved(to: head, reduceMotion: reduceMotion) { _, _ in
            ringsCast += 1
            let size = Self.sizes[ringsCast % Self.sizes.count]
            return Self.cast(turn: 1.7, size: size, from: size * 0.16)
        }
        hubs.moved(to: head, reduceMotion: reduceMotion) { _, _ in
            hubsCast += 1
            let size = Self.sizes[hubsCast % Self.sizes.count]
            return Self.cast(turn: -2.6, size: size, from: size * 0.06)
        }
    }

    /// Popping open a touch too far and settling, turning all the while, then fading where it stands (shrinking a
    /// little, never growing).
    private static func cast(turn: CGFloat, size: CGFloat, from: CGFloat) -> CAAnimation {
        let open = CAKeyframeAnimation(keyPath: "transform.scale")
        open.values = [from, size * 1.08, size, size * 0.94]
        open.keyTimes = [0, 0.16, 0.3, 1]
        open.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.1, 0.8, 0.3, 1),
                                CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = turn
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.1, 0.65, 1]
        let group = CAAnimationGroup()
        group.animations = [open, spin, fade]
        group.duration = 1.15
        return group
    }

    override func clear() {
        super.clear()
        glow.clear()
        core.clear()
        rings.clear()
        hubs.clear()
    }
}

/// Aura: a power-up: a white-hot line in a surging violet glow, with a curtain of light standing on it like an aurora,
/// motes of energy streaming up through it and lit rubble lifting away. On lift it all surges up once. Redrawn in beta
/// 40 (it was a flat stroke with bars like hair on it). Straight up and soft, never tongues that lick: those read as fire.
/// Motes with no tails: a dot with a tail read as a tadpole.
final class AuraArt: TrailArt {
    private static let beam = CGSize(width: 30, height: 100)
    private static let beamGap: CGFloat = 8
    /// The share of the line the curtain stands on: the thin tail has none.
    private static let curtained: CGFloat = 0.75

    private let halo: TrailHalo
    private let curtain = CALayer()
    private let beams: [CALayer]
    private let edge = CAShapeLayer()
    private let core = CAShapeLayer()
    private let streaks: Drops
    private let rubble: Drops
    private var rubblePictures: [CGImage] = []
    private var noise = TrailNoise()

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let artist = TrailArt(length: length, scale: scale, dark: dark)
        halo = TrailHalo(pictures: [artist.softGlow(90, dark ? 0x8B3DFF : 0xA78BFA)], size: 90, gap: 12, length: length,
                         scale: scale)
        beams = (0..<Int(length * Self.curtained / Self.beamGap)).map { _ in CALayer() }
        streaks = Drops(count: 44, size: CGSize(width: 14, height: 30), gap: 9, scale: scale)
        rubble = Drops(count: 12, size: CGSize(width: 16, height: 16), gap: 34, scale: scale)
        super.init(length: length, scale: scale, dark: dark)
        let light = Self.light(artist)
        for beam in beams {
            beam.bounds = CGRect(origin: .zero, size: Self.beam)
            beam.anchorPoint = CGPoint(x: 0.5, y: 1)   // it stands on the line
            beam.contents = light
            beam.isHidden = true
            TrailArt.quiet(beam)
            curtain.addSublayer(beam)
        }
        edge.fillColor = TrailArt.color(dark ? 0xB26BFF : 0x7C3AED)
        core.fillColor = TrailArt.color(0xFFFFFF)
        let lights: [(CAShapeLayer, UInt32, CGFloat)] = dark ? [(edge, 0x9A3DFF, 9), (core, 0xE9C8FF, 3)]
            : [(edge, 0x8B5CF6, 5), (core, 0x7C3AED, 3)]
        for (layer, colour, blur) in lights {
            layer.shadowColor = TrailArt.color(colour)
            layer.shadowOffset = .zero
            layer.shadowRadius = blur
            layer.shadowOpacity = 1
        }
        let hot: UInt32 = dark ? 0xFFFFFF : 0x6D28D9, violet: UInt32 = dark ? 0xC084FC : 0x8B5CF6
        let mote = picture(CGSize(width: 14, height: 14)) { context in
            context.setFillColor(TrailArt.color(hot))
            for blur in [6.0, 3, 0] {
                context.setShadow(offset: .zero, blur: blur, color: TrailArt.color(violet))
                context.fillEllipse(in: CGRect(x: 5.5, y: 5.5, width: 3, height: 3))
            }
        }
        // Now and then a glint among them: a sliver of light, gone at both ends.
        let glint = picture(CGSize(width: 14, height: 30)) { context in
            for (width, alpha) in [(CGFloat(7), CGFloat(0.22)), (4, 0.4), (1.6, 1)] {
                let hex = width < 2 ? hot : violet
                guard let gradient = TrailArt.gradient([0, alpha, 0].map { TrailArt.color(hex, $0) }, [0, 0.5, 1]) else { return }
                context.saveGState()
                context.addEllipse(in: CGRect(x: 7 - width / 2, y: 0, width: width, height: 30))
                context.clip()
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 30), options: [])
                context.restoreGState()
            }
        }
        for (index, item) in streaks.items.enumerated() {
            item.contents = index % 5 == 4 ? glint : mote   // each picture keeps its shape in the layer
        }
        rubblePictures = (0..<4).compactMap { _ in
            picture(CGSize(width: 16, height: 16)) { context in
                // A chip of rock in its own shadow, lit from below by the line.
                let corners = Int.random(in: 5...6)
                let points = (0..<corners).map { corner -> CGPoint in
                    let angle = CGFloat(corner) / CGFloat(corners) * 2 * .pi + .random(in: -0.42...0.42)
                    let reach = CGFloat.random(in: 2.6...5.2)
                    return CGPoint(x: 8 + cos(angle) * reach, y: 8 + sin(angle) * reach)
                }
                let rock = CGMutablePath()
                rock.addLines(between: points)
                rock.closeSubpath()
                context.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4,
                                  color: TrailArt.color(dark ? 0xB26BFF : 0x8B5CF6))
                context.addPath(rock)
                context.setFillColor(TrailArt.color(dark ? 0x4A3B63 : 0x6D28D9))   // (greyish on light keys, it was dirt)
                context.fillPath()
                context.setShadow(offset: .zero, blur: 0, color: nil)
                context.addPath(rock)
                context.clip()
                let shades: [UInt32] = dark ? [0x40335A, 0x7E5BB0, 0xF0D9FF] : [0x5B21B6, 0x7C3AED, 0xC4B5FD]
                guard let gradient = TrailArt.gradient(shades.map { TrailArt.color($0) }, [0, 0.6, 1]) else { return }
                context.drawLinearGradient(gradient, start: CGPoint(x: 7, y: 3), end: CGPoint(x: 9, y: 13), options: [])
            }
        }
        [curtain, edge, core].forEach(TrailArt.quiet)
        [halo.layer, curtain, streaks.layer, edge, core, rubble.layer].forEach(root.addSublayer)
    }

    /// A shaft of light, soft all round: brightest just above its foot, gone at its top.
    private static func light(_ artist: TrailArt) -> CGImage? {
        artist.picture(beam, scale: 1) { context in
            let hex: UInt32 = artist.dark ? 0x9A45FF : 0x8B5CF6, foot: UInt32 = artist.dark ? 0xE3BFFF : 0x7C3AED
            let stops: [CGFloat] = [0, 0.08, 0.2, 0.38, 0.64, 1]
            let lit: [CGFloat] = artist.dark ? [0, 0.5, 0.85, 0.56, 0.26, 0] : [0, 0.4, 0.62, 0.36, 0.14, 0]
            for column in 0..<Int(beam.width) {
                let across = (CGFloat(column) + 0.5) / beam.width * 2 - 1, side = pow(cos(across * .pi / 2), 2)
                let colours = zip(stops, lit).map { stop, alpha in TrailArt.mixed(foot, hex, stop * 3, alpha: alpha * side) }
                guard let gradient = TrailArt.gradient(colours, stops) else { return }
                context.saveGState()
                context.clip(to: CGRect(x: CGFloat(column), y: 0, width: 1, height: beam.height))
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: beam.height), end: .zero, options: [])
                context.restoreGState()
            }
        }
    }

    override func begin(reduceMotion: Bool) {
        super.begin(reduceMotion: reduceMotion)
        noise = TrailNoise()
        streaks.begin()
        rubble.begin()
        // Every shaft breathes at its own pace, so the curtain ripples, also while the finger rests.
        for beam in beams {
            let height = CAKeyframeAnimation(keyPath: "transform.scale.y"), bright = CAKeyframeAnimation(keyPath: "opacity")
            let tall = (0..<4).map { _ in CGFloat.random(in: 0.4...1.25) }
            height.values = tall + [tall[0]]
            let lit = tall.map { pow($0, 1.4) * 0.85 }
            bright.values = lit + [lit[0]]
            let group = CAAnimationGroup()
            group.animations = [height, bright]
            group.duration = .random(in: 0.55...0.9)
            loop(beam, group, key: "breathe")
        }
        let surge = CAKeyframeAnimation(keyPath: "opacity")
        surge.values = [1, 0.66, 0.95, 0.6, 1]
        surge.duration = 0.42
        loop(halo.layer, surge, key: "surge")
        let throb = CABasicAnimation(keyPath: "shadowRadius")
        throb.fromValue = dark ? 5 : 3
        throb.toValue = dark ? 13 : 7
        throb.duration = 0.12
        throb.autoreverses = true
        loop(edge, throb, key: "throb")
    }

    override func draw(_ points: [CGPoint], shape: SwipeTrailShape) {
        guard let head = points.last else { return }
        let ruler = TrailRuler(points)
        halo.update(ruler, length: length, strength: { [dark] in (dark ? 0.72 : 0.6) * pow(1 - $0, 0.7) },
                    width: { 1 - 0.4 * $0 })
        for (index, beam) in beams.enumerated() {
            let fromHead = (CGFloat(index) + 0.3) * Self.beamGap
            beam.isHidden = fromHead > ruler.length
            guard !beam.isHidden else { continue }
            // Lower toward the tail, no two alike (the breathing multiplies it).
            let at = ruler.spot(fromHead).at, share = 1 - fromHead / (length * Self.curtained)
            // Down to nothing at the tail and rising from the finger: it ended in a straight edge at both.
            let ends = pow(max(0, share), 0.8) * (0.5 + 0.5 * min(1, fromHead / 28))
            let tall = Self.beam.height * max(0.04, ends) * (0.8 + 0.25 * noise(index, 1))
            beam.bounds.size = CGSize(width: Self.beam.width * (0.9 + 0.4 * noise(index, 2)), height: tall)
            // Its soft foot lies under the line. A little to the side: where the finger turns they'd pile up in a straight edge.
            beam.position = CGPoint(x: at.x + 7 * noise(index, 3), y: at.y + tall * 0.1)
            if reduceMotion { beam.opacity = Float(0.5 * share) }
        }
        let line = SwipeTrailGeometry.lastStretch(points, length: length * 0.9)
        let hot = CGMutablePath(), round = CGMutablePath()
        TrailArt.addSliver(line, from: 0.4, to: 3.4, round: true, on: hot)
        TrailArt.addSliver(line, from: 1.4, to: 8, round: true, on: round)
        core.path = hot
        edge.path = round
        streaks.moved(to: head, reduceMotion: reduceMotion) { _, head in
            let from = CGPoint(x: head.x + .random(in: -15...15), y: head.y + .random(in: 0...10))
            let size = CGFloat.random(in: 0.45...1.3)
            let stretch = CAKeyframeAnimation(keyPath: "transform.scale")
            stretch.values = [size * 0.5, size, size * 0.6]
            let rise = CABasicAnimation(keyPath: "position"), fade = CAKeyframeAnimation(keyPath: "opacity")
            rise.fromValue = NSValue(cgPoint: from)
            rise.toValue = NSValue(cgPoint: CGPoint(x: from.x + .random(in: -4...4), y: from.y - .random(in: 50...112)))
            rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.values = [0, 1, 0.9, 0]
            fade.keyTimes = [0, 0.12, 0.55, 1]
            let group = CAAnimationGroup()
            group.animations = [rise, stretch, fade]
            group.duration = .random(in: 0.45...0.85)
            return group
        }
        guard !rubblePictures.isEmpty else { return }
        rubble.moved(to: head, reduceMotion: reduceMotion) { item, head in
            item.contents = rubblePictures[Int.random(in: 0..<rubblePictures.count)]
            return Drops.flight(from: CGPoint(x: head.x + .random(in: -14...14), y: head.y + .random(in: -2...6)),
                                by: CGVector(dx: .random(in: -9...9), dy: -CGFloat.random(in: 30...58)),
                                duration: .random(in: 0.9...1.3), timing: .easeOut, turn: .random(in: -2.4...2.4),
                                scale: (.random(in: 0.7...1.25), 0.6), fade: [0, 1, 1, 0])
        }
    }

    /// Everything surges up at once and is gone.
    override func end() {
        guard !reduceMotion else { return }
        let time = SwipeTrailLook.aura.linger
        for beam in beams where !beam.isHidden {
            let height = CAKeyframeAnimation(keyPath: "transform.scale.y"), bright = CAKeyframeAnimation(keyPath: "opacity")
            let top = CGFloat.random(in: 1.1...2.1)
            height.values = [0.9, top, top * 0.8]
            height.keyTimes = [0, 0.4, 1]
            height.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear)]
            bright.values = [1, 1, 0]
            bright.keyTimes = [0, 0.3, 1]
            let group = CAAnimationGroup()
            group.animations = [height, bright]
            group.duration = time
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false   // `clear()` takes it off
            beam.removeAnimation(forKey: "breathe")
            beam.add(group, forKey: Self.finish)
        }
        // The line burns up first, or it's left lying there, white going grey.
        for (layer, gone) in [(core, 0.55), (edge, 0.8)] {
            let burn = CAKeyframeAnimation(keyPath: "opacity")
            burn.values = [1, 1, 0, 0]
            burn.keyTimes = [0, 0.15, NSNumber(value: gone), 1]
            burn.duration = time
            burn.fillMode = .forwards
            burn.isRemovedOnCompletion = false   // `clear()` takes it off
            layer.add(burn, forKey: Self.finish)
        }
    }

    override func clear() {
        super.clear()
        halo.clear()
        [edge, core].forEach { $0.path = nil }
        for beam in beams {
            beam.isHidden = true
            beam.position = .zero
        }
        streaks.clear()
        rubble.clear()
    }
}

// MARK: - Beta 14: the tint's accent

/// Accent: a glowing line in the tint's accent colour, Apple's blue with no tint. A soft glow, the line tapering like
/// the rainbow, and a bright core. Still: nothing runs by itself, so Reduce Motion changes nothing here. Beta 40: its
/// glow is soft light (it was a flat band).
final class AccentArt: TrailArt {
    private let glow: TrailHalo
    private let light: LitLine
    private let body: StripFill
    private let core: LitLine

    override init(length: CGFloat, scale: CGFloat, dark: Bool) {
        let accent = KeyboardLook.tint.accent(dark: dark)
        let colour = UIColor(red: accent.red, green: accent.green, blue: accent.blue, alpha: 1)
        func part(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        let hex = part(accent.red) << 16 | part(accent.green) << 8 | part(accent.blue)
        glow = TrailHalo(pictures: [TrailArt(length: length, scale: scale, dark: dark).softGlow(80, hex)], size: 80, gap: 12,
                         length: length, scale: scale)
        light = LitLine(width: 10, color: colour.cgColor, blur: dark ? 8 : 5)
        body = StripFill(colors: [colour.cgColor, colour.cgColor], stops: [0, 1], period: 200, cycle: 0, fullWidth: 12,
                         length: length)
        // A white core on dark keys; on light ones a lighter shade of the accent, so it doesn't wash out.
        core = LitLine(width: 3, color: TrailArt.color(0xFFFFFF, dark ? 0.85 : 0.55), blur: 0)
        super.init(length: length, scale: scale, dark: dark)
        [glow.layer, light.layer, body.layer, core.layer].forEach(root.addSublayer)
    }

    override func layout(_ bounds: CGRect) {
        root.frame = bounds
        [glow.layer, light.layer, core.layer].forEach { $0.frame = bounds }
        body.layout(bounds)
    }

    override func draw(_ line: [CGPoint], shape: SwipeTrailShape) {
        glow.update(TrailRuler(line), length: length, strength: { [dark] in (dark ? 0.7 : 0.55) * pow(1 - $0, 0.8) },
                    width: { 1 - 0.3 * $0 })
        light.update(line, shape: shape)
        body.update(line, shape: shape)
        core.update(SwipeTrailGeometry.lastStretch(line, length: length * 0.7), shape: .tapered)
    }

    override func end() { if !reduceMotion { core.burnOut(within: SwipeTrailLook.accent.linger) } }

    override func clear() { super.clear(); glow.clear(); light.clear(); core.clear(); body.clear() }
}
