import SpikeKit
import UIKit

// MARK: - Beta 40: parts the redrawn looks share

// Beta 40: Matrix rain, Galaxy, Fireworks, Lightning and Aura redrawn with real light: glow that falls off softly
// instead of flat see-through bands. Same rules as every look (see SwipeTrailLooks.swift): fixed layers, no
// emitters, no timers or display links. What moves by itself is a repeating Core Animation, so it also moves while
// the finger rests, and Reduce Motion stops all of it.

/// The line measured from the finger back, for placing things along it.
struct TrailRuler {
    /// Tail to head.
    let line: [CGPoint]
    /// How far each point is from the finger, along the line.
    private let back: [CGFloat]

    init(_ line: [CGPoint]) {
        self.line = line
        var back = [CGFloat](repeating: 0, count: line.count)
        if line.count > 1 {
            for index in stride(from: line.count - 2, through: 0, by: -1) {
                back[index] = back[index + 1] + hypot(line[index + 1].x - line[index].x, line[index + 1].y - line[index].y)
            }
        }
        self.back = back
    }

    var length: CGFloat { back.first ?? 0 }

    /// The place `fromHead` points behind the finger, and the way the finger went there (unit length).
    func spot(_ fromHead: CGFloat) -> (at: CGPoint, way: CGVector) {
        guard line.count > 1 else { return (line.first ?? .zero, CGVector(dx: 1, dy: 0)) }
        // `back` falls from the tail to 0 at the finger: the piece holding `fromHead`, by halving.
        var low = 0, high = line.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if back[middle] >= fromHead { low = middle } else { high = middle }
        }
        let a = line[low], b = line[high], span = back[low] - back[high]
        let t = span > 0 ? min(1, max(0, (back[low] - fromHead) / span)) : 1
        // The way over a few points each side, so it turns smoothly at a key.
        let c = line[max(0, low - 1)], d = line[min(line.count - 1, high + 1)]
        let run = max(hypot(d.x - c.x, d.y - c.y), 0.001)
        return (CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
                CGVector(dx: (d.x - c.x) / run, dy: (d.y - c.y) / run))
    }
}

/// Soft light along the line: round glow pictures, stamped close enough that the stamps melt into each other. Wide and
/// gentle, so it lights the keys around; a live blur that wide would cost the phone much more. With several pictures,
/// the first is the finger's and the last the tail's.
final class TrailHalo {
    let layer = CALayer()
    private let dabs: [CALayer]
    private let gap: CGFloat

    init(pictures: [CGImage?], size: CGFloat, gap: CGFloat, length: CGFloat, scale: CGFloat) {
        self.gap = gap
        let count = Int(length / gap) + 1
        dabs = (0..<count).map { index in
            let dab = CALayer()
            dab.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            dab.contents = pictures.isEmpty ? nil : pictures[index * pictures.count / count]
            dab.contentsScale = scale
            dab.isHidden = true
            TrailArt.quiet(dab)
            return dab
        }
        TrailArt.quiet(layer)
        layer.allowsGroupOpacity = false   // flickering, it's dimmed dab by dab: no pass of its own each frame
        // The tail's dabs lie under the finger's.
        dabs.reversed().forEach(layer.addSublayer)
    }

    /// `strength` and `width` (1 = the picture's own) for a share of the way from the finger (0) to the tail (1).
    func update(_ ruler: TrailRuler, length: CGFloat, strength: (CGFloat) -> CGFloat,
                width: (CGFloat) -> CGFloat = { _ in 1 }) {
        for (index, dab) in dabs.enumerated() {
            let fromHead = CGFloat(index) * gap
            guard fromHead <= ruler.length else { dab.isHidden = true; continue }
            let share = min(1, fromHead / length)
            dab.isHidden = false
            dab.position = ruler.spot(fromHead).at
            dab.opacity = Float(max(0, min(1, strength(share))))
            let grown = width(share)
            dab.transform = CATransform3DMakeScale(grown, grown, 1)
        }
    }

    func clear() {
        for dab in dabs {
            dab.isHidden = true
            dab.position = .zero
        }
    }
}

/// A line that gives off light of its own colour: real blur, kept tight; the wide light is `TrailHalo`'s.
final class LitLine {
    let layer = CAShapeLayer()
    private let width: CGFloat

    init(width: CGFloat, color: CGColor, blur: CGFloat) {
        self.width = width
        layer.fillColor = color
        layer.shadowColor = color
        layer.shadowOffset = .zero
        layer.shadowRadius = blur
        layer.shadowOpacity = blur > 0 ? 1 : 0
        TrailArt.quiet(layer)
    }

    func update(_ line: [CGPoint], shape: SwipeTrailShape) {
        let path = CGMutablePath()
        TrailArt.addSliver(line, from: shape == .tapered ? width / 6 : width, to: width, round: true, on: path)
        layer.path = path
    }

