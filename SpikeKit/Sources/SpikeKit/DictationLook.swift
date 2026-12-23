import Foundation

// Beta 22: what the keyboard shows while dictating.
// - Aura, Ice, Cyber and Void (round 2) are a glass capsule round the bar with light along its inside bottom, each in
//   its own colour.
// - Charge, Shield, Nebula, Beam, City and Vortex (round 3) keep that stage (the glass capsule, the keys faded almost
//   away), but each has its own shape of light and its own thing the voice drives (Keyboard/DictationForms.swift).
//
// The bar keeps cancel, ES/EN and done under every look. Its middle is empty (no words, level bars or spinner:
// Keyboard/DictationBarView.swift), with Plain too.

/// The dictation's look, saved under `SettingsStore.Key.dictationLook`.
public enum DictationLook: String, CaseIterable, Sendable {
    /// No art: the keys fade under the bar, which has no level bars any more. The default until beta 23
    /// (`standard`); still in the picker.
    case plain
    /// Round 2: a mint light along the capsule's bottom.
    case aura
    /// Round 2: icy blue, a glint running along the bottom edge.
    case ice
    /// Round 2: cyan from the left, red from the right, meeting in the middle; loud syllables glitch.
    case cyber
    /// Round 2: violet, the rim crackling on loud syllables, specks floating up.
    case void
    /// Round 3: the two ends light up red; the voice pushes the light along the edges toward the middle.
    case charge
    /// Round 3: a honeycomb force field in the glass; the voice lights more of its cells, loud syllables hit it.
    case shield
    /// Round 3: deep space inside the glass; the voice lights more stars, loud syllables throw a shooting star.
    case nebula
    /// Round 3: a soft light shines down from the bar over the keys, dust floating in it; the voice widens it.
    case beam
    /// Round 3: blurred city lights drifting past inside the glass; the voice speeds them up.
    case city
    /// Round 3: a whirlpool turns under the bar, pulling specks up off the keys; the voice spins it faster.
    case vortex

    /// The look when nothing (or an unknown name) is saved. Ice since beta 23; Plain stays in the picker.
    public static let standard: DictationLook = .ice

    public static func load(_ raw: String?) -> DictationLook {
        raw.flatMap(DictationLook.init(rawValue:)) ?? standard
    }

    public var title: String {
        switch self {
        case .plain: return "Plain"
        case .aura: return "Aura"
        case .ice: return "Ice"
        case .cyber: return "Cyber"
        case .void: return "Void"
        case .charge: return "Charge"
        case .shield: return "Shield"
        case .nebula: return "Nebula"
        case .beam: return "Beam"
        case .city: return "City"
        case .vortex: return "Vortex"
        }
    }

    /// Whether anything is drawn over the keyboard (every look named, so a new one can't slip into the wrong side).
    public var drawsArt: Bool {
        switch self {
        case .plain: return false
        case .aura, .ice, .cyber, .void, .charge, .shield, .nebula, .beam, .city, .vortex: return true
        }
    }
}

/// What a look follows of the voice: the mic's level (0…1, about 10 a second) eased so it rises fast and falls
/// slowly, and the loud moments ("beats") a look can flash on. Plain values, so the checks can feed it levels.
public struct DictationPulse: Equatable, Sendable {
    /// The eased level, 0…1.
    public private(set) var smooth: Double = 0
    /// Levels since the last beat (a beat needs a few between, or a held loud vowel would flash every update).
    public private(set) var sinceBeat = Int.max / 2
    /// Below this the voice counts as having dropped, so the next rise can be a beat.
    private var armed = true

    /// How much of a rise is taken at once, and of a fall.
    public static let rise = 0.6, fall = 0.18
    /// A beat: the level reaches `beatLevel` after being under `rearmLevel`, at least `beatGap` updates after the last.
    public static let beatLevel = 0.72, rearmLevel = 0.55
    public static let beatGap = 4   // 0.4 s: at most 2.5 flashes a second

    public init() {}

    /// A new level from the mic; true when it's a beat.
    @discardableResult
    public mutating func add(_ level: Double) -> Bool {
        let level = level.isNaN ? 0 : max(0, min(1, level))
        smooth += (level - smooth) * (level > smooth ? Self.rise : Self.fall)
        sinceBeat += 1
        if level < Self.rearmLevel { armed = true }
        guard armed, level >= Self.beatLevel, sinceBeat >= Self.beatGap else { return false }
        armed = false
        sinceBeat = 0
        return true
    }
}
