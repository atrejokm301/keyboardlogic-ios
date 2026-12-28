import XCTest
@testable import SpikeKit

final class KeyboardLightsTests: XCTestCase {
    func test_default_andUnknownNames_areEdgeLit() {
        XCTAssertEqual(KeyboardLights.standard, .edge)
        XCTAssertEqual(KeyboardLights.load(nil), .edge)
        XCTAssertEqual(KeyboardLights.load("aurora"), .edge)   // Aurora was left out
        XCTAssertEqual(KeyboardLights.load("breathe"), .breathe)
    }

    /// The saved names never change (the phone keeps them).
    func test_savedNames_areStable() {
        XCTAssertEqual(KeyboardLights.allCases.map(\.rawValue), ["edge", "lightBar", "prism", "halo", "breathe",
                                                                 "spectrum", "ripple", "starfield"])
        XCTAssertEqual(KeyboardLights.allCases.map(\.title), ["Edge Lit", "Light Bar", "Prism", "Halo", "Breathe",
                                                              "Spectrum", "Ripple", "Starfield"])
        XCTAssertEqual(KeyboardLights.load("starfield"), .starfield)
        // Beta 48: Underglow is deleted. A phone may still have it saved, and must open on Edge Lit, in the keyboard (`load`)
        // and in the app (which reads the name itself).
        XCTAssertEqual(KeyboardLights.load("underglow"), .edge)
        XCTAssertNil(KeyboardLights(rawValue: "underglow"))
        XCTAssertEqual(KeyboardBackdrop.allCases.map(\.rawValue), ["none", "rgb", "black"])
        XCTAssertEqual(KeyboardBackdrop.allCases.map(\.title), ["None", "RGB", "Black"])
        XCTAssertEqual(KeyboardBackdrop.allCases.filter(\.hasLights), [.rgb, .black])
        // Retired Frost and Glass fall back to None; Beta 28's Dark maps to RGB.
        XCTAssertEqual(KeyboardBackdrop.load(nil), .none)
        XCTAssertEqual(KeyboardBackdrop.load("frost"), .none)
        XCTAssertEqual(KeyboardBackdrop.load("glass"), .none)
        XCTAssertEqual(KeyboardBackdrop.load("dark"), .rgb)
        XCTAssertEqual(KeyboardBackdrop.load("rgb"), .rgb)
        XCTAssertEqual(KeyboardBackdrop.load("black"), .black)
    }

