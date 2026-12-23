import SpikeKit
import UIKit

/// Build 5's colours and fonts, measured from screenshots of Apple's keyboard (iPhone 17 Pro Max).
/// Every colour follows light and dark mode by itself.
enum KeyboardLook {
    /// Keys: white in light mode; in dark mode white at 17%, so iOS's dark keyboard tray shows through
    /// (Apple's measured grey: about (80, 83, 84) on a (46, 48, 49) background).
    /// Beta 14: with a tint, white mixed toward the pastel and see-through in light mode too, so the tinted
    /// background shows through the keys.
    /// Beta 30: on Background RGB (`onAdaptiveRGB`), solid near-black (`KeyboardLights.keyGrey`) in Dark Mode
    /// (matching Beta 28's Dark) and solid white (`.white`) in Light Mode.
    static let key = UIColor { traits in
        if lights != nil {
            if onAdaptiveRGB, traits.userInterfaceStyle != .dark {
                return .white
            }
            return UIColor(white: KeyboardLights.keyGrey, alpha: 1)
        }
        let dark = traits.userInterfaceStyle == .dark
        guard let pastel = tint.pastel else { return dark ? UIColor(white: 1, alpha: 0.17) : .white }
        // Dark: the pastel at Apple's 17%, so white letters stay as readable as on Apple's grey.
        return dark ? mixed((1, 1, 1), pastel, 1, alpha: 0.17) : mixed((1, 1, 1), pastel, 0.28, alpha: 0.78)
    }

    /// A function key while it's held down.
    static let keyPressed = UIColor { traits in
        if lights != nil {
            if onAdaptiveRGB {
                return traits.userInterfaceStyle == .dark
                    ? UIColor(white: 0.32, alpha: 1)
                    : UIColor(red: 0.80, green: 0.81, blue: 0.84, alpha: 1)
            }
            return UIColor(white: KeyboardLights.keyPressedGrey, alpha: 1)
        }
        let dark = traits.userInterfaceStyle == .dark
        guard let pastel = tint.pastel else {
            return dark ? UIColor(white: 1, alpha: 0.34) : UIColor(red: 0.80, green: 0.81, blue: 0.84, alpha: 1)
        }
        return dark ? mixed((1, 1, 1), pastel, 1, alpha: 0.34) : mixed((0.80, 0.81, 0.84), pastel, 0.5, alpha: 0.92)
    }

