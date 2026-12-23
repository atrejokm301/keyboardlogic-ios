import Foundation

// Beta 13: what the swipe line looks like. The rainbow (build 14's) stays the default. Only the drawing changes:
// the decoder still gets the raw points, and no look ever draws the letters passed over (a path is a word).

/// The swipe line's look, saved under `SettingsStore.Key.trailLook`.
public enum SwipeTrailLook: String, CaseIterable, Sendable {
    /// Colours running along the line, like a gaming PC's lights (builds 14–37, beta 1–12).
    case rainbow
    /// Green code characters falling from where the finger went.
    case matrixRain
    /// A hot pink tube with a white core and a cyan glow, flickering now and then.
    case neon
    /// A thin gold line throwing off twinkling stars.
    case glitter
    /// A jagged white-blue bolt that crackles while the finger moves.
    case lightning
    /// Pink hearts floating up behind the finger.
    case hearts
    /// Deep space colours drifting along the line, with stars.
    case galaxy
    /// Red and cyan copies of the line jumping out of step with a white one.
    case glitch
    /// Squares on a grid, in 8-bit colours.
    case pixel
    /// Shells thrown off the line bursting into glowing streaks and crackling out, a lit fuse at the finger.
    case fireworks
    /// Fat spray paint, a new can colour each word, with overspray, a 3D shadow and drips.
    case graffiti
    /// A yellow ink line with a black outline and halftone dots, "POW!" bursts popping off it.
    case comic
    /// An anime blade finisher: a crescent blade in a blue edge glow, sparks flying off ahead, a glint at the tip.
    case slash
    /// A golden line, gold circles of made-up marks popping open and turning along it.
    case magic
    /// A power-up: a white-hot line in a surging violet glow, energy shooting up, rubble lifting away.
    case aura
    /// Beta 14: a glowing line in the tint's accent (`KeyboardTint.accent`), Apple's blue with no tint.
    case accent

    /// The look when nothing (or an unknown name) is saved.
    public static let standard: SwipeTrailLook = .rainbow

    public static func load(_ raw: String?) -> SwipeTrailLook {
        raw.flatMap(SwipeTrailLook.init(rawValue:)) ?? standard
    }

    public var title: String {
        switch self {
        case .rainbow: return "Rainbow"
        case .matrixRain: return "Matrix rain"
        case .neon: return "Neon"
        case .glitter: return "Glitter"
        case .lightning: return "Lightning"
        case .hearts: return "Hearts"
        case .galaxy: return "Galaxy"
        case .glitch: return "Glitch"
        case .pixel: return "Pixel"
        case .fireworks: return "Fireworks"
        case .graffiti: return "Graffiti"
        case .comic: return "Comic"
        case .slash: return "Slash"
        case .magic: return "Magic"
        case .aura: return "Aura"
        case .accent: return "Accent"
        }
    }

    /// The looks whose line thins toward its tail when "Tapered" is picked; the others ignore the shape. Every
    /// look named, so a new one can't fall into the wrong group unseen.
    public var followsShape: Bool {
        switch self {
        case .rainbow, .neon, .galaxy, .accent: return true
        case .matrixRain, .glitter, .lightning, .hearts, .glitch, .pixel, .fireworks, .graffiti, .comic, .slash,
             .magic, .aura:
            return false
        }
    }

    /// How long what's left fades once the finger lifts: longer for looks whose pieces fly off, so they finish
    /// their fall instead of vanishing mid-air. Short enough that the next word's swipe isn't kept waiting.
    public var linger: TimeInterval {
        switch self {
        case .matrixRain, .glitter, .hearts, .fireworks, .graffiti, .comic, .magic, .aura: return 0.55
        case .galaxy: return 0.5       // beta 40: it bursts into stars
        case .lightning: return 0.36   // beta 40: its discharge
        case .rainbow, .neon, .glitch, .pixel, .slash, .accent: return 0.2
        }
    }

    /// Beta 40: these end with a finish of their own (a discharge, a finale), so what's left stays bright first and
    /// goes late; the others start fading the moment the finger lifts.
    public var hasFinish: Bool {
        switch self {
        case .matrixRain, .lightning, .galaxy, .fireworks, .aura: return true
        case .rainbow, .neon, .glitter, .hearts, .glitch, .pixel, .graffiti, .comic, .slash, .magic, .accent: return false
        }
    }
}
