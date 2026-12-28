import Foundation

// Beta 14: pastel tints for the keys and the background, still see-through, on Frost, Glass and None. Blue,
// green and lilac are the cool side of the wheel; rose and butter yellow the warm one.

/// A pastel for the keys, on Background None. None keeps Apple's greys, exactly as before. Saved under
/// `SettingsStore.Key.keyTint`. Beta 48: on the keys only (it also lay behind them, a box inside iOS's grey), and
/// stronger there, so the colour still shows.
public enum KeyboardTint: String, CaseIterable, Sendable {
    case none, blue, green, lilac, rose, butter

    /// The tint when nothing (or an unknown name) is saved.
    public static let standard: KeyboardTint = .none

    public static func load(_ raw: String?) -> KeyboardTint {
        raw.flatMap(KeyboardTint.init(rawValue:)) ?? standard
    }

    public var title: String {
        switch self {
        case .none: return "None"
        case .blue: return "Blue"
        case .green: return "Green"
        case .lilac: return "Lilac"
        case .rose: return "Rose"
        case .butter: return "Butter"
        }
    }

    /// The pastel itself (0...1 each), full strength: `KeyboardLook.key` says how much of it a key takes. Nil for none.
    public var pastel: (red: Double, green: Double, blue: Double)? {
        switch self {
        case .none: return nil
        case .blue: return (0.66, 0.79, 1.00)
        case .green: return (0.66, 0.91, 0.76)
        case .lilac: return (0.80, 0.72, 0.97)
        case .rose: return (0.98, 0.72, 0.83)
        case .butter: return (0.99, 0.90, 0.58)
        }
    }

    /// Beta 14: the same hue, deep and strong, for what has to stand out over the pastel keys (the Accent swipe line and the
    /// Send key). With none, Apple's blue. `dark`: a touch brighter, so it glows on dark keys.
    public func accent(dark: Bool) -> (red: Double, green: Double, blue: Double) {
        let deep: (red: Double, green: Double, blue: Double)
        switch self {
        case .none: deep = (0.00, 0.48, 1.00)     // Apple's systemBlue
        case .blue: deep = (0.16, 0.50, 1.00)     // sky
        case .green: deep = (0.02, 0.58, 0.38)    // emerald
        case .lilac: deep = (0.55, 0.35, 0.96)    // violet
        case .rose: deep = (0.93, 0.24, 0.55)     // hot pink
        case .butter: deep = (0.89, 0.60, 0.04)   // warm gold
        }
        guard dark else { return deep }
        return (deep.red + (1 - deep.red) * 0.15, deep.green + (1 - deep.green) * 0.15, deep.blue + (1 - deep.blue) * 0.15)
    }

    /// Words on the accent (the Send key): white, but black on gold (white on gold can't be read).
    public var onAccentIsDark: Bool { self == .butter }
}
