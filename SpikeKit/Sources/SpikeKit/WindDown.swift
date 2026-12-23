import Foundation

/// Route 1's wind-down: after the stop, the keyboard checks WebKit's own microphone state until it
/// says off. Past `limit` seconds the keyboard switches the mic off itself.
public enum MicOffCheck: Equatable, Sendable {
    case off(milliseconds: Int)
    case keepWaiting
    case force(milliseconds: Int)

    /// `isOff` wins even past the limit: the mic being off is all that matters.
    public static func decide(isOff: Bool, elapsed: TimeInterval, limit: TimeInterval) -> MicOffCheck {
        let milliseconds = Int((max(0, elapsed) * 1000).rounded())
        if isOff { return .off(milliseconds: milliseconds) }
        return elapsed >= limit ? .force(milliseconds: milliseconds) : .keepWaiting
    }
}

/// Runs its action at most once, however many paths (a confirmation, a fallback timer) race to call
/// it. Main thread only.
public final class Once<Value> {
    private var action: ((Value) -> Void)?

    public init(_ action: @escaping (Value) -> Void) {
        self.action = action
    }

    public var hasRun: Bool { action == nil }

    public func callAsFunction(_ value: Value) {
        guard let action else { return }
        self.action = nil
        action(value)
    }
}
