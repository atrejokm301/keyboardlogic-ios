import XCTest
@testable import SpikeKit

/// A clock turned by hand.
final class ManualClock: DictationClock {
    var now: TimeInterval = 1_000
    private var pending: [(at: TimeInterval, timer: ManualTimer)] = []

    func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) -> DictationTimer {
        let timer = ManualTimer(work)
        pending.append((now + seconds, timer))
        return timer
    }

    func advance(_ seconds: TimeInterval) {
        now += seconds
        let due = pending.filter { $0.at <= now }
        pending.removeAll { $0.at <= now }
        due.forEach { $0.timer.fire() }
    }
}

final class ManualTimer: DictationTimer {
    private var work: (() -> Void)?

    init(_ work: @escaping () -> Void) {
        self.work = work
    }

    func cancel() {
        work = nil
    }

    func fire() {
        let work = self.work
        self.work = nil
        work?()
    }
}

final class FakeRecorder: DictationRecorder {
    private var audio: (([Float]) -> Void)?
    private var failed: ((DictationFailure) -> Void)?
    var startNote: String?
    var starts = 0
    var stops = 0
    var isOn: Bool { audio != nil }

    func start(audio: @escaping ([Float]) -> Void, failed: @escaping (DictationFailure) -> Void) {
        starts += 1
        self.audio = audio
        self.failed = failed
    }

    func stop() {
        stops += 1
        audio = nil
        failed = nil
    }

    /// `seconds` of a voice-loud tone, in 20 ms chunks like the web view sends.
    func speak(seconds: Double) {
        let chunk = [Float](repeating: 0.05, count: 320)
        for _ in 0..<Int(seconds * 50) { audio?(chunk) }
    }

    /// 20 ms of faint hiss, about -60 dBFS (build 12: the local engines' silence gate).
    func speakQuietly() {
        audio?((0..<320).map { $0 % 2 == 0 ? Float(0.001) : Float(-0.001) })
    }

    func fail(_ code: String) {
        failed?(DictationFailure(code: code, message: code))
    }
}

final class FakeEngine: DictationEngine {
    var language: DictationLanguage?
    private var found: (() -> Void)?
    private var ready: ((Result<DictationEngineInfo, DictationFailure>) -> Void)?
    private var done: ((Result<String, DictationFailure>) -> Void)?
    var received = 0
    var finishAsked = false
    var cancelled = false
    var checks: [String] = ["fake model installed"]

    func start(language: DictationLanguage, found: @escaping () -> Void,
               ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        self.language = language
        self.found = found
        self.ready = ready
    }

    func append(_ samples: [Float]) {
        received += samples.count
    }

    /// The model is on the iPhone (said once, like the real engine).
    func find() {
        let found = self.found
        self.found = nil
        found?()
    }

    func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {
        finishAsked = true
        self.done = done
    }

    var onCancel: (() -> Void)?

    func cancel() {
        cancelled = true
        onCancel?()
    }

    func becomeReady() {
        find()
        ready?(.success(DictationEngineInfo(engine: "Fake", format: "16000 Hz")))
    }

    func refuse(_ code: String) {
        ready?(.failure(DictationFailure(code: code, message: "No model")))
    }

    func write(_ text: String) {
        done?(.success(text))
    }

    func failText(_ code: String) {
        done?(.failure(DictationFailure(code: code, message: "failed")))
    }

    /// Answers the text request with any result.
    func answer(_ result: Result<String, DictationFailure>) {
        done?(result)
    }
}

final class DictationTests: XCTestCase {
    var clock: ManualClock!
    var recorder: FakeRecorder!
    var engines: [FakeEngine] = []
    var session: DictationSession!
    var ends: [DictationEnd] = []
    var changes = 0

    var engine: FakeEngine { engines.last! }

