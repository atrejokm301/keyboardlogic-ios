import Foundation

/// How keys feel: a feel, a strength, and whether space, delete, return and shift feel the same as
/// letters, lighter or stronger. Saved in the keyboard's own settings.
public struct HapticSettings: Codable, Equatable, Sendable {
    /// iOS's five tap styles, from cushioned to sharp.
    public enum Feel: String, CaseIterable, Codable, Sendable {
        case soft, light, medium, firm, crisp

        public var title: String { rawValue.capitalized }
    }

    public enum SpecialKeys: String, CaseIterable, Codable, Sendable {
        case same, lighter, stronger

        public var title: String { rawValue.capitalized }
    }

    public var enabled = true
    public var feel: Feel = .light
    /// 0.1 (barely there) to 1.0 (full strength).
    public var strength = 0.8
    public var specialKeys: SpecialKeys = .same
    /// A tap for every character while delete is held.
    public var deleteRepeatTaps = true

    public static let minimumStrength = 0.1
    static let storageKey = "hapticSettings"

    public init() {}

    /// How strong one key's tap is, 0.1 to 1.0. Special keys are space, delete, return, shift and the
    /// page keys.
    public func intensity(specialKey: Bool) -> Double {
        var value = min(max(strength, Self.minimumStrength), 1)
        if specialKey {
            switch specialKeys {
            case .same: break
            case .lighter: value *= 0.6
            case .stronger: value *= 1.5
            }
        }
        return min(max(value, Self.minimumStrength), 1)
    }

    /// Saved settings, or the defaults if there are none or they can't be read.
    public static func load(from defaults: UserDefaults) -> HapticSettings {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(HapticSettings.self, from: $0) }
            ?? HapticSettings()
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.storageKey)
    }
}
