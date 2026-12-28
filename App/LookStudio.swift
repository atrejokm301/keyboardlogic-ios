import SpikeKit
import SwiftUI

// MARK: - Beta 42: the looks, on a small keyboard that plays them

/// The kinds of look, one at a time under the small keyboard, which acts each of them out.
enum LookKind: String, CaseIterable {
    case swipe, dictation, keys, delete

    var title: String {
        switch self {
        case .swipe: return "Swipe"
        case .dictation: return "Dictation"
        case .keys: return "Keys"
        case .delete: return "Delete"
        }
    }

    var act: StageAct {
        switch self {
        case .swipe: return .swipe
        case .dictation: return .dictate
        case .keys: return .type
        case .delete: return .slide
        }
    }

    var icon: Image {
        switch self {
        case .swipe: return Image(systemName: "scribble")
        // The keyboard's own mic, growing with larger text as the symbols do.
        case .dictation: return Image(uiImage: SuggestionBarView.micGlyph(scale: UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 100) / 100))
        case .keys: return Image(systemName: "square.grid.3x2.fill")
        case .delete: return Image(systemName: "delete.left.fill")
        }
    }

    /// Where the pick is kept (the Dictation tab opens its own kind).
    static let store = "studio.kind"
}

/// The small keyboard, its message line, and the looks of the kind picked.
struct LookStudio: View {
    @ObservedObject var settings: SharedSettings
    @AppStorage(LookKind.store) private var kind = LookKind.swipe

    var body: some View {
        Section {
            StudioStage(look: settings.stageLook, act: kind.act)
                .floating(top: 0)
            OpenTabs(tabs: LookKind.allCases, selection: $kind, title: \.title, icon: \.icon, spoken: { "\($0.title) looks" })
                .floating()
            looks
        }
        if kind == .swipe {
            Section {
                ChipRow(label: "Swipe line", options: SwipeTrailShape.allCases, selection: settings.trailShape, title: \.title)
                ChipRow(label: "Swipe line strength", options: SwipeTrailOpacity.allCases, selection: settings.trailOpacity, title: \.title)
            }
        }
    }

    @ViewBuilder private var looks: some View {
        let backdrop = settings.backdrop.wrappedValue
        switch kind {
        case .swipe:
            LookRow(options: SwipeTrailLook.allCases, selection: settings.trailLook, title: \.title, art: { .trail($0) },
                    black: backdrop == .black, label: "Swipe look")
                .floating()
        case .dictation:
            // Beta 22: what the keyboard shows while dictating. (It lies on iOS's panel, not on the keys, so Black changes
            // nothing.)
            LookRow(options: DictationLook.allCases, selection: settings.dictationLook, title: \.title, art: { .dictation($0) },
                    black: false, label: "Dictation look")
                .floating()
        case .keys:
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                ChipPicker(options: KeyboardBackdrop.allCases, selection: settings.backdrop, title: \.title,
                           spoken: { "Background: \($0.title)" })
                Caption("Background: \(backdrop.title)")
            }
            .floating()
            // Beta 17 / 29: RGB and Black have their light instead of a tint.
            if backdrop.hasLights {
                LookRow(options: KeyboardLights.allCases, selection: settings.keyLights, title: \.title,
                        art: { .lights($0) }, black: backdrop == .black, label: "Lights")
                    .floating()
            } else {
                TintRow(selection: settings.keyTint).floating()
            }
            // Beta 49: the emblem in the middle of the space bar.
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                ChipPicker(options: SpaceEmblem.allCases, selection: settings.spaceEmblem, title: \.title,
                           spoken: { "Space bar: \($0.title)" })
                Caption("Space bar: \(settings.spaceEmblem.wrappedValue.title)")
            }
            .floating()
        case .delete:
            LookRow(options: DeleteSlideLook.allCases, selection: settings.slideLook, title: \.title, art: { .slide($0) },
                    black: backdrop == .black, label: "Delete slide")
                .floating()
        }
    }
}

