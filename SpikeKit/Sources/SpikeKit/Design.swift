import Foundation

/// The redesign's one set of sizes, for the app and the keyboard alike, so gaps and shapes are the same
/// everywhere. Gaps come in these steps only; corners are small, card or fully round; an action pill and a choice
/// have one size each. The key grid keeps Apple's own numbers (`KeyboardLook`), since Apple's layout is locked.
public enum Design {
    public enum Space {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
    }

    public enum Corner {
        public static let small: CGFloat = 8
        public static let card: CGFloat = 12
    }

    /// An action pill's height (Done, Run tap test, Allow, Save…).
    public static let pillHeight: CGFloat = 32
    /// A choice's circle, and the height of a choice whose title is too long for one.
    public static let chip: CGFloat = 44
    /// The smallest area a finger gets for anything tappable.
    public static let minTap: CGFloat = 44
    /// A choice's title gets a circle when at least this much room is left on each side of it.
    public static let circleSpare: CGFloat = 6
    /// The keyboard's text follows the phone's text size up to this many times its usual size (the keyboard's
    /// height is fixed, and iOS's own keys don't grow at all).
    public static let keyboardTextCap: CGFloat = 1.3

    /// Beta 42: how choices of these widths wrap: in as few rows as they need, the rows as even as they can be (six engines
    /// read 3 and 3, not 4 and 2). A choice wider than the room gets a row of its own. The app and the keyboard's settings both
    /// lay their pills out with this.
    public static func rows(widths: [CGFloat], spacing: CGFloat, within room: CGFloat) -> [Range<Int>] {
        guard !widths.isEmpty else { return [] }
        func width(_ row: Range<Int>) -> CGFloat { widths[row].reduce(0, +) + spacing * CGFloat(row.count - 1) }
        func fits(_ row: Range<Int>) -> Bool { row.count == 1 || width(row) <= room }
        // The best way to lay out the first `n`: fewest rows, then the smallest sum of squared widths (which is the evenest).
        var best: [(rows: Int, cost: CGFloat, start: Int)] = [(0, 0, 0)]
        for end in 1...widths.count {
            var found: (rows: Int, cost: CGFloat, start: Int)?
            for start in stride(from: end - 1, through: 0, by: -1) {
                let row = start..<end
                guard fits(row) else { break }
                let wide = width(row)
                let option = (rows: best[start].rows + 1, cost: best[start].cost + wide * wide, start: start)
                if let now = found, (now.rows, now.cost) <= (option.rows, option.cost) { continue }
                found = option
            }
            best.append(found ?? (best[end - 1].rows + 1, best[end - 1].cost, end - 1))
        }
        var rows: [Range<Int>] = [], end = widths.count
        while end > 0 {
            rows.append(best[end].start..<end)
            end = best[end].start
        }
        return rows.reversed()
    }

    /// Whether a title this wide gets a circle.
    public static func fitsInCircle(textWidth: CGFloat) -> Bool {
        textWidth.rounded(.up) <= chip - 2 * circleSpare
    }
}
