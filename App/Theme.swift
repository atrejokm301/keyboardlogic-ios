import SpikeKit
import SwiftUI
import UIKit

/// The redesign's only values for spacing, corners, sizes, colour and motion: the same gaps and shapes
/// everywhere. Stock Form rows keep their own; these are for what's drawn here.
enum Theme {
    typealias Space = Design.Space
    typealias Corner = Design.Corner

    static let pillHeight = Design.pillHeight
    static let chip = Design.chip
    static let minTap = Design.minTap
    /// The paste-a-list box's smallest height.
    static let editorMinHeight: CGFloat = 220
    static let motion = Animation.snappy
    /// The app's name on this iPhone, from its Info.plist.
    static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "KeyboardLogic"
    static let quietMotion = Animation.easeInOut(duration: 0.2)
    /// Words that warn (orange). Light Mode: a darker orange, 5.55:1 on a card and 4.78:1 on the paper page (the system
    /// orange is about 2.2:1 there); Dark Mode: the system orange itself, 7.2:1 on a card.
    static let warning = adaptive(dark: .systemOrange, light: UIColor(red: 168 / 255, green: 77 / 255, blue: 0, alpha: 1))

    private static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark.resolvedColor(with: traits) : light })
    }
}

extension View {
    /// A finger-sized area (`Theme.minTap` each way, more if the view is bigger) around a small tappable thing, without
    /// moving anything: the area is drawn behind it, not laid out, so the look stays the same. Put it on a button's label.
    func tapArea() -> some View {
        background {
            Color.clear
                .frame(minWidth: Theme.minTap, minHeight: Theme.minTap)
                .contentShape(Rectangle())
        }
    }
}

/// One pick out of a few. Each is a circle when its title fits in one, otherwise a pill as wide as its title;
/// they wrap onto a second line when they must. The blue moves from one to the next (a plain fade with Reduce
/// Motion), with a light tick.
struct ChipPicker<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var spoken: ((Value) -> String)? = nil
    /// Off where the pick makes its own feel (the haptic preview), so it isn't two taps.
    var tick = true

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The circle's size and every pill's height: 44 at the usual text size, growing with larger text.
    @ScaledMetric(relativeTo: .subheadline) private var chip = Theme.chip

    /// The title fits inside a circle `circle` wide with 6 pt to spare each side at the usual text size (measured at
    /// the text size in use). `Design.fitsInCircle`'s rule, with the spare growing with the circle, so a title keeps
    /// its shape at every text size.
    static func fitsInCircle(_ text: String, circle: CGFloat = Theme.chip) -> Bool {
        let size = UIFont.preferredFont(forTextStyle: .subheadline).pointSize
        let width = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold)]).width
        let spare = Design.circleSpare * circle / Design.chip
        return width.rounded(.up) <= circle - 2 * spare
    }

    var body: some View {
        FlowLayout(spacing: Theme.Space.sm) {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button {
                    withAnimation(reduceMotion ? Theme.quietMotion : Theme.motion) { selection = option }
                } label: {
                    let circle = Self.fitsInCircle(title(option), circle: chip)
                    Text(title(option))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)   // only a pill as wide as the row, at a very large text size
                        .padding(.horizontal, circle ? 0 : Theme.Space.lg)
                        .frame(minWidth: circle ? chip : nil, minHeight: chip)
                        .choiceSurface(isOn: isOn, in: namespace)
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(minHeight: Theme.minTap)
                .accessibilityLabel(spoken?(option) ?? title(option))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection) { _, _ in tick }
    }
}

/// Lays its views out left to right, in as few lines as they need and as even as those can be (`Design.rows`).
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        let offered = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: offered ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// A view's own size, but never wider than the row: one too wide (a long pill at a very large text size) is
    /// offered the row's width and makes its title smaller instead of running off the card.
    private static func size(of subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let size = subview.sizeThatFits(.unspecified)
        guard size.width > width else { return size }
        let fitted = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: min(fitted.width, width), height: fitted.height)
    }

    private struct Row {
        var indices: Range<Int>
        var sizes: [CGSize]
        var width: CGFloat
        var height: CGFloat
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        let sizes = subviews.map { Self.size(of: $0, within: width) }
        return Design.rows(widths: sizes.map(\.width), spacing: spacing, within: width).map { indices in
            let row = Array(sizes[indices])
            return Row(indices: indices, sizes: row, width: row.map(\.width).reduce(0, +) + spacing * CGFloat(row.count - 1),
                       height: row.map(\.height).max() ?? 0)
        }
    }
}

