import XCTest
@testable import SpikeKit

final class LevelTests: XCTestCase {
    func test_emptyAccumulator_reportsFloorAndNoSignal() {
        let summary = LevelAccumulator().summary
        XCTAssertEqual(summary.sampleCount, 0)
        XCTAssertEqual(summary.rmsDBFS, LevelSummary.floorDBFS)
        XCTAssertFalse(summary.hasSignal)
        XCTAssertFalse(summary.soundsLikeVoice)
    }

    func test_constantHalfScale_isMinus6dB() {
        var accumulator = LevelAccumulator()
        accumulator.add([Float](repeating: 0.5, count: 480))
        XCTAssertEqual(accumulator.summary.rmsDBFS, -6.0206, accuracy: 0.001)
        XCTAssertEqual(accumulator.summary.peakDBFS, -6.0206, accuracy: 0.001)
        XCTAssertTrue(accumulator.summary.hasSignal)
        XCTAssertTrue(accumulator.summary.soundsLikeVoice)
    }

    func test_allZeros_isDigitalSilenceNotSignal() {
        var accumulator = LevelAccumulator()
        accumulator.add([Float](repeating: 0, count: 48_000))
        XCTAssertEqual(accumulator.summary.sampleCount, 48_000)
        XCTAssertEqual(accumulator.summary.peakDBFS, LevelSummary.floorDBFS)
        XCTAssertFalse(accumulator.summary.hasSignal)
    }

    func test_quietRoomNoise_hasSignalButIsNotVoice() {
        var accumulator = LevelAccumulator()
        accumulator.add((0..<4800).map { $0.isMultiple(of: 2) ? Float(0.0005) : Float(-0.0005) }) // ≈ -66 dBFS
        XCTAssertTrue(accumulator.summary.hasSignal)
        XCTAssertFalse(accumulator.summary.soundsLikeVoice)
    }

    func test_nonFiniteSamples_areSkippedAndCounted() {
        var accumulator = LevelAccumulator()
        accumulator.add([Float.nan, .infinity, 0.25, -.infinity])
        XCTAssertEqual(accumulator.sampleCount, 1)
        XCTAssertEqual(accumulator.nonFiniteCount, 3)
        XCTAssertEqual(accumulator.peak, 0.25, accuracy: 1e-9)
    }

    func test_dbfs_handlesZeroNegativeAndInfinity() {
        XCTAssertEqual(LevelSummary.dbfs(0), LevelSummary.floorDBFS)
        XCTAssertEqual(LevelSummary.dbfs(-1), LevelSummary.floorDBFS)
        XCTAssertEqual(LevelSummary.dbfs(.infinity), LevelSummary.floorDBFS)
        XCTAssertEqual(LevelSummary.dbfs(1), 0, accuracy: 1e-9)
    }
}

final class PCMTests: XCTestCase {
    func test_int16_clipsAndMapsFullScale() {
        XCTAssertEqual(PCM16.int16(from: 1), 32767)
        XCTAssertEqual(PCM16.int16(from: -1), -32768)
        XCTAssertEqual(PCM16.int16(from: 2), 32767)
        XCTAssertEqual(PCM16.int16(from: -2), -32768)
        XCTAssertEqual(PCM16.int16(from: 0), 0)
        XCTAssertEqual(PCM16.int16(from: .nan), 0)
        XCTAssertEqual(PCM16.int16(from: -.infinity), 0)
    }

    func test_decodeBase64LE_readsLittleEndianPairs() throws {
        // 0x0001 → 1, 0xFFFF → -1, 0x8000 → -32768 (little-endian bytes)
        let bytes: [UInt8] = [0x01, 0x00, 0xFF, 0xFF, 0x00, 0x80]
        let decoded = try XCTUnwrap(PCM16.decodeBase64LE(Data(bytes).base64EncodedString()))
        XCTAssertEqual(decoded, [1, -1, -32768])
        XCTAssertEqual(PCM16.floats(from: decoded).last, -1)
    }

    func test_decodeBase64LE_ignoresTrailingOddByte() throws {
        let decoded = try XCTUnwrap(PCM16.decodeBase64LE(Data([0x02, 0x00, 0x7F]).base64EncodedString()))
        XCTAssertEqual(decoded, [2])
    }

    func test_decodeBase64LE_invalidInput_returnsNil() {
        XCTAssertNil(PCM16.decodeBase64LE("this is not base64!"))
    }

    func test_decodeBase64LE_empty_returnsEmpty() {
        XCTAssertEqual(PCM16.decodeBase64LE(""), [])
    }
}

