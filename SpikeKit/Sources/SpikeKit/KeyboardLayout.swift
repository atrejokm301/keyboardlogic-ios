import CoreGraphics
import Foundation

/// Which set of keys is showing.
public enum KeyboardPage: String, Codable, CaseIterable, Sendable {
    case letters, numbers, symbols
}

/// What a key does when it's tapped.
public enum KeyKind: Equatable, Sendable {
    case character(String)
    case space
    case returnKey
    case shift
    case delete
    case page(KeyboardPage)
    case globe
    /// Beta 55: puts the keyboard away. Acts only when its finger lifts, never through rollover. It has the emoji key's old
    /// place; the emoji come from holding return.
    case hide
}

/// One key placed on the keyboard. Frames are in the typing view's coordinates (the bar included).
public struct LaidOutKey: Equatable {
    public let id: String
    public let kind: KeyKind
    public let frame: CGRect
    public let row: Int

    public var isCharacter: Bool {
        if case .character = kind { return true }
        return false
    }
}

/// The five key sizes to pick from. Size 2 is Apple's: 45-pt keys, measured from screenshots of
/// Apple's keyboard on an iPhone 17 Pro Max.
public enum KeySize: Int, CaseIterable, Codable, Sendable {
    case one = 1, two, three, four, five

    public static let standard: KeySize = .two

    /// 41, 45, 49, 53 or 57 points.
    public var keyHeight: CGFloat { CGFloat(37 + rawValue * 4) }
}

/// Build 29: the keys in two halves at the keyboard's sides, for both thumbs, like the iPad's split
/// keyboard. The halves are the whole keyboard cut between t|y, g|h, v|b and through the space bar, with
/// room added between them. Only on a keyboard at least `KeyboardMetrics.splitMinimumWidth` wide (the
/// iPhone Duo's inner screen: iOS gives this keyboard 655 pt of it upright and 801 sideways); on a narrower
/// one (the outer screen, any other iPhone) the keys stay whole whatever is picked.
public enum SplitKeys: String, CaseIterable, Codable, Sendable {
    case off, small, big

    public var title: String {
        switch self {
        case .off: return "Off"
        case .small: return "Small keys"
        case .big: return "Big keys"
        }
    }

    /// Width of a letter key in the halves: small is the outer screen's (Apple's 39.9 pt there), big 48.
    public var keyWidth: CGFloat? {
        switch self {
        case .off: return nil
        case .small: return 40
        case .big: return 48
        }
    }

    /// Beta 38: what the bar's button changes this to: whole keys when split; when whole, halves again in the
    /// size used last (small if never split).
    public func toggled(lastSize: SplitKeys?) -> SplitKeys {
        guard self == .off else { return .off }
        guard let lastSize, lastSize != .off else { return .small }
        return lastSize
    }
}

/// Spacing of the typing screen, measured from Apple's keyboard on a 440-pt-wide iPhone (2026-12-03):
/// 6.5 pt at the sides, 6 pt between keys, 11 pt between rows, and 53 pt from the top to the first row
/// for the suggestion bar. These follow Apple rather than the 8-pt grid, because matching Apple's
/// keyboard is the point. Below the bottom row: 7 pt (build 11; 4 before), which puts the row where
/// Apple's sits above iOS's globe and mic (measured 2026-12-04: 29 pt from the row to the globe on
/// Apple's keyboard, 26 on build 10's), and gives the bottom row 3 more points to catch a low tap.
public struct KeyboardMetrics: Equatable {
    public var width: CGFloat
    public var keyHeight: CGFloat
    public var barHeight: CGFloat
    public var rowGap: CGFloat
    public var topPadding: CGFloat = 0
    public var bottomPadding: CGFloat = 7
    /// Build 10's padding below the bottom row: taps lower than this were outside its keyboard.
    public static let build10BottomPadding: CGFloat = 4
    public var sideInset: CGFloat = KeyboardMetrics.standardSideInset
    public var keyGap: CGFloat = 6
    /// Build 29: room added between the two halves of a split keyboard; 0 when the keys are whole.
    public var splitGap: CGFloat = 0

