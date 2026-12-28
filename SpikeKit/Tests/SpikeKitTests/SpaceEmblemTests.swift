import XCTest
@testable import SpikeKit

final class SpaceEmblemTests: XCTestCase {
    func test_savedNames_stay() {
        XCTAssertEqual(SpaceEmblem.allCases.map(\.rawValue), ["plain", "ring"])
    }

    func test_load_unsetOrUnknown_isTheStandard() {
        XCTAssertEqual(SpaceEmblem.load(nil), .standard)
        XCTAssertEqual(SpaceEmblem.load("sword"), .standard)
        for emblem in SpaceEmblem.allCases { XCTAssertEqual(SpaceEmblem.load(emblem.rawValue), emblem) }
    }

    func test_height_leavesAirOnEveryKey_andNeverPassesThePicture() {
        XCTAssertEqual(SpaceEmblem.height(onKey: 49), 38, "a 49-pt key")
        for key in stride(from: 30.0, through: 90, by: 1) {
            let height = SpaceEmblem.height(onKey: key)
            XCTAssertLessThanOrEqual(height, 40)
            XCTAssertGreaterThanOrEqual((key - height) / 2, 3.5, "a \(key)-pt key")
        }
    }

    func test_theSettingTravelsWithTheOthers() {
        XCTAssertTrue(SettingsStore.keys.contains(SettingsStore.Key.spaceEmblem))
    }
}