final class WAVEncoderTests: XCTestCase {
    func test_header_describes16BitMono() {
        let wav = WAVEncoder.mono16(samples: [0, 0.5, -0.5], sampleRate: 16_000)
        XCTAssertEqual(wav.count, 44 + 6)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(uint32(wav, at: 4), 36 + 6)       // RIFF size
        XCTAssertEqual(uint16(wav, at: 20), 1)           // PCM
        XCTAssertEqual(uint16(wav, at: 22), 1)           // mono
        XCTAssertEqual(uint32(wav, at: 24), 16_000)      // sample rate
        XCTAssertEqual(uint32(wav, at: 28), 32_000)      // byte rate
        XCTAssertEqual(uint16(wav, at: 34), 16)          // bits
        XCTAssertEqual(uint32(wav, at: 40), 6)           // data bytes
    }

    func test_samples_areClippedInOrder() {
        let wav = WAVEncoder.mono16(samples: [2, -2, 0], sampleRate: 8_000)
        XCTAssertEqual(Int16(bitPattern: uint16(wav, at: 44)), 32767)
        XCTAssertEqual(Int16(bitPattern: uint16(wav, at: 46)), -32768)
        XCTAssertEqual(Int16(bitPattern: uint16(wav, at: 48)), 0)
    }

    func test_emptySamples_giveHeaderOnly() {
        let wav = WAVEncoder.mono16(samples: [], sampleRate: 48_000)
        XCTAssertEqual(wav.count, 44)
        XCTAssertEqual(uint32(wav, at: 40), 0)
    }

    private func uint16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func uint32(_ data: Data, at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | (UInt32(data[offset + $1]) << (8 * UInt32($1))) }
    }
}

final class FourCCTests: XCTestCase {
    func test_cannotStartRecordingCode_decodesToBangRec() {
        XCTAssertEqual(FourCC.string(from: 561_145_187), "!rec")
    }

    func test_negativeZeroAndUnprintable_returnNil() {
        XCTAssertNil(FourCC.string(from: -50))
        XCTAssertNil(FourCC.string(from: 0))
        XCTAssertNil(FourCC.string(from: 0x0001_0203))
        XCTAssertNil(FourCC.string(from: Int(UInt32.max) + 1))
    }

    func test_describe_includesFourCCWhenPresent() {
        let error = NSError(domain: NSOSStatusErrorDomain, code: 561_145_187)
        XCTAssertTrue(FourCC.describe(error).contains("561145187 '!rec'"))
        XCTAssertFalse(FourCC.describe(NSError(domain: "X", code: -50)).contains("'"))
    }
}

final class ProcessMetricsTests: XCTestCase {
    func test_cpuPercent_math() {
        XCTAssertEqual(ProcessMetrics.cpuPercent(cpuSeconds: 0.5, wallSeconds: 1), 50, accuracy: 1e-9)
        XCTAssertEqual(ProcessMetrics.cpuPercent(cpuSeconds: 2, wallSeconds: 1), 200, accuracy: 1e-9)
    }

    func test_cpuPercent_invalidWindows_returnZero() {
        XCTAssertEqual(ProcessMetrics.cpuPercent(cpuSeconds: 1, wallSeconds: 0), 0)
        XCTAssertEqual(ProcessMetrics.cpuPercent(cpuSeconds: 1, wallSeconds: -3), 0)
        XCTAssertEqual(ProcessMetrics.cpuPercent(cpuSeconds: -1, wallSeconds: 1), 0)
        XCTAssertEqual(ProcessMetrics.cpuPercent(cpuSeconds: .nan, wallSeconds: 1), 0)
    }

    func test_footprint_isPositiveOnThisMachine() throws {
        XCTAssertGreaterThan(try XCTUnwrap(ProcessMetrics.footprintBytes()), 0)
    }

    /// Build 13: the dictation log line says the most the keyboard has used, to learn what an offline
    /// model costs at its worst moment.
    func test_peakFootprint_isAtLeastTheFootprint_andFollowsABigAllocation() throws {
        let before = try XCTUnwrap(ProcessMetrics.peakFootprintBytes())
        XCTAssertGreaterThanOrEqual(before + 1_048_576, try XCTUnwrap(ProcessMetrics.footprintBytes()), "the peak can't be under the present use")
        // 64 MB really written to, then let go: the present use falls back, the peak keeps it.
        let size = 64 * 1_048_576
        let block = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16_384)
        memset(block, 0x5A, size)
        let during = try XCTUnwrap(ProcessMetrics.footprintBytes())
        block.deallocate()
        let peak = try XCTUnwrap(ProcessMetrics.peakFootprintBytes())
        XCTAssertGreaterThanOrEqual(peak + 1_048_576, during, "the peak covers the moment the block was held")
        XCTAssertGreaterThanOrEqual(peak, before)
    }

    func test_cpuSeconds_growWithWork() {
        let before = ProcessMetrics.cpuSeconds()
        var x = 0.0
        let end = ProcessInfo.processInfo.systemUptime + 0.05
        while ProcessInfo.processInfo.systemUptime < end { x += sin(x + 1) }
        XCTAssertGreaterThan(ProcessMetrics.cpuSeconds(), before, "busy loop result \(x)")
    }

    func test_modelIdentifier_isNotEmpty() {
        XCTAssertFalse(DeviceInfo.modelIdentifier().isEmpty)
    }
}

