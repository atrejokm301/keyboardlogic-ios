import SpikeKit
import UIKit

/// Build 5's colours and fonts, measured from screenshots of Apple's keyboard (iPhone 17 Pro Max).
/// Every colour follows light and dark mode by itself.
enum KeyboardLook {
    /// Keys: white in light mode; in dark mode white at 17%, so iOS's dark keyboard tray shows through (Apple's measured grey:
    /// about (80, 83, 84) on a (46, 48, 49) background). Beta 30: under a light (RGB, Black), solid: near-black
    /// (`KeyboardLights.keyGrey`) in Dark Mode, white in Light Mode. Black's keys have their Dark Mode colours in both
    /// (`keysStyle`). Beta 14 / 48: with a tint, the pastel. The key is all that carries the colour now, on iOS's own grey: in
    /// light mode solid and most of the way to the pastel, in dark mode see-through as Apple's, at a strength where white letters
    /// still read at 6.5:1 on the palest of the five (Butter; at 28% it was 6.0).
    static let key = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        if lights != nil { return dark ? UIColor(white: KeyboardLights.keyGrey, alpha: 1) : .white }
        guard let pastel = tint.pastel else { return dark ? UIColor(white: 1, alpha: 0.17) : .white }
        return dark ? mixed((1, 1, 1), pastel, 1, alpha: 0.25) : lightKey(pastel)
    }

    /// A tinted key in light mode.
    private static func lightKey(_ pastel: (red: Double, green: Double, blue: Double)) -> UIColor {
        mixed((1, 1, 1), pastel, 0.72, alpha: 1)
    }

    /// A function key while it's held down. Beta 48: a tinted one gets as much darker as Apple's white one does (1.5:1 against the
    /// key; the old mix was 1.1:1 on the stronger pastels), in dark mode as much lighter.
    static let keyPressed = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        let grey = UIColor(red: 0.80, green: 0.81, blue: 0.84, alpha: 1)   // Apple's, for a white key
        if lights != nil { return dark ? UIColor(white: 0.32, alpha: 1) : grey }
        guard let pastel = tint.pastel else { return dark ? UIColor(white: 1, alpha: 0.34) : grey }
        if dark { return mixed((1, 1, 1), pastel, 1, alpha: 0.45) }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        lightKey(pastel).getRed(&red, green: &green, blue: &blue, alpha: nil)
        return UIColor(red: red * 0.80, green: green * 0.81, blue: blue * 0.84, alpha: 1)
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

    /// Beta 55: the hide key, and the emoji in return's corner and bubble (Apple's filled smiley).
    static let hideSymbol = "keyboard.chevron.compact.down"
    static let emojiSymbol = "face.smiling.inverse"

    /// Beta 14: the return key, when it says "Send", "Search"…: Apple's blue with no tint; with one, the tint's strong
    /// accent, as on the Accent swipe line. Beta 17/29, RGB & Black: a solid violet (white word), while Halo keeps return
    /// matching the other keys inside its ring.
    static let returnKey = UIColor { traits in
        if let lights {
            if lights == .halo { return key.resolvedColor(with: traits) }
            let fill = KeyboardLights.returnFill
            return UIColor(red: fill.red, green: fill.green, blue: fill.blue, alpha: 1)
        }
        let accent = tint.accent(dark: traits.userInterfaceStyle == .dark)
        return tint.pastel == nil ? .systemBlue : UIColor(red: accent.red, green: accent.green, blue: accent.blue, alpha: 1)
    }
    /// Its words: white (the other keys' colour on Halo's return key), black on the gold pastel accent.
    static var returnKeyText: UIColor {
        if let lights { return lights == .halo ? keyText : .white }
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
    /// Beta 48: under the other lights a paler violet in Dark Mode, a touch deeper in Light Mode: the return key's own is 2.5:1 and
    /// 4.3:1 on iOS's panel.
    static let noteAccent = UIColor { traits in
        guard let lights, lights != .halo else { return (lights == nil ? returnKey : keyText).resolvedColor(with: traits) }
        let violet = traits.userInterfaceStyle == .dark ? KeyboardLights.lifted(KeyboardLights.returnFill, by: 0.5)
            : KeyboardLights.shaded(KeyboardLights.returnFill, by: 0.08)
        return UIColor(red: violet.red, green: violet.green, blue: violet.blue, alpha: 1)
    }
    /// A warning line in the settings panel ("no corrections here"): Apple's orange in Dark Mode. In Light Mode a
    /// deeper orange than the app's #A84D00 (3.8:1 on iOS's light keyboard grey (210, 212, 217)): #8C3F00 reads at
    /// 7.4:1 on white and 5.0:1 on that grey.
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
    /// Beta 48: Background Black: its keys keep their Dark Mode colours in Light Mode too. Set with `lights`.
    static var keysAreBlack = false
    /// What Black sets on the keys and on all that's drawn on them (the light, the swipe line, delete's slide, the pop-ups), and
    /// on nothing else: the bar, the emoji and the settings lie on iOS's own panel, which is light in Light Mode, so they follow it.
    /// (Until beta 47 the whole keyboard was held dark, on a black panel of its own.) The colours here know nothing of Black: they
    /// go by the style of the view that wears them.
    static var keysStyle: UIUserInterfaceStyle { keysAreBlack ? .dark : .unspecified }
    /// `traits` as the keys have them.
    static func keysTraits(_ traits: UITraitCollection) -> UITraitCollection {
        keysAreBlack ? traits.modifyingTraits { $0.userInterfaceStyle = .dark } : traits
    }

    /// `from` taken `share` of the way to `to`.
    private static func mixed(_ from: (Double, Double, Double), _ to: (red: Double, green: Double, blue: Double),
                              _ share: Double, alpha: CGFloat) -> UIColor {
        UIColor(red: from.0 + (to.red - from.0) * share, green: from.1 + (to.green - from.1) * share,
                blue: from.2 + (to.blue - from.2) * share, alpha: alpha)
    }

    /// Build 32: behind delete while it slides, from the key to the finger: the keys show through it.
    static let slideBand = UIColor.systemRed.withAlphaComponent(0.35)
    /// Pop-ups and accent menus. Beta 14: with a tint, the keys' own colour (light; beta 48, as Apple's is white like its keys) or
    /// that grey leaning toward the pastel (dark), solid so the letter reads over the keys.
    static let popup = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        if lights != nil { return dark ? UIColor(white: 0.34, alpha: 1) : .white }
        guard let pastel = tint.pastel else { return dark ? UIColor(white: 0.42, alpha: 1) : .white }
        return dark ? mixed((0.34, 0.34, 0.34), pastel, 0.22, alpha: 1) : lightKey(pastel)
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
    /// Beta 48: black keys on iOS's light panel fade twice as far, or they stand there as grey blocks. `panel`: the keyboard's own traits.
    static func dictatingKeyAlpha(underLook: Bool, on panel: UITraitCollection) -> CGFloat {
        (underLook ? dictatingKeyAlphaUnderLook : dictatingKeyAlpha) * (keysAreBlack && panel.userInterfaceStyle != .dark ? 0.5 : 1)
    }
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