    /// Slow light: never faster than one trip across in 5 s; the breath stays readable.
    func test_light_isSlow_andTheLettersStayReadable() {
        for lights in KeyboardLights.allCases { XCTAssertGreaterThanOrEqual(lights.period, 5, "\(lights)") }
        XCTAssertGreaterThanOrEqual(KeyboardLights.breathPeriod, 4)
        XCTAssertGreaterThanOrEqual(KeyboardLights.breathLow, 0.5)
        // Breathe's darkest letter (violet, lifted toward white, at the bottom of a breath) on a near-black key.
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let key = lin(KeyboardLights.keyGrey)
        for colour in KeyboardLights.wheel {
            let lift = KeyboardLights.letterLift, dim = KeyboardLights.breathLow
            let c = [colour.red, colour.green, colour.blue].map { ($0 + (1 - $0) * lift) * dim + KeyboardLights.keyGrey * (1 - dim) }
            let letter = 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])
            XCTAssertGreaterThanOrEqual((letter + 0.05) / (key + 0.05), 4.5, "\(colour)")
        }
    }

    /// RGB: five strong colours, each a different hue.
    func test_wheel_isStrongColour() {
        XCTAssertEqual(KeyboardLights.wheel.count, 5)
        for colour in KeyboardLights.wheel {
            let channels = [colour.red, colour.green, colour.blue]
            XCTAssertGreaterThanOrEqual(channels.max()! - channels.min()!, 0.6, "\(colour)")
        }
    }

    /// The keys a shade above black; the return key's white word readable on its violet.
    func test_keys_areNearBlack_andReturnReads() {
        XCTAssertLessThanOrEqual(KeyboardLights.keyGrey, 0.1)
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let fill = KeyboardLights.returnFill
        let luminance = 0.2126 * lin(fill.red) + 0.7152 * lin(fill.green) + 0.0722 * lin(fill.blue)
        XCTAssertGreaterThanOrEqual(1.05 / (luminance + 0.05), 4.5)
    }

    /// Beta 19: only Breathe and Spectrum draw the letters (their labels hide); only they lift their colours.
    func test_letterLooks() {
        XCTAssertEqual(KeyboardLights.allCases.filter(\.drawsLetters), [.breathe, .spectrum])
        XCTAssertEqual(KeyboardLights.breathe.lift, KeyboardLights.letterLift)
        XCTAssertEqual(KeyboardLights.spectrum.lift, KeyboardLights.spectrumLift)
        for lights in KeyboardLights.allCases where !lights.drawsLetters { XCTAssertEqual(lights.lift, 0, "\(lights)") }
    }

    /// The wheel's colour at any turn: its own colours at the stops, straight blends between, round and round.
    func test_wheelColour_blendsAndWraps() {
        func same(_ a: (red: Double, green: Double, blue: Double), _ b: (red: Double, green: Double, blue: Double)) -> Bool {
            abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue) < 1e-9
        }
        for (index, colour) in KeyboardLights.wheel.enumerated() {
            XCTAssertTrue(same(KeyboardLights.wheelColour(at: Double(index) / 5), colour), "stop \(index)")
        }
        XCTAssertTrue(same(KeyboardLights.wheelColour(at: 1), KeyboardLights.wheel[0]))
        XCTAssertTrue(same(KeyboardLights.wheelColour(at: 2.3), KeyboardLights.wheelColour(at: 0.3)))
        XCTAssertTrue(same(KeyboardLights.wheelColour(at: -0.2), KeyboardLights.wheelColour(at: 0.8)))
        // Halfway from violet back round to pink.
        let violet = KeyboardLights.wheel[4], pink = KeyboardLights.wheel[0]
        XCTAssertTrue(same(KeyboardLights.wheelColour(at: 0.9),
                           ((violet.red + pink.red) / 2, (violet.green + pink.green) / 2, (violet.blue + pink.blue) / 2)))
    }

    /// Spectrum's letters read on their keys at every point of the wheel, between its colours too (the darkest is
    /// the blend from violet back to pink), and stay nearly the wheel's own colours.
    func test_spectrumLetters_readEverywhere() {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func contrast(_ c: (red: Double, green: Double, blue: Double)) -> Double {
            let letter = 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
            return (letter + 0.05) / (lin(KeyboardLights.keyGrey) + 0.05)
        }
        let turns = (0..<1000).map { Double($0) / 1000 }
        let worst = turns.map { contrast(KeyboardLights.lifted(KeyboardLights.wheelColour(at: $0), by: KeyboardLights.spectrumLift)) }.min()!
        XCTAssertGreaterThanOrEqual(worst, 4.5)
        XCTAssertLessThanOrEqual(KeyboardLights.spectrumLift, 0.15)
        // Why it's lifted at all: unlifted, the violet end of the wheel doesn't read well enough.
        XCTAssertLessThan(turns.map { contrast(KeyboardLights.wheelColour(at: $0)) }.min()!, 4.5)
    }

    /// Beta 29: on white keys (Background RGB in Light Mode), Spectrum and Breathe use `lightWheel` so every hue
    /// and blend around the wheel reads at >= 4.5:1 against white, even at the bottom of Breathe's breath.
    func test_lightModeLetters_readOnWhiteKeysEverywhere() {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func contrastOnWhite(_ c: (red: Double, green: Double, blue: Double)) -> Double {
            let letter = 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
            return 1.05 / (letter + 0.05)
        }
        XCTAssertEqual(KeyboardLights.lightWheel.count, 5)
        for colour in KeyboardLights.lightWheel {
            let channels = [colour.red, colour.green, colour.blue]
            XCTAssertGreaterThanOrEqual(channels.max()! - channels.min()!, 0.5, "\(colour)")
        }
        let turns = (0..<1000).map { Double($0) / 1000 }
        let spectrumWorst = turns.map { contrastOnWhite(KeyboardLights.lightWheelColour(at: $0)) }.min()!
        XCTAssertGreaterThanOrEqual(spectrumWorst, 4.5)
        // Breathe at the bottom of a breath (`breathLow` opacity composited over white 1.0).
        let dim = KeyboardLights.breathLow
        let breatheWorst = turns.map { turn -> Double in
            let shaded = KeyboardLights.shaded(KeyboardLights.lightWheelColour(at: turn), by: KeyboardLights.breathe.lightShade)
            let overWhite = (red: shaded.red * dim + (1 - dim),
                             green: shaded.green * dim + (1 - dim),
                             blue: shaded.blue * dim + (1 - dim))
            return contrastOnWhite(overWhite)
        }.min()!
        XCTAssertGreaterThanOrEqual(breatheWorst, 4.5)
        // Unadjusted `wheel` fails badly on white (amber & green are too bright).
        XCTAssertLessThan(turns.map { contrastOnWhite(KeyboardLights.wheelColour(at: $0)) }.min()!, 2.0)
    }

    /// Round 2's timings: the ring is short and quick (a touch's answer), the stars few and slow.
    func test_roundTwo_isQuietAndShort() {
        XCTAssertTrue((0.5...1.5).contains(KeyboardLights.rippleSeconds))
        XCTAssertTrue((1...3).contains(KeyboardLights.rippleReach))
        XCTAssertLessThanOrEqual(KeyboardLights.rippleStillSeconds, KeyboardLights.rippleSeconds)
        XCTAssertTrue((2...4).contains(KeyboardLights.starCount))
        XCTAssertGreaterThanOrEqual(KeyboardLights.starSeconds, 1.5)
        XCTAssertGreaterThanOrEqual(KeyboardLights.starRestMost, 0)
    }
}