    /// Burnt out in the first part of `time`: left to fade with the rest, white goes grey.
    func burnOut(within time: CFTimeInterval) {
        let burn = CAKeyframeAnimation(keyPath: "opacity")
        burn.values = [1, 0, 0]
        burn.keyTimes = [0, 0.45, 1]
        burn.duration = time
        burn.fillMode = .forwards
        burn.isRemovedOnCompletion = false   // `clear()` takes it off, or the next `begin`
        layer.add(burn, forKey: TrailArt.finish)
    }

    func clear() { layer.path = nil }
}

/// Ragged puffs of cloud, each let go where the finger goes by and left there. What's cut to them has no outline and no
/// ends of its own: it gathers behind the finger and breaks up unevenly further back. (Round dabs kept on the line made a
/// body, with a head at the finger and a thinning tail.)
final class TrailPuffs {
    let layer = CALayer()
    private let puffs: [CALayer]
    private let pictures: [CGImage]
    private let gap: CGFloat
    private let length: CGFloat
    /// Where along the way gone each puff was let go, how much further the finger goes before it's gone, how thick it is.
    private var lives: [(from: CGFloat, lasts: CGFloat, thick: CGFloat)?]
    private var travelled: CGFloat = 0
    private var due: CGFloat = 0
    private var next = 0
    private var last: CGPoint?

    init(pictures: [CGImage?], size: CGFloat, gap: CGFloat, length: CGFloat) {
        self.pictures = pictures.compactMap { $0 }
        self.gap = gap
        self.length = length
        puffs = (0..<Int(length / gap) + 2).map { _ in
            let puff = CALayer()
            puff.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            puff.isHidden = true
            TrailArt.quiet(puff)
            return puff
        }
        lives = puffs.map { _ in nil }
        TrailArt.quiet(layer)
        puffs.forEach(layer.addSublayer)
    }

    /// `strength` = the thickest a puff gets; `stray` = how far off the line they land.
    func update(_ ruler: TrailRuler, shape: SwipeTrailShape, strength: CGFloat, stray: CGFloat) {
        guard let head = ruler.line.last, !pictures.isEmpty else { return }
        if let last { travelled += hypot(head.x - last.x, head.y - last.y) }
        last = head
        due = max(due, travelled - length)
        while due <= travelled {
            let puff = puffs[next], at = ruler.spot(travelled - due).at, grown = CGFloat.random(in: 0.75...1.25)
            puff.contents = pictures[Int.random(in: 0..<pictures.count)]
            puff.position = CGPoint(x: at.x + .random(in: -stray...stray), y: at.y + .random(in: -stray...stray))
            puff.transform = CATransform3DScale(CATransform3DMakeRotation(.random(in: 0...(2 * .pi)), 0, 0, 1), grown, grown, 1)
            lives[next] = (due, length * .random(in: shape == .tapered ? 0.62...1 : 0.9...1), .random(in: 0.6...1))
            next = (next + 1) % puffs.count
            due += gap
        }
        for (puff, life) in zip(puffs, lives) {
            guard let life, travelled - life.from < life.lasts else { puff.isHidden = true; continue }
            let gone = travelled - life.from
            let come = min(1, gone / 36), left = min(1, (life.lasts - gone) / (life.lasts * 0.5))
            puff.isHidden = false
            puff.opacity = Float(strength * life.thick * come * come * (3 - 2 * come) * left * left * (3 - 2 * left))
        }
    }

    func clear() {
        for puff in puffs {
            puff.isHidden = true
            puff.position = .zero
        }
        lives = puffs.map { _ in nil }
        (travelled, due, next, last) = (0, 0, 0, nil)
    }
}

/// A picture that repeats sideways and down, one repeat wider than the keyboard, sliding left by one repeat for ever.
final class TrailTile {
    let layer = CALayer()
    private let picture: CGImage?
    private let size: CGSize
    private let cycle: CFTimeInterval
    private var laidFor: CGSize = .zero

    init(picture: CGImage?, size: CGSize, cycle: CFTimeInterval) {
        self.picture = picture
        self.size = size
        self.cycle = cycle
        TrailArt.quiet(layer)
    }

    func layout(_ bounds: CGRect) {
        guard bounds.width > 0, bounds.size != laidFor else { return }
        laidFor = bounds.size
        layer.frame = CGRect(origin: .zero, size: bounds.size)
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        for row in 0..<Int((bounds.height / size.height).rounded(.up)) {
            for column in 0...Int((bounds.width / size.width).rounded(.up)) {
                let tile = CALayer()
                tile.contents = picture
                tile.frame = CGRect(x: CGFloat(column) * size.width, y: CGFloat(row) * size.height,
                                    width: size.width, height: size.height)
                TrailArt.quiet(tile)
                layer.addSublayer(tile)
            }
        }
    }

    func run(in art: TrailArt) {
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = 0
        slide.toValue = -size.width
        slide.duration = cycle
        art.loop(layer, slide, key: "slide")
    }
}

