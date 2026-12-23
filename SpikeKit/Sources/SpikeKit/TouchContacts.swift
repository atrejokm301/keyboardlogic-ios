import Foundation

/// Build 25, diagnostics only (typing is unchanged). Letters went missing in fast typing, all of them in
/// the MIDDLE of the keyboard, though the log already shows that every touch the keys receive is typed:
/// the missing ones never arrive. This says what the touches that DO arrive look like: how long each
/// finger stayed down and how big its contact got, by third of the keyboard's width, and how many landed
/// while another finger was still down. Numbers only: never a key, never what was typed.
public struct TouchContacts: Equatable, Sendable {
    /// Which third of the keyboard's width a finger landed in.
    public enum Third: Int, CaseIterable, Sendable {
        case left, middle, right

        public static func at(x: Double, width: Double) -> Third {
            guard width > 0, x.isFinite else { return .middle }
            let part = x / width
            return part < 1.0 / 3 ? .left : (part < 2.0 / 3 ? .middle : .right)
        }

        var name: String {
            switch self {
            case .left: return "left"
            case .middle: return "middle"
            case .right: return "right"
            }
        }
    }

    /// One third's contacts. Landings are all counted; times and sizes are kept for contacts that ended
    /// by lifting (iOS cancelling one says nothing about the finger), up to `mostKept`.
    public struct Group: Equatable, Sendable {
        public fileprivate(set) var landings = 0
        public fileprivate(set) var milliseconds: [Double] = []
        public fileprivate(set) var radii: [Double] = []
    }

    /// More contacts than a long session has; past it only the landings are counted.
    static let mostKept = 3000

    public private(set) var groups = [Group](repeating: Group(), count: Third.allCases.count)
    public private(set) var landings = 0
    /// Landings with at least one other finger still on the typing screen (the bar counts too), and the
    /// most fingers down at once.
    public private(set) var withAnotherDown = 0
    public private(set) var mostDownAtOnce = 0

    public init() {}

    public mutating func landed(in third: Third, othersDown: Int) {
        landings += 1
        groups[third.rawValue].landings += 1
        let others = max(0, othersDown)
        if others > 0 { withAnotherDown += 1 }
        mostDownAtOnce = max(mostDownAtOnce, others + 1)
    }

    /// A finger lifted: how long it was down (by iOS's own times) and its contact's radius at the most,
    /// in points. Values that can't be right (a clock that jumped, no size reported) are left out.
    public mutating func lifted(in third: Third, milliseconds: Double, radius: Double) {
        guard milliseconds.isFinite, milliseconds >= 0, milliseconds < 60_000 else { return }
        guard groups[third.rawValue].milliseconds.count < Self.mostKept else { return }
        groups[third.rawValue].milliseconds.append(milliseconds)
        if radius.isFinite, radius > 0 { groups[third.rawValue].radii.append(radius) }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let half = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
    }

    /// Nil when no finger landed on the keys.
    public var line: String? {
        guard landings > 0 else { return nil }
        var parts = ["\(landings) landings on the keys, \(withAnotherDown) while another finger was down "
            + "(\(mostDownAtOnce) down at once at the most)"]
        for third in Third.allCases {
            let group = groups[third.rawValue]
            var text = "\(third.name) third \(group.landings)"
            if let typical = Self.median(group.milliseconds), let shortest = group.milliseconds.min() {
                // How many of the landings were timed: iOS cancelling a contact leaves it untimed. Swipes
                // and held keys are in here too, so "typically" only compares thirds of a tapped session.
                text += String(format: " (%d timed): down %.0f ms typically, %.0f ms the shortest",
                               group.milliseconds.count, typical, shortest)
                if let size = Self.median(group.radii), let smallest = group.radii.min() {
                    text += String(format: ", contact %.1f pt typically, %.1f pt the smallest", size, smallest)
                }
            }
            parts.append(text)
        }
        return parts.joined(separator: "; ")
    }
}

/// Build 25, diagnostics only: every touch that lands in the keyboard's whole window, and those that
/// went to something other than the typing screen (a view of iOS's lying over or beside it would take
/// a tap meant for a key, and the typing screen's own counter can't see those). Counts, the class name
/// of the view that got the touch and where it was relative to the typing screen; never a key.
public struct WindowTouches: Equatable, Sendable {
    public private(set) var landings = 0
    public private(set) var elsewhere: [String: Int] = [:]

    public init() {}

    public mutating func landedOnTypingScreen() {
        landings += 1
    }

    /// `view` is a class name ("UIView"); `place` says where ("over the keyboard", "below the keyboard").
    public mutating func landedElsewhere(view: String, place: String) {
        landings += 1
        elsewhere[String(view.prefix(60)) + " " + place, default: 0] += 1
    }

    public var notOnTypingScreen: Int { elsewhere.values.reduce(0, +) }

    /// Nil when nothing landed in the window.
    public var line: String? {
        guard landings > 0 else { return nil }
        var text = "whole window: \(landings) landings, \(notOnTypingScreen) not on the typing screen"
        if !elsewhere.isEmpty {
            // The commonest first; names break ties so the line reads the same every time.
            let kinds = elsewhere.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            text += " (" + kinds.prefix(5).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
                + (kinds.count > 5 ? ", and \(kinds.count - 5) more kinds" : "") + ")"
        }
        return text
    }
}