final class ProbeResultTests: XCTestCase {
    func test_oneLine_failure_showsError() {
        var result = ProbeResult(route: .direct, system: "iOS 27.3", hasFullAccess: true)
        result.error = "setActive failed '!rec'"
        XCTAssertEqual(result.oneLine, "Direct: FAIL — setActive failed '!rec'")
    }

    func test_oneLine_failureWithoutError_saysNoAudio() {
        XCTAssertEqual(ProbeResult(route: .appSession, system: "", hasFullAccess: nil).oneLine, "App: FAIL — no audio")
    }

    func test_oneLine_success_listsMeasurements() {
        var result = ProbeResult(route: .webView, system: "iOS 27.3", hasFullAccess: true)
        result.capturedAudio = true
        result.level = LevelSummary(sampleCount: 48_000, rmsDBFS: -31.6, peakDBFS: -8)
        result.capturedSeconds = 3
        result.firstAudioMilliseconds = 420
        result.memoryPeakMB = 23.4
        result.memoryLimitEstimateMB = 70.2
        result.cpuIdleAfterPercent = 0.04
        XCTAssertEqual(result.oneLine, "Web: OK · -32 dB · 3.0 s · starts in 420 ms · mem 23 MB of ~70 · idle CPU 0.0%")
    }

    func test_oneLine_quietSuccess_asksIfYouSpoke() {
        var result = ProbeResult(route: .webView, system: "", hasFullAccess: true)
        result.capturedAudio = true
        result.level = LevelSummary(sampleCount: 100, rmsDBFS: -70, peakDBFS: -60)
        XCTAssertTrue(result.oneLine.hasSuffix("quiet: did you speak?"))
    }
}

final class ResultStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func test_saveAndLoad_roundTripsNewestFirstWithWav() throws {
        let store = ResultStore(directory: directory)
        let older = ProbeResult(route: .direct, system: "iOS", hasFullAccess: true, startedAt: Date(timeIntervalSince1970: 1_000))
        var newer = ProbeResult(route: .webView, system: "iOS", hasFullAccess: true, startedAt: Date(timeIntervalSince1970: 1_000.25))
        newer.capturedAudio = true
        newer.level = LevelSummary(sampleCount: 3, rmsDBFS: -20, peakDBFS: -10)
        try store.save(older, audio: nil)
        let saved = try store.save(newer, audio: WAVEncoder.mono16(samples: [0.1, 0.2, 0.3], sampleRate: 16_000))

        let wavName = try XCTUnwrap(saved.audioFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(wavName).path))
        let loaded = try store.loadAll()
        XCTAssertEqual(loaded.map(\.route), [.webView, .direct], "sub-second order must survive JSON")
        XCTAssertEqual(loaded.first, saved)
    }

    func test_loadAll_missingFolder_isEmpty() throws {
        XCTAssertEqual(try ResultStore(directory: directory).loadAll(), [])
    }

    func test_loadAll_skipsCorruptFiles() throws {
        let store = ResultStore(directory: directory)
        try store.save(ProbeResult(route: .direct, system: "", hasFullAccess: nil), audio: nil)
        try Data("{not json".utf8).write(to: directory.appendingPathComponent("broken.json"))
        XCTAssertEqual(try store.loadAll().count, 1)
    }

    func test_deleteAll_removesEverything() throws {
        let store = ResultStore(directory: directory)
        try store.save(ProbeResult(route: .direct, system: "", hasFullAccess: nil), audio: Data([1, 2]))
        try store.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertNoThrow(try store.deleteAll(), "deleting twice is fine")
    }

    func test_save_intoUnwritableLocation_throws() throws {
        try Data("file".utf8).write(to: directory.deletingLastPathComponent().appendingPathComponent(directory.lastPathComponent))
        defer { try? FileManager.default.removeItem(at: directory) }
        // `directory` is now a plain file, so creating a folder there must fail.
        XCTAssertThrowsError(try ResultStore(directory: directory).save(ProbeResult(route: .direct, system: "", hasFullAccess: nil), audio: nil))
    }

    func test_pendingMarker_survivesUntilCleared_andIsNotAResult() throws {
        let store = ResultStore(directory: directory)
        try store.markPending(ProbeResult(route: .direct, system: "iOS", hasFullAccess: true))
        XCTAssertEqual(store.orphanedPending().map(\.route), [.direct])
        XCTAssertEqual(try store.loadAll(), [], "a pending marker is not a finished result")
        store.clearPending(.direct)
        XCTAssertEqual(store.orphanedPending(), [])
    }
}