    public init(width: CGFloat, keyHeight: CGFloat, barHeight: CGFloat = 53, rowGap: CGFloat = 11) {
        self.width = width
        self.keyHeight = keyHeight
        self.barHeight = barHeight
        self.rowGap = rowGap
    }

    /// Apple's margin at each side of its own keyboard, which spans the whole screen.
    public static let standardSideInset: CGFloat = 6.5
    /// iOS can take this much off each side of a keyboard that isn't Apple's and still mean the same
    /// keyboard: the iPhone Duo's outer screen takes 7 pt. More than this is another kind of keyboard
    /// (the Duo's inner screen held sideways: 75 pt a side), where Apple's keys weren't measured.
    public static let mostTakenAtEachSide: CGFloat = 9

    /// Build 29: the keys split only on a keyboard at least this wide (the Duo's inner screen).
    public static let splitMinimumWidth: CGFloat = 600
    /// At least this much room between the halves: past it, the keys get narrower instead.
    public static let splitMinimumGap: CGFloat = 100
    /// Split, the halves go out to the keyboard's sides. On the Duo's inner screen iOS keeps 75 pt at each
    /// side of a keyboard that isn't Apple's, so Apple's 6.5-pt margin from the screen's edge is there
    /// already: 2 pt is left, so the keys' corners aren't cut.
    public static let splitSideInset: CGFloat = 2

    /// On an iPhone held sideways (compact height) keys stay at most 36 pt, so the keyboard doesn't
    /// cover the whole app.
    ///
    /// `screenWidth` (build 22): the width of the screen the keyboard is on, where Apple's own keyboard
    /// spans it. On the iPhone Duo's outer screen iOS gives a keyboard that isn't Apple's 452 of the 466
    /// pt, while Apple's keeps all 466 (measured 2026-12-09 on a Duo simulator: 39.9-pt keys, 6 pt
    /// between them, 6.5 pt at the sides, 45 pt tall, 11 pt between rows). What iOS already took at each
    /// side comes off our own margin, so the keys are as wide as Apple's (39.8 pt, 38.5 before) and sit
    /// where Apple's sit. Without it, or on a phone that gives the keyboard the whole width, nothing
    /// changes.
    ///
    /// `split` (build 29): on a keyboard at least `splitMinimumWidth` wide and not on a low screen (an
    /// iPhone held sideways, which iOS may give 800 pt too; the Duo's inner screen is never low), letter keys of the picked
    /// width (narrower if the halves would come closer than `splitMinimumGap`), the halves at the sides
    /// and the rest of the width between them. Off, or narrower, nothing changes.
    public static func forSize(_ size: KeySize, width: CGFloat, compactHeight: Bool,
                               screenWidth: CGFloat? = nil, split: SplitKeys = .off) -> KeyboardMetrics {
        var metrics = compactHeight
            ? KeyboardMetrics(width: width, keyHeight: min(size.keyHeight, 36), barHeight: 40, rowGap: 8)
            : KeyboardMetrics(width: width, keyHeight: size.keyHeight)
        metrics.sideInset = sideInset(width: width, screenWidth: screenWidth)
        if let keyWidth = split.keyWidth, canSplit(width: width, compactHeight: compactHeight) {
            metrics.sideInset = splitSideInset
            let room = width - 2 * metrics.sideInset - 9 * metrics.keyGap
            let unit = min(keyWidth, (room - splitMinimumGap) / 10)
            metrics.splitGap = room - 10 * unit
        }
        return metrics
    }

    /// The keys can be in two halves on a keyboard this wide (beta 38: the bar's split button shows only here).
    public static func canSplit(width: CGFloat, compactHeight: Bool) -> Bool {
        width >= splitMinimumWidth && !compactHeight
    }

