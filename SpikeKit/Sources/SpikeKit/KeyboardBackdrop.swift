import Foundation

/// How the keys look. What's behind them is iOS's own keyboard panel, on every one of these:
/// - `none`: Apple's keys, or pastel ones when a `KeyboardTint` is picked.
/// - `rgb` (Beta 29–30): RGB light (`KeyboardLights`) on solid keys, white in Light Mode, near black in Dark Mode.
/// - `black` (Beta 17): the same light on near-black keys in both modes. (In Dark Mode the two look alike.)
///
/// Beta 48: nothing is ever painted behind the keys. A keyboard may only draw in a rectangle that is smaller than iOS's
/// panel (on the folded Duo 5 pt short at the top, 7 at each side, 32 at the bottom), and iOS cuts off whatever goes past
/// it, a second window too. So any panel, wash or light behind the keys is a box with iOS's grey round it. Until beta 47
/// Black had a black panel and the tints a pastel wash. (`KeyboardLook.touchFill`, too faint to see, stays under it all, so
/// that taps in the gaps between the keys arrive.)
///
/// Frost and Glass were retired in Beta 29; saved picks of either fall back to `none`, and Beta 28's `"dark"` maps to `rgb`.
public enum KeyboardBackdrop: String, CaseIterable, Sendable {
    case none, rgb, black

    public static let standard: KeyboardBackdrop = .none

    public static func load(_ raw: String?) -> KeyboardBackdrop {
        if raw == "dark" { return .rgb }
        return raw.flatMap(Self.init(rawValue:)) ?? .standard
    }

    public var title: String {
        switch self {
        case .none: return "None"
        case .rgb: return "RGB"
        case .black: return "Black"
        }
    }

    /// Uses the RGB light (`KeyboardLights`) instead of a pastel tint.
    public var hasLights: Bool { self == .rgb || self == .black }
}