    static let keyText = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }

    /// Suggestion words: Apple's (65, 67, 70) in light mode, (175, 171, 168) in dark mode.
    static let barText = UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.69, green: 0.68, blue: 0.67, alpha: 1)
            : UIColor(red: 0.255, green: 0.263, blue: 0.275, alpha: 1)
    }
    /// The thin lines between suggestions: Apple's (210, 211, 217) in light mode.
    static let divider = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(red: 0.82, green: 0.83, blue: 0.85, alpha: 1)
    }

    /// Beta 14 / 29: with Background None, a thin wash of the tint over iOS's own keyboard background (toward a
    /// dim pastel in dark mode so the keys stay lighter than what's behind them and white letters read cleanly);
    /// nil without a tint (None then draws nothing, as before).
    static var noneTint: UIColor? {
        guard tint.pastel != nil else { return nil }
        return UIColor { traits in
            guard let pastel = tint.pastel else { return .clear }
            let dark = (pastel.red * 0.35, pastel.green * 0.35, pastel.blue * 0.35)
            return traits.userInterfaceStyle == .dark ? mixed(dark, dark, 0, alpha: 0.24)
                                                      : mixed(pastel, pastel, 0, alpha: 0.34)
        }
    }

    /// Beta 14: the return key, when it says "Send", "Search"…: Apple's blue with no tint; with one, the tint's strong
    /// accent, as on the Accent swipe line. Beta 17/29, RGB & Black: a solid violet (white word), while Halo keeps return
    /// matching the other keys inside its ring.
    static let returnKey = UIColor { traits in
        if let lights {
            if lights == .halo {
                return onAdaptiveRGB ? key.resolvedColor(with: traits) : UIColor(white: KeyboardLights.keyGrey, alpha: 1)
            }
            let fill = KeyboardLights.returnFill
            return UIColor(red: fill.red, green: fill.green, blue: fill.blue, alpha: 1)
        }
        let accent = tint.accent(dark: traits.userInterfaceStyle == .dark)
        return tint.pastel == nil ? .systemBlue : UIColor(red: accent.red, green: accent.green, blue: accent.blue, alpha: 1)
    }
    /// Its words: white (or soft charcoal on RGB's light Halo return key), black on the gold pastel accent.
    static var returnKeyText: UIColor {
        if let lights {
            return lights == .halo && onAdaptiveRGB ? keyText : .white
        }
        return tint.onAccentIsDark ? .black : .white
    }
    /// Beta 38: ⚡ while it's on: the return key's colour, except under Halo, where that is the keys' own and on looked
    /// like off: the lights' violet then, as the other lights' return key.
    static var hotKeysOn: (fill: UIColor, symbol: UIColor) {
        guard lights == .halo else { return (returnKey, returnKeyText) }
        let violet = KeyboardLights.returnFill
        return (UIColor(red: violet.red, green: violet.green, blue: violet.blue, alpha: 1), .white)
    }
    /// The bar's tappable note (beta 25: "Add hot keys in …"): the return key's colour, except under Halo, where
    /// that is the keys' own fill and the words would vanish into the bar: the keys' letter colour then.
    static let noteAccent = UIColor { traits in
        lights == .halo ? keyText.resolvedColor(with: traits) : returnKey.resolvedColor(with: traits)
    }
    /// A warning line in the settings panel ("no corrections here"): Apple's orange in Dark Mode. In Light Mode a
    /// deeper orange than the app's #A84D00 (3.8:1 on iOS's light keyboard grey (210, 212, 217)): #8C3F00 reads at
    /// 7.4:1 on white, 5.0:1 on that grey and 4.7:1 on the lilac None tint, the faintest of the five.
    static let warning = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemOrange.resolvedColor(with: traits)
            : UIColor(red: 140 / 255, green: 63 / 255, blue: 0, alpha: 1)
    }

    /// Beta 14: the pastel picked in the app (`SettingsStore.Key.keyTint`). Set by the typing view as it opens,
    /// before its keys are made; the colours above read it each time they're worked out (main thread only).
    static var tint: KeyboardTint = .none
    /// Beta 17: the light, when the Background is RGB or Black (nil on None). Set with `tint` (which is then none).
    static var lights: KeyboardLights?
    /// Beta 30: Background RGB follows light and dark mode on iOS's native tray (solid near-black keys in Dark Mode,
    /// solid white keys in Light Mode), whereas Background Black stays pitch black in every mode.
    static var onAdaptiveRGB = false

    /// `from` taken `share` of the way to `to`.
    private static func mixed(_ from: (Double, Double, Double), _ to: (red: Double, green: Double, blue: Double),
                              _ share: Double, alpha: CGFloat) -> UIColor {
        UIColor(red: from.0 + (to.red - from.0) * share, green: from.1 + (to.green - from.1) * share,
                blue: from.2 + (to.blue - from.2) * share, alpha: alpha)
    }

    /// Beta 18: Black (and any pastel-tinted None since Beta 28) reaches the full edge of the area a keyboard may
    /// draw in, with round corners, so it sits cleanly inside iOS's own frame.
    static let blackCorner: CGFloat = 22

    /// Build 32: behind delete while it slides, from the key to the finger: the keys show through it.
    static let slideBand = UIColor.systemRed.withAlphaComponent(0.35)
    /// Pop-ups and accent menus. Beta 14: with a tint, white (light) or that grey (dark) leaning toward the
    /// pastel, still solid so the letter reads over the keys.
    static let popup = UIColor { traits in
        if lights != nil {
            if onAdaptiveRGB {
                return traits.userInterfaceStyle == .dark ? UIColor(white: 0.34, alpha: 1) : .white
            }
            return UIColor(white: 0.2, alpha: 1)   // beta 17: Black
        }
        let dark = traits.userInterfaceStyle == .dark
        guard let pastel = tint.pastel else { return dark ? UIColor(white: 0.42, alpha: 1) : .white }
        return dark ? mixed((0.34, 0.34, 0.34), pastel, 0.22, alpha: 1) : mixed((1, 1, 1), pastel, 0.2, alpha: 1)
    }

    static let cornerRadius: CGFloat = 8.5

    /// Apple's letters: 25 pt lowercase, 22 pt capitals (measured: a 17.3-pt "l", a 15.3-pt "L").
    static func letterFont(capitals: Bool) -> UIFont { .systemFont(ofSize: capitals ? 22 : 25, weight: .regular) }
    /// "123", "ABC", "#+=".
    static let pageFont = UIFont.systemFont(ofSize: 18, weight: .regular)
    /// Return key words such as "Send".
    static let returnFont = UIFont.systemFont(ofSize: 16, weight: .medium)
    /// Suggestions: 18 pt (measured: a 12.7-pt "d").
    static let suggestionFont = UIFont.systemFont(ofSize: 18, weight: .regular)
    /// The correction space will apply, on its pill.
    static let suggestionFontEmphasized = UIFont.systemFont(ofSize: 18, weight: .medium)
    /// The keys while dictating: faded (build 20: the keys themselves, so no square cover shows
    /// inside iOS's rounded keyboard frame; a clear cover still stops taps).
    static let dictatingKeyAlpha: CGFloat = 0.4
    /// Beta 22: under a dictation look, faded almost away.
    static let dictatingKeyAlphaUnderLook: CGFloat = 0.22
    /// Beta 24: the held key's symbol in a key's corner: faint, and stronger with Increase Contrast on.
    static let hintAlpha: CGFloat = 0.45
    static let hintAlphaHighContrast: CGFloat = 0.7
    /// The width of the bar's pills: the mic, and the ES/EN pill on the dictation bar (build 20: 48; beta 38: 54, with
    /// the taller glass).
    static let pillWidth: CGFloat = 54
    /// Beta 38: the bar's circles (and its pills' height): 38 pt, 34 before; 28 on a low screen's shorter bar.
    static func barCircle(height: CGFloat) -> CGFloat { max(28, min(38, height - Design.Space.sm)) }
    /// Beta 38: what every button in the bar is made of (Apple's glass circles). `fill`: glass filled with that
    /// colour; with a pastel picked, the others take the keys' own (beta 14), else the glass is clear.
    static func barGlass(fill: UIColor? = nil, symbol: UIColor? = nil) -> UIButton.Configuration {
        let fill = fill ?? (tint.pastel == nil ? nil : key)
        var configuration = fill == nil ? UIButton.Configuration.glass() : UIButton.Configuration.prominentGlass()
        if let fill { configuration.baseBackgroundColor = fill }
        configuration.baseForegroundColor = symbol ?? keyText
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        return configuration
    }
    static let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
    /// Build 26: drawn under the whole typing screen, whatever the Background. iOS hands a keyboard only
    /// the touches that land on something it draws: with Background "None" nothing was drawn between
    /// the key caps, so a tap that landed in a gap never arrived, and fast typing lost
    /// letters. Too faint to see (2%, in the tone of iOS's own keyboard background), but drawn. Whether
    /// iOS counts 2% as drawn is checked on an iPhone, not here.
    static let touchFill = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(white: 0.19, alpha: 0.02) : UIColor(white: 0.83, alpha: 0.02)
    }
}
