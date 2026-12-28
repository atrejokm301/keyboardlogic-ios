import SpikeKit
import SwiftUI
import UIKit

// MARK: - Beta 42: each look as a picture of itself

/// What a tile shows.
enum TileArt: Hashable {
    case trail(SwipeTrailLook)
    case dictation(DictationLook)
    case lights(KeyboardLights)
    case slide(DeleteSlideLook)
}

/// One look in a pill-shaped window, drawn by the keyboard's own code: it plays once as it comes on screen, then holds
/// still (the small keyboard is what keeps moving). With Reduce Motion it's still from the start.
final class LookTileView: UIView {
    private(set) var art: TileArt?
    /// Background Black: its keys, and what's drawn on them, are dark in Light Mode too.
    private var isBlack = false
    /// The look at its own size, scaled down into the tile. On Black it's dark, and the tile round it iOS's tray as ever (beta 48).
    private let canvas = UIView()
    private let trail = SwipeTrailView()
    private var dictation: DictationArtwork?
    private var lights: KeyLightsView?
    private var slideBand: DeleteSlideView?
    private var caps: [UIView] = []
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var fed = 0
    private var path: [CGPoint] = []
    private var played = CGSize.zero

    /// Smaller where the look reaches past its own row (what a delete slide shows over the keys).
    private var zoom: CGFloat { if case .slide = art { 0.40 } else { 0.56 } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.cornerCurve = .continuous
        backgroundColor = KeyboardStageView.tray
        addSubview(canvas)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (tile: LookTileView, _: UITraitCollection) in
            // On the next turn: the swipe line's own view learns of the change after this one, and it's drawn once and held.
            // Not for the light and dark pictures iOS takes of an app that's put away.
            DispatchQueue.main.async { [weak tile] in
                if UIApplication.shared.applicationState != .background { tile?.replay() }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
    }

    /// iOS drops everything held mid-move while the app is away.
    @objc private func cameBack() { replay() }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    deinit { link?.invalidate() }

    func show(_ art: TileArt, black: Bool) {
        guard art != self.art || black != isBlack else { return }
        self.art = art
        isBlack = black
        canvas.overrideUserInterfaceStyle = black ? .dark : .unspecified
        switch art {
        case .lights, .slide: backgroundColor = KeyboardStageView.tray
        case .trail, .dictation: backgroundColor = Theme.tile
        }
        // The swipe line has no keys under it here: on Black its tile stands in for one.
        if case .trail = art { overrideUserInterfaceStyle = black ? .dark : .unspecified } else { overrideUserInterfaceStyle = .unspecified }
        updateTraitsIfNeeded()
        replay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        guard bounds.width > 0, played != bounds.size else { return }
        replay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? halt() : replay()
    }

    private func halt() {
        link?.invalidate()
        link = nil
    }

    private func clear() {
        halt()
        canvas.layer.speed = 1
        canvas.layer.timeOffset = 0
        canvas.layer.beginTime = 0
        trail.clear()
        trail.removeFromSuperview()
        dictation?.stop()
        dictation?.root.removeFromSuperlayer()
        dictation = nil
        lights?.stop()
        lights?.removeFromSuperview()
        lights = nil
        slideBand?.clear()
        slideBand = nil
        caps.forEach { $0.removeFromSuperview() }
        caps = []
    }

    private func replay() {
        clear()
        guard let art, window != nil, bounds.width > 0 else { return }
        played = bounds.size
        let scale = zoom, size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        canvas.transform = .identity
        canvas.bounds = CGRect(origin: .zero, size: size)
        canvas.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
        let seconds: Double
        switch art {
        case .trail(let look):
            trail.look = look
            trail.shape = .tapered
            trail.opacity = .strong
            trail.frame = canvas.bounds
            canvas.addSubview(trail)
            path = Self.wave(in: size)
            seconds = 0.75
        case .dictation(let look):
            // The look's own capsule is the bar 3 pt in: a bar that much bigger makes it the tile's. The looks measure from
            // their own corner, so that's 0, 0 and the whole of it moves up and left (beta 43; its light sat too high).
            let bar = CGRect(x: 0, y: 0, width: size.width + 6, height: size.height + 6)
            let still = UIAccessibility.isReduceMotionEnabled
            dictation = DictationArtworks.make(look, dark: traitCollection.userInterfaceStyle == .dark,
                                               scale: max(1, traitCollection.displayScale), reduceMotion: still)
            if let dictation {
                canvas.layer.addSublayer(dictation.root)
                dictation.layout(DictationStage(bounds: bar, bar: bar, keys: CGRect(x: 0, y: bar.maxY, width: bar.width, height: 0),
                                                side: 0, middle: nil, buttonsLeft: 15, buttonsRight: size.width - 9))
                dictation.root.frame.origin = CGPoint(x: -3, y: -3)
            } else {
                showPlainBars(size: size)
            }
            seconds = 1.6
        case .lights(let style):
            showLights(style, size: size)
            seconds = style == .ripple ? 0.35 : 1.2   // Ripple's ring dies away within a second
        case .slide(let look):
            showSlide(look, size: size)
            seconds = 1.2
        }
        fed = 0
        began = CACurrentMediaTime()
        guard !UIAccessibility.isReduceMotionEnabled else { return showStill() }
        if case .trail = art { trail.begin(from: path[0], to: path[1]) }
        let link = CADisplayLink(target: Target(self, seconds: seconds), selector: #selector(Target.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private final class Target {
        weak var tile: LookTileView?
        let seconds: Double
        init(_ tile: LookTileView, seconds: Double) {
            self.tile = tile
            self.seconds = seconds
        }
        @objc func tick(_ link: CADisplayLink) {
            guard let tile else { return link.invalidate() }
            tile.step(min(1, (CACurrentMediaTime() - tile.began) / seconds))
        }
    }

    private func step(_ t: Double) {
        switch art {
        case .trail:
            let eased = t * t * (3 - 2 * t)
            let upTo = min(path.count - 1, Int(eased * Double(path.count - 1)))
            while fed < upTo {
                fed += 1
                trail.add(path[fed])
            }
        case .dictation:
            let beat = Int(t * 16)
            if beat != fed {
                fed = beat
                dictation?.heard(0.35 + 0.6 * abs(sin(Double(beat) * 1.3)))
            }
        case .slide:
            let across = min(1, t / 0.75)   // there at 0.9 s; the rest is for the last word to come in
            slide(to: CGFloat(across * across * (3 - 2 * across)))
        case .lights, nil: break
        }
        guard t >= 1 else { return }
        halt()
        slideBand?.settle()   // the words where they come to rest, not halfway in
        hold()
    }

    /// Held where it is, like the keyboard's lights when nobody types.
    private func hold() {
        let now = canvas.layer.convertTime(CACurrentMediaTime(), from: nil)
        canvas.layer.speed = 0
        canvas.layer.timeOffset = now
    }

    private func showStill() {
        switch art {
        case .trail:
            trail.begin(from: path[0], to: path[1])
            path.dropFirst(2).forEach(trail.add)
        case .dictation: dictation?.heard(0.6)
        case .slide: slide(to: 1)
        case .lights: hold()
        case nil: break
        }
    }

    /// A finger's easy wave across the tile.
    private static func wave(in size: CGSize) -> [CGPoint] {
        (0...60).map { step in
            let t = CGFloat(step) / 60
            return CGPoint(x: size.width * (0.14 + 0.72 * t), y: size.height * (0.5 + 0.17 * sin(t * 2 * .pi)))
        }
    }

    /// Plain has no light of its own: the bar's voice bars, as they stand mid-word.
    private func showPlainBars(size: CGSize) {
        let heights: [CGFloat] = [8, 15, 24, 18, 27, 14, 9], wide: CGFloat = 4, gap: CGFloat = 5
        let left = (size.width - CGFloat(heights.count) * (wide + gap) + gap) / 2
        for (index, height) in zip(0..., heights) {
            let bar = UIView(frame: CGRect(x: left + CGFloat(index) * (wide + gap), y: (size.height - height) / 2, width: wide, height: height))
            bar.backgroundColor = .label
            bar.layer.cornerRadius = wide / 2
            canvas.addSubview(bar)
            caps.append(bar)
        }
    }

    // MARK: Windows on the keyboard

    /// As the keys here have them (Black's are dark in Light Mode too).
    private var keysTraits: UITraitCollection {
        isBlack ? traitCollection.modifyingTraits { $0.userInterfaceStyle = .dark } : traitCollection
    }

    /// The keyboard the lights and the delete slides are cut out of: the folded Duo's, at Apple's key size.
    private static let layout = KeyboardLayout(page: .letters, metrics: .forSize(.standard, width: 452, compactHeight: false),
                                               showsGlobe: false)

    /// Puts the keyboard so that `spot` is in the middle of the tile, and makes the keys that show.
    private func openWindow(on spot: CGPoint, size: CGSize, key keyColour: UIColor, text: UIColor, letters: Bool) {
        let window = CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2, width: size.width, height: size.height)
        canvas.bounds = window
        for key in Self.layout.keys where key.frame.intersects(window) {
            let cap = UIView(frame: key.frame)
            cap.backgroundColor = keyColour
            cap.layer.cornerRadius = KeyboardLook.cornerRadius
            cap.layer.cornerCurve = .continuous
            canvas.addSubview(cap)
            caps.append(cap)
            guard letters, case .character(let letter) = key.kind else { continue }
            let label = UILabel(frame: cap.bounds)
            label.text = letter
            label.textAlignment = .center
            label.font = KeyboardLook.letterFont(capitals: false)
            label.textColor = text
            cap.addSubview(label)
        }
    }

    private func showLights(_ style: KeyboardLights, size: CGSize) {
        let isDark = keysTraits.userInterfaceStyle == .dark
        // Halo is the space bar's and return's: the keyboard's right end (beta 47: return alone is too narrow to fill a tile). The light
        // bar runs along the keyboard's top, over the bar.
        let spot = style == .lightBar ? CGRect(x: 0, y: 0, width: Self.layout.metrics.width, height: Self.layout.metrics.touchTop)
            : Self.layout.keys.first { style == .halo ? $0.kind == .returnKey : $0.id == "g" }?.frame ?? .zero
        openWindow(on: CGPoint(x: style == .halo ? spot.maxX + 14 - size.width / 2 : spot.midX, y: spot.midY), size: size,
                   key: isDark ? UIColor(white: KeyboardLights.keyGrey, alpha: 1) : .white, text: isDark ? .white : .black,
                   letters: !style.drawsLetters)
        let made = KeyLightsView(style: style)
        made.frame = CGRect(x: 0, y: 0, width: Self.layout.metrics.width, height: Self.layout.metrics.totalHeight)
        canvas.addSubview(made)
        // Its stars may land on any key they're given: only the ones in sight.
        let keys = style == .starfield ? Self.layout.keys.filter { canvas.bounds.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            : Self.layout.keys
        made.show(keys.map { key in
            var glyphs: CGPath?
            if style.drawsLetters, case .character(let letter) = key.kind { glyphs = Self.glyph(letter, in: key.frame) }
            return KeyLightsView.Key(frame: key.frame, isSpace: key.kind == .space, isReturn: key.kind == .returnKey, glyphs: glyphs)
        })
        made.layoutIfNeeded()
        made.wake()
        if style == .ripple { made.ripple(around: spot) }
        lights = made
    }

    private func showSlide(_ look: DeleteSlideLook, size: CGSize) {
        guard let key = Self.layout.keys.first(where: { $0.kind == .delete }) else { return }
        // The keys as they are on the keyboard now (the small one over the tiles has set `KeyboardLook`).
        openWindow(on: CGPoint(x: key.frame.maxX + 14 - size.width / 2, y: key.frame.midY - 14), size: size,
                   key: KeyboardLook.key, text: KeyboardLook.keyText, letters: true)
        let band = DeleteSlideView()
        band.look = look
        let cap = UIView(frame: key.frame)
        cap.backgroundColor = .systemRed
        cap.layer.cornerRadius = KeyboardLook.cornerRadius
        cap.layer.cornerCurve = .continuous
        let glyph = UIImageView(image: UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)))
        glyph.tintColor = .white
        glyph.center = CGPoint(x: cap.bounds.midX, y: cap.bounds.midY)
        cap.addSubview(glyph)
        if band.sitsBehindKeys { canvas.insertSubview(band, at: 0) } else { canvas.addSubview(band) }
        canvas.addSubview(cap)
        caps.append(cap)
        canvas.addSubview(band.overlay)
        slideBand = band
        slide(to: 0.05)
    }