final class CaptureBufferTests: XCTestCase {
    func test_completesOnceWithExactFrameCount() {
        let buffer = CaptureBuffer()
        var calls: [[Float]] = []
        buffer.arm(frames: 10) { samples, _ in calls.append(samples) }
        buffer.consume([Float](repeating: 0.1, count: 4))
        buffer.consume([Float](repeating: 0.2, count: 4))
        XCTAssertTrue(buffer.isArmed)
        buffer.consume([Float](repeating: 0.3, count: 4))
        buffer.consume([Float](repeating: 0.4, count: 4))
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.count, 10)
        XCTAssertEqual(calls.first?.last, 0.3)
        XCTAssertFalse(buffer.isArmed)
    }

    func test_reportsLevelOfCapturedSamplesOnly() {
        let buffer = CaptureBuffer()
        var level: LevelSummary?
        buffer.arm(frames: 4) { _, summary in level = summary }
        buffer.consume([0.5, 0.5, 0.5, 0.5, 1, 1, 1])
        XCTAssertEqual(level?.peakDBFS ?? 0, -6.0206, accuracy: 0.001, "samples after the window must not count")
    }

    func test_notArmed_ignoresAudio() {
        let buffer = CaptureBuffer()
        buffer.consume([1, 2, 3])
        XCTAssertFalse(buffer.isArmed)
    }

    func test_cancel_preventsCompletion_andRearmWorks() {
        let buffer = CaptureBuffer()
        var calls = 0
        buffer.arm(frames: 3) { _, _ in calls += 1 }
        buffer.consume([0.1])
        buffer.cancel()
        buffer.consume([0.1, 0.1, 0.1])
        XCTAssertEqual(calls, 0)
        buffer.arm(frames: 2) { _, _ in calls += 1 }
        buffer.consume([0.1, 0.1])
        XCTAssertEqual(calls, 1)
    }

    func test_zeroFrames_neverCompletes() {
        let buffer = CaptureBuffer()
        var calls = 0
        buffer.arm(frames: 0) { _, _ in calls += 1 }
        buffer.consume([0.1])
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(buffer.isArmed)
    }

    func test_concurrentConsume_completesExactlyOnce() {
        let buffer = CaptureBuffer()
        let lock = NSLock()
        var calls = 0
        var total = 0
        buffer.arm(frames: 10_000) { samples, _ in
            lock.lock(); calls += 1; total = samples.count; lock.unlock()
        }
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            buffer.consume([Float](repeating: 0.01, count: 256))
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(total, 10_000)
    }
}

final class HeartbeatTests: XCTestCase {
    func test_recentBeat_isAlive() {
        XCTAssertTrue(Heartbeat.isAlive(lastBeat: 100, now: 102))
    }

    func test_staleMissingOrZeroBeat_isDead() {
        XCTAssertFalse(Heartbeat.isAlive(lastBeat: 100, now: 103.5))
        XCTAssertFalse(Heartbeat.isAlive(lastBeat: nil, now: 100))
        XCTAssertFalse(Heartbeat.isAlive(lastBeat: 0, now: 1), "UserDefaults returns 0 when the key is missing")
    }

    func test_futureBeat_toleratesOneSecondOnly() {
        XCTAssertTrue(Heartbeat.isAlive(lastBeat: 100.5, now: 100))
        XCTAssertFalse(Heartbeat.isAlive(lastBeat: 105, now: 100))
    }
}

final class DarwinSignalTests: XCTestCase {
    func test_postedSignal_reachesObserver_andStopsAfterDeinit() {
        let name = "com.example.keyboardlogic.test-\(UUID().uuidString)"
        let received = expectation(description: "signal received")
        var observer: DarwinObserver? = DarwinObserver(name: name) { received.fulfill() }
        DarwinSignal.post(name)
        wait(for: [received], timeout: 2)
        XCTAssertNotNil(observer)
        observer = nil
        // After deinit, a second post must not call the (now released) handler.
        let silence = expectation(description: "no second delivery")
        silence.isInverted = true
        let other = DarwinObserver(name: name + ".other") { silence.fulfill() }
        DarwinSignal.post(name)
        wait(for: [silence], timeout: 0.5)
        withExtendedLifetime(other) {}
    }
}

// MARK: Build 2 — fixes from the code review

