import SpikeKit
import SwiftUI

/// How the keyboard looks (on a small one that plays), then how it feels and types. Changes apply the next time the keyboard
/// opens.
struct KeyboardTab: View {
    @ObservedObject var settings: SharedSettings

    var body: some View {
        NavigationStack {
            TwoPane {
                LookStudio(settings: settings)
            } trailing: {
                feel
                sound
                typing
                HoldTimeSection(milliseconds: settings.holdTime)
                more
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Keyboard")
        }
    }

    private var feel: some View {
        Section {
            ChipPicker(options: SharedSettings.Feel.all, selection: settings.feel, title: \.title, spoken: { "Feel: \($0.title)" },
                       tick: false)
                .floating()
        } header: {
            Heading("Feel")
        } footer: {
            Text("Tap one to feel it.").note()
        }
    }

    /// Beta 45: Off or one of thirteen sounds, then how loud. (That card is a section of its own: under choices that float, a
    /// card in the same one is cut square at the top.)
    @ViewBuilder private var sound: some View {
        Section {
            ChipPicker(options: KeySound.allCases, selection: settings.keySound, title: \.title, spoken: \.spoken, tick: false)
                .floating()
        } header: {
            Heading("Sound")
        } footer: {
            Text("Tap one to hear it. No sounds in silent mode or while you dictate.").note()
        }
        if settings.keySound.wrappedValue != .off {
            Section {
                ChipRow(label: "How loud", options: KeySoundLevel.allCases, selection: settings.keySoundLevel, title: \.title, tick: false)
            }
        }
    }

    private var typing: some View {
        Section {
            Toggle("Fix typos as I type", isOn: settings.autocorrect)
            // Beta 53.
            if settings.autocorrect.wrappedValue {
                ChipRow(label: "How much", options: CorrectionLevel.allCases, selection: settings.correctionLevel,
                        title: \.title, note: settings.correctionLevel.wrappedValue.note)
            }
            Toggle("Slide to type", isOn: settings.swipe)
            // Beta 21: the neural reader (FUTO Swipe) or the classic one (builds 14 to beta 20). The chips
            // never name FUTO Swipe: its licence allows the name only in the notice below.
            if settings.swipe.wrappedValue {
                ChipRow(label: "Swipes read by", options: SwipeEngine.allCases, selection: settings.swipeEngine,
                        title: \.title)
                // Beta 35: a swipe has to pass near at least this share of a word's letters.
                ChipRow(label: "Swipe through", options: SwipeEffort.allCases, selection: settings.swipeEffort,
                        title: \.title,
                        note: "The word that fits your sentence wins, but only one you swiped through at least this much of.")
                // Beta 56. Only the neural reader can read two lines.
                if settings.swipeEngine.wrappedValue == .futo {
                    Toggle(isOn: settings.twoThumbs) {
                        Text("Swipe with both thumbs")
                        Text("Slide each thumb over its own letters. The word goes in when both are up.").note()
                    }
                }
            }
            ChipRow(label: "Keys type", options: KeyTiming.allCases, selection: settings.keyTiming, title: \.title)
        } header: {
            Heading("Typing")
        } footer: {
            // The FUTO Model Weights License asks for this notice where users can see it.
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("Swipe typing is powered by “FUTO Swipe” technology.").note()
                NavigationLink {
                    FutoSwipeLicence()
                } label: {
                    Text("Licence").tapArea()
                }
                .font(.footnote)
            }
        }
    }

    @ViewBuilder private var more: some View {
        // Beta 25: hot keys (⚡ in the keyboard's bar, then a letter).
        Section {
            NavigationLink {
                HotKeysView()
            } label: {
                Label("Hot keys", systemImage: "bolt.fill")
            }
        } footer: {
            Text("A letter that types your text or opens an app: tap \(Image(systemName: "bolt.fill")) in the keyboard, then the letter.")
                .note()
                // Said in words, not the picture's name (the keyboard's button is called Hot keys).
                .accessibilityLabel("A letter that types your text or opens an app: tap the Hot keys button in the "
                                    + "keyboard, then the letter.")
        }

        Fold("Layout", systemImage: "square.grid.3x2.fill", id: "layout") {
            ChipRow(label: "Key size", options: KeySize.allCases, selection: settings.keySize,
                    title: { "\($0.rawValue)" }, note: "2 is Apple's size. Bigger keys make the keyboard taller.")
            ChipRow(label: "Split keys", options: SplitKeys.allCases, selection: settings.splitKeys, title: \.title,
                    note: "For the Duo's inner screen. The pill button above the keys splits or joins them too.")
        }

        Fold("Feel in detail", systemImage: "hand.tap.fill", id: "feel") {
            let haptics = settings.haptics
            let strength = "\(Int((haptics.wrappedValue.strength * 100).rounded()))%"
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                LabeledContent("Strength", value: strength)
                Slider(value: haptics.strength, in: HapticSettings.minimumStrength...1, step: 0.05,
                       onEditingChanged: { editing in if !editing { SharedSettings.preview(haptics.wrappedValue) } })
                    .disabled(!haptics.wrappedValue.enabled)
                    .accessibilityLabel("Strength")
                    .accessibilityValue(strength)
            }
            ChipRow(label: "Space, delete, return, shift", options: HapticSettings.SpecialKeys.allCases,
                    selection: haptics.specialKeys, title: \.title)
                .disabled(!haptics.wrappedValue.enabled)
            Toggle("Tap while holding delete", isOn: haptics.deleteRepeatTaps)
                .disabled(!haptics.wrappedValue.enabled)
        }
    }
}

/// Beta 21: the licence FUTO Swipe's network comes under, as FUTO wrote it (its "##" lines are the headings).
private struct FutoSwipeLicence: View {
    private static let text: AttributedString = {
        let written = Bundle.main.url(forResource: "futo-swipe-LICENSE", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "The licence file is missing from this build."
        return written.split(separator: "\n", omittingEmptySubsequences: false).reduce(into: AttributedString()) { text, line in
            let isHeading = line.hasPrefix("## ")
            var part = AttributedString((isHeading ? line.dropFirst(3) : line) + "\n")
            part.font = isHeading ? .headline : .footnote
            text += part
        }
    }()

    var body: some View {
        ScrollView {
            Text(Self.text)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .onPage()
        .navigationTitle("Licence")
        .navigationBarTitleDisplayMode(.inline)
    }
}
