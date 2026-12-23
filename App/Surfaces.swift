import SwiftUI
import UIKit

/// The colours and surfaces everything in the app is made of (`Palette`, which the keyboard's settings use too).
extension Theme {
    static let accent = Color(uiColor: Palette.accent)
    static let ink = Color(uiColor: Palette.ink)
    static let quietInk = Color(uiColor: Palette.quietInk)
    static let card = Color(uiColor: Palette.card)
    static let choice = Color(uiColor: Palette.choice)
    static let floatingChoice = Color(uiColor: Palette.floatingChoice)
    static let picked = Color(uiColor: Palette.picked)
    static let onPicked = Color(uiColor: Palette.onPicked)
    static let glow = Color(uiColor: Palette.glow)
    static let outline = Color(uiColor: Palette.outline)
    /// Words that say something failed.
    static let error = Color(uiColor: Palette.danger)
    /// A switch that's on. Its knob is white, so never the bright cyan itself.
    static let toggle = Color(uiColor: Palette.pair(light: Palette.colour(0x006577), dark: Palette.colour(0x1799AB)))
    /// A look's picture: a window as deep as the light in it needs.
    static let tile = Palette.pair(light: Palette.colour(0xFFFDF9), dark: Palette.colour(0x01090E))

    /// Behind every screen.
    static var page: some View { PageBackground() }

    /// What an empty field asks for, in words one can read (the system's own grey is under 2:1 on the app's cards).
    static func hint(_ words: String) -> Text { Text(words).foregroundStyle(Theme.quietInk) }
}

/// Paper in Light Mode. In Dark Mode the icon's own background: near-black navy, a soft light falling from the top right.
private struct PageBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(colors: scheme == .dark
                           ? [Color(red: 0.008, green: 0.105, blue: 0.14), Color(red: 0, green: 0.03, blue: 0.05)]
                           : [Color(red: 0.965, green: 0.95, blue: 0.918), Color(red: 0.945, green: 0.925, blue: 0.885)],
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [Color(red: 0.06, green: 0.36, blue: 0.43).opacity(0.6), .clear],
                               center: UnitPoint(x: 0.95, y: -0.05), startRadius: 0, endRadius: 460)
                    .opacity(scheme == .dark ? 1 : 0)
            }
            .ignoresSafeArea()
    }
}

extension EnvironmentValues {
    /// Choices right on the page, with no card behind them.
    @Entry var choicesFloat = false
}

/// What a choice is drawn on: every pill and circle in the app wears this.
struct ChoiceSurface: ViewModifier {
    let isOn: Bool
    /// The picked one's fill travels from choice to choice (with Reduce Motion it fades where it is).
    var namespace: Namespace.ID? = nil
    @Environment(\.choicesFloat) private var floats
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isOn ? Theme.onPicked : Theme.ink)
            .background {
                if isOn {
                    let fill = Capsule(style: .continuous).fill(Theme.picked).shadow(color: Theme.glow, radius: 5)
                    if let namespace, !reduceMotion { fill.matchedGeometryEffect(id: "picked", in: namespace) } else { fill }
                } else {
                    Capsule(style: .continuous).fill(floats ? Theme.floatingChoice : Theme.choice)
                        .overlay { Capsule(style: .continuous).strokeBorder(Theme.outline, lineWidth: 1) }
                }
            }
    }
}

extension View {
    func choiceSurface(isOn: Bool, in namespace: Namespace.ID? = nil) -> some View {
        modifier(ChoiceSurface(isOn: isOn, namespace: namespace))
    }

    /// A Form or List on the app's own page.
    func onPage() -> some View {
        scrollContentBackground(.hidden)
            .background { Theme.page }
            .tint(Theme.accent)
            .toggleStyle(SwitchToggleStyle(tint: Theme.toggle))
    }

    /// The words under a section.
    func note() -> some View { foregroundStyle(Theme.quietInk) }

    /// The rows of these sections on the app's card (one that floats says so itself).
    func onCards() -> some View {
        listRowBackground(Theme.card).listRowSeparatorTint(Theme.ink.opacity(0.10))
    }

    /// Rows with no card behind them (choices that float on the page). A row cuts what goes past it: the room over and under
    /// is for the picked one's light at night.
    func floating(top: CGFloat = Theme.Space.sm, bottom: CGFloat = Theme.Space.sm) -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: top, leading: Theme.Space.xs, bottom: bottom, trailing: Theme.Space.xs))
            .listRowSeparator(.hidden)
            .environment(\.choicesFloat, true)
    }
}

/// A section's name.
struct Heading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.headline).foregroundStyle(Theme.ink).textCase(nil)
    }
}

/// A Form on the app's own page, its rows on the app's cards.
struct PageForm<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        Form { Group { content }.onCards() }.onPage()
    }
}
