import Foundation

// Beta 49: a picture in the middle of the space bar: frosted glass, lit in its own colours while the space bar moves the
// cursor.

/// What the middle of the space bar shows. A picture only: the key types a space and moves the cursor as before. Saved under
/// `SettingsStore.Key.spaceEmblem`.
public enum SpaceEmblem: String, CaseIterable, Sendable {
    case plain, ring

    /// With nothing (or an unknown name) saved.
    public static let standard: SpaceEmblem = .plain

    public static func load(_ raw: String?) -> SpaceEmblem {
        raw.flatMap(SpaceEmblem.init(rawValue:)) ?? standard
    }

    public var title: String {
        switch self {
        case .plain: return "Plain"
        case .ring: return "Ring"
        }
    }

    /// How tall it is on a key `keyHeight` tall: 38 pt on 49-pt keys, never past the 40 pt it's drawn at.
    public static func height(onKey keyHeight: Double) -> Double {
        min(40, (keyHeight * 0.776).rounded())
    }
}