    override func setUp() {
        clock = ManualClock()
        recorder = FakeRecorder()
        engines = []
        ends = []
        changes = 0
        session = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: { [unowned self] in
            let engine = FakeEngine()
            self.engines.append(engine)
            return engine
        }), clock: clock)
        session.onEnd = { [unowned self] in self.ends.append($0) }
        session.onChange = { [unowned self] in self.changes += 1 }
    }

    // MARK: The usual way

    func test_speakThenDone_typesTheText() {
        session.start()
        XCTAssertEqual(recorder.starts, 0, "the mic waits until the engine has found its model")
        XCTAssertEqual(engine.language, .spanish)
        XCTAssertEqual(session.phase, .starting)
        engine.find()
        XCTAssertEqual(recorder.starts, 1)
        engine.becomeReady()
        clock.advance(0.9)
        recorder.speak(seconds: 1)
        XCTAssertEqual(session.phase, .listening)
        XCTAssertGreaterThan(session.level, 0.3, "a voice-loud tone moves the bars")
        XCTAssertEqual(engine.received, 16_000)
        clock.advance(1)
        session.finish()
        XCTAssertEqual(session.phase, .finishing)
        XCTAssertFalse(recorder.isOn, "the mic goes off at done")
        XCTAssertTrue(engine.finishAsked)
        clock.advance(0.4)
        engine.write("  Hola, ¿cómo estás?  ")
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends.first?.text, "Hola, ¿cómo estás?")
        XCTAssertNil(ends.first?.failure)
        let report = ends.first!.report
        XCTAssertEqual(report.outcome, "typed")
        XCTAssertEqual(report.firstAudioMilliseconds, 900)
        XCTAssertEqual(report.textMilliseconds, 400)
        XCTAssertEqual(report.characters, 18)
        XCTAssertEqual(report.words, 3)
        XCTAssertEqual(report.audioSeconds, 1, accuracy: 0.01)
        XCTAssertEqual(report.engine, "Fake")
        XCTAssertEqual(report.checks, ["fake model installed"])
        XCTAssertFalse(engine.cancelled, "an engine that wrote the text isn't cancelled")
        XCTAssertEqual(session.phase, .ended)
    }

    func test_audioBeforeTheEngineIsReady_waitsAndIsHandedOver() {
        session.start()
        engine.find()
        recorder.speak(seconds: 0.5)
        XCTAssertEqual(engine.received, 0)
        engine.becomeReady()
        XCTAssertEqual(engine.received, 8_000, "everything heard so far")
        recorder.speak(seconds: 0.5)
        XCTAssertEqual(engine.received, 16_000)
    }

    func test_doneBeforeTheEngineIsReady_asksForTheTextOnceItIs() {
        session.start()
        engine.find()
        recorder.speak(seconds: 1)
        session.finish()
        XCTAssertFalse(engine.finishAsked)
        engine.becomeReady()
        XCTAssertEqual(engine.received, 16_000)
        XCTAssertTrue(engine.finishAsked)
        engine.write("ok")
        XCTAssertEqual(ends.first?.text, "ok")
    }

    // MARK: Ending early

    func test_doneBeforeAnyAudio_isACancel() {
        session.start()
        session.finish()
        XCTAssertEqual(ends.count, 1)
        XCTAssertNil(ends.first?.text)
        XCTAssertNil(ends.first?.failure)
        XCTAssertEqual(ends.first?.report.outcome, "cancelled (done before any audio)")
        XCTAssertFalse(recorder.isOn)
        XCTAssertTrue(engine.cancelled)
    }

    func test_cancel_typesNothing_andLateAnswersAreIgnored() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        session.cancel(reason: "the keyboard closed")
        engine.write("too late")
        clock.advance(60)
        XCTAssertEqual(ends.count, 1)
        XCTAssertNil(ends.first?.text)
        XCTAssertEqual(ends.first?.report.outcome, "cancelled (the keyboard closed)")
        XCTAssertTrue(engine.cancelled)
    }

    // MARK: Nobody listening for a moment (2026-12-19: turning the Duo closes the keyboard for 0.4 s)

    func test_theEndWaitsForWhoeverListensNext_andIsToldOnce() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.onEnd = nil
        session.finish()
        XCTAssertFalse(recorder.isOn, "the mic goes off at once")
        engine.write("Hola a todos")
        XCTAssertEqual(session.phase, .ended)
        XCTAssertTrue(ends.isEmpty)
        session.onEnd = { [unowned self] in self.ends.append($0) }
        XCTAssertEqual(ends.map(\.text), ["Hola a todos"])
        XCTAssertEqual(ends.first?.report.outcome, "typed")
        session.onEnd = { [unowned self] in self.ends.append($0) }
        XCTAssertEqual(ends.count, 1, "told once")
    }

    func test_listeningAgainBeforeTheText_getsItAsUsual() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.onEnd = nil
        session.finish()
        session.onEnd = { [unowned self] in self.ends.append($0) }
        XCTAssertTrue(ends.isEmpty)
        engine.write("ok")
        XCTAssertEqual(ends.map(\.text), ["ok"])
    }

    func test_cancelledBeforeAnybodyWasTold_thereIsNoTextAnyMore() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.onEnd = nil
        session.finish()
        engine.write("para otro campo")
        session.cancel(reason: "another field")
        session.onEnd = { [unowned self] in self.ends.append($0) }
        XCTAssertEqual(ends.count, 1)
        XCTAssertNil(ends.first?.text, "it must never reach another field")
        XCTAssertEqual(ends.first?.report.outcome, "cancelled (another field)")
        XCTAssertEqual(ends.first?.report.words, 3, "the log still says how much was lost")
    }

    func test_aFailureWaitsToo_andACancelTakesItBack() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.onEnd = nil
        session.finish()
        engine.failText("cloudRefused")
        session.cancel(reason: "the keyboard closed")
        session.onEnd = { [unowned self] in self.ends.append($0) }
        XCTAssertNil(ends.first?.failure)
        XCTAssertEqual(ends.first?.report.outcome, "cancelled (the keyboard closed)")
    }

    func test_aCancelAfterTheEndWasTold_changesNothing() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        engine.write("ok")
        session.cancel(reason: "the keyboard closed")
        XCTAssertEqual(ends.map(\.text), ["ok"])
    }

    func test_noAudio_failsAfterTheLimit() {
        session.start()
        engine.becomeReady()
        clock.advance(DictationSession.noAudioLimit - 0.1)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(0.2)
        XCTAssertEqual(ends.first?.failure?.code, "noAudio")
        XCTAssertFalse(recorder.isOn)
        XCTAssertTrue(engine.cancelled)
    }

    func test_anEngineThatNeverFindsItsModel_failsWithItsOwnCode() {
        session.start()
        clock.advance(DictationSession.modelCheckLimit - 0.1)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(0.2)
        XCTAssertEqual(ends.first?.failure?.code, "engineSilent")
        XCTAssertEqual(recorder.starts, 0)
        XCTAssertTrue(engine.cancelled)
    }

    func test_theNoAudioLimitStartsWhenTheMicOpens() {
        session.start()
        clock.advance(4)
        engine.find()
        XCTAssertEqual(recorder.starts, 1)
        clock.advance(DictationSession.noAudioLimit - 0.5)   // 9.5 s after the tap, 5.5 s after the mic
        XCTAssertTrue(ends.isEmpty)
        clock.advance(1)
        XCTAssertEqual(ends.first?.failure?.code, "noAudio")
        XCTAssertEqual(ends.first?.report.modelFoundMilliseconds, 4_000)
    }

    func test_aSwitchBeforeTheMicOpens_givesTheNewEngineTheWholeModelCheck() {
        session.start()
        clock.advance(4)
        session.switchLanguage()
        clock.advance(DictationSession.modelCheckLimit - 0.5)
        XCTAssertTrue(ends.isEmpty)
        engine.find()
        XCTAssertEqual(recorder.starts, 1)
    }

    func test_audioInTime_stopsTheNoAudioLimit() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 0.2)
        clock.advance(DictationSession.noAudioLimit + 1)
        XCTAssertTrue(ends.isEmpty)
    }

    func test_noModel_failsWithoutOpeningTheMic() {
        session.start()
        engine.refuse("notInstalled")
        XCTAssertEqual(ends.first?.failure?.code, "notInstalled")
        XCTAssertEqual(ends.first?.report.outcome, "failed: notInstalled")
        XCTAssertEqual(recorder.starts, 0, "no orange dot, no paused music for a missing model")
    }

    func test_aModelMissingAfterTheMicOpened_closesIt() {
        session.start()
        engine.find()
        recorder.speak(seconds: 0.3)
        engine.refuse("startFailed")
        XCTAssertEqual(ends.first?.failure?.code, "startFailed")
        XCTAssertFalse(recorder.isOn)
    }

    func test_anEngineThatRefusesAtOnce_neverOpensTheMic() {
        let refusing = DictationSession(language: .english, parts: DictationParts(recorder: recorder, makeEngine: {
            RefusingEngine()
        }), clock: clock)
        var ended: DictationEnd?
        refusing.onEnd = { ended = $0 }
        refusing.start()
        XCTAssertEqual(recorder.starts, 0)
        XCTAssertEqual(ended?.failure?.code, "notInstalled")
    }

    func test_textTimeout() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        clock.advance(DictationSession.textLimit + 0.1)
        XCTAssertEqual(ends.first?.failure?.code, "textTimeout")
        XCTAssertTrue(engine.cancelled)
    }

    func test_noWords_isShownAsAFailure() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        engine.write("   ")
        XCTAssertNil(ends.first?.text)
        XCTAssertEqual(ends.first?.failure?.code, "noWords")
    }

    func test_micStopsByItselfAfterAudio_stillWritesWhatWasHeard() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        recorder.fail("interrupted")
        XCTAssertEqual(session.phase, .finishing)
        XCTAssertTrue(engine.finishAsked)
        engine.write("hasta aquí")
        XCTAssertEqual(ends.first?.text, "hasta aquí")
        XCTAssertEqual(ends.first?.report.notes.first, "the mic stopped by itself (interrupted)")
        XCTAssertEqual(ends.first?.report.notes.last?.hasPrefix("sound: loudest "), true, "how loud it was, for the log")
    }

    func test_micFailsBeforeAudio_fails() {
        session.start()
        engine.find()
        recorder.fail("NotAllowedError")
        XCTAssertEqual(ends.first?.failure?.code, "NotAllowedError")
        XCTAssertTrue(engine.cancelled)
    }

    func test_theLongestDictation_finishesByItself() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: DictationSession.longest + 1)
        XCTAssertEqual(session.phase, .finishing)
        XCTAssertEqual(engine.received, Int(DictationSession.longest) * DictationSession.sampleRate)
        engine.write("largo")
        XCTAssertEqual(ends.first?.report.reachedLongest, true)
    }

    // MARK: Language

    func test_switchingLanguage_handsANewEngineEverythingHeard() {
        session.start()
        let spanish = engine
        spanish.becomeReady()
        recorder.speak(seconds: 1)
        session.switchLanguage()
        XCTAssertTrue(spanish.cancelled)
        XCTAssertEqual(engines.count, 2)
        XCTAssertEqual(engine.language, .english)
        XCTAssertEqual(session.language, .english)
        engine.becomeReady()
        XCTAssertEqual(engine.received, 16_000, "the new engine hears it all again")
        recorder.speak(seconds: 0.5)
        XCTAssertEqual(engine.received, 24_000)
        spanish.becomeReady()   // a late answer from the replaced engine changes nothing
        XCTAssertEqual(spanish.received, 16_000)
        session.finish()
        engine.write("hello")
        XCTAssertEqual(ends.first?.text, "hello")
        XCTAssertEqual(ends.first?.report.language, .english)
        XCTAssertEqual(ends.first?.report.languageSwitches, 1)
    }

    func test_switchBeforeTheModelIsFound_theNewEngineOpensTheMic_once() {
        session.start()
        let spanish = engine
        session.switchLanguage()
        spanish.find()   // the replaced engine's late answer opens nothing
        XCTAssertEqual(recorder.starts, 0)
        engine.find()
        XCTAssertEqual(recorder.starts, 1)
        session.switchLanguage()
        engine.find()    // the mic is open already
        XCTAssertEqual(recorder.starts, 1)
        XCTAssertEqual(engines.count, 3)
    }

    func test_noSwitchWhileWriting() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        session.switchLanguage()
        XCTAssertEqual(engines.count, 1)
        XCTAssertEqual(session.language, .spanish)
    }

    // MARK: The log

    func test_theLogLine_neverHoldsTheWords() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 2)
        session.finish()
        engine.write("secreto número uno")
        let line = ends.first!.report.line
        XCTAssertFalse(line.contains("secreto"), line)
        XCTAssertFalse(line.contains("número"), line)
        XCTAssertTrue(line.contains("Dictation es-US: typed"), line)
        XCTAssertTrue(line.contains("model found 0 ms after the tap"), line)
        XCTAssertTrue(line.contains("18 characters, 3 words"), line)
        XCTAssertTrue(line.contains("2.0 s of audio"), line)
        XCTAssertTrue(line.contains("checks: fake model installed"), line)
        XCTAssertFalse(line.contains("mic:"), "a mic that says nothing about itself adds nothing")
    }

    /// Build 11: the mic's own note (which of iOS's voice processing it got) goes in the line.
    func test_theLogLine_saysWhatTheMicGot() {
        recorder.startNote = "mic: voiceIsolation on, echoCancellation on"
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        engine.write("hola")
        let line = ends.first!.report.line
        XCTAssertTrue(line.contains("mic: voiceIsolation on, echoCancellation on"), line)
    }

    func test_theBarHearsAboutChanges_butTheLevelAtMostTenTimesASecond() {
        session.start()
        engine.becomeReady()
        recorder.speak(seconds: 1)   // 50 chunks with no time passing
        XCTAssertEqual(changes, 1, "listening and the first level together")
        clock.advance(0.1)
        recorder.speak(seconds: 0.02)
        XCTAssertEqual(changes, 2)
    }

    // MARK: Typing it

    func test_insertion_spacesAroundTheText() {
        XCTAssertEqual(DictationText.insertion("Hola.", before: nil), "Hola. ")
        XCTAssertEqual(DictationText.insertion("Hola.", before: ""), "Hola. ")
        XCTAssertEqual(DictationText.insertion("Hola.", before: "Dije: "), "Hola. ")
        XCTAssertEqual(DictationText.insertion("Hola.", before: "Dije:"), " Hola. ")
        XCTAssertEqual(DictationText.insertion("hola", before: "ok\n"), "hola ")
        XCTAssertEqual(DictationText.insertion("qué tal?", before: "¿"), "qué tal? ")
        XCTAssertEqual(DictationText.insertion(", y vos", before: "bien"), ", y vos ")
        XCTAssertEqual(DictationText.insertion("hola ", before: "x"), " hola ")
    }

    func test_insertion_straightQuotesOpenAfterASpace_andCloseAfterAWord() {
        XCTAssertEqual(DictationText.insertion("sí", before: "dijo \""), "sí ")
        XCTAssertEqual(DictationText.insertion("Hola", before: "dijo \"sí\""), " Hola ")
        XCTAssertEqual(DictationText.insertion("hola", before: "\""), "hola ")
        XCTAssertEqual(DictationText.insertion("hola", before: "it's '"), "hola ")
        XCTAssertEqual(DictationText.insertion("hola", before: "the dogs'"), " hola ")
    }

    func test_insertion_inTheMiddle_addsNoSecondSpace() {
        XCTAssertEqual(DictationText.insertion("hola", before: "foo ", after: " bar"), "hola")
        XCTAssertEqual(DictationText.insertion("hola", before: "foo ", after: ", bar"), "hola")
        XCTAssertEqual(DictationText.insertion("hola", before: "foo ", after: "\nbar"), "hola")
        XCTAssertEqual(DictationText.insertion("hola", before: "foo ", after: "bar"), "hola ")
        XCTAssertEqual(DictationText.insertion("hola", before: "foo ", after: ""), "hola ")
    }

    func test_join_putsOneSpaceBetweenPieces() {
        XCTAssertEqual(DictationText.join("", "Hola."), "Hola.")
        XCTAssertEqual(DictationText.join("Hola.", "Mañana"), "Hola. Mañana")
        XCTAssertEqual(DictationText.join("Hola. ", "Mañana"), "Hola. Mañana")
        XCTAssertEqual(DictationText.join("Hola", " mañana"), "Hola mañana")
        XCTAssertEqual(DictationText.join("Hola", ", mañana"), "Hola, mañana")
    }

    func test_level() {
        XCTAssertEqual(DictationText.level(of: [Float](repeating: 0, count: 320)), 0)
        XCTAssertEqual(DictationText.level(of: [Float](repeating: 1, count: 320)), 1)
        XCTAssertEqual(DictationText.level(of: [Float](repeating: 0.01, count: 320)), 0.375, accuracy: 0.01)
    }
}

