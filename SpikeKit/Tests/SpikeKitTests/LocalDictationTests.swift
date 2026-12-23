import XCTest
@testable import SpikeKit

/// Opens once; everything waiting on it goes on.
@MainActor
final class LoadGate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var isOpen = false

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

struct FakeModelError: Error {}

/// A model whose loading and writing the test lets go of by hand. Built on the real `LoadingModel`, so the
/// uses, the one-load-at-a-time and the one-transcription-at-a-time rules are the real ones.
@MainActor
final class FakeTranscriber: LoadingModel<Bool>, LocalTranscriber {
    let displayName = "Parakeet"
    let modelID: String
    var isInstalled = true
    var memoryNeedMB: Double = 60
    var readinessID: String { modelID }
    var loadGate = LoadGate()
    var writeGate = LoadGate()
    var loadFails = false
    var writeFails = false
    var text = "Vos sabés que ahorita no puedo."
    private(set) var loads = 0
    private(set) var unloads = 0
    private(set) var written: [[Float]] = []
    private(set) var writing = 0
    private(set) var mostWritingAtOnce = 0

    init(modelID: String = "parakeet-ultra", keepsLoaded: Bool = true) {
        self.modelID = modelID
        super.init(keepsLoaded: keepsLoaded)
    }

    func load() async throws {
        if !isLoaded, !isLoading { loads += 1 }
        _ = try await load { [self] in
            await self.loadGate.wait()
            if await self.loadFails { throw FakeModelError() }
            return true
        }
    }

    var needsFirstLoad = true
    var lastNote = ""
    var languagesAsked: [DictationLanguages] = []
    func transcribe(_ samples: [Float], languages: DictationLanguages) async throws -> String {
        languagesAsked.append(languages)
        // Like the real models: writing with a model that was let go fails.
        guard isLoaded else { throw FakeModelError() }
        written.append(samples)
        return try await oneAtATime { [self] in
            await self.writingStarts()
            await self.writeGate.wait()
            await self.writingEnds()
            if await self.writeFails { throw FakeModelError() }
            return await self.text
        }
    }

    private func writingStarts() {
        writing += 1
        mostWritingAtOnce = max(mostWritingAtOnce, writing)
    }

    private func writingEnds() { writing -= 1 }

    override func release(_ model: Bool) { unloads += 1 }
}

final class MemoryReadiness: LocalModelReadiness {
    var prepared: Set<String> = []
    func wasPrepared(_ modelID: String) -> Bool { prepared.contains(modelID) }
    func markPrepared(_ modelID: String) { prepared.insert(modelID) }
}

@MainActor
final class LocalDictationTests: XCTestCase {
    var clock: ManualClock!
    var readiness: MemoryReadiness!
    var preparer: LocalModelPreparer!
    var lines: [String] = []
    /// What the first-load check sees as the keyboard's free memory.
    var preparerFreeMB: Double? = 500

    override func setUp() async throws {
        clock = ManualClock()
        readiness = MemoryReadiness()
        preparerFreeMB = 500
        preparer = LocalModelPreparer(readiness: readiness, availableMB: { [unowned self] in self.preparerFreeMB },
                                      clock: clock)
        lines = []
        kept = []
        preparer.onLine = { [weak self] in self?.lines.append($0) }
    }

    /// Lets waiting tasks run until `condition` holds (or fails the test after about two seconds). Loads and
    /// transcriptions run off the main thread, as in the keyboard, so this waits a little each round.
    func settle(until condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("never settled", file: file, line: line)
    }

