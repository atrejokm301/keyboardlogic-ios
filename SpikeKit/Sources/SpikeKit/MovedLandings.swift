import CoreGraphics
import Foundation

/// Landings iOS reports somewhere else than where the finger came down, put back.
///
/// On an iPhone Duo, iOS 27.3 sometimes keeps the outer screen's size for a keyboard opened on the inner screen, until
/// the phone is folded. Every finger landing past that narrower screen's edge is then reported AT the edge, while its
/// moves and its lift are right: a tap on "o" looked like a swipe from the middle of the keyboard to "o".
///
/// In the simulator, in the real keyboard too, UIKit asks which view is under a new finger twice, both times in the
/// landing's own event: first about the place it came down, then about the place it moved that to. So the first question
/// says where the finger really is. Whether a phone asks the same way, the log's "put back" shows. Where iOS asks
/// nothing about that place, `landed` says `unknown` for a finger by the edge, and its first move tells.
///
/// Bookkeeping on points and times only, tested on the Mac; the typing screen feeds it from `hitTest` and
/// `touchesBegan`. Points are in the keyboard's own coordinates, and `edge` is the x where the screen ends there.
public struct MovedLandings: Sendable {
    public enum Landing: Equatable, Sendable {
        /// iOS left it where it was.
        case asReported
        /// iOS moved it: it came down here.
        case cameDown(CGPoint)
        /// By the edge, and nothing says from where.
        case unknown
    }

    /// How far before the edge a landing may have been moved to. iOS uses the screen's last pixel (439.67 of 440 pt in
    /// the simulator); on the phone that is known only from the drawn lines, to a few points. Fingers do come down there
    /// too, so when iOS asked about no place past the edge, only this strip is in doubt.
    static let reach: CGFloat = 10
    /// When it did ask: far more than needed, yet hardly ever the other hand's finger, landing in the same event.
    static let wideReach: CGFloat = 40

    private var time: TimeInterval = -1
    /// The places past the edge iOS asked about in this event, and where it moved each to (nil: not asked yet).
    private var past: [(real: CGPoint, moved: CGPoint?)] = []
    /// The places by the edge it asked about in this event that are no other finger's.
    private var own: [CGPoint] = []
    /// iOS has asked about a finger's place past the edge and then reported that finger by the edge. From then on it's
    /// taken to start with the true place whenever it asks about a finger.
    private var startsWithTheTruth = false

    public init() {}

    /// iOS asks which view is at `point`, for the event at `time`. Where the finger really is, when `point` is a place
    /// iOS moved a landing to; nil to answer about `point` itself.
    public mutating func asked(about point: CGPoint, at time: TimeInterval, edge: CGFloat) -> CGPoint? {
        if time != self.time {
            self.time = time
            past = []
            own = []
        }
        if Self.isPast(point, edge) {
            if !past.contains(where: { $0.real == point }) { past.append((point, nil)) }
            return nil
        }
        guard point.x >= edge - Self.wideReach else { return nil }
        // In the simulator a landing moves sideways only, and fingers landing in one event are asked about in turn.
        if let index = past.firstIndex(where: { $0.moved == nil && Self.sameHeight($0.real, point) }) {
            past[index].moved = point
            return past[index].real
        }
        if let place = past.last(where: { $0.moved.map { Self.same($0, point) } ?? false }) { return place.real }
        own.append(point)
        return nil
    }

    /// The keys' code got a finger that landed, as reported, at `point`.
    public mutating func landed(at point: CGPoint, time: TimeInterval, edge: CGFloat) -> Landing {
        guard !Self.isPast(point, edge), point.x >= edge - Self.wideReach else { return .asReported }
        let thisEvent = time == self.time
        let places = !thisEvent ? [] : past.filter { place in
            Self.sameHeight(place.real, point) && place.moved.map { Self.same($0, point) } ?? true
        }
        switch places.count {
        case 1:
            startsWithTheTruth = true
            return .cameDown(places[0].real)
        case 0:
            guard point.x >= edge - Self.reach else { return .asReported }
            // Fingers do come down here too: this one did when it's all iOS asked about it.
            return startsWithTheTruth && thisEvent && own.contains { Self.same($0, point) } ? .asReported : .unknown
        default:
            return .unknown   // fingers moved to one spot in one event: here they can't be told apart
        }
    }

    private static func isPast(_ point: CGPoint, _ edge: CGFloat) -> Bool { point.x > edge + 0.5 }
    /// In the simulator iOS rounds a landing's height down to a pixel as it moves it.
    private static func sameHeight(_ one: CGPoint, _ other: CGPoint) -> Bool { abs(one.y - other.y) <= 0.5 }
    private static func same(_ one: CGPoint, _ other: CGPoint) -> Bool { sameHeight(one, other) && abs(one.x - other.x) <= 0.5 }
}