/// A section that folds, closed until opened, and remembered the way it was left. One level only.
struct Fold<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content
    @AppStorage private var open: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, systemImage: String, id: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
        _open = AppStorage(wrappedValue: false, "fold.\(id)")
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $open.animation(reduceMotion ? Theme.quietMotion : Theme.motion)) {
                content
            } label: {
                Label(title, systemImage: systemImage)
            }
        }
    }
}

/// One line of the setup card: a tick or an orange mark, what it is, and what to do about it.
struct StatusRow<Action: View>: View {
    let title: String
    let detail: String
    let ok: Bool
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(ok ? Theme.accent : Theme.warning)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title).font(.body)
                Text(detail).font(.footnote).foregroundStyle(Theme.quietInk)
            }
            Spacer(minLength: Theme.Space.sm)
            action
        }
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .combine)
    }
}

/// The action pill (Allow, Settings, Test, Save…): the keyboard's pill too, 32 tall with 16 at each side, and a
/// 44-tall area for the finger.
struct PillButtonStyle: ButtonStyle {
    var prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        PillLabel(label: configuration.label, prominent: prominent, isPressed: configuration.isPressed, isEnabled: isEnabled)
    }
}

/// The action pill itself, a view of its own so its height can grow with larger text (32 at the usual size).
private struct PillLabel: View {
    let label: PillButtonStyle.Configuration.Label
    let prominent: Bool
    let isPressed: Bool
    let isEnabled: Bool
    @ScaledMetric(relativeTo: .subheadline) private var height = Theme.pillHeight

    var body: some View {
        label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.lg)
            .frame(minHeight: height)
            .foregroundStyle(prominent ? Theme.onPicked : Theme.accent)
            .background(Capsule(style: .continuous).fill(prominent ? Theme.picked : Theme.accent.opacity(0.13)))
            .opacity(isPressed ? 0.6 : isEnabled ? 1 : 0.4)
            .frame(minHeight: Theme.minTap)
            .contentShape(Rectangle())
    }
}

extension View {
    func pillButton(prominent: Bool = true) -> some View {
        buttonStyle(PillButtonStyle(prominent: prominent))
    }
}

/// A setting with a few choices, inside a Form: its name, the pills, and an optional one-line note.
struct ChipRow<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var note: String? = nil
    /// As `ChipPicker`'s: off where the pick is heard or felt anyway.
    var tick = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text(label)
            ChipPicker(options: options, selection: $selection, title: title, spoken: { "\(label): \(title($0))" }, tick: tick)
            if let note {
                Text(note).font(.footnote).foregroundStyle(Theme.quietInk)
            }
        }
        .padding(.vertical, Theme.Space.xs)
    }
}

/// Two columns of sections where there's room for both (the Duo's inner screen held sideways), one after the other where
/// there isn't. The first Form is the same one either way, so what's typed or open in it survives folding the phone.
struct TwoPane<Leading: View, Trailing: View>: View {
    /// Where there's one column, `leading` isn't in it (a search shows its results alone, over the keyboard).
    private let leadingStepsAside: Bool
    private let leading: Leading
    private let trailing: Trailing
    @State private var isWide = false

    init(leadingStepsAside: Bool = false, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leadingStepsAside = leadingStepsAside
        self.leading = leading()
        self.trailing = trailing()
    }

    /// Each column at least as wide as the folded screen's.
    private static var twoColumns: CGFloat { 740 }

    var body: some View {
        HStack(spacing: Theme.Space.lg) {
            Form {
                Group {
                    if isWide || !leadingStepsAside { leading }
                    if !isWide { trailing }
                }
                .onCards()
            }
            if isWide {
                Form { Group { trailing }.onCards() }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.twoColumns } action: { isWide = $0 }
        .onPage()
    }
}

/// Tabs inside a screen: circles with their icon, the one picked open into a pill with its name (beta 42; the keyboard's
/// own settings do the same).
struct OpenTabs<Value: Hashable>: View {
    let tabs: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    let icon: (Value) -> Image
    /// What VoiceOver says, where the name alone could be another button's.
    var spoken: ((Value) -> String)? = nil

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var chip = Theme.chip

    var body: some View {
        FlowLayout(spacing: Theme.Space.sm) {
            ForEach(tabs, id: \.self) { tab in
                let isOn = tab == selection
                Button {
                    withAnimation(reduceMotion ? Theme.quietMotion : Theme.motion) { selection = tab }
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        icon(tab).font(.subheadline.weight(.bold))
                        if isOn { Text(title(tab)).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize() }
                    }
                    .padding(.horizontal, isOn ? Theme.Space.lg : 0)
                    .frame(minWidth: chip, minHeight: chip)
                    .choiceSurface(isOn: isOn, in: namespace)
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(spoken?(tab) ?? title(tab))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
    }
}