    /// The finger, `t` of the way across two words.
    private func slide(to t: CGFloat) {
        guard let slideBand, let key = Self.layout.keys.first(where: { $0.kind == .delete })?.frame else { return }
        let m = Self.layout.metrics, words = ["on ", "sunday"]
        let far = CGFloat(WordDelete.boundary(words.count, pitch: Double(m.pitch))) + 8
        let finger = key.midX - far * t
        let taken = WordDelete.words(slidLeft: Double(far * t), pitch: Double(m.pitch), now: 0)
        let left = max(0, min(finger - key.height / 2, key.minX))
        let passed = Self.layout.keys.map(\.frame).filter { abs($0.midY - key.midY) < 1 && $0.maxX > left && $0.minX < key.minX }
        slideBand.update(SlideGeometry(key: key, fingerX: finger, origin: key.midX, pitch: m.pitch, gapBelow: key.maxY + m.rowGap / 2,
                                       gapAbove: key.minY - m.rowGap / 2, passed: passed, words: Array(words.reversed().prefix(taken)),
                                       keyboard: CGRect(x: 0, y: 0, width: m.width, height: m.totalHeight),
                                       traits: keysTraits, panel: traitCollection))
    }

    /// A letter's shape in a key, as `KeyCapView.glyphPath` gives it on the keyboard.
    private static func glyph(_ letter: String, in frame: CGRect) -> CGPath? {
        let font = KeyboardLook.letterFont(capitals: false) as CTFont
        var character = Array(letter.utf16), glyph = [CGGlyph(0)]
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), let shape = CTFontCreatePathForGlyph(font, glyph[0], nil) else { return nil }
        let box = shape.boundingBoxOfPath
        var place = CGAffineTransform(translationX: frame.midX - box.midX, y: frame.midY + box.midY).scaledBy(x: 1, y: -1)
        return shape.copy(using: &place)
    }
}