final class Build2ResultTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func test_oneLine_cancelled_isNotReportedAsMicFailure() {
        var result = ProbeResult(route: .webView, system: "", hasFullAccess: true)
        result.error = "Cancelled: keyboard closed"
        result.cancelledReason = "keyboard closed during the test"
        XCTAssertEqual(result.oneLine, "Web: CANCELLED — keyboard closed during the test")
    }

    func test_oneLine_appRoute_labelsTheAppNotTheKeyboard() {
        var result = ProbeResult(route: .appSession, system: "", hasFullAccess: nil)
        result.capturedAudio = true
        result.level = LevelSummary(sampleCount: 144_000, rmsDBFS: -28, peakDBFS: -6)
        result.capturedSeconds = 3
        result.memoryPeakMB = 41
        result.cpuIdleAfterPercent = 0.4
        XCTAssertEqual(result.oneLine, "App: OK · -28 dB · 3.0 s · app mem 41 MB · app CPU while waiting 0.4%")
    }

    func test_saveAgain_overwritesTheSameFiles_andKeepsTheWav() throws {
        let store = ResultStore(directory: directory)
        var result = ProbeResult(route: .direct, system: "iOS", hasFullAccess: true)
        result.capturedAudio = true
        result.level = LevelSummary(sampleCount: 2, rmsDBFS: -20, peakDBFS: -10)
        var saved = try store.save(result, audio: WAVEncoder.mono16(samples: [0.1, 0.2], sampleRate: 16_000))
        let firstName = try XCTUnwrap(saved.fileName)
        saved.cpuIdleAfterPercent = 0.2
        let resaved = try store.save(saved, audio: nil)

        XCTAssertEqual(resaved.fileName, firstName)
        XCTAssertEqual(resaved.audioFile, saved.audioFile, "the WAV from the first save stays linked")
        let loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 1, "the second save must not create a second result")
        XCTAssertEqual(loaded.first?.cpuIdleAfterPercent, 0.2)
    }

    func test_save_excludesTheFolderFromBackup() throws {
        let store = ResultStore(directory: directory)
        try store.save(ProbeResult(route: .webView, system: "", hasFullAccess: true), audio: nil)
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func test_resultForRequest_findsOnlyTheMatchingRun() throws {
        let store = ResultStore(directory: directory)
        var older = ProbeResult(route: .appSession, system: "", hasFullAccess: nil, startedAt: Date(timeIntervalSince1970: 10))
        older.requestID = "old"
        var newer = ProbeResult(route: .appSession, system: "", hasFullAccess: nil, startedAt: Date(timeIntervalSince1970: 20))
        newer.requestID = "new"
        try store.save(older, audio: nil)
        try store.save(newer, audio: nil)
        XCTAssertEqual(try store.result(forRequest: "old")?.startedAt, Date(timeIntervalSince1970: 10))
        XCTAssertNil(try store.result(forRequest: "missing"), "never fall back to someone else's result")
    }

    func test_pendingMarker_keepsTheProcessID() throws {
        let store = ResultStore(directory: directory)
        var result = ProbeResult(route: .direct, system: "", hasFullAccess: true)
        result.processID = 4242
        try store.markPending(result)
        XCTAssertEqual(store.orphanedPending().first?.processID, 4242)
    }

    func test_build1JSON_withoutNewFields_stillLoads() throws {
        let store = ResultStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let build1 = """
        {"capturedAudio":false,"error":"x","hasFullAccess":true,"notes":[],"route":"1-web",
         "startedAt":"2026-12-03T23:40:00.123Z","steps":[],"system":"iOS 27.3"}
        """
        try Data(build1.utf8).write(to: directory.appendingPathComponent("old.json"))
        let loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertNil(loaded.first?.build)
        XCTAssertNil(loaded.first?.cancelledReason)
    }
}

final class SharedStateTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func test_heartbeat_roundTripsAndClears() throws {
        let state = SharedState(directory: directory)
        XCTAssertNil(state.heartbeat())
        try state.writeHeartbeat(1_764_806_400.5)
        XCTAssertEqual(state.heartbeat(), 1_764_806_400.5)
        state.clearHeartbeat()
        XCTAssertNil(state.heartbeat())
    }

    func test_requestID_roundTrips_andLatestWins() throws {
        let state = SharedState(directory: directory)
        try state.writeRequestID("A")
        try state.writeRequestID("B")
        XCTAssertEqual(state.requestID(), "B")
    }

    func test_emptyOrGarbageFiles_readAsNothing() throws {
        let state = SharedState(directory: directory)
        try state.write("  \n", to: "capture-request-id")
        XCTAssertNil(state.requestID())
        try state.write("not a number", to: "session-heartbeat")
        XCTAssertNil(state.heartbeat())
    }
}

final class CaptureRequestGateTests: XCTestCase {
    func test_freshRequest_isAccepted() {
        XCTAssertTrue(CaptureRequestGate.shouldAccept(requestID: "B", lastHandled: "A"))
        XCTAssertTrue(CaptureRequestGate.shouldAccept(requestID: "A", lastHandled: nil))
    }