    /// Lets waiting tasks run a while without expecting anything to happen.
    func idle() async {
        for _ in 0..<30 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    /// The languages the engines under test are made with (build 15).
    var languages = DictationLanguages.auto

    func engine(_ model: FakeTranscriber, freeMB: Double? = 140) -> LocalDictationEngine {
        LocalDictationEngine(model: model, languages: languages, readiness: readiness, preparer: preparer,
                             availableMB: { freeMB }, clock: clock)
    }

    final class Calls {
        var found = 0
        var ready: [Result<DictationEngineInfo, DictationFailure>] = []
        var done: [Result<String, DictationFailure>] = []
        var failureCodes: [String] {
            ready.compactMap { if case .failure(let f) = $0 { return f.code } else { return nil } }
        }
    }

    /// Engines started by a test stay alive like the session keeps its engine.
    var kept: [LocalDictationEngine] = []

    func startEngine(_ engine: LocalDictationEngine) -> Calls {
        kept.append(engine)
        let calls = Calls()
        engine.start(language: .spanish, found: { calls.found += 1 }, ready: { calls.ready.append($0) })
        return calls
    }

    // MARK: - Before the mic opens

    func testMissingModelNeverOpensTheMicOrLoads() async {
        let model = FakeTranscriber()
        model.isInstalled = false
        readiness.prepared = [model.modelID]
        let calls = startEngine(engine(model))
        XCTAssertEqual(calls.found, 0)
        XCTAssertEqual(calls.failureCodes, ["localNotInstalled"])
        XCTAssertEqual(model.loads, 0)
        XCTAssertFalse(preparer.isPreparing(model.modelID))
    }

    func testFirstTapStartsTheFirstLoadOutsideTheDictation() async {
        let model = FakeTranscriber(keepsLoaded: false)
        let calls = startEngine(engine(model))
        XCTAssertEqual(calls.found, 0, "the mic never opens for a model this keyboard never loaded")
        XCTAssertEqual(calls.failureCodes, ["localFirstLoad"])
        XCTAssertTrue(preparer.isPreparing(model.modelID))
        // A second tap while it loads doesn't start a second load.
        let again = startEngine(engine(model))
        XCTAssertEqual(again.failureCodes, ["localFirstLoad"])
        clock.advance(42)
        model.loadGate.open()
        await settle { !preparer.isPreparing(model.modelID) }
        XCTAssertEqual(model.loads, 1)
        XCTAssertTrue(readiness.wasPrepared(model.modelID))
        XCTAssertFalse(model.isLoaded, "a model that isn't kept loaded is let go after its first load")
        XCTAssertEqual(lines, ["First load of parakeet-ultra: ready · 42.0 s"])
        // Now the tap dictates.
        let third = startEngine(engine(model))
        XCTAssertEqual(third.found, 1)
        await settle { !third.ready.isEmpty }
        XCTAssertEqual(third.failureCodes, [])
    }

    func testAFailedFirstLoadIsNotRemembered() async {
        let model = FakeTranscriber()
        model.loadFails = true
        _ = startEngine(engine(model))
        model.loadGate.open()
        await settle { !preparer.isPreparing(model.modelID) }
        XCTAssertFalse(readiness.wasPrepared(model.modelID))
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("First load of parakeet-ultra: failed (FakeModelError"), lines[0])
    }

    func testOneFirstLoadAtATime() async {
        let parakeet = FakeTranscriber(modelID: "parakeet-ultra")
        let whisper = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        _ = startEngine(engine(parakeet))
        let calls = startEngine(engine(whisper))
        XCTAssertEqual(calls.failureCodes, ["localFirstLoad"])
        XCTAssertEqual(whisper.loads, 0)
        if case .failure(let failure) = calls.ready.first {
            XCTAssertTrue(failure.message.hasPrefix("Another model is getting ready"), failure.message)
        }
        parakeet.loadGate.open()
        await settle { !preparer.isPreparing(parakeet.modelID) }
    }

