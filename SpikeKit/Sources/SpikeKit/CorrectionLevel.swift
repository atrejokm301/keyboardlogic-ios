import Foundation

/// Beta 53: how much autocorrect changes by itself. The bar offers the same words at every level.
public enum CorrectionLevel: String, CaseIterable, Sendable {
    case light
    case standard = "default"
    case aggressive

    public static let key = "autocorrectLevel"

    public static func load(_ value: String?) -> CorrectionLevel {
        value.flatMap(CorrectionLevel.init(rawValue:)) ?? .standard
    }

    public var title: String {
        switch self {
        case .light: return "Light"
        case .standard: return "Default"
        case .aggressive: return "Aggressive"
        }
    }

    /// The line under the choice.
    public var note: String {
        switch self {
        case .light: return "Only clear typos. Everything else stays the way you type it, accents and apostrophes too."
        case .standard: return "Fixes typos and missing accents. Slang, shorthand, names and stretched words like siii stay the way you type them."
        case .aggressive: return "Fixes all it can: harder typos, real words that look like a slip, stretched words and names' capitals."
        }
    }

    public var rules: CorrectionRules {
        switch self {
        case .light: return .light
        case .standard: return .standard
        case .aggressive: return .aggressive
        }
    }
}

/// What a level allows. Costs are `TouchAlignment`'s (a neighbouring key is 2, a missing letter 2.5); how common a word is
/// counts on the same scale, `Autocorrector.commonnessWorth` a step.
public struct CorrectionRules: Equatable, Sendable {
    /// How much better a word must be than what was typed (0 for a word nobody writes, more for "idk" or "Ken").
    public var gain = 1.0
    /// Each letter after the fourth makes a slip likelier than a word nobody knows: `gain` falls by this, at most `mostEase`.
    public var ease = 0.0
    public var mostEase = 0.0
    /// How far ahead of the next word (accents aside) it must be.
    public var margin = 0.0
    /// The most the taps may cost: what counts as a slip at all.
    public var mostCost = 3.0
    /// The least common word it puts in.
    public var least = 0.0
    /// The shortest word it changes.
    public var shortest = 3
    /// Accents and apostrophes left out are put in ("tambien", "dont").
    public var addsMarks = true
    /// A word that is one without its accent too ("musica", "mas", "esta") gets it when the accented one is likelier by this much
    /// (natural log: 2.2 is nine to one). Nil: never.
    public var accentOdds: Double? = 2.2
    /// Words on the word list are changed too when they look like a slip of a much commoner one: by this much more than `gain`.
    /// Nil: never.
    public var realWords: Double?
    /// A word of two or three letters must be this much better still: few letters say little.
    public var shortGain = 0.0
    /// "holacomo" becomes "hola como": from this many letters on. Nil: never.
    public var splitsFrom: Int?
    /// Two words must be this much better than one would have to be, and each at least this common.
    public var splitGain = 0.0
    public var splitLeast = 120.0
    /// "siii" and "holaaa" become the word itself.
    public var unstretches = false
    /// "daniel" becomes "Daniel".
    public var capitalizes = false

    public init() {}

    public static let light: CorrectionRules = {
        var rules = CorrectionRules()
        rules.gain = 1.7; rules.margin = 1.5; rules.mostCost = 2.6; rules.least = 110; rules.addsMarks = false; rules.accentOdds = nil
        return rules
    }()

    public static let standard: CorrectionRules = {
        var rules = CorrectionRules()
        rules.gain = 1.0; rules.ease = 0.15; rules.mostEase = 0.9; rules.margin = 0.5; rules.mostCost = 3.0
        rules.splitsFrom = 5; rules.splitLeast = 100
        return rules
    }()

    public static let aggressive: CorrectionRules = {
        var rules = CorrectionRules()
        rules.gain = 0.4; rules.ease = 0.2; rules.mostEase = 1.2; rules.margin = 0.2; rules.mostCost = 4.0; rules.shortGain = 0.25
        rules.shortest = 2; rules.realWords = 1.6; rules.accentOdds = 1.4
        rules.splitsFrom = 4; rules.splitLeast = 100; rules.unstretches = true; rules.capitalizes = true
        return rules
    }()
}