/// The small keyboard under a message line: it writes in the line as it plays, and the line is a real one, to try the real
/// keyboard in.
private struct StudioStage: View {
    let look: StageLook
    let act: StageAct
    @State private var trial = ""
    @State private var played = ""
    @State private var isShown = false
    @FocusState private var trying: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            line
            if trying { Caption("On another keyboard, its globe key switches to \(Theme.appName). Changes show the next time it opens.") }
            KeyboardStage(look: look, act: act, isPlaying: isShown && phase == .active && !trying, text: $played)
                .opacity(trying ? 0.45 : 1)
        }
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
    }

    /// The cursor of the words the small keyboard writes: as tall as the text, as thin as iOS's own.
    @ScaledMetric(relativeTo: .body) private var caret: CGFloat = 20
    private static let caretWidth: CGFloat = 2

    private var line: some View {
        HStack(spacing: Theme.Space.sm) {
            TextField("Try the keyboard", text: $trial, prompt: trying ? Theme.hint("Type here to try it") : Text(""), axis: .vertical)
                .lineLimit(1...4)
                .focused($trying)
                .overlay(alignment: .leading) {
                    // What the small keyboard writes, until somebody types on the line.
                    if trial.isEmpty, !trying {
                        HStack(spacing: Self.caretWidth) {
                            Text(played).lineLimit(1).truncationMode(.head)
                            Capsule().fill(Theme.accent).frame(width: Self.caretWidth, height: caret)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            Button(trying ? "Done" : "Try it") { trying.toggle() }
                .pillButton(prominent: false)
        }
        .padding(.leading, Theme.Space.lg)
        .padding(.trailing, Theme.Space.sm)   // as far from the end as from the top
        .frame(minHeight: Theme.chip + Theme.Space.xs)
        .background(RoundedRectangle(cornerRadius: (Theme.chip + Theme.Space.xs) / 2, style: .continuous).fill(Theme.card))
        .contentShape(Rectangle())
        .onTapGesture { trying = true }
    }
}

/// Beta 14: the keys' pastel, as 44-pt colour circles (None: an empty one with a slash), the one in use ringed and ticked.
private struct TintRow: View {
    @Binding var selection: KeyboardTint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            FlowLayout(spacing: Theme.Space.md) {
                ForEach(KeyboardTint.allCases, id: \.self) { tint in
                    let isOn = tint == selection
                    Button {
                        withAnimation(reduceMotion ? Theme.quietMotion : Theme.motion) { selection = tint }
                    } label: {
                        swatch(tint, isOn: isOn)
                            .frame(width: Theme.chip, height: Theme.chip)
                            .overlay {
                                if isOn {
                                    Circle().strokeBorder(Theme.accent, lineWidth: 3)
                                    Image(systemName: "checkmark").font(.subheadline.weight(.bold))
                                        .foregroundStyle(tint == .none ? Theme.ink : Color.black.opacity(0.75))
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: Theme.minTap)
                    .accessibilityLabel("Tint: \(tint.title)")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: selection)
            Caption("Tint: \(selection.title)")
        }
    }

    @ViewBuilder private func swatch(_ tint: KeyboardTint, isOn: Bool) -> some View {
        if let pastel = tint.pastel {
            Circle().fill(Color(red: pastel.red, green: pastel.green, blue: pastel.blue))
        } else {
            Circle().fill(Theme.floatingChoice)
                .overlay { Circle().strokeBorder(Theme.outline, lineWidth: 1) }
                // The tick takes the slash's place.
                .overlay { if !isOn { Image(systemName: "line.diagonal").font(.title3).foregroundStyle(Theme.quietInk) } }
        }
    }
}

/// Quiet words by themselves on the page, in from the edge: the section's round corner cuts what's in it.
private struct Caption: View {
    let words: String
    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words).font(.footnote).foregroundStyle(Theme.quietInk).padding(.leading, Theme.Space.lg)
    }
}