    /// Build 29: the keys are in two halves.
    public var isSplit: Bool { splitGap > 0 }
    /// How far into the room between the halves a key still takes a touch: half a key, the most a touch
    /// beside a key ever gets between two keys or at the edges. Further in, a touch types nothing.
    public var splitReach: CGFloat { pitch / 2 }
    /// Name of the key layout for things kept per layout (the tap fix): the letter keys' width when split,
    /// nil when whole.
    public var splitKeyWidth: Int? { isSplit ? Int(unit.rounded()) : nil }

    /// Our own margin at each side: Apple's 6.5 pt, less what iOS took off that side already.
    public static func sideInset(width: CGFloat, screenWidth: CGFloat?) -> CGFloat {
        guard let screenWidth else { return standardSideInset }
        let taken = (screenWidth - width) / 2
        guard taken > 0, taken <= mostTakenAtEachSide else { return standardSideInset }
        return max(0, standardSideInset - taken)
    }

    public var keysTop: CGFloat { barHeight + topPadding }
    /// Where the top row's touch area starts: half a row gap above its keys, as between rows. Above
    /// this line a touch belongs to the bar.
    public var touchTop: CGFloat { max(0, keysTop - rowGap / 2) }
    public var totalHeight: CGFloat { keysTop + 4 * keyHeight + 3 * rowGap + bottomPadding }
    /// Width of one letter key: ten of them and nine gaps fill a row (with the room between the halves,
    /// when split).
    public var unit: CGFloat { max(1, (width - 2 * sideInset - 9 * keyGap - splitGap) / 10) }
    /// From one letter key to the next.
    public var pitch: CGFloat { unit + keyGap }

    public func rowTop(_ row: Int) -> CGFloat { keysTop + CGFloat(row) * (keyHeight + rowGap) }

    /// Where a touch landed, for the log's edge counts (counts only, never which key).
    public func zone(of point: CGPoint) -> TouchZone {
        if point.y < touchTop { return .bar }
        if point.y < keysTop { return .aboveTopRow }
        let bottomOfKeys = rowTop(3) + keyHeight
        if point.y <= bottomOfKeys { return .keys }
        return point.y > bottomOfKeys + Self.build10BottomPadding ? .underBottomRowNew : .underBottomRow
    }
}

/// Where a touch landed on the typing screen.
public enum TouchZone: Equatable, Sendable {
    /// The suggestion bar's strip: no key there.
    case bar
    /// Just above the top row's keys, still in its touch area.
    case aboveTopRow
    /// On a row of keys, or in a gap between rows.
    case keys
    /// Under the bottom row's keys, in the part build 10 already had.
    case underBottomRow
    /// Under the bottom row, lower than build 10's keyboard reached: a tap build 10 couldn't see.
    case underBottomRowNew
}

/// Apple's iPhone keyboard layout (portrait), as frames, plus where pop-ups go. Pure geometry, so it
/// can be tested on the Mac.
public struct KeyboardLayout {
    public let page: KeyboardPage
    public let metrics: KeyboardMetrics
    /// A globe between 123 and the hide key. Since beta 47 the keyboard never asks for it (see `build`).
    public let showsGlobe: Bool
    public let keys: [LaidOutKey]

    /// Beta 47: how much of the bottom row return takes, in letter keys with their gaps; Apple's takes 2.5. At 1.5 it begins
    /// where m ends, a little wider than delete above it (62.7 pt on the folded Duo, 108.5 before), and the space bar gets the
    /// rest.
    static let returnKeys: CGFloat = 1.5

    static let letterRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    static let numberRows = ["1234567890", "-/:;()$&@\"", ".,?!'"]
    static let symbolRows = ["[]{}#%^*+=", "_\\|~<>€£¥•", ".,?!'"]

    public init(page: KeyboardPage, metrics: KeyboardMetrics, showsGlobe: Bool) {
        self.page = page
        self.metrics = metrics
        self.showsGlobe = showsGlobe
        keys = metrics.isSplit ? Self.split(page: page, metrics: metrics, showsGlobe: showsGlobe)
                               : Self.build(page: page, metrics: metrics, showsGlobe: showsGlobe)
    }

