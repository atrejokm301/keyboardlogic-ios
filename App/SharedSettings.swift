import SpikeKit
import SwiftUI
import UIKit

/// The keyboard's settings, from the app: the App Group's copy (`SettingsStore`), which the keyboard reads each
/// time it opens. Every default here is the keyboard's own, so an unset setting shows what the keyboard does.
@MainActor
final class SharedSettings: ObservableObject {
    private let defaults = UserDefaults(suiteName: MicTestIDs.appGroup)
    private typealias Key = SettingsStore.Key

    /// When the keyboard last opened with Full Access (nil: not yet, or never with it on).
    var fullAccessSeen: Date? {
        let seconds = defaults?.double(forKey: SettingsStore.fullAccessSeenKey) ?? 0
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// Re-read everything (the keyboard may have changed a setting while the app was away).
    func refresh() { objectWillChange.send() }

    // MARK: Dictation

    var engine: Binding<DictationChoice> {
        binding({ DictationChoice.load(from: $0).withButton }, { $1.save(to: $0) })
    }

    var languages: Binding<DictationLanguages> {
        binding({ DictationLanguages.load(from: $0) }, { $1.save(to: $0) })
    }

    /// Beta 7: ElevenLabs takes out uh/um and cut-off restarts (on when unset, as the keyboard reads it).
    var cleanup: Binding<Bool> { flag(Key.elevenLabsCleanup) }

    // MARK: Typing

    var autocorrect: Binding<Bool> { flag(Key.autocorrect) }
    /// Beta 53: how much autocorrect changes by itself. The keyboard reads it at each word.
    var correctionLevel: Binding<CorrectionLevel> { raw(Key.correctionLevel, default: .standard) }
    var swipe: Binding<Bool> { flag(Key.swipe) }
    var nextWords: Binding<Bool> { flag(Key.nextWords) }
    var learning: Binding<Bool> { flag(Key.learning) }
    var keyTiming: Binding<KeyTiming> { binding({ KeyTiming.load(from: $0) }, { $1.save(to: $0) }) }
    /// Beta 51: how long a key is held for its symbols, and the space bar for the cursor (milliseconds). The keyboard reads it
    /// at each key, so an open one follows the slider.
    var holdTime: Binding<Int> { binding({ HoldTime.load(from: $0) }, { HoldTime.save($1, to: $0) }) }
    /// Beta 21: what reads a swipe.
    var swipeEngine: Binding<SwipeEngine> { raw(Key.swipeEngine, default: .standard) }
    /// Beta 35: how much of a word must be swiped through for the words before to pick it.
    var swipeEffort: Binding<SwipeEffort> { raw(Key.swipeEffort, default: .standard) }
    /// Beta 56: a word may be swiped with both thumbs.
    var twoThumbs: Binding<Bool> { flag(Key.twoThumbs) }

    // MARK: Layout and look

    var keySize: Binding<KeySize> {
        binding({ KeySize(rawValue: $0.integer(forKey: Key.keySize)) ?? .standard }, { $0.set($1.rawValue, forKey: Key.keySize) })
    }
    var splitKeys: Binding<SplitKeys> { raw(Key.splitKeys, default: .off) }
    var backdrop: Binding<KeyboardBackdrop> {
        binding({ KeyboardBackdrop.load($0.string(forKey: Key.backdrop)) }, { $0.set($1.rawValue, forKey: Key.backdrop) })
    }
    var trailShape: Binding<SwipeTrailShape> { raw(Key.trailShape, default: .tapered) }
    var trailOpacity: Binding<SwipeTrailOpacity> { raw(Key.trailOpacity, default: .medium) }
    var slideLook: Binding<DeleteSlideLook> { raw(Key.slideLook, default: .tint) }
    /// Beta 13: the swipe line's look.
    var trailLook: Binding<SwipeTrailLook> { raw(Key.trailLook, default: .standard) }
    var dictationLook: Binding<DictationLook> { raw(Key.dictationLook, default: .standard) }
    /// Beta 14: the keys' pastel.
    var keyTint: Binding<KeyboardTint> { raw(Key.keyTint, default: .standard) }
    /// Beta 17: the light on Backgrounds RGB and Black.
    var keyLights: Binding<KeyboardLights> { raw(Key.keyLights, default: .standard) }
    /// Beta 49: the middle of the space bar.
    var spaceEmblem: Binding<SpaceEmblem> { raw(Key.spaceEmblem, default: .standard) }

    /// Beta 42: all of it at once, for the small keyboard.
    var stageLook: StageLook {
        StageLook(keySize: keySize.wrappedValue, splitKeys: splitKeys.wrappedValue, backdrop: backdrop.wrappedValue,
                  tint: keyTint.wrappedValue, lights: keyLights.wrappedValue, trail: trailLook.wrappedValue,
                  trailShape: trailShape.wrappedValue, trailOpacity: trailOpacity.wrappedValue, slide: slideLook.wrappedValue,
                  dictation: dictationLook.wrappedValue, emblem: spaceEmblem.wrappedValue)
    }

    // MARK: Feel

    var haptics: Binding<HapticSettings> { binding({ HapticSettings.load(from: $0) }, { $1.save(to: $0) }) }

    /// Off, or one of the five feels: the keyboard's one row for haptics.
    enum Feel: Hashable {
        case off
        case on(HapticSettings.Feel)

        static let all: [Feel] = [.off] + HapticSettings.Feel.allCases.map(Feel.on)
        var title: String {
            switch self {
            case .off: return "Off"
            case .on(let feel): return feel.title
            }
        }
    }

    var feel: Binding<Feel> {
        Binding {
            let settings = self.haptics.wrappedValue
            return settings.enabled ? .on(settings.feel) : .off
        } set: { newValue in
            var settings = self.haptics.wrappedValue
            switch newValue {
            case .off: settings.enabled = false
            case .on(let feel):
                settings.enabled = true
                settings.feel = feel
            }
            self.haptics.wrappedValue = settings
            Self.preview(settings)
        }
    }

    /// One tap of what the keys will feel like (the keyboard's own styles and strength).
    static func preview(_ settings: HapticSettings) {
        guard settings.enabled else { return }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch settings.feel {
        case .soft: style = .soft
        case .light: style = .light
        case .medium: style = .medium
        case .firm: style = .heavy
        case .crisp: style = .rigid
        }
        UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: CGFloat(settings.intensity(specialKey: false)))
    }

