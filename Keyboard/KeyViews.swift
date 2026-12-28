import CoreText
import UIKit
import SpikeKit

/// One drawn key, in build 5's Apple look: every key the same colour (white in light mode, translucent
/// white in dark mode), no shadow, 8.5-pt continuous corners. Touches are handled by the typing view,
/// not by the key.
final class KeyCapView: UIView {
    private let label = UILabel()
    private let icon = UIImageView()
    /// Beta 24: the symbol holding the key gives, small and faint in its top-right corner (Gboard's place).
    private let hint = UILabel()
    /// Beta 49: the space bar's emblem (nil: a plain bar, and every other key).
    private(set) var emblem: SpaceEmblemView?
    private let kind: KeyKind
    /// Lowercase letters are drawn 2 pt higher: their x-height sits below the line's centre, so
    /// without it they look low next to capitals and symbols.
    private var nudgeUp: CGFloat = 0

    var isPressed = false { didSet { if isPressed != oldValue { updateColours() } } }
    /// The blue return key ("Send", "Search"...), or an armed ⚡ hot-key letter.
    var isAccent = false {
        didSet {
            if isAccent != oldValue {
                updateColours()
                updateGlyphAlpha()
            }
        }
    }
    /// Kept free at each side of the word on the key.
    private var air: CGFloat = 2
    /// Build 32: delete while it slides to take words away: red, its symbol white.
    var isDestructive = false { didSet { if isDestructive != oldValue { updateColours() } } }
    /// Build 32: the space bar is the cursor pad: the key shows no letter or symbol (animatable).
    var isBlank = false {
        didSet {
            updateGlyphAlpha()
            icon.alpha = isBlank ? 0 : 1
            emblem?.isLit = isBlank
        }
    }

    init(key: LaidOutKey) {
        kind = key.kind
        super.init(frame: key.frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = KeyboardLook.cornerRadius
        layer.cornerCurve = .continuous
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.baselineAdjustment = .alignCenters
        icon.contentMode = .center
        hint.textAlignment = .right
        hint.isAccessibilityElement = false
        addSubview(label)
        addSubview(icon)
        addSubview(hint)
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        accessibilityLabel = Self.spokenName(key)
        updateColours()
        updateGlyphAlpha()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: air, dy: 0).offsetBy(dx: 0, dy: -nudgeUp)
        icon.frame = bounds
        emblem?.frame = bounds
        if hint.text != nil {
            // About a quarter of the key's height: 10 pt on Apple's 45-pt keys, never under 9.
            let size = max(9, (bounds.height * 0.23).rounded())
            if hint.font?.pointSize != size { hint.font = .systemFont(ofSize: size, weight: .regular) }
            hint.frame = CGRect(x: 0, y: 2, width: bounds.width - 4, height: size + 2)
        }
    }

    /// Beta 24: the symbol shown in the key's corner (nil: none).
    func setHint(_ text: String?) {
        hint.text = text
        updateGlyphAlpha()
        setNeedsLayout()
    }

    /// Beta 55: the same place, an SF Symbol (return's smiley: hold it for the emoji).
    func setHint(symbol: String) {
        guard hint.text == nil else { return }
        hint.attributedText = .symbol(symbol, size: 10)
        updateColours()
        updateGlyphAlpha()
        setNeedsLayout()
    }

    /// Beta 49: the space bar's emblem.
    func setEmblem(_ wanted: SpaceEmblem) {
        guard kind == .space, wanted != emblem?.emblem ?? .plain else { return }
        emblem?.removeFromSuperview()
        emblem = nil
        guard wanted != .plain else { return }
        let made = SpaceEmblemView(wanted)
        made.isLit = isBlank
        made.frame = bounds
        addSubview(made)
        emblem = made
    }

    /// A letter, digit or symbol.
    func setCharacter(_ text: String, capitals: Bool) {
        icon.image = nil
        label.text = text
        label.font = KeyboardLook.letterFont(capitals: capitals)
        updateGlyphAlpha()
        let lowercaseLetter = text.count == 1 && text.first?.isLowercase == true
        if nudgeUp != (lowercaseLetter ? 2 : 0) {
            nudgeUp = lowercaseLetter ? 2 : 0
            setNeedsLayout()
        }
        accessibilityLabel = text
    }

    /// Words such as "123" or "Send".
    func setTitle(_ text: String, font: UIFont, air: CGFloat = 2) {
        self.air = air
        icon.image = nil
        label.text = text
        label.font = font
        nudgeUp = 0
        setNeedsLayout()
    }

    func setSymbol(_ name: String) {
        label.text = nil
        icon.image = UIImage(systemName: name, withConfiguration: KeyboardLook.symbolConfiguration)
    }