    public func key(id: String) -> LaidOutKey? {
        keys.first { $0.id == id }
    }

    private static func build(page: KeyboardPage, metrics m: KeyboardMetrics, showsGlobe: Bool) -> [LaidOutKey] {
        let unit = m.unit
        let gap = m.keyGap
        // Apple's proportions: shift and delete are 1.5 keys less a wider gap.
        let wide = 1.5 * m.pitch - 2.5 * gap
        var keys: [LaidOutKey] = []
        func add(_ id: String, _ kind: KeyKind, x: CGFloat, width: CGFloat, row: Int) {
            keys.append(LaidOutKey(id: id, kind: kind,
                                   frame: CGRect(x: x, y: m.rowTop(row), width: width, height: m.keyHeight), row: row))
        }
        func addCharacters(_ characters: String, row: Int, startX: CGFloat, width: CGFloat) {
            var x = startX
            for character in characters {
                add(String(character), .character(String(character)), x: x, width: width, row: row)
                x += width + gap
            }
        }
        func centredStart(count: Int) -> CGFloat {
            (m.width - (CGFloat(count) * unit + CGFloat(count - 1) * gap)) / 2
        }

        let rows = page == .letters ? letterRows : (page == .numbers ? numberRows : symbolRows)
        // Rows 0 and 1: ten keys edge to edge; the letters page has nine in row 1, centred.
        addCharacters(rows[0], row: 0, startX: m.sideInset, width: unit)
        addCharacters(rows[1], row: 1, startX: centredStart(count: rows[1].count), width: unit)

        // Row 2: a wide key at each end.
        switch page {
        case .letters: add("shift", .shift, x: m.sideInset, width: wide, row: 2)
        case .numbers: add("page-symbols", .page(.symbols), x: m.sideInset, width: wide, row: 2)
        case .symbols: add("page-numbers", .page(.numbers), x: m.sideInset, width: wide, row: 2)
        }
        if page == .letters {
            addCharacters(rows[2], row: 2, startX: centredStart(count: rows[2].count), width: unit)
        } else {
            let count = CGFloat(rows[2].count)
            let outerGap = 2 * gap
            let width = (m.width - 2 * m.sideInset - 2 * wide - 2 * outerGap - (count - 1) * gap) / count
            addCharacters(rows[2], row: 2, startX: m.sideInset + wide + outerGap, width: width)
        }
        add("delete", .delete, x: m.width - m.sideInset - wide, width: wide, row: 2)

        // Row 3: 123 and the hide key (beta 55; the emoji key before) where Apple's 123 and emoji are, so the space bar starts
        // under x. Since beta 47 it runs on to the end of m, and return has what's left. The same on every page. With a globe
        // (not since beta 47: the emoji key beside it was too easy to hit) the space bar starts at c.
        let toSpace = (showsGlobe ? 3.5 : 2.5) * m.pitch   // from the side inset to x (to c with a globe)
        let spaceStart = m.sideInset + toSpace
        let spaceEnd = m.width - m.sideInset - returnKeys * m.pitch
        var left: [(String, KeyKind)] = [page == .letters ? ("page-numbers", .page(.numbers))
                                                          : ("page-letters", .page(.letters))]
        if showsGlobe { left.append(("globe", .globe)) }
        left.append(("hide", .hide))
        let leftWidth = (spaceStart - gap - m.sideInset - CGFloat(left.count - 1) * gap) / CGFloat(left.count)
        for (index, (id, kind)) in left.enumerated() {
            add(id, kind, x: m.sideInset + CGFloat(index) * (leftWidth + gap), width: leftWidth, row: 3)
        }
        add("space", .space, x: spaceStart, width: spaceEnd - spaceStart, row: 3)
        add("return", .returnKey, x: spaceEnd + gap, width: m.width - m.sideInset - spaceEnd - gap, row: 3)
        return keys
    }

