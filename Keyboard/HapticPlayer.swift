import UIKit
import SpikeKit

/// Plays key taps with the user's haptic settings: one iOS generator per feel, made when first
/// needed.
final class HapticPlayer {
    var settings: HapticSettings
    private weak var view: UIView?
    private var generators: [HapticSettings.Feel: UIImpactFeedbackGenerator] = [:]

    init(settings: HapticSettings, view: UIView) {
        self.settings = settings
        self.view = view
    }

    /// Called when a finger comes down, so the tap that follows has no delay.
    func prepare() {
        guard settings.enabled else { return }
        generator().prepare()
    }

    func play(specialKey: Bool) {
        guard settings.enabled else { return }
        generator().impactOccurred(intensity: CGFloat(settings.intensity(specialKey: specialKey)))
    }

    private func generator() -> UIImpactFeedbackGenerator {
        if let existing = generators[settings.feel] { return existing }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch settings.feel {
        case .soft: style = .soft
        case .light: style = .light
        case .medium: style = .medium
        case .firm: style = .heavy
        case .crisp: style = .rigid
        }
        let made: UIImpactFeedbackGenerator
        if let view {
            made = UIImpactFeedbackGenerator(style: style, view: view)
        } else {
            made = UIImpactFeedbackGenerator(style: style)
        }
        generators[settings.feel] = made
        return made
    }
}
