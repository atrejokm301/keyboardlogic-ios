import Foundation

/// What's behind the keys:
/// - `none`: iOS's own keyboard tray shows straight through (with `KeyboardLook.touchFill`'s invisible 2% backing so
///   taps in the gaps between keys still arrive), or a full-edge rounded pastel wash when a `KeyboardTint` is picked.
/// - `rgb` (Beta 29–30): the same edge-to-edge iOS tray as untinted `none` in both Light and Dark mode, with RGB
///   light (`KeyboardLights`), solid near-black keys in Dark Mode (Beta 28's `Dark`), and solid white keys in Light Mode.
/// - `black` (Beta 17): pitch-black panel with RGB light (`KeyboardLights`) and near-black keys in every mode.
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