extension TrailArt {
    static func gradient(_ colours: [CGColor], _ stops: [CGFloat]) -> CGGradient? {
        CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: stops)
    }

    /// A ragged puff of cloud, for cutting things to: soft spots thrown together, none reaching the picture's edge.
    func puff(_ size: CGFloat) -> CGImage? {
        picture(CGSize(width: size, height: size), scale: 1) { context in
            guard let gradient = TrailArt.gradient([0.62, 0.24, 0].map { TrailArt.color(0x000000, $0) }, [0, 0.5, 1]) else { return }
            for spot in 0..<8 {
                let reach = size * .random(in: 0.13...0.27), angle = CGFloat(spot) / 8 * 2 * .pi + .random(in: -0.6...0.6)
                let out = (size / 2 - reach) * .random(in: 0.15...1)
                let middle = CGPoint(x: size / 2 + cos(angle) * out, y: size / 2 + sin(angle) * out)
                context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                           endRadius: reach, options: [])
            }
        }
    }

    /// A streak of light pointing right, `length` long: its tip hot, its tail fading to nothing, its glow drawn in.
    func streakPicture(_ length: CGFloat, thick: CGFloat, margin: CGFloat, hot: UInt32, colour: UInt32) -> CGImage? {
        picture(CGSize(width: length + margin * 2, height: thick + margin * 2)) { context in
            let middle = margin + thick / 2, tip = margin + length, steps = 14
            for pass in 0..<2 {   // the glow, then the streak on it
                context.setShadow(offset: .zero, blur: pass == 0 ? margin * 1.6 : 0, color: TrailArt.color(colour))
                for step in 0..<steps {
                    let a = CGFloat(step) / CGFloat(steps), b = CGFloat(step + 1) / CGFloat(steps)
                    let half = thick / 2 * (0.25 + 0.75 * b)
                    context.setFillColor(TrailArt.mixed(colour, hot, pow(b, 3), alpha: pow(b, 1.6)))
                    context.fill(CGRect(x: margin + length * a, y: middle - half,
                                        width: length / CGFloat(steps) + 0.2, height: half * 2))
                }
                context.setFillColor(TrailArt.color(hot))
                context.fillEllipse(in: CGRect(x: tip - thick / 2, y: middle - thick / 2, width: thick, height: thick))
            }
        }
    }

    /// A round glow whose light falls off like a real one: a small bright middle and a long soft skirt (a plain
    /// two-colour gradient shows its edge as a disc).
    func softGlow(_ size: CGFloat, _ hex: UInt32, core: UInt32? = nil, coreShare: CGFloat = 0.12) -> CGImage? {
        picture(CGSize(width: size, height: size)) { context in
            var colours: [CGColor] = [], stops: [CGFloat] = []
            for step in 0...12 {
                let share = CGFloat(step) / 12
                // Zero, with no slope, at the edge.
                let light = pow(1 - share, 2) * exp(-2.2 * share)
                let colour = core.map { TrailArt.mixed($0, hex, min(1, share / coreShare), alpha: light) }
                    ?? TrailArt.color(hex, light)
                colours.append(colour)
                stops.append(share)
            }
            guard let gradient = TrailArt.gradient(colours, stops) else { return }
            let middle = CGPoint(x: size / 2, y: size / 2)
            context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                       endRadius: size / 2, options: [])
        }
    }

    /// A sliver through `points`, `from` wide at its first point and `to` at its last, added to `path` to be filled;
    /// `round`: its last end isn't cut flat.
    static func addSliver(_ points: [CGPoint], from: CGFloat, to: CGFloat, round: Bool = false, on path: CGMutablePath) {
        guard points.count > 1 else { return }
        var left: [CGPoint] = [], right: [CGPoint] = []
        left.reserveCapacity(points.count * 2)
        right.reserveCapacity(points.count)
        for index in points.indices {
            let before = points[max(0, index - 1)], after = points[min(points.count - 1, index + 1)]
            let run = max(hypot(after.x - before.x, after.y - before.y), 0.001)
            let half = (from + (to - from) * CGFloat(index) / CGFloat(points.count - 1)) / 2
            let dx = -(after.y - before.y) / run * half, dy = (after.x - before.x) / run * half
            left.append(CGPoint(x: points[index].x + dx, y: points[index].y + dy))
            right.append(CGPoint(x: points[index].x - dx, y: points[index].y - dy))
        }
        path.addLines(between: left + right.reversed())
        path.closeSubpath()
        // Turning the same way as the sliver, or the two would cut each other out where they overlap.
        if round, let end = points.last {
            let half = to / 2
            path.move(to: CGPoint(x: end.x + half, y: end.y))
            path.addArc(center: end, radius: half, startAngle: 0, endAngle: -2 * .pi, clockwise: true)
            path.closeSubpath()
        }
    }
}

/// The same made-up number for the same place each time it's asked, so a shape keeps still while the line grows
/// past it.
struct TrailNoise {
    var seed = UInt64.random(in: .min ... .max)

    /// -1...1.
    func callAsFunction(_ a: Int, _ b: Int) -> CGFloat {
        var x = seed &+ UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15
            &+ UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return CGFloat(x >> 11) / CGFloat(1 << 53) * 2 - 1
    }

    /// Between whole places it goes straight from one number to the next.
    func between(_ a: CGFloat, _ b: Int) -> CGFloat {
        let low = a.rounded(.down), part = a - low
        return self(Int(low), b) * (1 - part) + self(Int(low) + 1, b) * part
    }
}