    func test_missingEmptyOrRepeatedRequest_isRefused() {
        XCTAssertFalse(CaptureRequestGate.shouldAccept(requestID: nil, lastHandled: nil), "a bare Darwin signal from another app")
        XCTAssertFalse(CaptureRequestGate.shouldAccept(requestID: "", lastHandled: nil))
        XCTAssertFalse(CaptureRequestGate.shouldAccept(requestID: "A", lastHandled: "A"), "the same request twice")
    }
}

final class PendingVerdictTests: XCTestCase {
    func test_sameProcess_meansAbandoned() {
        XCTAssertTrue(PendingVerdict.explain(markerPID: 7, currentPID: 7).contains("abandoned"))
    }

    func test_differentProcess_meansTheKeyboardEnded() {
        XCTAssertTrue(PendingVerdict.explain(markerPID: 7, currentPID: 8).contains("process ended"))
    }

    func test_build1Marker_withoutPID_saysUnknown() {
        XCTAssertTrue(PendingVerdict.explain(markerPID: nil, currentPID: 8).contains("unknown"))
    }
}

final class AdoptFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func test_build1Files_moveIntoLibrary_andTheOldFolderGoes() throws {
        let legacy = root.appendingPathComponent("MicTest")
        let oldStore = ResultStore(directory: legacy)
        try oldStore.save(ProbeResult(route: .webView, system: "iOS", hasFullAccess: true), audio: Data([1, 2]))
        let store = ResultStore(directory: root.appendingPathComponent("Library/MicTest"))
        store.adoptFiles(from: legacy)
        XCTAssertEqual(try store.loadAll().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "the empty old folder is removed")
        let values = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true, "moved recordings are left out of backups at once")
    }

    func test_adoptFiles_neverOverwrites_andKeepsWhatItCouldNotMove() throws {
        let legacy = root.appendingPathComponent("MicTest")
        let library = root.appendingPathComponent("Library/MicTest")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.appendingPathComponent("same.json"))
        try Data("new".utf8).write(to: library.appendingPathComponent("same.json"))
        try Data("wav".utf8).write(to: legacy.appendingPathComponent("other.wav"))
        ResultStore(directory: library).adoptFiles(from: legacy)
        XCTAssertEqual(try String(contentsOf: library.appendingPathComponent("same.json"), encoding: .utf8), "new")
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.appendingPathComponent("other.wav").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.appendingPathComponent("same.json").path))
    }

    func test_adoptFiles_missingOldFolder_doesNothing() {
        let store = ResultStore(directory: root.appendingPathComponent("Library/MicTest"))
        store.adoptFiles(from: root.appendingPathComponent("MicTest"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.path))
    }
}

final class EventLogTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeLog(maxBytes: Int = 256 * 1024) -> EventLog {
        EventLog(file: directory.appendingPathComponent("logs/log.txt"), maxBytes: maxBytes)
    }

    func test_append_createsTheFolder_andRoundTripsTimeAndText() {
        let log = makeLog()
        let date = Date(timeIntervalSince1970: 1_796_342_519.464)
        XCTAssertTrue(log.append("App: request sent", at: date))
        let entries = log.entries()
        XCTAssertEqual(entries.map(\.text), ["App: request sent"])
        XCTAssertEqual(entries[0].date.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.001)
    }

    func test_entries_surviveANewInstance_inOrder() {
        makeLog().append("first")
        makeLog().append("second")   // a rebuilt keyboard screen opens the same file
        XCTAssertEqual(makeLog().entries().map(\.text), ["first", "second"])
    }

    func test_lineBreaks_stayOnOneLine() {
        let log = makeLog()
        log.append("a\nb\r\nc\rd")
        XCTAssertEqual(log.entries().map(\.text), ["a ⏎ b ⏎ c ⏎ d"])
    }

    func test_entriesSince_keepsOnlyRecentOnes() {
        let log = makeLog()
        let now = Date()
        log.append("old", at: now.addingTimeInterval(-3_601))
        log.append("recent", at: now.addingTimeInterval(-60))
        XCTAssertEqual(log.entries(since: now.addingTimeInterval(-3_600)).map(\.text), ["recent"])
    }

    func test_garbageAndPartialLines_areSkipped() throws {
        let log = makeLog()
        log.append("good")
        let handle = try FileHandle(forWritingTo: log.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not-a-date text\n\npartial".utf8))
        try handle.close()
        XCTAssertEqual(log.entries().map(\.text), ["good"])
    }

    func test_trim_keepsTheNewestWholeLines() throws {
        let log = makeLog(maxBytes: 2_000)
        for index in 0..<100 { log.append("line \(index)") }
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: log.file.path)[.size] as? NSNumber)
        XCTAssertLessThanOrEqual(size.intValue, 2_000)
        let texts = log.entries().map(\.text)
        XCTAssertEqual(texts.last, "line 99")
        XCTAssertFalse(texts.contains("line 0"))
        let raw = try String(contentsOf: log.file, encoding: .utf8)
        XCTAssertEqual(raw.split(separator: "\n").count, texts.count, "no cut-off line at the start")
    }

    func test_clear_removesTheFile_andAppendStartsOver() {
        let log = makeLog()
        log.append("one")
        log.clear()
        XCTAssertEqual(log.entries(), [])
        log.append("two")
        XCTAssertEqual(log.entries().map(\.text), ["two"])
    }

    func test_append_intoUnwritableLocation_returnsFalse() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: directory.appendingPathComponent("logs"))   // a file where the folder goes
        XCTAssertFalse(makeLog().append("nope"))
    }

    func test_folders_liveInLibrary() {
        let container = URL(fileURLWithPath: "/tmp/group")
        XCTAssertEqual(MicTestFolders.logs(inContainer: container).path, "/tmp/group/Library/MicTestLogs")
        XCTAssertEqual(MicTestFolders.state(inContainer: container).path, "/tmp/group/Library/MicTestState")
    }

    func test_sharedStateAndLogs_writeInsideLibrary_notAtTheContainerRoot() throws {
        let container = directory.appendingPathComponent("group")
        try SharedState.inContainer(container).writeHeartbeat(1)
        EventLog.inContainer(container, name: "log-app.txt").append("hello")
        let manager = FileManager.default
        XCTAssertTrue(manager.fileExists(atPath: container.appendingPathComponent("Library/MicTestState/session-heartbeat").path))
        XCTAssertTrue(manager.fileExists(atPath: container.appendingPathComponent("Library/MicTestLogs/log-app.txt").path))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: container.path), ["Library"], "nothing at the root, where devicectl can't read")
    }
}