    /// Beta 17: the look changed (another Background): colours worked out again.
    func refreshColours() {
        updateColours()
        updateGlyphAlpha()
    }

    /// Beta 17, Breathe (and Spectrum, beta 19): a letter's own label hides, as the light draws it (`glyphPath`),
    /// except while armed as a solid violet ⚡ hot key (`isAccent`).
    private func updateGlyphAlpha() {
        label.alpha = isBlank || (KeyboardLook.lights?.drawsLetters == true && isCharacterKey && !isAccent) ? 0 : 1
        // Faint (less so with Increase Contrast), and gone where the letter itself is drawn by the lights.
        hint.alpha = label.alpha == 0 ? 0
            : (UIAccessibility.isDarkerSystemColorsEnabled ? KeyboardLook.hintAlphaHighContrast : KeyboardLook.hintAlpha)
    }

    /// Beta 17, Breathe and Spectrum: this key's letter as a shape, where its label draws it, in the coordinates of the view
    /// the key is in (nil for keys that aren't letters, digits or symbols: those keep their own label).
    func glyphPath() -> CGPath? {
        guard isCharacterKey, let text = label.text, !text.isEmpty, let font = label.font else { return nil }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let shapes = CGMutablePath()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else { continue }
            let runFont = value as! CTFont   // CoreText always puts a CTFont there
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var spots = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &spots)
            for index in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
                shapes.addPath(glyph, transform: CGAffineTransform(translationX: spots[index].x, y: spots[index].y))
            }
        }
        // Where the label draws it: centred across, its line box centred down (as in `layoutSubviews`).
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let box = bounds.insetBy(dx: 2, dy: 0).offsetBy(dx: 0, dy: -nudgeUp)
        let baseline = box.midY - font.lineHeight / 2 + font.ascender
        var place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: frame.minX + box.midX - width / 2, ty: frame.minY + baseline)
        return shapes.copy(using: &place)
    }

    private func updateColours() {
        // Beta 48: Black's caps are dark in Light Mode too, on iOS's light panel (`KeyboardLook.keysStyle`).
        if overrideUserInterfaceStyle != KeyboardLook.keysStyle { overrideUserInterfaceStyle = KeyboardLook.keysStyle }
        if isDestructive {
            backgroundColor = .systemRed
            label.textColor = .white
            icon.tintColor = .white
            return
        }
        let isHaloReturn = kind == .returnKey && KeyboardLook.lights == .halo   // like the other keys, in its ring
        if isAccent && !isHaloReturn {
            backgroundColor = isPressed ? KeyboardLook.returnKey.withAlphaComponent(0.7) : KeyboardLook.returnKey
        } else if isPressed, !isCharacterKey {
            backgroundColor = KeyboardLook.keyPressed
        } else {
            backgroundColor = KeyboardLook.key   // a letter's press shows as the pop-up instead
        }
        let foreground: UIColor = isAccent ? KeyboardLook.returnKeyText : KeyboardLook.keyText
        label.textColor = foreground
        icon.tintColor = foreground
        hint.textColor = foreground
    }

    private var isCharacterKey: Bool {
        if case .character = kind { return true }
        return false
    }

    /// The shift key's state for VoiceOver: "on" or "caps lock" as its value, and selected while on (nil: off).
    func setSpokenState(_ value: String?) {
        accessibilityValue = value
        accessibilityTraits = value == nil ? .keyboardKey : [.keyboardKey, .selected]
    }

    static func spokenName(_ key: LaidOutKey) -> String {
        switch key.kind {
        case .character(let character): return character
        case .space: return "space"
        case .returnKey: return "return"
        case .shift: return "shift"
        case .delete: return "delete"
        case .page(let page): return page == .letters ? "letters" : (page == .numbers ? "numbers" : "more symbols")
        case .globe: return "next keyboard"
        case .hide: return "hide keyboard"
        }
    }
}

/// The enlarged character above a pressed key.
final class KeyPopupView: UIView {
    private let label = UILabel()

    var text: String? {
        get { label.text }
        set { label.text = newValue }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = KeyboardLook.popup
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
        label.font = .systemFont(ofSize: 36, weight: .regular)
        label.textAlignment = .center
        label.textColor = KeyboardLook.keyText
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }
}

/// The accent menu shown while a key is held; the selected accent is blue.
final class AccentMenuView: UIView {
    private var labels: [UILabel] = []

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = KeyboardLook.popup
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func show(_ variants: [String], cells: [CGRect], selected: Int) {
        let font = UIFont.systemFont(ofSize: 24, weight: .regular)
        show(variants.map { NSAttributedString(string: $0, attributes: [.font: font]) }, cells: cells, selected: selected)
    }

