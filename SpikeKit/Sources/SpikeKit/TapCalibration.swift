import CoreGraphics
import Foundation

/// The tap habit from a finished tap test: how far below (or above) the centre the taps land, and how
/// far sideways on each half of the keyboard (each thumb leans its own way, so one average for both
/// would cancel out). Typing then moves each tap back by that much before finding the key. Only these
/// averages are kept, never a tap.
public struct TapCalibration: Codable, Equatable, Sendable {
    /// In key heights; + means taps land low.
    public let dy: Double
    /// In key widths; + means taps land to the right. For keys on the left and right halves.
    public let dxLeft: Double
    public let dxRight: Double
    /// Letter taps the averages came from.
    public let taps: Int

    /// Fewer letter taps than this don't make a calibration.
    public static let minimumTaps = 30
    /// No correction moves a tap more than this share of a key.
    public static let maximumShift = 0.35

    public init(dy: Double, dxLeft: Double, dxRight: Double, taps: Int) {
        self.dy = dy
        self.dxLeft = dxLeft
        self.dxRight = dxRight
        self.taps = taps
    }

    /// From a tap test's records: letter keys only, and only taps aimed at the key (not wild). Nil if
    /// there are too few.
    public init?(records: [TapRecord], viewWidth: Double) {
        let letters = records.filter { $0.expected.count == 1 && $0.expected.first?.isLetter == true && !$0.isWild }
        guard letters.count >= Self.minimumTaps else { return nil }
        func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
        let left = letters.filter { $0.keyX + $0.keyWidth / 2 < viewWidth / 2 }
        let right = letters.filter { $0.keyX + $0.keyWidth / 2 >= viewWidth / 2 }
        self.init(dy: mean(letters.map(\.dy)), dxLeft: mean(left.map(\.dx)), dxRight: mean(right.map(\.dx)),
                  taps: letters.count)
    }

    /// The tap moved back by the habit. Taps on the bar stay where they are, and a tap on the keys is
    /// never moved off them (onto the bar or out of the view).
    public func corrected(_ point: CGPoint, in metrics: KeyboardMetrics) -> CGPoint {
        guard point.y >= metrics.touchTop else { return point }
        let clamp = { (value: Double) in min(max(value, -Self.maximumShift), Self.maximumShift) }
        let dx = clamp(point.x < metrics.width / 2 ? dxLeft : dxRight)
        let x = point.x - CGFloat(dx) * metrics.unit
        let y = point.y - CGFloat(clamp(dy)) * metrics.keyHeight
        return CGPoint(x: min(max(x, 0), metrics.width),
                       y: min(max(y, metrics.touchTop), metrics.totalHeight))
    }

    /// One plain sentence for the settings screen.
    public var summary: String {
        func percent(_ value: Double) -> Int { Int((abs(value) * 100).rounded()) }
        let vertical = percent(dy) == 0 ? "centred up and down" : "\(percent(dy))% of a key too \(dy > 0 ? "low" : "high")"
        return "On: taps land \(vertical), so they're moved back (\(taps) taps measured)."
    }

    // MARK: Saved per key size and keyboard width, in the keyboard's own settings

    /// The keyboard's width on an iPhone 17 Pro Max held upright. Habits saved before build 13 have no width in their
    /// name, and count for this one.
    public static let firstWidth = 440

    /// Build 29: split keys (`splitKeyWidth`, the letter keys' width there) keep their own habit, apart
    /// from the whole keys at the same width: the keys are elsewhere and reached another way.
    static func key(for size: KeySize, width: CGFloat, splitKeyWidth: Int? = nil) -> String {
        "tapCalibration.size\(size.rawValue).w\(Int(width.rounded()))" + (splitKeyWidth.map { ".split\($0)" } ?? "")
    }

    static func keyBeforeBuild13(for size: KeySize) -> String { "tapCalibration.size\(size.rawValue)" }

    /// The habit measured at this key size on a keyboard this wide. Each width has its own (build 13, for
    /// the iPhone Duo): its two screens are held and reached differently, and a habit counted in key
    /// widths on the outer one (40-pt keys) would be stretched over the inner one's 88-pt keys.
    public static func load(for size: KeySize, width: CGFloat, splitKeyWidth: Int? = nil,
                            from defaults: UserDefaults) -> TapCalibration? {
        let data = defaults.data(forKey: key(for: size, width: width, splitKeyWidth: splitKeyWidth))
            ?? (Int(width.rounded()) == firstWidth && splitKeyWidth == nil
                ? defaults.data(forKey: keyBeforeBuild13(for: size)) : nil)
        return data.flatMap { try? JSONDecoder().decode(TapCalibration.self, from: $0) }
    }

    public func save(for size: KeySize, width: CGFloat, splitKeyWidth: Int? = nil, to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key(for: size, width: width, splitKeyWidth: splitKeyWidth))
    }

    public static func reset(for size: KeySize, width: CGFloat, splitKeyWidth: Int? = nil, in defaults: UserDefaults) {
        defaults.removeObject(forKey: key(for: size, width: width, splitKeyWidth: splitKeyWidth))
        if Int(width.rounded()) == firstWidth, splitKeyWidth == nil {
            defaults.removeObject(forKey: keyBeforeBuild13(for: size))
        }
    }
}