/// An engine with no model: it says so the moment it's asked.
private final class RefusingEngine: DictationEngine {
    var checks: [String] = []

    func start(language: DictationLanguage, found: @escaping () -> Void,
               ready: @escaping (Result<DictationEngineInfo, DictationFailure>) -> Void) {
        ready(.failure(DictationFailure(code: "notInstalled", message: "No model")))
    }

    func append(_ samples: [Float]) {}
    func finish(_ done: @escaping (Result<String, DictationFailure>) -> Void) {}
    func cancel() {}
}


/// Build 36 ("ElevenLabs+"): Parakeet takes over when ElevenLabs fails, with everything heard so far.
final class DictationFallbackTests: XCTestCase {
    var clock: ManualClock!
    var recorder: FakeRecorder!
    var firsts: [FakeEngine] = []
    var backups: [FakeEngine] = []
    var session: DictationSession!
    var ends: [DictationEnd] = []

    override func setUp() {
        clock = ManualClock()
        recorder = FakeRecorder()
        firsts = []
        backups = []
        ends = []
        session = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: { [unowned self] in
            let engine = FakeEngine()
            engine.checks = ["no ElevenLabs session after 4 s"]
            self.firsts.append(engine)
            return engine
        }, hearsBothLanguages: true, fallback: DictationFallback(name: "Parakeet") { [unowned self] in
            let engine = FakeEngine()
            engine.checks = ["engine parakeet-ultra"]
            self.backups.append(engine)
            return engine
        }), clock: clock)
        session.onEnd = { [unowned self] in self.ends.append($0) }
    }

    /// No internet: ElevenLabs never starts, so the mic never opened. Parakeet takes over before any audio.
    func test_firstEngineFailsToStart_backupTakesOver_andOpensTheMic() {
        session.start()
        firsts[0].refuse("cloudNoAnswer")
        XCTAssertTrue(firsts[0].cancelled)
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(recorder.starts, 0, "still no mic until Parakeet finds its model")
        backups[0].find()
        XCTAssertEqual(recorder.starts, 1)
        backups[0].becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        backups[0].write("Hola.")
        XCTAssertEqual(ends.first?.text, "Hola.")
        XCTAssertEqual(ends.first?.report.engine, "Fake")
        XCTAssertEqual(ends.first?.report.checks, ["engine parakeet-ultra"])
        let note = ends.first?.report.notes.first ?? ""
        XCTAssertTrue(note.hasPrefix("the first engine failed (cloudNoAnswer): Parakeet took over"), note)
        XCTAssertTrue(note.contains("its checks: no ElevenLabs session after 4 s"), note)
    }

    /// ElevenLabs dropped in the middle of a dictation and says so at done: Parakeet gets the whole
    /// recording.
    func test_failureAtDone_backupGetsEverythingHeard_andWritesTheText() {
        session.start()
        firsts[0].becomeReady()
        recorder.speak(seconds: 2)
        XCTAssertEqual(firsts[0].received, 32_000)
        session.finish()
        firsts[0].failText("cloudClosed")
        XCTAssertEqual(session.phase, .finishing)
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(recorder.starts, 1, "the mic doesn't open again")
        backups[0].becomeReady()
        XCTAssertEqual(backups[0].received, 32_000, "everything heard so far")
        XCTAssertTrue(backups[0].finishAsked, "asked for the text once ready")
        backups[0].write("Todo lo que dije.")
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends.first?.text, "Todo lo que dije.")
        XCTAssertEqual(ends.first?.report.notes.first?.hasPrefix("Fake failed (cloudClosed): Parakeet took over"), true)
    }

    /// ElevenLabs never sends the text: after the text limit, Parakeet gets its own full limit.
    func test_textTimeout_backupTakesOver_withItsOwnLimit() {
        session.start()
        firsts[0].becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        clock.advance(DictationSession.textLimitWithBackup - 0.1)
        XCTAssertTrue(backups.isEmpty, "ElevenLabs gets its (shorter) limit first")
        clock.advance(0.1)
        XCTAssertEqual(backups.count, 1)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(DictationSession.textLimit - 1)
        backups[0].becomeReady()
        backups[0].write("Ya.")
        XCTAssertEqual(ends.first?.text, "Ya.")
    }

    /// The backup is used once: when it fails too, the dictation ends with its failure.
    func test_backupFailsToo_endsWithItsFailure() {
        session.start()
        firsts[0].refuse("cloud auth_error")
        backups[0].refuse("localNotInstalled")
        XCTAssertEqual(ends.first?.failure?.code, "localNotInstalled")
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(session.phase, .ended)
    }

    /// Nothing said: another engine can't help.
    func test_tooShort_isNotHandedOn() {
        session.start()
        firsts[0].becomeReady()
        recorder.speak(seconds: 0.05)
        session.finish()
        firsts[0].failText("cloudTooShort")
        XCTAssertTrue(backups.isEmpty)
        XCTAssertEqual(ends.first?.failure?.code, "cloudTooShort")
    }

    /// A late answer from the engine that failed is ignored.
    func test_lateAnswerFromTheFailedEngine_isIgnored() {
        session.start()
        firsts[0].becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        firsts[0].failText("cloudClosed")
        firsts[0].write("late")
        XCTAssertTrue(ends.isEmpty)
        backups[0].becomeReady()
        backups[0].write("Bueno.")
        XCTAssertEqual(ends.first?.text, "Bueno.")
    }

    /// The first engine stays silent past the model check: the backup gets its own model check.
    func test_silentFirstEngine_backupGetsItsOwnModelCheck() {
        session.start()
        clock.advance(DictationSession.modelCheckLimit)
        XCTAssertEqual(backups.count, 1)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(DictationSession.modelCheckLimit - 0.5)
        backups[0].find()
        XCTAssertEqual(recorder.starts, 1)
        clock.advance(1)
        XCTAssertTrue(ends.isEmpty, "the mic's own limit starts once it opens")
    }

    /// After the takeover, a language switch makes another backup engine (never ElevenLabs again).
    func test_languageSwitchAfterTakeover_usesTheBackup() {
        session.start()
        firsts[0].refuse("cloudNoAnswer")
        backups[0].becomeReady()
        recorder.speak(seconds: 1)
        session.switchLanguage()
        XCTAssertEqual(firsts.count, 1)
        XCTAssertEqual(backups.count, 2)
        backups[1].becomeReady()
        XCTAssertEqual(backups[1].received, 16_000)
    }

    /// Build 36 review: a key or credits problem doesn't hide behind the backup: the text is typed and the
    /// end carries ElevenLabs' message for the bar.
    func test_accountProblem_backupWrites_andTheNoticeSaysWhy() {
        session.start()
        firsts[0].becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        firsts[0].answer(.failure(DictationFailure(code: "cloud quota_exceeded", message: "Your ElevenLabs credits ran out.")))
        backups[0].becomeReady()
        backups[0].write("Hola.")
        XCTAssertEqual(ends.first?.text, "Hola.")
        XCTAssertNil(ends.first?.failure)
        XCTAssertEqual(ends.first?.notice, "Your ElevenLabs credits ran out.")
    }

    /// A connection problem needs nothing from the user: no notice.
    func test_connectionProblem_noNotice() {
        session.start()
        firsts[0].refuse("cloudOffline -1009")
        backups[0].becomeReady()
        recorder.speak(seconds: 1)
        session.finish()
        backups[0].write("Hola.")
        XCTAssertNil(ends.first?.notice)
        XCTAssertTrue(DictationFallback.needsUser("cloudKey http 401"))
        XCTAssertTrue(DictationFallback.needsUser("cloud auth_error"))
        XCTAssertTrue(DictationFallback.needsUser("cloud unaccepted_terms"))
        XCTAssertFalse(DictationFallback.needsUser("cloudNoAnswer"))
    }

    /// The log names the engine it backs up when that one failed before naming itself, and keeps the failed
    /// engine's last lines (it's cancelled before they're read).
    func test_note_namesTheEngine_andKeepsItsLastLines() {
        var made: [FakeEngine] = []
        let named = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: {
            let engine = FakeEngine()
            engine.checks = ["session"]
            engine.onCancel = { engine.checks.append("stopped by the keyboard") }
            made.append(engine)
            return engine
        }, fallback: DictationFallback(name: "Parakeet", replacing: "ElevenLabs") { FakeEngine() }), clock: clock)
        var ended: DictationEnd?
        named.onEnd = { ended = $0 }
        named.start()
        clock.advance(DictationSession.modelCheckLimit)
        named.cancel(reason: "test")
        let note = ended?.report.notes.first ?? ""
        XCTAssertTrue(note.hasPrefix("ElevenLabs failed (engineSilent): Parakeet took over"), note)
        XCTAssertTrue(note.contains("its checks: session; stopped by the keyboard"), note)
    }

    /// The real ElevenLabs engine (with a pretend connection) failing to connect hands over to the backup.
    func test_realCloudEngine_offlineAtConnect_handsOver() {
        let socket = FakeSocket()
        var cloud: CloudDictationEngine?
        var made: [FakeEngine] = []
        let real = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: {
            let engine = CloudDictationEngine(socket: socket, clock: self.clock)
            cloud = engine
            return engine
        }, hearsBothLanguages: true, fallback: DictationFallback(name: "Parakeet", replacing: "ElevenLabs") {
            let engine = FakeEngine()
            made.append(engine)
            return engine
        }), clock: clock)
        var ended: DictationEnd?
        real.onEnd = { ended = $0 }
        real.start()
        XCTAssertNotNil(cloud)
        socket.drop(DictationSocketEnd(errorCode: -1009))
        XCTAssertEqual(made.count, 1, "Parakeet took over")
        made[0].becomeReady()
        XCTAssertEqual(recorder.starts, 1)
        recorder.speak(seconds: 1)
        real.finish()
        made[0].write("Sin internet.")
        XCTAssertEqual(ended?.text, "Sin internet.")
        XCTAssertTrue((ended?.report.notes.first ?? "").hasPrefix("ElevenLabs failed (cloudOffline -1009): Parakeet took over"),
                      ended?.report.notes.first ?? "")
    }

    /// Beta 45: a microphone with nothing to wait for says it's closed at once.
    func test_stopClosed_isAtOnce_unlessTheMicrophoneSaysOtherwise() {
        var closed = 0
        recorder.start(audio: { _ in }, failed: { _ in })
        recorder.stop { closed += 1 }
        XCTAssertFalse(recorder.isOn)
        XCTAssertEqual(closed, 1)
    }

    /// Without a fallback (every other engine pick), a failure ends the dictation as before.
    func test_withoutAFallback_failureEndsTheDictation() {
        var engines: [FakeEngine] = []
        let plain = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: {
            let engine = FakeEngine()
            engines.append(engine)
            return engine
        }), clock: clock)
        var ended: DictationEnd?
        plain.onEnd = { ended = $0 }
        plain.start()
        engines[0].refuse("cloudNoAnswer")
        XCTAssertEqual(ended?.failure?.code, "cloudNoAnswer")
        XCTAssertEqual(engines.count, 1)
    }
}
