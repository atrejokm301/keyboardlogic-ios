import SpikeKit
import UIKit

/// Beta 49: the emblem in the middle of the space bar. Frosted into the key; in its own colours while the space bar is the cursor
/// pad. The pictures are made beforehand, so nothing is worked out while typing.
final class SpaceEmblemView: UIView {
    private let glass = UIImageView()
    private let lit = UIImageView()
    let emblem: SpaceEmblem

    /// The glass: white on a dark key, a night-blue ink on a light one, at half strength.
    private static let glassColour = Palette.pair(light: Palette.colour(0x05202A, 0.5), dark: UIColor(white: 1, alpha: 0.5))

    /// In its colours, the glass gone (animatable).
    var isLit = false {
        didSet {
            glass.alpha = isLit ? 0 : 1
            lit.alpha = isLit ? 1 : 0
        }
    }

    init(_ emblem: SpaceEmblem) {
        self.emblem = emblem
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        for picture in [glass, lit] {
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
        }
        lit.image = Self.picture(emblem, "lit")
        lit.alpha = 0
        showGlass()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SpaceEmblemView, _: UITraitCollection) in view.showGlass() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = CGFloat(SpaceEmblem.height(onKey: Double(bounds.height)))
        let spot = CGRect(x: bounds.minX, y: (bounds.height - height) / 2, width: bounds.width, height: height)
        glass.frame = spot
        lit.frame = spot
    }

    private func showGlass() {
        let dark = traitCollection.userInterfaceStyle == .dark
        glass.image = Self.picture(emblem, dark ? "dark" : "light")?.withRenderingMode(.alwaysTemplate)
        glass.tintColor = Self.glassColour
    }

    /// From the keyboard's own files; in the app, from the keyboard inside it (no second copy), as the key sounds are.
    private static func picture(_ emblem: SpaceEmblem, _ kind: String) -> UIImage? {
        guard emblem != .plain else { return nil }
        let name = "space-\(emblem.rawValue)-\(kind)"
        if let kept = kept[name] { return kept }
        let file = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.main.builtInPlugInsURL?.appendingPathComponent("MicTestKeyboard.appex/\(name).png")
        guard let file, let data = try? Data(contentsOf: file), let image = UIImage(data: data, scale: 3) else { return nil }
        kept[name] = image
        return image
    }

    /// At most three, about 50 KB each (main thread only).
    private static var kept: [String: UIImage] = [:]
}