    func show(_ variants: [NSAttributedString], cells: [CGRect], selected: Int) {
        labels.forEach { $0.removeFromSuperview() }
        guard let first = cells.first else { return }
        frame = cells.reduce(first) { $0.union($1) }
        labels = zip(variants, cells).map { variant, cell in
            let label = UILabel(frame: cell.offsetBy(dx: -frame.minX, dy: -frame.minY).insetBy(dx: 2, dy: 2))
            label.attributedText = variant
            label.textAlignment = .center
            label.layer.cornerRadius = 8
            label.layer.cornerCurve = .continuous
            label.clipsToBounds = true
            addSubview(label)
            return label
        }
        select(selected)
        isHidden = false
    }

    func select(_ index: Int) {
        for (position, label) in labels.enumerated() {
            label.backgroundColor = position == index ? .systemBlue : .clear
            label.textColor = position == index ? .white : KeyboardLook.keyText
        }
    }
}

extension NSAttributedString {
    /// An SF Symbol as text, in the text's colour.
    static func symbol(_ name: String, size: CGFloat) -> NSAttributedString {
        let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular))
        return NSAttributedString(attachment: NSTextAttachment(image: image?.withRenderingMode(.alwaysTemplate) ?? UIImage()))
    }
}

/// A bar button whose touch area is 44 pt wide even when it's drawn smaller. It grows sideways and
/// up but never down, toward the top row of keys, so a key tapped a little high isn't taken for it.
final class BarButton: UIButton {
    /// The settings panel's pills, with no keys under them, grow down too: their rows are `Design.minTap`
    /// tall, and a touch outside the row never reaches them.
    var growsDown = false

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        var area = bounds.insetBy(dx: min(0, (bounds.width - Design.minTap) / 2), dy: min(0, (bounds.height - Design.minTap) / 2))
        if !growsDown { area.size.height = bounds.maxY - area.minY }
        return area.contains(point)
    }
}

/// Text in the keyboard's own screens (settings, tap test): a text style that follows the phone's text size, up
/// to `Design.keyboardTextCap` times its usual size, since the keyboard's height is fixed.
enum KeyboardText {
    static func font(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular) -> UIFont {
        let usual = UIFont.preferredFont(forTextStyle: style,
                                         compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        return UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: usual, weight: weight),
                                                             maximumPointSize: usual * Design.keyboardTextCap)
    }
}

/// Pills and circles, the shapes of every control here.
enum Pills {
    /// The action pill: the app's too, `Design.pillHeight` tall with `Design.Space.lg` at each side.
    /// `growsDown`: its touch area grows down as well as up (see `BarButton`), for pills with no keys under them.
    static func make(_ title: String, filled: Bool = false, tint: UIColor? = nil, growsDown: Bool = false) -> UIButton {
        let button = BarButton(configuration: configuration(title, filled: filled, tint: tint))
        button.growsDown = growsDown
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.heightAnchor.constraint(equalToConstant: Design.pillHeight).isActive = true
        return button
    }

    static func configuration(_ title: String, filled: Bool, tint: UIColor? = nil) -> UIButton.Configuration {
        var configuration: UIButton.Configuration = filled ? .filled() : .gray()
        configuration.title = title
        configuration.cornerStyle = .capsule
        if filled {
            if let tint { configuration.baseBackgroundColor = tint }
        } else {
            configuration.baseForegroundColor = tint ?? .label
        }
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Design.Space.lg, bottom: 0, trailing: Design.Space.lg)
        configuration.titleLineBreakMode = .byTruncatingTail
        let font = KeyboardText.font(.subheadline, weight: .semibold)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = font
            return outgoing
        }
        return configuration
    }

    static func circle(symbol: String, spoken: String) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .label
        configuration.contentInsets = .zero
        let button = BarButton(configuration: configuration)
        button.accessibilityLabel = spoken
        return button
    }
}

extension UIView {
    /// Effective dark/light appearance, walking the full `UIResponder` chain (`UIView`, `UIViewController`, and
    /// `UIWindow`) so an ancestor view or hosting view controller's `overrideUserInterfaceStyle` is seen
    /// synchronously, and falling back to `self.traitCollection` (including `traitOverrides`) when unspecified.
    var effectiveAppearanceIsDark: Bool {
        var responder: UIResponder? = self
        while let current = responder {
            let style: UIUserInterfaceStyle
            if let view = current as? UIView {
                style = view.overrideUserInterfaceStyle
            } else if let controller = current as? UIViewController {
                style = controller.overrideUserInterfaceStyle
            } else {
                style = .unspecified
            }
            switch style {
            case .dark: return true
            case .light: return false
            default: responder = current.next
            }
        }
        return traitCollection.userInterfaceStyle == .dark
    }
}