    // MARK: Sound

    /// Beta 45: the sound the keys make and how loud, heard as they're picked.
    var keySound: Binding<KeySound> { heard(raw(Key.keySound, default: .standard)) }
    var keySoundLevel: Binding<KeySoundLevel> { heard(raw(Key.keySoundLevel, default: .standard)) }

    /// iOS plays them here (way 1), whichever way the keyboard does: the app's own audio may be the Mic Test's.
    private func heard<T>(_ choice: Binding<T>) -> Binding<T> {
        Binding {
            choice.wrappedValue
        } set: { [defaults] newValue in
            choice.wrappedValue = newValue
            var setup = KeySoundSetup.load(from: defaults ?? .standard)
            setup.way = .system
            KeySoundPlayer.shared.use(setup)
            KeySoundPlayer.shared.preview(swiping: (defaults ?? .standard).object(forKey: Key.swipe) as? Bool ?? true)
        }
    }

    // MARK: Plumbing

    private func binding<T>(_ read: @escaping (UserDefaults) -> T, _ write: @escaping (UserDefaults, T) -> Void) -> Binding<T> {
        let defaults = self.defaults ?? .standard
        return Binding {
            read(defaults)
        } set: { [weak self] newValue in
            self?.objectWillChange.send()
            write(defaults, newValue)
        }
    }

    private func flag(_ key: String) -> Binding<Bool> {
        binding({ $0.object(forKey: key) as? Bool ?? true }, { $0.set($1, forKey: key) })
    }

    private func raw<T: RawRepresentable>(_ key: String, default value: T) -> Binding<T> where T.RawValue == String {
        binding({ $0.string(forKey: key).flatMap(T.init(rawValue:)) ?? value }, { $0.set($1.rawValue, forKey: key) })
    }
}