    /// Build 29: the whole keyboard, as wide as the two halves together, cut in two. Keys right of its
    /// middle move right by the room between the halves; the middle row's g and the bottom letter row's
    /// v sit on the middle and stay left (asdfg | hjkl, zxcv | bnm, as on the iPad). The space bar is cut
    /// where g and v end, so the left space bar ends under them and the right one starts under h and b.
    private static func split(page: KeyboardPage, metrics m: KeyboardMetrics, showsGlobe: Bool) -> [LaidOutKey] {
        var whole = m
        whole.width = m.width - m.splitGap
        whole.splitGap = 0
        let middle = whole.width / 2
        let cut = middle + whole.unit / 2
        var keys: [LaidOutKey] = []
        for key in build(page: page, metrics: whole, showsGlobe: showsGlobe) {
            let frame = key.frame
            if key.kind == .space, frame.minX < cut, frame.maxX > cut + whole.keyGap {
                keys.append(LaidOutKey(id: key.id, kind: .space,
                                       frame: CGRect(x: frame.minX, y: frame.minY, width: cut - frame.minX,
                                                     height: frame.height), row: key.row))
                keys.append(LaidOutKey(id: splitSpaceID, kind: .space,
                                       frame: CGRect(x: cut + whole.keyGap + m.splitGap, y: frame.minY,
                                                     width: frame.maxX - cut - whole.keyGap, height: frame.height),
                                       row: key.row))
            } else if frame.midX > middle + 0.5 {
                keys.append(LaidOutKey(id: key.id, kind: key.kind, frame: frame.offsetBy(dx: m.splitGap, dy: 0),
                                       row: key.row))
            } else {
                keys.append(key)
            }
        }
        return keys
    }

    /// The right half's space bar (the left one keeps "space").
    public static let splitSpaceID = "space-right"

    // MARK: Which key a touch means

    /// Rows are horizontal bands split halfway through the gaps between them; inside a row the
    /// nearest key wins. So a tap in a gap, just above the top row or at an edge still types a key:
    /// there are no dead zones. Nil above `touchTop` (the bar's touch area) or outside the view.
    public func key(at point: CGPoint) -> LaidOutKey? {
        let m = metrics
        guard point.y >= m.touchTop, point.y <= m.totalHeight, point.x >= 0, point.x <= m.width else { return nil }
        let row = self.row(at: point.y)
        guard let nearest = nearestKey(to: point.x, row: row) else { return nil }
        guard Self.staysInItself(nearest.kind) else { return nearest }
        if let space = keys.first(where: { $0.kind == .space && touchArea(for: $0).contains(point) }) { return space }
        return point.y < nearest.frame.minY ? nearestKey(to: point.x, row: row - 1) : nearest
    }

    /// Beta 47: return and the key after 123 (hide; the emoji key then) take only what lands on them, the two easiest to hit by
    /// mistake: the gap beside them is the space bar's, the one above them the upper row's (over return that's delete's). A return
    /// by mistake can send a message; one that just misses costs a second tap.
    private static func staysInItself(_ kind: KeyKind) -> Bool { kind == .returnKey || kind == .hide }

    /// The row's key nearest to `x`. Build 29: between the halves, past a key's reach, none (a touch there types nothing).
    private func nearestKey(to x: CGFloat, row: Int) -> LaidOutKey? {
        let inRow = keys.filter { $0.row == row }
        guard let nearest = inRow.min(by: { Self.horizontalDistance(x, $0.frame) < Self.horizontalDistance(x, $1.frame) }),
              !isBetweenHalves(x, nearest: nearest, inRow: inRow) else { return nil }
        return nearest
    }

