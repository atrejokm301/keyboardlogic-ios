import XCTest
@testable import SpikeKit

final class SpeechModelsTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var both: SpeechModelNote {
        SpeechModelNote(speech: ["en-US", "es-US"], dictation: ["en-US", "es-US"], reserved: ["en-US", "es-US"], seen: now)
    }

    private func decide(_ language: String, _ kind: SpeechModelNote.Kind, _ note: SpeechModelNote?,
                        simulator: Bool = false, at time: Date? = nil) -> ModelRegistration.Decision {
        ModelRegistration.decide(language, kind: kind, note: note, isSimulator: simulator, now: time ?? now)
    }

    // MARK: May the keyboard register a model?

    func test_registration_neverOnTheSimulator() {
        XCTAssertEqual(decide("es-US", .speech, both, simulator: true), .skipped("simulator"))
    }

    func test_registration_needsTheAppsNote() {
        XCTAssertEqual(decide("es-US", .speech, nil), .skipped("no note from Mic Test"))
    }

    func test_registration_onlyForAModelTheAppHasInstalledAndReserved() {
        XCTAssertEqual(decide("es-US", .speech, both), .allowed)
        XCTAssertEqual(decide("es-US", .dictation, both), .allowed)
        let notReserved = SpeechModelNote(speech: ["es-US"], dictation: [], reserved: [], seen: now)
        XCTAssertEqual(decide("es-US", .speech, notReserved), .skipped("Mic Test hasn't it"))
        let otherKind = SpeechModelNote(speech: [], dictation: ["es-US"], reserved: ["es-US"], seen: now)
        XCTAssertEqual(decide("es-US", .speech, otherKind), .skipped("Mic Test hasn't it"))
        XCTAssertTrue(otherKind.hasAny("es-US"))
        XCTAssertFalse(otherKind.hasAny("en-US"))
        let spanishOnly = SpeechModelNote(speech: ["es-US"], dictation: [], reserved: ["es-US"], seen: now)
        XCTAssertEqual(decide("en-US", .speech, spanishOnly), .skipped("Mic Test hasn't it"))
    }

    func test_registration_notOnAnOldNote() {
        let week = SpeechModelNote.maxAge
        XCTAssertEqual(decide("es-US", .speech, both, at: now.addingTimeInterval(week)), .allowed)
        XCTAssertEqual(decide("es-US", .speech, both, at: now.addingTimeInterval(week + 1)), .skipped("Mic Test's note is old"))
        XCTAssertTrue(both.isFresh(at: now))
        XCTAssertFalse(both.isFresh(at: now.addingTimeInterval(week + 1)))
    }

    // MARK: The note in the App Group

    func test_note_roundTripsThroughTheSharedFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = SharedState(directory: folder)
        XCTAssertNil(state.speechModels())
        try state.writeSpeechModels(both)
        XCTAssertEqual(state.speechModels(), both)
        let later = SpeechModelNote(speech: [], dictation: ["es-US"], reserved: ["es-US"], seen: now.addingTimeInterval(60))
        try state.writeSpeechModels(later)
        XCTAssertEqual(state.speechModels(), later)
    }

    func test_note_aDamagedFileReadsAsNoNote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = SharedState(directory: folder)
        try state.write("{\"speech\": [", to: SharedState.speechModelsName)
        XCTAssertNil(state.speechModels())
    }

    // MARK: Once per key

    @MainActor
    func test_once_runsTheWorkOncePerKey() async {
        let once = OncePerKey<String, Int>()
        var runs: [String] = []
        let first = await once.run("es") { runs.append("es"); return 1 }
        let again = await once.run("es") { runs.append("es"); return 2 }
        let other = await once.run("en") { runs.append("en"); return 3 }
        XCTAssertEqual([first, again, other], [1, 1, 3])
        XCTAssertEqual(runs, ["es", "en"])
    }

    @MainActor
    func test_once_aResultNotKept_runsAgainNextTime_butCallersDuringARunShareIt() async {
        let once = OncePerKey<String, Int>(keep: { $0 > 0 })
        let gate = Gate()
        var runs = 0
        let a = Task { @MainActor in await once.run("es") { runs += 1; await gate.wait(); return 0 } }
        let b = Task { @MainActor in await once.run("es") { runs += 1; return 9 } }
        await Task.yield()
        await Task.yield()
        gate.open()
        let shared = [await a.value, await b.value]
        XCTAssertEqual(shared, [0, 0], "both shared the run in flight")
        XCTAssertEqual(runs, 1)
        let retry = await once.run("es") { runs += 1; return 4 }
        XCTAssertEqual(retry, 4, "a result that isn't kept is run again")
        let kept = await once.run("es") { runs += 1; return 5 }
        XCTAssertEqual(kept, 4, "a kept result stands")
        XCTAssertEqual(runs, 2)
    }

    @MainActor
    func test_once_callersAtTheSameTimeShareOneRun() async {
        let once = OncePerKey<String, Int>()
        let gate = Gate()
        var runs = 0
        let a = Task { @MainActor in await once.run("es") { runs += 1; await gate.wait(); return 7 } }
        let b = Task { @MainActor in await once.run("es") { runs += 1; return 8 } }
        await Task.yield()
        await Task.yield()
        gate.open()
        let results = [await a.value, await b.value]
        XCTAssertEqual(results, [7, 7])
        XCTAssertEqual(runs, 1)
    }

    @MainActor
    func test_once_aCancelledCallerDoesNotStopTheWork() async {
        let once = OncePerKey<String, Int>()
        let gate = Gate()
        var finished = false
        let caller = Task { @MainActor in
            await once.run("es") {
                await gate.wait()
                finished = !Task.isCancelled
                return 5
            }
        }
        await Task.yield()
        caller.cancel()
        gate.open()
        _ = await caller.value
        XCTAssertTrue(finished, "the work ran to the end, uncancelled")
        var reran = false
        let later = await once.run("es") { reran = true; return 6 }
        XCTAssertEqual(later, 5)
        XCTAssertFalse(reran)
    }
}

/// Holds work until opened.
@MainActor
private final class Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
