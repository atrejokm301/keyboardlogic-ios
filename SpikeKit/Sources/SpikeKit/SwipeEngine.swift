import Foundation

/// Beta 21: what reads a swipe.
public enum SwipeEngine: String, CaseIterable, Sendable {
    /// FUTO Swipe's network reads the path, then the word list is searched for what it read
    /// (`NeuralSwipeDecoder`). 87% of the public test swipes right first, against 82% for `classic`.
    case futo
    /// The path's shape against each word's (`SwipeDecoder`, SHARK2): builds 14 to beta 20.
    case classic

    public static let standard: SwipeEngine = .futo
    public static let key = "swipeEngine"

    /// The chip says "Neural", never "FUTO Swipe": FUTO's licence allows its name only in the notice that
    /// swipe typing is powered by it (KeyboardTab's footer).
    public var title: String {
        switch self {
        case .futo: return "Neural"
        case .classic: return "Classic"
        }
    }

    public static func load(_ value: String?) -> SwipeEngine {
        value.flatMap(SwipeEngine.init(rawValue:)) ?? .standard
    }
}