    /// Build 29: a touch on the keys that lands in the room between a split keyboard's halves, further
    /// than `splitReach` from any key: it types nothing. Always false when the keys are whole.
    public func isBetweenHalves(_ point: CGPoint) -> Bool {
        let m = metrics
        guard m.isSplit, point.y >= m.touchTop, point.y <= m.totalHeight, point.x >= 0, point.x <= m.width else {
            return false
        }
        let inRow = keys.filter { $0.row == row(at: point.y) }
        guard let nearest = inRow.min(by: {
            Self.horizontalDistance(point.x, $0.frame) < Self.horizontalDistance(point.x, $1.frame)
        }) else { return false }
        return isBetweenHalves(point.x, nearest: nearest, inRow: inRow)
    }

    /// Past the nearest key's reach, and between two keys of the row (beside the row's first or last key
    /// a touch still means that key, as on the whole keyboard).
    private func isBetweenHalves(_ x: CGFloat, nearest: LaidOutKey, inRow: [LaidOutKey]) -> Bool {
        guard metrics.isSplit, let first = inRow.first, let last = inRow.last else { return false }
        return x > first.frame.maxX && x < last.frame.minX
            && Self.horizontalDistance(x, nearest.frame) > metrics.splitReach
    }

    /// Rows are horizontal bands split halfway through the gaps between them.
    func row(at y: CGFloat) -> Int {
        let m = metrics
        for candidate in 0..<3 where y < m.rowTop(candidate) + m.keyHeight + m.rowGap / 2 {
            return candidate
        }
        return 3
    }

    /// The key a finger means: the one at its aimed point (after the tap fix), except the globe. The
    /// globe's button covers the globe's touch area for the measured point, so a tap the fix moves onto
    /// the globe means the key the finger actually touched (the globe key itself does nothing).
    public func key(touched raw: CGPoint, aimed point: CGPoint) -> LaidOutKey? {
        let found = key(at: point)
        return found?.kind == .globe ? key(at: raw) : found
    }

