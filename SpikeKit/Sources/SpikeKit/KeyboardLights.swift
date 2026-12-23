import Foundation

/// Beta 17: the light on Background Black. The keys stay near black on black; one RGB light runs slowly through
/// thin shapes: the keys' outlines (Edge Lit), a line along the top (Light Bar), each key's bottom edge (Prism), a
/// ring round space and return (Halo), or the letters themselves, fading in and out (Breathe). It moves while keys
/// are pressed and settles a few seconds after; Reduce Motion keeps it still. No tint on Black.
/// Beta 19 added the light under the whole keyboard, seen round the keys (Underglow), the letters in the colours
/// without a breath (Spectrum), a ring from the key pressed (Ripple), and a few keys lighting up here and there
/// (Starfield). New names go at the end: the phone keeps them.
public enum KeyboardLights: String, CaseIterable, Sendable {
    case edge, lightBar, prism, halo, breathe, underglow, spectrum, ripple, starfield

    /// Picked when nothing is saved (or a name this build doesn't know).
    public static let standard: KeyboardLights = .edge

    public static func load(_ raw: String?) -> KeyboardLights { raw.flatMap(Self.init(rawValue:)) ?? .standard }

    public var title: String {
        switch self {
        case .edge: return "Edge Lit"
        case .lightBar: return "Light Bar"
        case .prism: return "Prism"
        case .halo: return "Halo"
        case .breathe: return "Breathe"
        case .underglow: return "Underglow"
        case .spectrum: return "Spectrum"
        case .ripple: return "Ripple"
        case .starfield: return "Starfield"
        }
    }

    /// The letters are the light (their own labels hide): Breathe and Spectrum.
    public var drawsLetters: Bool { self == .breathe || self == .spectrum }

    /// Seconds for the colours to travel once across the keyboard: slow, so it reads as calm, not gamer.
    public var period: Double {
        switch self {
        case .edge: return 10
        case .lightBar: return 8
        case .prism: return 30
        case .halo: return 6
        case .breathe: return 16
        case .underglow: return 12
        case .spectrum: return 7
        // Ripple and Starfield don't slide: this turns the colour each ring or star takes.
        case .ripple: return 10
        case .starfield: return 10
        }
    }

    /// Breathe: seconds for the letters to fade out and back in.
    public static let breathPeriod = 5.0
    /// Breathe: how dim the letters get at the bottom of a breath (still readable).
    public static let breathLow = 0.7
    /// Breathe: how far its colours go toward white (the letters are the light, and must read on black).
    public static let letterLift = 0.5
    /// Spectrum: the letters in nearly the wheel's own colours. Unlifted, violet and its blend into pink fall to
    /// 4.05:1 on a key; a tenth of the way to white keeps every point of the wheel at 4.5:1 or more.
    public static let spectrumLift = 0.1

    /// Underglow: how strong the light round the keys is (under 1: the light leaks, it doesn't shine).
    public static let underglowStrength = 0.8

    /// Ripple: seconds for a ring to run out from the pressed key and die away.
    public static let rippleSeconds = 0.9
    /// Ripple: how far the ring runs, in key widths (short: the keys round the one pressed, not the board).
    public static let rippleReach = 2.0
    /// Ripple with Reduce Motion: the pressed key's outline lights and fades where it is, no ring.
    public static let rippleStillSeconds = 0.6

    /// Starfield: how many keys can be lit at once (a few).
    public static let starCount = 3
    /// Starfield: seconds for one key to light up and fade.
    public static let starSeconds = 2.4
    /// Starfield: the most seconds a star rests dark before it lights another key.
    public static let starRestMost = 1.2

    /// The colour of the wheel at `turn` (0 to 1 is once round; any number wraps), blended in a straight line
    /// between its colours, as the light's gradient blends them.
    public static func wheelColour(at turn: Double) -> (red: Double, green: Double, blue: Double) {
        let wrapped = turn - turn.rounded(.down)
        let spot = wrapped * Double(wheel.count)
        let index = min(Int(spot), wheel.count - 1)
        let part = spot - Double(index)
        let from = wheel[index], to = wheel[(index + 1) % wheel.count]
        return (from.red + (to.red - from.red) * part, from.green + (to.green - from.green) * part,
                from.blue + (to.blue - from.blue) * part)
    }

    /// `colour` taken `lift` of the way to white.
    public static func lifted(_ colour: (red: Double, green: Double, blue: Double), by lift: Double)
        -> (red: Double, green: Double, blue: Double) {
        (colour.red + (1 - colour.red) * lift, colour.green + (1 - colour.green) * lift, colour.blue + (1 - colour.blue) * lift)
    }

    /// `colour` deepened `shade` of the way toward black (Beta 29: Breathe's letters on white keys in Light Mode).
    public static func shaded(_ colour: (red: Double, green: Double, blue: Double), by shade: Double)
        -> (red: Double, green: Double, blue: Double) {
        (colour.red * (1 - shade), colour.green * (1 - shade), colour.blue * (1 - shade))
    }

    /// How far toward white this light's colours go on dark keys: the letters' looks lift theirs so they read.
    public var lift: Double {
        switch self {
        case .breathe: return Self.letterLift
        case .spectrum: return Self.spectrumLift
        default: return 0
        }
    }

    /// Beta 29: on white keys (Background RGB in Light Mode), Breathe deepens `lightWheel` so letters stay readable
    /// at the bottom of a breath too.
    public static let lightLetterShade = 0.45

    public var lightShade: Double {
        self == .breathe ? Self.lightLetterShade : 0
    }

    /// The RGB wheel the light runs through, in order, back to the first (sRGB): pink, amber, green, sky, violet.
    public static let wheel: [(red: Double, green: Double, blue: Double)] = [
        (1.00, 0.16, 0.43), (1.00, 0.72, 0.00), (0.17, 1.00, 0.53), (0.00, 0.76, 1.00), (0.48, 0.36, 1.00)
    ]

    /// Beta 29: the same five RGB hues deepened for Breathe and Spectrum on white keys (Background RGB in Light Mode),
    /// keeping strong colour while every stop and blend reads at 4.5:1 or better against white.
    public static let lightWheel: [(red: Double, green: Double, blue: Double)] = [
        (0.86, 0.10, 0.36), (0.72, 0.36, 0.00), (0.03, 0.53, 0.27), (0.00, 0.46, 0.84), (0.46, 0.33, 0.96)
    ]

    /// The colour of `lightWheel` at `turn` (0 to 1 is once round; any number wraps).
    public static func lightWheelColour(at turn: Double) -> (red: Double, green: Double, blue: Double) {
        let wrapped = turn - turn.rounded(.down)
        let spot = wrapped * Double(lightWheel.count)
        let index = min(Int(spot), lightWheel.count - 1)
        let part = spot - Double(index)
        let from = lightWheel[index], to = lightWheel[(index + 1) % lightWheel.count]
        return (from.red + (to.red - from.red) * part, from.green + (to.green - from.green) * part,
                from.blue + (to.blue - from.blue) * part)
    }

    /// The keys on Black: near black on the black background.
    public static let keyGrey = 0.07
    /// A key held down on Black.
    public static let keyPressedGrey = 0.18
    /// The return key on Black, solid: a deep violet from the wheel, so its white word reads. Halo keeps return
    /// dark: its ring is the light.
    public static let returnFill = (red: 0.40, green: 0.26, blue: 1.00)
}