final class RootStateSnapshotTests: XCTestCase {
    private var container: URL!
    private var logs: URL { MicTestFolders.logs(inContainer: container) }
    private var snapshot: URL { logs.appendingPathComponent(RootStateSnapshot.fileName) }

    override func setUpWithError() throws {
        container = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: container)
    }

    func test_copiesContentsAndDates_once_andLeavesTheOriginals() throws {
        try FileManager.default.createDirectory(at: container.appendingPathComponent("Library"), withIntermediateDirectories: true)
        try Data("1796342540.5".utf8).write(to: container.appendingPathComponent("session-heartbeat"))
        try Data("ABCD-1234\n".utf8).write(to: container.appendingPathComponent("capture-request-id"))
        XCTAssertTrue(RootStateSnapshot.takeOnce(container: container, into: logs, by: "test"))
        let text = try String(contentsOf: snapshot, encoding: .utf8)
        let beat = EventLog.stamp(Date(timeIntervalSince1970: 1_796_342_540.5))
        XCTAssertTrue(text.contains("session-heartbeat: modified "), text)
        XCTAssertTrue(text.contains("contents \"1796342540.5\" = \(beat)"), text)
        XCTAssertTrue(text.contains("capture-request-id: modified "), text)
        XCTAssertTrue(text.contains("contents \"ABCD-1234\""), text)
        XCTAssertTrue(text.contains("Other items at the root: Library"), text)
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.appendingPathComponent("session-heartbeat").path))

        try Data("1".utf8).write(to: container.appendingPathComponent("session-heartbeat"))
        XCTAssertFalse(RootStateSnapshot.takeOnce(container: container, into: logs, by: "second"))
        XCTAssertEqual(try String(contentsOf: snapshot, encoding: .utf8), text, "the first snapshot is never overwritten")
    }

    func test_missingFiles_areReportedAsMissing() throws {
        XCTAssertTrue(RootStateSnapshot.takeOnce(container: container, into: logs, by: "test"))
        let text = try String(contentsOf: snapshot, encoding: .utf8)
        XCTAssertTrue(text.contains("session-heartbeat: missing"), text)
        XCTAssertTrue(text.contains("capture-request-id: missing"), text)
        XCTAssertTrue(text.contains("Other items at the root: none"), text)
    }
}

final class HeartbeatDescribeTests: XCTestCase {
    func test_describe_saysWhatTheKeyboardSees() {
        XCTAssertEqual(Heartbeat.describe(lastBeat: nil, now: 100), "no heartbeat from the app (its session is off)")
        XCTAssertEqual(Heartbeat.describe(lastBeat: 98.5, now: 100), "the app's last heartbeat was 1.5 s ago → live")
        XCTAssertEqual(Heartbeat.describe(lastBeat: 50, now: 100), "the app's last heartbeat was 50.0 s ago → NOT live")
    }
}