    /// Where a touch means this key, by the same rule as `key(at:)`: its row's band (split halfway
    /// through the gaps between rows; the top row's starts at `touchTop`, the bottom row's runs to the
    /// bottom), and sideways halfway through the gaps to its neighbours (to the view's edges for the
    /// first and last). The globe's button covers this, so no tap near the globe is lost. Split (build 29),
    /// a key beside the room between the halves reaches `splitReach` into it. Beta 47: return and the hide key end where they're
    /// drawn, toward the space bar and the row above (whose keys' areas leave out the strip they get there).
    public func touchArea(for key: LaidOutKey) -> CGRect {
        let m = metrics
        let row = keys.filter { $0.row == key.row }
        guard let index = row.firstIndex(where: { $0.id == key.id }) else { return key.frame }
        let reach = m.isSplit ? m.splitReach : .greatestFiniteMagnitude
        func border(_ a: LaidOutKey, _ b: LaidOutKey) -> CGFloat {
            if a.kind == .space, Self.staysInItself(b.kind) { return b.frame.minX }
            if b.kind == .space, Self.staysInItself(a.kind) { return a.frame.maxX }
            return (a.frame.maxX + b.frame.minX) / 2
        }
        let left = index > 0 ? max(border(row[index - 1], key), key.frame.minX - reach) : 0
        let right = index + 1 < row.count ? min(border(key, row[index + 1]), key.frame.maxX + reach) : m.width
        let top = key.row == 0 ? m.touchTop : Self.staysInItself(key.kind) ? key.frame.minY : m.rowTop(key.row) - m.rowGap / 2
        let bottom = key.row == 3 ? m.totalHeight : m.rowTop(key.row) + m.keyHeight + m.rowGap / 2
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func horizontalDistance(_ x: CGFloat, _ frame: CGRect) -> CGFloat {
        if x < frame.minX { return frame.minX - x }
        if x > frame.maxX { return x - frame.maxX }
        return 0
    }

    // MARK: Pop-ups

    /// The enlarged character shown while a key is down. It covers the top of the key and rises
    /// above it, but stays inside the view: Apple's keyboard guide says a keyboard can't draw above
    /// its own top edge, so the bar above the keys gives it room.
    public func popupFrame(for key: LaidOutKey) -> CGRect {
        let width = max(key.frame.width * 1.4, key.frame.width + 12)
        let height = metrics.keyHeight * 1.2
        let frame = CGRect(x: key.frame.midX - width / 2, y: key.frame.minY + metrics.keyHeight * 0.3 - height,
                           width: width, height: height)
        return keptInside(frame)
    }

    /// Cells of the accent menu (hold a key). `cells[0]` sits over the key, so letting go without
    /// moving types the first variant (the Spanish one). The menu grows to the right from keys on the
    /// left half and to the left from keys on the right half, and stays inside the view.
    public func variantCells(for key: LaidOutKey, count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        guard count <= Self.mostInOneRow else { return variantRows(for: key, count: count) }
        let cellWidth = max(key.frame.width, 32)
        let cellHeight = min(metrics.keyHeight, 48)
        let total = CGFloat(count) * cellWidth
        let growsLeft = key.frame.midX > metrics.width / 2
        var minX = growsLeft ? key.frame.midX + cellWidth / 2 - total : key.frame.midX - cellWidth / 2
        minX = min(max(minX, Self.edge), metrics.width - Self.edge - total)
        let y = max(Self.edge, key.frame.minY + metrics.keyHeight * 0.25 - cellHeight)
        return (0..<count).map { index in
            let slot = growsLeft ? count - 1 - index : index
            return CGRect(x: minX + CGFloat(slot) * cellWidth, y: y, width: cellWidth, height: cellHeight)
        }
    }

    /// A longer menu gets two rows (beta 52: m has ten).
    static let mostInOneRow = 8

    /// Beta 52: two rows. The first variant is over the key, in the middle of the lower row; the next ones stand to its right,
    /// then the ones after them to its left, and the rest fill the upper row from left to right. So none is further than two
    /// cells across and one up (of ten), where one row would go off the screen.
    private func variantRows(for key: LaidOutKey, count: Int) -> [CGRect] {
        let side = ((count + 1) / 2) / 2, columns = 2 * side + 1
        // (No wider than on the folded Duo's keys, about: on its inner screen a slide would be long, and the menu wouldn't fit around m.)
        let width = min(max(key.frame.width, 32), 48), height = min(metrics.keyHeight, 48)
        let total = CGFloat(columns) * width
        let minX = min(max(key.frame.midX - total / 2, Self.edge), metrics.width - Self.edge - total)
        let lower = max(Self.edge + height, key.frame.minY + metrics.keyHeight * 0.25 - height)
        return (0..<count).map { index in
            let column: Int
            switch index {
            case 0...side: column = side + index
            case ..<columns: column = 2 * side - index
            default: column = index - columns
            }
            return CGRect(x: minX + CGFloat(column) * width, y: index < columns ? lower : lower - height, width: width, height: height)
        }
    }

    /// The variant under the finger: the cell whose centre is nearest across. In two rows the finger counts from where it was
    /// when the menu opened (`openedAt`), as if it had been on the first one: the next is always the same slide away,
    /// wherever on the key it landed, and half a cell up is the upper row (the menu stands above the key: pointing at that
    /// row would mean going up two).
    public static func variantIndex(at point: CGPoint, openedAt: CGPoint, cells: [CGRect]) -> Int? {
        guard let first = cells.first else { return nil }
        let twoRows = cells.contains { $0.minY < first.minY }
        let isUp = twoRows && openedAt.y - point.y > first.height / 2
        let x = twoRows ? first.midX + point.x - openedAt.x : point.x
        return cells.indices.filter { (cells[$0].minY < first.minY) == isUp }.min { abs(cells[$0].midX - x) < abs(cells[$1].midX - x) }
    }

    static let edge: CGFloat = 2

    private func keptInside(_ frame: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = min(max(frame.minX, Self.edge), metrics.width - Self.edge - frame.width)
        frame.origin.y = max(frame.minY, Self.edge)
        return frame
    }
}
