import SpikeKit
import UIKit

// MARK: - Beta 41: light for the dictation looks

// Beta 41: the looks keep their names, their idea and what the voice drives (DictationForms.swift); what they're made of
// changes: flat discs, flat cells and cut-off lines become light that falls off softly, clouds with depth, and a glow on
// the keys under the bar.
//
// The pictures are worked out dot by dot, once, when a look is laid out: a gradient or a wide see-through stroke shows
// its edge, and a live blur or shadow would be paid for on every frame of a dictation that can last minutes. After that
// Core Animation only slides, turns, fades and stretches them, as in every look.

typealias Light = SIMD4<Float>

/// The colour of a light by its strength: its own hue where it's faint, white-hot (or, on light glass, deep) where strong.
struct Tone {
    let hue: SIMD3<Float>
    let hot: SIMD3<Float>

    init(_ hue: UInt32, hot: UInt32) {
        self.hue = Tone.rgb(hue)
        self.hot = Tone.rgb(hot)
    }

    init(hue: SIMD3<Float>, hot: SIMD3<Float>) {
        self.hue = hue
        self.hot = hot
    }

    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 0xFF), Float((hex >> 8) & 0xFF), Float(hex & 0xFF)) / 255
    }

    static func rgb(_ colour: UIColor) -> SIMD3<Float> {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3(Float(r), Float(g), Float(b))
    }

    /// `strength` 0 is nothing, about 1 is full colour, 2 and up is white-hot. Never clips: it eases into full.
    @inline(__always)
    func callAsFunction(_ strength: Float) -> Light {
        let alpha = 1 - exp(-1.5 * max(0, strength))
        let colour = hue + (hot - hue) * Paint.ramp(0.7, 2, strength)
        return Light(colour * alpha, alpha)
    }
}