    func testLowMemoryRefusesBeforeTheMic() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.memoryNeedMB = 120
        let calls = startEngine(engine(model, freeMB: 80))
        XCTAssertEqual(calls.found, 0)
        XCTAssertEqual(calls.failureCodes, ["localLowMemory"])
        XCTAssertEqual(model.loads, 0)
    }

    func testALoadedModelSkipsTheMemoryCheck() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        try? await model.load()
        model.memoryNeedMB = 120
        let calls = startEngine(engine(model, freeMB: 80))
        XCTAssertEqual(calls.found, 1)
        await settle { !calls.ready.isEmpty }
        XCTAssertEqual(calls.failureCodes, [])
    }

    func testUnknownMemoryDoesNotBlock() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        let calls = startEngine(engine(model, freeMB: nil))
        XCTAssertEqual(calls.found, 1)
        model.loadGate.open()
        await settle { !calls.ready.isEmpty }
        XCTAssertEqual(calls.failureCodes, [])
    }

    func testLoadFailureEndsWithItsOwnCode() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadFails = true
        let calls = startEngine(engine(model))
        model.loadGate.open()
        await settle { !calls.ready.isEmpty }
        XCTAssertEqual(calls.failureCodes, ["localLoadFailed"])
    }

    // MARK: - With the session

    func session(_ model: FakeTranscriber, recorder: FakeRecorder) -> (DictationSession, () -> DictationEnd?) {
        var end: DictationEnd?
        let parts = DictationParts(recorder: recorder, makeEngine: { [unowned self] in self.engine(model) },
                                   hearsBothLanguages: true)
        let session = DictationSession(language: .spanish, parts: parts, clock: clock)
        session.onEnd = { end = $0 }
        return (session, { end })
    }

    func testDictatesEverythingSaidEvenWhileTheModelLoaded() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        XCTAssertTrue(recorder.isOn, "the mic opens once the files are found, while the model loads")
        recorder.speak(seconds: 1)          // before the model is ready: waits in memory
        model.loadGate.open()
        await settle { model.isLoaded }
        await idle()
        recorder.speak(seconds: 0.5)
        session.finish()
        await settle { model.written.count == 1 }
        XCTAssertEqual(model.written[0].count, 24_000, "all 1.5 s reach the model")
        model.writeGate.open()
        await settle { end() != nil }
        XCTAssertEqual(end()?.text, "Vos sabés que ahorita no puedo.")
        XCTAssertEqual(end()?.report.engine, "Parakeet")
        XCTAssertTrue(model.isLoaded, "Parakeet stays loaded for the next dictation")
        let line = end()?.report.line ?? ""
        XCTAssertTrue(line.contains("engine parakeet-ultra"), line)
        XCTAssertTrue(line.contains("model ran"), line)
        XCTAssertFalse(line.contains("ahorita"), "the log never holds the words")
    }

    func testTheLanguagesPickedGoWithEachDictation_notWithTheLoadedModel() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        model.writeGate.open()
        for picked in [DictationLanguages.both, .spanish, .auto] {
            languages = picked
            let recorder = FakeRecorder()
            let (session, end) = session(model, recorder: recorder)
            session.start()
            await settle { model.isLoaded }
            await idle()
            recorder.speak(seconds: 1)
            session.finish()
            await settle { end() != nil }
            XCTAssertEqual(model.languagesAsked.last, picked)
            XCTAssertTrue(end()?.report.line.contains("languages \(picked.rawValue)") == true, end()?.report.line ?? "")
        }
        XCTAssertEqual(model.languagesAsked, [.both, .spanish, .auto], "the same loaded model, asked anew each time")
        XCTAssertEqual(model.loads, 1)
    }

    func testSilenceNeverReachesTheModel() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        await settle { model.isLoaded }
        await idle()
        // Faint hiss (about -60 dBFS), the kind Parakeet turned into "Yeah." on the Mac.
        for _ in 0..<50 { recorder.speakQuietly() }
        session.finish()
        await settle { end() != nil }
        XCTAssertEqual(model.written.count, 0)
        XCTAssertEqual(end()?.failure?.code, "noWords")
        XCTAssertTrue(end()?.report.line.contains("too quiet") ?? false)
    }

    func testCancelWhileWritingTypesNothingAndLetsWhisperGoAfterwards() async {
        let model = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        await settle { model.isLoaded }
        await idle()
        recorder.speak(seconds: 1)
        session.finish()
        await settle { model.written.count == 1 }
        session.cancel(reason: "test")
        XCTAssertEqual(end()?.text, nil)
        XCTAssertTrue(model.isLoaded, "not let go mid-transcription")
        model.writeGate.open()
        await settle { !model.isLoaded }
        XCTAssertEqual(model.unloads, 1)
        XCTAssertEqual(end()?.report.outcome, "cancelled (test)", "nothing came back after the cancel")
    }

    func testCancelWhileLoadingNeverSaysReady() async {
        let model = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        readiness.prepared = [model.modelID]
        let engine = engine(model)
        let calls = startEngine(engine)
        XCTAssertEqual(calls.found, 1)
        engine.cancel()
        model.loadGate.open()
        await settle { model.loads == 1 && !model.isLoaded }
        await idle()
        XCTAssertTrue(calls.ready.isEmpty)
        XCTAssertEqual(model.unloads, 1, "a model that isn't kept is let go when the load ends after a cancel")
    }

    func testWhisperIsLetGoAfterEachDictation() async {
        let model = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        model.writeGate.open()
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        await settle { model.isLoaded }
        await idle()
        recorder.speak(seconds: 1)
        session.finish()
        await settle { end() != nil }
        XCTAssertNotNil(end()?.text)
        XCTAssertFalse(model.isLoaded)
        XCTAssertEqual(model.unloads, 1)
    }

    func testTranscriptionFailureHasItsOwnCode() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        model.writeGate.open()
        model.writeFails = true
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        await settle { model.isLoaded }
        await idle()
        recorder.speak(seconds: 1)
        session.finish()
        await settle { end() != nil }
        XCTAssertEqual(end()?.failure?.code, "localFailed")
    }

    // MARK: - Letting go (the review of 2026-12-07)

    func testACancelledLoadNeverLetsGoUnderTheNextDictation() async {
        // Tap, × while Whisper loads, tap again: the second joins the same load, and the first's end
        // doesn't pull Whisper out from under it.
        let model = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        readiness.prepared = [model.modelID]
        let first = engine(model)
        _ = startEngine(first)
        first.cancel()
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        XCTAssertTrue(recorder.isOn)
        model.loadGate.open()
        await settle { model.isLoaded }
        await idle()
        XCTAssertTrue(model.isLoaded, "still loaded for the second dictation")
        XCTAssertEqual(model.loads, 1, "one load, joined")
        recorder.speak(seconds: 1)
        model.writeGate.open()
        session.finish()
        await settle { end() != nil }
        XCTAssertEqual(end()?.text, "Vos sabés que ahorita no puedo.")
        XCTAssertFalse(model.isLoaded, "let go once the last dictation ended")
        XCTAssertEqual(model.unloads, 1)
    }

    func testACancelledTranscriptionNeverWritesBesideTheNextOrLetsGoUnderIt() async {
        // Done, × while Whisper writes, tap again and talk: one transcription at a time, and Whisper stays
        // until the second one is written.
        let model = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        let recorder1 = FakeRecorder()
        let (first, _) = session(model, recorder: recorder1)
        first.start()
        await settle { model.isLoaded }
        await idle()
        recorder1.speak(seconds: 1)
        first.finish()
        await settle { model.written.count == 1 }
        first.cancel(reason: "test")
        let recorder2 = FakeRecorder()
        let (second, end) = session(model, recorder: recorder2)
        second.start()
        await idle()
        recorder2.speak(seconds: 1)
        second.finish()
        await settle { model.written.count == 2 }
        model.writeGate.open()
        await settle { end() != nil }
        XCTAssertEqual(end()?.text, "Vos sabés que ahorita no puedo.")
        XCTAssertEqual(model.mostWritingAtOnce, 1)
        XCTAssertFalse(model.isLoaded)
        XCTAssertEqual(model.unloads, 1)
    }

    func testLettingGoDuringATranscriptionWaitsForIt() async {
        // The emoji panel or a memory warning while Parakeet writes: the words still come back, then it goes.
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        let recorder = FakeRecorder()
        let (session, end) = session(model, recorder: recorder)
        session.start()
        await settle { model.isLoaded }
        await idle()
        recorder.speak(seconds: 1)
        session.finish()
        await settle { model.written.count == 1 }
        model.unload()
        XCTAssertTrue(model.isLoaded, "not under the transcription")
        model.writeGate.open()
        await settle { end() != nil }
        XCTAssertEqual(end()?.text, "Vos sabés que ahorita no puedo.")
        XCTAssertFalse(model.isLoaded, "let go right after")
    }

    func testLettingGoDuringAFirstLoadFreesItAfterwardsWithoutASecondLoad() async {
        // Parakeet picked (first load runs), then the emoji panel opens: it goes when the load ends, and a
        // tap meanwhile joins the running load instead of starting another.
        let model = FakeTranscriber()
        XCTAssertEqual(preparer.prepare(model), .started)
        model.unload()
        let calls = startEngine(engine(model))
        XCTAssertEqual(calls.failureCodes, ["localFirstLoad"])
        model.loadGate.open()
        await settle { !preparer.isPreparing(model.modelID) }
        XCTAssertEqual(model.loads, 1)
        XCTAssertFalse(model.isLoaded, "let go when the first load ended")
        XCTAssertEqual(model.unloads, 1)
        XCTAssertTrue(readiness.wasPrepared(model.modelID), "the compile happened, so the next load is quick")
    }

    func testAFirstLoadWaitsForMemory() async {
        let model = FakeTranscriber(modelID: "whisper-small", keepsLoaded: false)
        model.memoryNeedMB = 140
        preparerFreeMB = 100
        let calls = startEngine(engine(model))
        XCTAssertEqual(calls.found, 0)
        XCTAssertEqual(calls.failureCodes, ["localLowMemory"])
        XCTAssertEqual(model.loads, 0)
        XCTAssertFalse(preparer.isPreparing(model.modelID))
    }

    func testAModelRemovedWhileLoadedIsLetGo() async {
        let model = FakeTranscriber()
        readiness.prepared = [model.modelID]
        model.loadGate.open()
        try? await model.load()
        XCTAssertTrue(model.isLoaded)
        model.isInstalled = false
        let calls = startEngine(engine(model))
        XCTAssertEqual(calls.found, 0)
        XCTAssertEqual(calls.failureCodes, ["localNotInstalled"])
        XCTAssertFalse(model.isLoaded)
    }

    // MARK: - Pieces

    func testLoudestWindow() {
        XCTAssertEqual(LocalDictationEngine.loudestDBFS([]), LevelSummary.floorDBFS)
        XCTAssertEqual(LocalDictationEngine.loudestDBFS([Float](repeating: 0, count: 16_000)), LevelSummary.floorDBFS)
        // 0.9 s of near-silence, then one loud tenth of a second.
        let audio = [Float](repeating: 0.0005, count: 14_400) + [Float](repeating: 0.05, count: 1_600)
        XCTAssertEqual(LocalDictationEngine.loudestDBFS(audio), 20 * log10(0.05), accuracy: 0.01)
        XCTAssertGreaterThan(LocalDictationEngine.loudestDBFS(audio), LocalDictationEngine.speechGateDBFS)
        XCTAssertLessThan(LocalDictationEngine.loudestDBFS([Float](repeating: 0.001, count: 16_000)),
                          LocalDictationEngine.speechGateDBFS)
        // A click in the last few samples after silence is judged with the window before it, not alone.
        let click = [Float](repeating: 0.0005, count: 16_005) + [Float](repeating: 0.05, count: 5)
        XCTAssertLessThan(LocalDictationEngine.loudestDBFS(click), LocalDictationEngine.speechGateDBFS)
    }

    /// Beta 43: the app can't ask the keyboard, so what's ready is said in the settings they share.
    func testTheAppLearnsWhatTheKeyboardHasReady() throws {
        let names = ["LocalDictationTests.keyboard", "LocalDictationTests.shared"]
        let stores = try names.map { try XCTUnwrap(UserDefaults(suiteName: $0)) }
        func clear() { for (store, name) in zip(stores, names) { store.removePersistentDomain(forName: name) } }
        clear()
        defer { clear() }
        let app = DefaultsReadiness(defaults: stores[1], build: "43")
        let keyboard = DefaultsReadiness(defaults: stores[0], build: "43", shared: stores[1])
        XCTAssertFalse(app.wasPrepared("parakeet-ultra"))
        keyboard.markPrepared("parakeet-ultra")
        XCTAssertTrue(app.wasPrepared("parakeet-ultra"))
        XCTAssertFalse(DefaultsReadiness(defaults: stores[1], build: "44").wasPrepared("parakeet-ultra"), "an update starts it over in the app too")
        keyboard.forgetAll()
        XCTAssertFalse(app.wasPrepared("parakeet-ultra"))

        // Loaded before the two could share (no Full Access then): said the next time the keyboard looks.
        DefaultsReadiness(defaults: stores[0], build: "43").markPrepared("parakeet-ultra")
        XCTAssertFalse(app.wasPrepared("parakeet-ultra"))
        XCTAssertTrue(keyboard.wasPrepared("parakeet-ultra"))
        XCTAssertTrue(app.wasPrepared("parakeet-ultra"))

        // What the app's side says never makes the keyboard think it's ready.
        keyboard.forgetAll()
        app.markPrepared("parakeet-ultra")
        XCTAssertFalse(keyboard.wasPrepared("parakeet-ultra"))
    }

    /// The app and the keyboard must write the same mark, whatever language either one speaks: numbers and Apple's build name only.
    func testTheMarkIsTheSameForWhoeverAsks() throws {
        let mark = DefaultsReadiness.build()
        XCTAssertNotNil(mark.range(of: #"^\S+ · \d+\.\d+\.\d+ \d+[A-Z]\w*$"#, options: .regularExpression), mark)
        XCTAssertEqual(mark, DefaultsReadiness.build())
    }

    func testReadinessFollowsTheBuild() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LocalDictationTests"))
        defaults.removePersistentDomain(forName: "LocalDictationTests")
        let build12 = DefaultsReadiness(defaults: defaults, build: "12")
        XCTAssertFalse(build12.wasPrepared("parakeet-ultra"))
        build12.markPrepared("parakeet-ultra")
        XCTAssertTrue(build12.wasPrepared("parakeet-ultra"))
        XCTAssertFalse(DefaultsReadiness(defaults: defaults, build: "13").wasPrepared("parakeet-ultra"),
                       "an app or iOS update may make iOS compile the model again")
        XCTAssertFalse(build12.wasPrepared("parakeet-ultra@2026-12-08"), "a model downloaded again starts unprepared")
        build12.forgetAll()
        XCTAssertFalse(build12.wasPrepared("parakeet-ultra"))
        defaults.removePersistentDomain(forName: "LocalDictationTests")
    }

    func testErrorsAreLoggedWithoutTheirMessage() {
        struct Quoting: LocalizedError { var errorDescription: String? { "heard: ahorita" } }
        XCTAssertFalse(LocalDictationEngine.describe(Quoting()).contains("ahorita"))
    }

    /// Beta 31: Kirinki has nothing to compile for the Neural Engine, so its very first tap dictates.
    func testAModelThatLoadsAtOnce_needsNoFirstLoad() async throws {
        let model = FakeTranscriber(modelID: "kirinki-110m")
        model.needsFirstLoad = false
        model.loadGate.open()
        model.writeGate.open()
        model.lastNote = "hints: 190 words, 1 changed"
        let engine = LocalDictationEngine(model: model, readiness: readiness, preparer: preparer, availableMB: { 500 }, clock: clock)
        var found = false, ready: Result<DictationEngineInfo, DictationFailure>?, done: Result<String, DictationFailure>?
        engine.start(language: .english, found: { found = true }, ready: { ready = $0 })
        XCTAssertTrue(found, "the mic opens at the first tap")
        XCTAssertEqual(preparer.state, .idle, "no first load outside the dictation")
        await settle { ready != nil }
        guard case .success = ready else { return XCTFail("\(String(describing: ready))") }
        engine.append((0..<16_000).map { Float(sin(Double($0) * 0.3)) * 0.3 })
        engine.finish { done = $0 }
        await settle { done != nil }
        guard case .success(let text) = done else { return XCTFail("\(String(describing: done))") }
        XCTAssertEqual(text, model.text)
        XCTAssertEqual(engine.checks.last, "hints: 190 words, 1 changed", "what the model did besides writing goes in the log line")
    }

    func testChoiceDefaultsToWhatBuildsNineToElevenDid() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "DictationChoiceTests"))
        defaults.removePersistentDomain(forName: "DictationChoiceTests")
        XCTAssertEqual(DictationChoice.load(from: defaults), .elevenLabs)
        DictationChoice.parakeet.save(to: defaults)
        XCTAssertEqual(DictationChoice.load(from: defaults), .parakeet)
        defaults.set("gpt", forKey: DictationChoice.key)
        XCTAssertEqual(DictationChoice.load(from: defaults), .elevenLabs, "an unknown value falls back")
        XCTAssertEqual(DictationChoice.allCases.filter { !$0.isOnDevice }, [.auto, .elevenLabs, .gemini, .transcribeLive],
                       "only ElevenLabs (alone or with Parakeet behind it), Gemini (beta 36) and Transcribe Live (beta 37) leave the iPhone")
        DictationChoice.auto.save(to: defaults)
        XCTAssertEqual(DictationChoice.load(from: defaults), .auto)
        XCTAssertEqual(defaults.string(forKey: DictationChoice.key), "auto")
        XCTAssertEqual(DictationChoice.auto.title, "ElevenLabs+", "not \"Auto\": the languages row has that pill")
        defaults.removePersistentDomain(forName: "DictationChoiceTests")
    }

    func testAutoNote_saysParakeetTakesOverOffline() {
        XCTAssertEqual(DictationLanguages.both.note(for: .auto),
                       "ElevenLabs picks between English and Spanish only. Offline, Parakeet takes over: it has no language setting.")
        XCTAssertEqual(DictationLanguages.auto.note(for: .auto),
                       "ElevenLabs writes whatever language it hears. Offline, Parakeet takes over: it writes whatever language it hears.")
    }
}
