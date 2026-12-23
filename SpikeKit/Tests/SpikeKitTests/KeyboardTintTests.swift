import XCTest
@testable import SpikeKit

/// Beta 14: pastel tints over the keys and the background.
final class KeyboardTintTests: XCTestCase {
    func test_noneIsTheDefault_andUnknownNamesFallBackToIt() {
        XCTAssertEqual(KeyboardTint.load(nil), KeyboardTint.none)
        XCTAssertEqual(KeyboardTint.load("teal"), KeyboardTint.none)
        XCTAssertEqual(KeyboardTint.load("lilac"), .lilac)
        XCTAssertEqual(KeyboardTint.allCases.first, KeyboardTint.none, "first in the picker")
        XCTAssertNil(KeyboardTint.none.pastel, "none keeps Apple's greys")
    }

    /// The saved names are what the settings keep: renaming one would lose a saved pick.
    func test_savedNames_areStable() {
        XCTAssertEqual(KeyboardTint.allCases.map(\.rawValue), ["none", "blue", "green", "lilac", "rose", "butter"])
        XCTAssertEqual(SettingsStore.Key.keyTint, "keyboardTint")
        XCTAssertTrue(SettingsStore.keys.contains(SettingsStore.Key.keyTint))
    }

    func test_titles_areUniqueAndShort() {
        let titles = KeyboardTint.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        XCTAssertTrue(titles.allSatisfy { $0.count <= 6 }, "\(titles)")
    }

    /// Pastel: light (every channel well up) and soft (not far from grey), so black letters stay readable on
    /// light keys; and each tint its own colour.
    func test_everyTint_isAPastel_andTheyDiffer() {
        let pastels = KeyboardTint.allCases.compactMap(\.pastel)
        XCTAssertEqual(pastels.count, KeyboardTint.allCases.count - 1)
        for pastel in pastels {
            let channels = [pastel.red, pastel.green, pastel.blue]
            XCTAssertGreaterThanOrEqual(channels.min()!, 0.55, "\(pastel)")
            XCTAssertLessThanOrEqual(channels.max()!, 1)
            XCTAssertGreaterThanOrEqual(channels.max()! - channels.min()!, 0.2, "\(pastel): a colour, not a grey")
            XCTAssertLessThanOrEqual(channels.max()! - channels.min()!, 0.45, "\(pastel): soft, not loud")
        }
        for (index, one) in pastels.enumerated() {
            for other in pastels[(index + 1)...] {
                let apart = abs(one.red - other.red) + abs(one.green - other.green) + abs(one.blue - other.blue)
                XCTAssertGreaterThan(apart, 0.2, "\(one) and \(other) look alike")
            }
        }
    }

    /// The accent (the Accent swipe line and the Send key): the same colour, far stronger than the pastel, and the
    /// Send key's word readable on it (white, black on gold).
    func test_accents_areStrong_andTheirWordsReadable() {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func luminance(_ c: (red: Double, green: Double, blue: Double)) -> Double {
            0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
        }
        for tint in KeyboardTint.allCases {
            for dark in [false, true] {
                let accent = tint.accent(dark: dark)
                let channels = [accent.red, accent.green, accent.blue]
                XCTAssertGreaterThanOrEqual(channels.max()! - channels.min()!, 0.45, "\(tint) dark \(dark): strong")
                let text = tint.onAccentIsDark ? (luminance(accent) + 0.05) / 0.05 : 1.05 / (luminance(accent) + 0.05)
                XCTAssertGreaterThanOrEqual(text, 3, "\(tint) dark \(dark): words on it")
            }
            if let pastel = tint.pastel {
                let accent = tint.accent(dark: false)
                XCTAssertGreaterThan(luminance(pastel) - luminance(accent), 0.25, "\(tint): stands out on its pastel")
            }
        }
    }
}
