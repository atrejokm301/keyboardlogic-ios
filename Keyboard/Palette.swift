import UIKit

/// The colours of everything that isn't a key, for the app and the keyboard's settings alike, so the two can't drift apart.
/// Beta 42, "paper and glass": the icon's two halves, its paper in Light Mode and its lit glass in Dark Mode.
enum Palette {
    static func colour(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }

    /// One colour for each mode, and a stronger one for each where Increase Contrast is on (the system's own colours do that by
    /// themselves, these have to be told).
    static func pair(light: UIColor, dark: UIColor, strongLight: UIColor? = nil, strongDark: UIColor? = nil) -> UIColor {
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let strong = traits.accessibilityContrast == .high ? (isDark ? strongDark : strongLight) : nil
            return strong ?? (isDark ? dark : light)
        }
    }

    /// Links, carets, rings.
    static let accent = pair(light: colour(0x006577), dark: colour(0x2BD0E2), strongLight: colour(0x004B59), strongDark: colour(0x6BE3F0))
    /// Words, and the quiet ones under them.
    static let ink = pair(light: colour(0x05202A), dark: colour(0xF3EEE4))
    static let quietInk = pair(light: colour(0x05202A, 0.66), dark: colour(0xF3EEE4, 0.66),
                               strongLight: colour(0x05202A, 0.88), strongDark: colour(0xF3EEE4, 0.88))
    /// What takes something away for good.
    static let danger = pair(light: colour(0xC4000F), dark: colour(0xFF6B62))
    /// A group of rows.
    static let card = pair(light: colour(0xFFFDF9), dark: colour(0xFFFFFF, 0.07))
    /// A choice on a card, and one with no card behind it.
    static let choice = pair(light: colour(0xEBE5D9), dark: colour(0xFFFFFF, 0.11), strongLight: colour(0xD9D0BF), strongDark: colour(0xFFFFFF, 0.24))
    static let floatingChoice = pair(light: colour(0xFFFDF9), dark: colour(0xFFFFFF, 0.10), strongDark: colour(0xFFFFFF, 0.24))
    /// Its edge, drawn with Increase Contrast only (on paper the fill alone is hard to tell from the page).
    static let outline = pair(light: .clear, dark: .clear, strongLight: colour(0x05202A, 0.6), strongDark: colour(0xF3EEE4, 0.6))
    /// One with nothing to do yet.
    static let offChoice = pair(light: UIColor(white: 1, alpha: 0.35), dark: UIColor(white: 1, alpha: 0.05))
    /// The one picked, what's written on it, and the light round it (Dark Mode only).
    static let picked = pair(light: colour(0x05313D), dark: colour(0x2BD0E2))
    static let onPicked = pair(light: colour(0xF7F3EA), dark: colour(0x00161D))
    static let glow = pair(light: .clear, dark: colour(0x2BD0E2, 0.55))
}