final class EventLogHardeningTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SpikeKitTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func test_append_cutsAVeryLongLine() throws {
        let log = EventLog(file: directory.appendingPathComponent("logs/log.txt"))
        XCTAssertTrue(log.append(String(repeating: "x", count: 5_000)))
        let text = try XCTUnwrap(log.entries().last?.text)
        XCTAssertEqual(text.count, EventLog.maxLineCharacters)
        XCTAssertTrue(text.hasSuffix("…"))
    }

    func test_longLines_neverWipeTheLog() {
        // Before the cut, one line longer than half the cap made the trim keep nothing. So a cut line
        // (up to 4 bytes a character, plus its time stamp) must stay under half of the smallest real cap.
        XCTAssertLessThan(EventLog.maxLineCharacters * 4 + 64, LogFiles.smallCap / 2)
        let log = EventLog(file: directory.appendingPathComponent("logs/log.txt"), maxBytes: 4_096)
        for index in 0..<10 {
            XCTAssertTrue(log.append("\(index) " + String(repeating: "y", count: 5_000)))
            XCTAssertFalse(log.entries().isEmpty, "the log was wiped after line \(index)")
        }
        XCTAssertTrue(log.entries().last?.text.hasPrefix("9 ") == true)
    }

    func test_append_startsAFreshLineAfterAHalfWrittenOne() throws {
        let file = directory.appendingPathComponent("logs/log.txt")
        let log = EventLog(file: file)
        XCTAssertTrue(log.append("first"))
        // A process killed mid-write leaves a line without its line break.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("2026-12-03T18:00:00.000Z half a li".utf8))
        try handle.close()
        XCTAssertTrue(log.append("next"))
        XCTAssertEqual(log.entries().map(\.text), ["first", "half a li", "next"])
    }

    func test_logsFolder_isExcludedFromBackup() throws {
        let file = directory.appendingPathComponent("logs/log.txt")
        XCTAssertTrue(EventLog(file: file).append("x"))
        let values = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func test_heartbeatSlightlyInTheFuture_readsAsZeroSecondsAgo() {
        XCTAssertEqual(Heartbeat.describe(lastBeat: 100.3, now: 100), "the app's last heartbeat was 0.0 s ago → live")
    }

    func test_musicRoute_isTaggedApartFromRoute1() {
        XCTAssertEqual(ProbeRoute.webKeepMusic.rawValue, "1b-web-music")
        XCTAssertEqual(ProbeRoute.webKeepMusic.label, "Web+music")
        XCTAssertEqual(Set(ProbeRoute.allCases.map(\.rawValue)).count, ProbeRoute.allCases.count)
        XCTAssertTrue(ResultStore.baseName(for: ProbeResult(route: .webKeepMusic, system: "", hasFullAccess: true))
            .contains("-1b-web-music-"))
        var result = ProbeResult(route: .webKeepMusic, system: "", hasFullAccess: true)
        result.cancelledReason = "keyboard closed"
        XCTAssertEqual(result.oneLine, "Web+music: CANCELLED — keyboard closed")
    }
}

final class WindDownTests: XCTestCase {
    func test_offAtTheFirstCheck() {
        XCTAssertEqual(MicOffCheck.decide(isOff: true, elapsed: 0, limit: 2), .off(milliseconds: 0))
    }

    func test_offBeforeTheLimit_reportsTheRealTime() {
        XCTAssertEqual(MicOffCheck.decide(isOff: false, elapsed: 0.05, limit: 2), .keepWaiting)
        XCTAssertEqual(MicOffCheck.decide(isOff: true, elapsed: 0.1004, limit: 2), .off(milliseconds: 100))
    }

    func test_neverOff_isForcedAtTheLimit() {
        XCTAssertEqual(MicOffCheck.decide(isOff: false, elapsed: 1.999, limit: 2), .keepWaiting)
        XCTAssertEqual(MicOffCheck.decide(isOff: false, elapsed: 2, limit: 2), .force(milliseconds: 2000))
    }

    func test_offWinsEvenPastTheLimit() {
        XCTAssertEqual(MicOffCheck.decide(isOff: true, elapsed: 3, limit: 2), .off(milliseconds: 3000))
    }

    func test_once_runsOnlyTheFirstCaller() {
        var calls: [String] = []
        let finish = Once<String> { calls.append($0) }
        XCTAssertFalse(finish.hasRun)
        finish("WebKit confirmed")
        finish("1 s fallback")
        XCTAssertEqual(calls, ["WebKit confirmed"])
        XCTAssertTrue(finish.hasRun)
    }

    func test_once_confirmationRacingTheFallback_givesExactlyOneCallback() {
        var calls = 0
        let finish = Once<Void> { calls += 1 }
        let done = expectation(description: "both paths ran")
        done.expectedFulfillmentCount = 2
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { finish(()); done.fulfill() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { finish(()); done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(calls, 1)
    }
}