/// Pictures worked out dot by dot.
enum Paint {
    /// `dot` gets a place in points and gives the light there (colour times alpha, and alpha).
    /// Drawn straight into pages of its own, handed back to iOS the moment the picture goes: made in ordinary memory (and
    /// copied once more on the way), some 9 MB stayed with the keyboard after a dictation.
    static func picture(_ size: CGSize, scale: CGFloat = 1, _ dot: (Float, Float) -> Light) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, width * height <= 4_000_000 else { return nil }
        let step = 1 / Float(scale)
        let perRow = (width * 4 + 63) & ~63, length = perRow * height   // rows as the screen's chip likes them
        guard let pages = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0), pages != MAP_FAILED else { return nil }
        for row in 0..<height {
            let line = pages.advanced(by: row * perRow).assumingMemoryBound(to: UInt8.self)
            let y = (Float(row) + 0.5) * step
            for column in 0..<width {
                let light = dot((Float(column) + 0.5) * step, y)
                // Half a step of grain: faint light on black shows bands without it.
                let grain = (light.w > 0.002 && light.w < 0.98) ? Fog.dot(Int32(column), Int32(row), 77) : 0.5
                let alpha = min(255, light.w * 255 + grain), at = column * 4
                line[at] = UInt8(max(0, min(alpha, light.z * 255 + grain)))
                line[at + 1] = UInt8(max(0, min(alpha, light.y * 255 + grain)))
                line[at + 2] = UInt8(max(0, min(alpha, light.x * 255 + grain)))
                line[at + 3] = UInt8(max(0, alpha))
            }
        }
        guard let data = CGDataProvider(dataInfo: nil, data: pages, size: length, releaseData: { _, pages, length in
            munmap(UnsafeMutableRawPointer(mutating: pages), length)
        }) else {
            munmap(pages, length)
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: perRow,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// How far a place in `rect` (from its top left) is from the edge of `pill`: under 0 inside it.
    static func capsule(_ pill: CGRect, in rect: CGRect) -> (Float, Float) -> Float {
        let radius = Float(pill.height / 2), straight = Float(pill.width / 2) - radius
        let middle = (x: Float(pill.midX - rect.minX), y: Float(pill.midY - rect.minY))
        return { x, y in hypot(max(0, abs(x - middle.x) - straight), y - middle.y) - radius }
    }

    /// How far in from the keyboard's sides the light under the glass comes up.
    static let spillFade: Float = 40

    /// The light the glass (`pill`, in a keyboard `width` wide) throws on the keys under it: strongest at the glass, gone some
    /// three `reach` further down, and gone at both sides (beta 48: it ended there in straight cuts, short of the end of iOS's panel).
    /// `colour` gets a share of the way across and gives the light there and its strength.
    static func spill(from pill: CGRect, width: CGFloat, reach: CGFloat,
                      _ colour: (Float) -> (Tone, Float)) -> (picture: CGImage?, frame: CGRect) {
        let frame = CGRect(x: 0, y: pill.midY, width: width, height: pill.height / 2 + reach * 3.4)
        let edge = capsule(pill, in: frame), wide = Float(width), high = Float(frame.height), lit = Float(pill.height / 2)
        return (picture(frame.size) { x, y in
            let d = edge(x, y)
            guard d > -1 else { return .zero }
            let (tone, strength) = colour(x / wide)
            return tone(strength * exp(-max(0, d) / Float(reach)) * ramp(0, lit, y) * ramp(high, high * 0.55, y)
                        * ramp(0, spillFade, x) * ramp(wide, wide - spillFade, x))
        }, frame)
    }

    /// 0 below `from`, 1 above `to`, easing between (or the other way round, `from` being the higher).
    @inline(__always)
    static func ramp(_ from: Float, _ to: Float, _ value: Float) -> Float {
        let t = max(0, min(1, (value - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    /// A round light as the eye sees one: a small hot middle and a long soft skirt that reaches nothing at the edge.
    /// `core`: the middle's share of the radius; `strength` 2 is white-hot in the middle.
    static func glow(_ side: CGFloat, _ tone: Tone, core: Float = 0.12, strength: Float = 2, skirt: Float = 0.3,
                     scale: CGFloat = 2) -> CGImage? {
        let middle = Float(side) / 2
        return picture(CGSize(width: side, height: side), scale: scale) { x, y in
            let r = hypot(x - middle, y - middle) / middle
            guard r < 1 else { return .zero }
            let near = r / core, edge = (1 - r) * (1 - r)
            // Falling away from the very middle: a flat white-hot middle read as a pill.
            return tone((strength * pow(1 + near * near, -1.5) + skirt / (1 + near * near * 0.35)) * edge)
        }
    }
}

/// Clouds: made-up numbers that change smoothly from place to place, repeating sideways every `period` cells, so a
/// picture of them can slide for ever.
struct Fog {
    let seed: UInt32

    init(_ seed: UInt64) { self.seed = UInt32(truncatingIfNeeded: seed ^ (seed >> 32)) }

    /// 0...1 for a whole place.
    @inline(__always)
    static func dot(_ x: Int32, _ y: Int32, _ seed: UInt32) -> Float {
        var h = UInt32(bitPattern: x) &* 0x9E37_79B1 ^ UInt32(bitPattern: y) &* 0x85EB_CA77 ^ seed &* 0xC2B2_AE3D
        h = (h ^ (h >> 15)) &* 0x2C1B_3C6D
        h = (h ^ (h >> 12)) &* 0x297A_2D39
        h ^= h >> 15
        return Float(h >> 8) * (1 / Float(1 << 24))
    }

    @inline(__always)
    private func smooth(_ x: Float, _ y: Float, _ period: Int32, _ salt: UInt32) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let tx = x - fx, ty = y - fy
        let sx = tx * tx * tx * (tx * (tx * 6 - 15) + 10), sy = ty * ty * ty * (ty * (ty * 6 - 15) + 10)
        var x0 = Int32(fx) % period
        if x0 < 0 { x0 += period }
        let x1 = x0 + 1 == period ? 0 : x0 + 1, y0 = Int32(fy)
        let s = seed &+ salt
        let a = Fog.dot(x0, y0, s), b = Fog.dot(x1, y0, s), c = Fog.dot(x0, y0 + 1, s), d = Fog.dot(x1, y0 + 1, s)
        let top = a + (b - a) * sx, low = c + (d - c) * sx
        return top + (low - top) * sy
    }

    /// 0...1, about 0.5 on average: `octaves` sizes of cloud on top of each other.
    @inline(__always)
    func callAsFunction(_ x: Float, _ y: Float, period: Int32, octaves: Int = 4, salt: UInt32 = 0) -> Float {
        var sum: Float = 0, weight: Float = 0.5, total: Float = 0
        var (px, py, wrap) = (x, y, period)
        for octave in 0..<octaves {
            sum += weight * smooth(px, py, wrap, salt &+ UInt32(octave) &* 101)
            total += weight
            weight *= 0.5
            px *= 2
            py = py * 2 + 17.3
            wrap *= 2
        }
        return sum / total
    }
}

/// A picture as wide as `tile`, laid side by side past the end of `width` and sliding sideways by one tile for ever.
final class SlidingSky {
    let layer = CALayer()
    private let tile: CGFloat

    init(_ picture: CGImage?, tile: CGSize, over width: CGFloat) {
        self.tile = tile.width
        TrailArt.quiet(layer)
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: tile.height)
        for index in 0...Int((width / tile.width).rounded(.up)) {
            let piece = CALayer()
            TrailArt.quiet(piece)
            piece.contents = picture
            piece.frame = CGRect(x: CGFloat(index) * tile.width, y: 0, width: tile.width, height: tile.height)
            layer.addSublayer(piece)
        }
    }

    /// To the left (or the right), one tile every `seconds`, or `per` points every `seconds`.
    func slide(_ seconds: CFTimeInterval, per points: CGFloat? = nil, right: Bool = false) -> CAAnimation {
        DictationArt.basic("transform.translation.x", from: right ? -tile : 0, to: right ? 0 : -tile,
                           duration: points.map { seconds * Double(tile / $0) } ?? seconds)
    }
}
