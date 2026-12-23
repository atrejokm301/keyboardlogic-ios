import XCTest
@testable import SpikeKit

/// Build 18: each dictation's line carries the keyboard's memory peak (Whisper's real cost on the phone).
final class FootprintWatchTests: XCTestCase {
    /// 64 MB mapped, every page written, held 100 ms, then unmapped (handed back at once, unlike a freed
    /// array, which the Mac's allocator may keep): by the stop, only the watch can have seen it.
    func testPeakIncludesMemoryHeldAndHandedBackDuringTheWatch() throws {
        let size = 64 << 20
        let watch = FootprintWatch(interval: .milliseconds(2))
        let block = try XCTUnwrap(mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0))
        XCTAssertNotEqual(block, MAP_FAILED)
        memset(block, 1, size)
        Thread.sleep(forTimeInterval: 0.1)
        let held = ProcessMetrics.megabytes(ProcessMetrics.footprintBytes() ?? 0)
        munmap(block, size)
        let reading = try XCTUnwrap(watch.stop())
        let after = ProcessMetrics.megabytes(ProcessMetrics.footprintBytes() ?? 0)
        XCTAssertLessThan(after, held - 50, "the block must be handed back for this test to mean anything")
        XCTAssertGreaterThanOrEqual(reading.peakMB - reading.startMB, 50, "peak \(reading.peakMB), start \(reading.startMB)")
    }

    /// The phone's usual case: an earlier, bigger peak (Parakeet's first load, the emoji panel) already set the
    /// system's high-water mark, so only the watch's own samples can see this dictation's peak.
    func testPeakBelowAnEarlierHighIsStillSeen() throws {
        let big = 160 << 20, size = 64 << 20
        let earlier = try XCTUnwrap(mmap(nil, big, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0))
        XCTAssertNotEqual(earlier, MAP_FAILED)
        memset(earlier, 1, big)
        munmap(earlier, big)
        let highBefore = ProcessMetrics.peakFootprintBytes()
        let watch = FootprintWatch(interval: .milliseconds(2))
        let block = try XCTUnwrap(mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0))
        XCTAssertNotEqual(block, MAP_FAILED)
        memset(block, 1, size)
        Thread.sleep(forTimeInterval: 0.1)
        munmap(block, size)
        let reading = try XCTUnwrap(watch.stop())
        XCTAssertEqual(ProcessMetrics.peakFootprintBytes(), highBefore, "the high-water mark must not have moved")
        XCTAssertGreaterThanOrEqual(reading.peakMB - reading.startMB, 50, "peak \(reading.peakMB), start \(reading.startMB)")
    }

    func testStopsOnceAndThePeakIsNeverBelowTheStart() {
        let watch = FootprintWatch()
        let reading = watch.stop()
        XCTAssertNotNil(reading)
        if let reading { XCTAssertGreaterThanOrEqual(reading.peakMB, reading.startMB) }
        XCTAssertNil(watch.stop(), "a second stop has nothing to report")
    }
}