private struct LookArt: UIViewRepresentable {
    let art: TileArt
    let black: Bool

    func makeUIView(context: Context) -> LookTileView { LookTileView() }
    func updateUIView(_ view: LookTileView, context: Context) { view.show(art, black: black) }
}

/// A look to pick: its picture in a pill, its name under it, ringed when it's the one in use.
struct LookTile: View {
    let art: TileArt
    let black: Bool
    let title: String
    let isOn: Bool
    let pick: () -> Void

    static let size = CGSize(width: 96, height: 46)

    var body: some View {
        Button(action: pick) {
            VStack(spacing: Theme.Space.xs) {
                LookArt(art: art, black: black)
                    .frame(width: Self.size.width, height: Self.size.height)
                    .overlay { Capsule(style: .continuous).strokeBorder(Theme.ink.opacity(0.08), lineWidth: 1) }
                    .padding(Theme.Space.xs)
                    .overlay {
                        Capsule(style: .continuous).strokeBorder(Theme.accent, lineWidth: 2.5)
                            .shadow(color: Theme.glow, radius: 6)
                            .opacity(isOn ? 1 : 0)
                    }
                Text(title)
                    .font(.footnote.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Theme.ink : Theme.quietInk)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Looks side by side in two rows, sliding sideways.
struct LookRow<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    let art: (Value) -> TileArt
    /// Background Black is on.
    let black: Bool
    /// What it's a choice of, for VoiceOver.
    let label: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Slid away from its start: the left edge fades too.
    @State private var isSlid = false
    /// The names' line, growing with larger text.
    @ScaledMetric(relativeTo: .footnote) private var name: CGFloat = 20
    private var row: GridItem { GridItem(.fixed(LookTile.size.height + 3 * Theme.Space.xs + name)) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [row, row], spacing: Theme.Space.sm) {
                    ForEach(options, id: \.self) { option in
                        LookTile(art: art(option), black: black, title: title(option), isOn: option == selection) {
                            withAnimation(reduceMotion ? Theme.quietMotion : Theme.motion) { selection = option }
                        }
                        .id(option)
                    }
                }
                .padding(.trailing, Theme.Space.lg)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.x + $0.contentInsets.leading > Theme.Space.xs } action: { isSlid = $1 }
            // The next one fades in at the edge instead of being cut.
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [isSlid ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Theme.Space.xl)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Theme.Space.xl)
                }
                .padding(.vertical, -Theme.Space.md)
            }
            .onAppear { reader.scrollTo(selection, anchor: .center) }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
