import UIKit
import SpikeKit

/// The keyboard's own emoji panel, opened by holding return (beta 55; a key next to 123 before). A keyboard from the App Store
/// can't open Apple's emoji keyboard, so this one follows its shape: the emoji scroll sideways by category, the bar at the
/// bottom jumps to a category, ABC goes back to the letters and delete deletes (held, it repeats). "Frequently Used" comes
/// first: the emoji the user picked last, kept on the phone. Built when it's opened and thrown away when it closes; only the
/// emoji on screen are drawn.
final class EmojiPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onEmoji: ((String) -> Void)?
    var onDeleteDown: (() -> Void)?
    var onDeleteUp: (() -> Void)?
    var onLetters: (() -> Void)?
    /// The grid came to rest after a scroll (the typing view checks the keyboard's memory then).
    var onScrollEnded: (() -> Void)?

    private struct Section {
        let title: String
        let symbol: String
        let emoji: [String]
    }

    private static let titleHeight: CGFloat = 28
    private static let barHeight: CGFloat = 44
    private static let sideInset: CGFloat = 6
    private static let sectionGap: CGFloat = 12
    /// The largest emoji drawn. iOS unpacks each emoji's picture at a size of its own and keeps it in the
    /// keyboard's memory for good. Up to 32 pt on a 3× screen that's the 96-pixel picture (every emoji drawn:
    /// +93 MB in the simulator, the same at 21, 24, 30 or 32 pt); above it, the 160-pixel one (+210 MB at 34
    /// pt), past a keyboard's limit (about 177 MB). Unbounded, key sizes 4 and 5 and the keyboard sideways
    /// would draw 34–36 pt. Apple's own emoji are about this size.
    static let largestEmoji: CGFloat = 32
    /// The side of the largest picture drawn for a cell (a 32-pt emoji is about 40 pt wide).
    static let largestPicture: CGFloat = 72

    private let sections: [Section]
    /// For the simulator checks: the sections' titles and how many emoji each shows.
    var sectionSizes: [(title: String, count: Int)] { sections.map { ($0.title, $0.emoji.count) } }
    /// For the simulator checks: the category whose button is lit.
    var shownTitle: String? { titleLabel.text }
    private let flow = UICollectionViewFlowLayout()
    private let grid: UICollectionView
    private let titleLabel = UILabel()
    private let lettersButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private var categoryButtons: [UIButton] = []
    /// The circle behind the category shown now.
    private var categoryCircles: [UIView] = []
    private var registration: UICollectionView.CellRegistration<EmojiCell, String>!
    private var emojiFont = UIFont.systemFont(ofSize: 30)
    /// Draws the cells' pictures; kept for as long as the cells' size and the screen's scale stay.
    private var renderer: (size: CGSize, scale: CGFloat, pixels: CGFloat, made: UIGraphicsImageRenderer)?
    /// Where each section starts in the grid, worked out once the grid is laid out.
    private var sectionStarts: [CGFloat] = []
    private var shownSection = -1
    private var laidOutFor: CGSize = .zero
    /// ABC acts when its finger lands, like the ABC and 123 keys; on lift where they do ("On lift" timing,
    /// password and code fields).
    let lettersOnTouch: Bool

    init(recents: [String], lettersOnTouch: Bool = true) {
        self.lettersOnTouch = lettersOnTouch
        sections = [Section(title: "Frequently Used", symbol: "clock", emoji: recents)]
            + EmojiCategory.allCases.map {
                Section(title: $0.title, symbol: Self.symbol(for: $0), emoji: EmojiCatalog.emoji(in: $0))
            }
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 0
        flow.minimumInteritemSpacing = 0
        grid = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: .zero)
        // An emoji cell is cheap to fill, and cells made ahead cost memory: with this off, the grid keeps
        // 56 views instead of 96, and showing every emoji costs the panel 23 MB instead of 29 (simulator).
        grid.isPrefetchingEnabled = false
        registration = UICollectionView.CellRegistration<EmojiCell, String> { [weak self] cell, _, emoji in
            cell.picture.image = self?.picture(of: emoji)
            cell.accessibilityLabel = emoji
        }

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = KeyboardLook.barText
        titleLabel.isAccessibilityElement = false
        addSubview(titleLabel)

        grid.backgroundColor = .clear
        grid.showsHorizontalScrollIndicator = false
        grid.alwaysBounceHorizontal = true
        grid.contentInsetAdjustmentBehavior = .never
        grid.delaysContentTouches = false   // a pressed emoji lights up at once, like a key
        grid.dataSource = self
        grid.delegate = self
        addSubview(grid)

        lettersButton.setTitle("ABC", for: .normal)
        lettersButton.titleLabel?.font = KeyboardLook.pageFont
        lettersButton.tintColor = KeyboardLook.keyText
        lettersButton.accessibilityLabel = "letters"
        lettersButton.addAction(UIAction { [weak self] _ in self?.onLetters?() },
                                for: lettersOnTouch ? .touchDown : .touchUpInside)
        addSubview(lettersButton)

        deleteButton.setImage(UIImage(systemName: "delete.left", withConfiguration: KeyboardLook.symbolConfiguration),
                              for: .normal)
        deleteButton.tintColor = KeyboardLook.keyText
        deleteButton.accessibilityLabel = "delete"
        deleteButton.addAction(UIAction { [weak self] _ in self?.onDeleteDown?() }, for: .touchDown)
        for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
            deleteButton.addAction(UIAction { [weak self] _ in self?.onDeleteUp?() }, for: event)
        }
        addSubview(deleteButton)

        let symbolSize = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        for (index, section) in sections.enumerated() {
            let button = UIButton(type: .custom)
            let image = UIImage(systemName: section.symbol, withConfiguration: symbolSize)
            if let image {
                button.setImage(image.withRenderingMode(.alwaysTemplate), for: .normal)
            } else {
                button.setTitle(String(section.title.prefix(1)), for: .normal)
            }
            button.accessibilityLabel = section.title
            button.tintColor = KeyboardLook.barText
            button.setTitleColor(KeyboardLook.barText, for: .normal)
            button.addAction(UIAction { [weak self] _ in self?.jump(to: index) }, for: .touchUpInside)
            // Nothing picked yet: "Frequently Used" has nothing to show.
            button.isEnabled = !section.emoji.isEmpty
            let circle = UIView()
            circle.isUserInteractionEnabled = false
            circle.backgroundColor = KeyboardLook.keyPressed
            circle.isHidden = true
            // Behind the button's picture, which UIKit adds later and under this view: without this the
            // circle covered the shown category's symbol (seen in build 13).
            circle.layer.zPosition = -1
            button.insertSubview(circle, at: 0)
            categoryButtons.append(button)
            categoryCircles.append(circle)
            addSubview(button)
        }
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private static func symbol(for category: EmojiCategory) -> String {
        switch category {
        case .smileysAndPeople: return "face.smiling"
        case .animalsAndNature: return "pawprint"
        case .foodAndDrink: return "fork.knife"
        case .activity: return "soccerball"
        case .travelAndPlaces: return "car"
        case .objects: return "lightbulb"
        case .symbols: return "heart"
        case .flags: return "flag"
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > Self.titleHeight + Self.barHeight else { return }
        titleLabel.frame = CGRect(x: 14, y: 6, width: bounds.width - 28, height: Self.titleHeight - 6)
        let gridFrame = CGRect(x: 0, y: Self.titleHeight, width: bounds.width,
                               height: bounds.height - Self.titleHeight - Self.barHeight)
        grid.frame = gridFrame
        let barTop = bounds.height - Self.barHeight
        let sideWidth: CGFloat = 56
        lettersButton.frame = CGRect(x: 4, y: barTop, width: sideWidth, height: Self.barHeight)
        deleteButton.frame = CGRect(x: bounds.width - 4 - sideWidth, y: barTop, width: sideWidth, height: Self.barHeight)
        let categoriesWidth = bounds.width - 2 * (4 + sideWidth)
        let slot = categoriesWidth / CGFloat(categoryButtons.count)
        let diameter = min(slot, Self.barHeight) - 8
        for (index, button) in categoryButtons.enumerated() {
            // Drawn as a circle, touched across its whole slot.
            button.frame = CGRect(x: 4 + sideWidth + slot * CGFloat(index), y: barTop, width: slot, height: Self.barHeight)
            let circle = categoryCircles[index]
            circle.frame = CGRect(x: (slot - diameter) / 2, y: (Self.barHeight - diameter) / 2,
                                  width: diameter, height: diameter)
            circle.layer.cornerRadius = diameter / 2
        }

        // Five rows, as on Apple's keyboard (fewer when the keyboard is short, as when sideways).
        guard laidOutFor != gridFrame.size else { return }
        laidOutFor = gridFrame.size
        let rows = max(3, min(5, Int(gridFrame.height / 36)))
        let rowHeight = floor(gridFrame.height / CGFloat(rows))
        emojiFont = .systemFont(ofSize: min(Self.largestEmoji, (rowHeight * 0.74).rounded()))
        flow.itemSize = CGSize(width: (rowHeight * 1.1).rounded(), height: rowHeight)
        flow.invalidateLayout()
        grid.reloadData()
        grid.layoutIfNeeded()
        sectionStarts = sections.indices.map { index in
            guard !sections[index].emoji.isEmpty,
                  let first = flow.layoutAttributesForItem(at: IndexPath(item: 0, section: index)) else {
                return .infinity
            }
            return first.frame.minX
        }
        updateShownSection()
    }

    // MARK: Grid

    /// One emoji as a picture the size of a cell, drawn when its cell is filled and let go when the cell
    /// is filled again. A label in each cell cost far more while the grid moved: its layer kept two or three
    /// copies of what it drew (simulator, build 13: showing every emoji cost the panel 24 MB at a phone's
    /// width and 42 MB on the Duo's inner screen sideways, which shows twice the emoji; as pictures 9 and
    /// 13 MB, for 0.05 ms more a cell).
    private func picture(of emoji: String) -> UIImage? {
        // The cell's size (43 × 39 pt at key size 2), with a bound in case the grid is ever laid out tall.
        let size = CGSize(width: min(flow.itemSize.width, Self.largestPicture),
                          height: min(flow.itemSize.height, Self.largestPicture))
        guard size.width >= 1, size.height >= 1 else { return nil }
        let scale = traitCollection.displayScale
        if renderer?.size != size || renderer?.scale != scale {
            let format = UIGraphicsImageRendererFormat()
            if scale > 0 { format.scale = scale }
            format.opaque = false
            // 4 bytes a pixel. Left to itself, a wide-colour screen gets 8.
            format.preferredRange = .standard
            renderer = (size, scale, format.scale, UIGraphicsImageRenderer(size: size, format: format))
        }
        guard let renderer else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [.font: emojiFont]
        let drawn = (emoji as NSString).size(withAttributes: attributes)
        // In the middle, on whole pixels (half a pixel off would blur it).
        let pixels = max(1, renderer.pixels)
        let origin = CGPoint(x: ((size.width - drawn.width) / 2 * pixels).rounded() / pixels,
                             y: ((size.height - drawn.height) / 2 * pixels).rounded() / pixels)
        return renderer.made.image { _ in (emoji as NSString).draw(at: origin, withAttributes: attributes) }
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].emoji.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath,
                                                     item: sections[indexPath.section].emoji[indexPath.item])
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        onEmoji?(sections[indexPath.section].emoji[indexPath.item])
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        insetForSectionAt section: Int) -> UIEdgeInsets {
        guard !sections[section].emoji.isEmpty else { return .zero }
        let first = sections.firstIndex { !$0.emoji.isEmpty } == section
        let last = sections.lastIndex { !$0.emoji.isEmpty } == section
        return UIEdgeInsets(top: 0, left: first ? Self.sideInset : 0, bottom: 0,
                            right: last ? Self.sideInset : Self.sectionGap)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateShownSection()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        onScrollEnded?()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onScrollEnded?() }
    }

    /// The section at the grid's left edge names the title and lights up its button.
    private func updateShownSection() {
        let edge = grid.contentOffset.x + Self.sideInset + 1
        var shown: Int?
        for (index, start) in sectionStarts.enumerated() where start.isFinite && (shown == nil || start <= edge) {
            shown = index
        }
        if let shown { show(shown) }
    }

    private func show(_ section: Int) {
        guard section != shownSection else { return }
        shownSection = section
        titleLabel.text = sections[section].title.uppercased()
        for (index, button) in categoryButtons.enumerated() {
            let isShown = index == section
            button.tintColor = isShown ? KeyboardLook.keyText : KeyboardLook.barText
            button.setTitleColor(button.tintColor, for: .normal)
            button.accessibilityTraits = isShown ? [.button, .selected] : .button
            categoryCircles[index].isHidden = !isShown
        }
    }

    private func jump(to section: Int) {
        guard sectionStarts.indices.contains(section), sectionStarts[section].isFinite else { return }
        let isFirst = section == sections.firstIndex { !$0.emoji.isEmpty }
        let start = sectionStarts[section] - (isFirst ? Self.sideInset : 0)
        let furthest = max(0, grid.contentSize.width - grid.bounds.width)
        grid.setContentOffset(CGPoint(x: min(max(0, start), furthest), y: 0), animated: false)
        // A category too short to reach the left edge still lights up when tapped.
        show(section)
        onScrollEnded?()
    }

    // Touches on the panel's empty parts stop here: they must never reach the hidden keys below.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

/// One emoji in the grid, as a picture (see `picture(of:)`); pressed, it shows the pressed-key colour
/// behind it.
private final class EmojiCell: UICollectionViewCell {
    let picture = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        // The picture is the cell's size; while the grid is laid out again it may not be for a moment,
        // and then it stays its own size in the middle.
        picture.contentMode = .center
        picture.isAccessibilityElement = false
        contentView.addSubview(picture)
        let pressed = UIView()
        pressed.backgroundColor = KeyboardLook.keyPressed
        pressed.layer.cornerRadius = KeyboardLook.cornerRadius
        pressed.layer.cornerCurve = .continuous
        selectedBackgroundView = pressed
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = contentView.bounds
        selectedBackgroundView?.frame = bounds.insetBy(dx: 2, dy: 2)
    }
}
