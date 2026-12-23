import XCTest
@testable import SpikeKit

/// Build 27: the word lists as ElevenLabs' keyterm library, in the first audio message only.
final class KeytermLibraryTests: XCTestCase {
    // MARK: Which words go

    func test_build_keepsListOrder_andLeavesOutShortWords_listedWords_andUnsureOnes() {
        let library = KeytermLibrary.build(lists: [
            "# notes\n## Section\ncipote\nva\nvos\nnel ?\nvaya pues\nva pues\n",
            "## Books\nJob\nRut\nNoé\nHabacuc\nJesús\nJesus\nen el nombre de Jesús\n",
        ], skip: "## Spanish\nva\nvos\nnel\npaja\n## English\nJesús\n")
        XCTAssertEqual(library.terms, ["cipote", "vaya pues", "va pues", "Habacuc", "Jesus", "en el nombre de Jesús"])
        // va, vos, Job, Rut, Noé: single words of 3 letters or fewer. Jesús: on the skip list. "nel ?": unsure.
        XCTAssertEqual(library.leftOutShort, 5)
        XCTAssertEqual(library.leftOutListed, 1)
    }

    func test_build_skipListIgnoresCapitals_butNotAccents() {
        let library = KeytermLibrary.build(lists: ["Génesis\nGENESIS\nMaría\nmaria\n"], skip: "génesis\nMARÍA\n")
        XCTAssertEqual(library.terms, ["GENESIS", "maria"])
        XCTAssertEqual(library.leftOutListed, 2)
    }

    func test_build_dropsDuplicates_ignoringCapitals_andCountsThem() {
        let library = KeytermLibrary.build(lists: ["Habacuc\ncipote\n", "habacuc\nHabacuc\n"], skip: "")
        XCTAssertEqual(library.terms, ["Habacuc", "cipote"])
        XCTAssertEqual(library.duplicates, 2)
    }

    func test_build_sameWordWrittenTwoUnicodeWays_isOneTerm_sentComposed() {
        // "Jehová" with a precomposed ó, and with o + a combining accent.
        let composed = "Jehov\u{00F3}", decomposed = "Jehov\u{006F}\u{0301}"
        let library = KeytermLibrary.build(lists: [composed + "\n" + decomposed + "\n"], skip: "")
        XCTAssertEqual(library.terms.count, 1)
        XCTAssertEqual(library.terms.first?.unicodeScalars.count, 6)
    }

    func test_build_termOver50Characters_isLeftOut_50IsKept() {
        let fifty = "palabra" + String(repeating: "x", count: 43)
        let library = KeytermLibrary.build(lists: [fifty + "\n" + fifty + "y\n"], skip: "")
        XCTAssertEqual(fifty.count, 50)
        XCTAssertEqual(library.terms, [fifty])
        XCTAssertEqual(library.leftOutTooLong, 1)
    }

    func test_build_stopsAt10000Terms() {
        let many = (0..<10_005).map { "palabra\($0)" }.joined(separator: "\n")
        let library = KeytermLibrary.build(lists: [many], skip: "")
        XCTAssertEqual(library.terms.count, KeytermLibrary.termLimit)
        XCTAssertEqual(library.leftOutOverLimit, 5)
    }

    func test_build_emptyOrAllSkipped_givesNoLibrary() {
        XCTAssertEqual(KeytermLibrary.build(lists: [], skip: "").terms, [])
        XCTAssertEqual(KeytermLibrary.build(lists: ["# only notes\n\n", "va\nid\n"], skip: "").terms, [])
    }

    func test_build_extraSpacesInsideAPhrase_areOne() {
        XCTAssertEqual(KeytermLibrary.build(lists: ["vaya   pues\n"], skip: "vaya pues x\n").terms, ["vaya pues"])
        XCTAssertEqual(KeytermLibrary.build(lists: ["vaya   pues\n"], skip: "Vaya Pues\n").terms, [])
    }

    func test_fingerprint_sameListSameValue_changedListNewValue() {
        let a = KeytermLibrary.build(lists: ["cipote\nHabacuc\n"], skip: "")
        let b = KeytermLibrary.build(lists: ["cipote\nHabacuc\n"], skip: "")
        let c = KeytermLibrary.build(lists: ["cipote\nHabacuc\npisto\n"], skip: "")
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        XCTAssertNotEqual(a.fingerprint, c.fingerprint)
        XCTAssertEqual(a.fingerprint, "2-" + a.fingerprint.split(separator: "-")[1])
    }

    func test_summary_countsOnly_neverAWord() {
        let library = KeytermLibrary.build(lists: ["cipote\nva\nJesús\n"], skip: "Jesús\n")
        XCTAssertEqual(library.summary, "1 words, 2 left out (1 short, 1 on the skip list)")
        XCTAssertFalse(library.summary.contains("cipote"))
    }

    /// The real lists, as the keyboard bundles them: within ElevenLabs' limits, the words on the skip
    /// list out, the English look-alikes out, the Salvadoran and Bible words in.
    func test_realLists_fitElevenLabs_andLeaveOutTheSkippedWords() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("WordLists")
        func read(_ name: String) throws -> String {
            guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else {
                throw XCTSkip("WordLists/\(name) isn't next to SpikeKit")
            }
            return text
        }
        let library = KeytermLibrary.build(lists: [try read("salvadoreno.txt"), try read("biblia.txt")],
                                           skip: try read("keyterm-skip.txt"))
        XCTAssertGreaterThan(library.terms.count, 400)
        XCTAssertLessThanOrEqual(library.terms.count, KeytermLibrary.termLimit)
        XCTAssertTrue(library.terms.allSatisfy { !$0.isEmpty && $0.unicodeScalars.count <= KeytermLibrary.characterLimit })
        let lower = Set(library.terms.map { $0.lowercased() })
        for out in ["va", "vos", "nel", "paja", "job", "rut", "id", "mas", "sos", "jesús", "comés", "génesis", "amén", "sara"] {
            XCTAssertFalse(lower.contains(out), "\(out) should be left out")
        }
        for kept in ["cipote", "chivo", "pupusa", "decime", "habacuc", "nabucodonosor", "mefi-boset", "zacatecoluca", "vaya pues"] {
            XCTAssertTrue(lower.contains(kept), "\(kept) should be in")
        }
        // Nothing marked unsure went in.
        XCTAssertFalse(lower.contains("chiche"))
        XCTAssertFalse(lower.contains("simón"))
        XCTAssertEqual(library.leftOutTooLong + library.leftOutOverLimit, 0)
    }

    // MARK: The message

    func test_audioMessage_withoutLibrary_isExactlyAsBefore() {
        let samples = ArraySlice([Float](repeating: 0.25, count: 4))
        XCTAssertEqual(Scribe.audioMessage(samples, commit: false),
                       Scribe.audioMessage(samples, commit: false, keytermLibrary: []))
        let audio = Scribe.pcm16(samples).base64EncodedString()
        XCTAssertEqual(Scribe.audioMessage(samples, commit: true),
                       #"{"message_type":"input_audio_chunk","audio_base_64":"\#(audio)","commit":true,"sample_rate":16000}"#)
    }

    func test_audioMessage_withLibrary_isValidJSON_withTheWordsAsWritten() throws {
        let words = ["Jehová", "vaya pues", "Mefi-boset", "say \"hi\"", "a/b"]
        let message = Scribe.audioMessage(ArraySlice([Float](repeating: 0.25, count: 4)), commit: false, keytermLibrary: words)
        let object = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any])
        XCTAssertEqual(object["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(object["audio_base_64"] as? String,
                       Scribe.pcm16(ArraySlice([Float](repeating: 0.25, count: 4))).base64EncodedString())
        XCTAssertTrue(message.contains(#""commit":false"#))
        XCTAssertEqual(object["sample_rate"] as? Int, 16000)
        XCTAssertEqual(object["keyterm_library"] as? [String], words)
        XCTAssertFalse(message.contains(#"\/"#), "slashes are sent as they are")
    }

    // MARK: The engine

    private var clock = ManualClock()
    private var socket = FakeSocket()
    private var outcomes: [KeytermPolicy.Outcome] = []
    private var textResult: Result<String, DictationFailure>?

    private func engine(library: [String], socket: FakeSocket? = nil, retry: FakeSocket? = nil,
                        unheld: FakeSocket? = nil) -> CloudDictationEngine {
        let engine = CloudDictationEngine(socket: socket ?? self.socket,
                                          withoutKeyterms: retry.map { retry in { retry } },
                                          withoutLanguages: unheld.map { unheld in { unheld } },
                                          keytermLibrary: library, clock: clock)
        engine.onLibrary = { [unowned self] in outcomes.append($0) }
        return engine
    }

    private func libraries(in socket: FakeSocket) -> [[String]?] {
        socket.sent.map { message in
            let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any]
            return object?["keyterm_library"] as? [String]
        }
    }

    private static let started = #"{"message_type":"session_started","session_id":"s1","config":{"sample_rate":16000}}"#
    private static let partial = #"{"message_type":"partial_transcript","text":"hola"}"#
    private static let committed = #"{"message_type":"committed_transcript","text":"Qué chivo.","language_code":"es"}"#
    private static func problem(_ type: String) -> String { #"{"message_type":"\#(type)","error":"SECRET"}"# }

    func test_engine_sendsTheLibraryInTheFirstAudioMessageOnly() {
        let engine = engine(library: ["cipote", "Habacuc"])
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples * 3 + 10))
        engine.finish { [unowned self] in textResult = $0 }
        XCTAssertEqual(socket.audio.count, 4)
        XCTAssertEqual(libraries(in: socket), [["cipote", "Habacuc"], nil, nil, nil])
        XCTAssertTrue(engine.checks.contains("keyterm library sent (2 words)"))
    }

    func test_engine_withoutLibrary_sendsNone_andNeverReports() {
        let engine = engine(library: [])
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples * 2))
        socket.say(Self.partial)
        XCTAssertEqual(libraries(in: socket), [nil, nil])
        XCTAssertEqual(outcomes, [])
    }

    func test_engine_afterARetryBeforeAnyAudio_theLibraryGoesOnTheNewConnection() {
        let retry = FakeSocket()
        let engine = engine(library: ["cipote"], retry: retry)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        // Refused before its session: the engine tries once more without the keyterms in the address.
        socket.say(Self.problem("invalid_request"))
        XCTAssertEqual(retry.opened, 1)
        retry.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples * 2))
        XCTAssertEqual(socket.audio.count, 0)
        XCTAssertEqual(libraries(in: retry), [["cipote"], nil])
    }

    func test_engine_textAfterTheLibrary_reportsItTaken_once() {
        let engine = engine(library: ["cipote"])
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.started)
        // News before the library went says nothing about it.
        socket.say(Self.partial)
        XCTAssertEqual(outcomes, [])
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples))
        socket.say(Self.partial)
        socket.say(Self.partial)
        engine.finish { [unowned self] in textResult = $0 }
        socket.say(Self.committed)
        XCTAssertEqual(outcomes, [.started])
        XCTAssertEqual(try? textResult?.get(), "Qué chivo.")
    }

    func test_engine_inputErrorAfterTheLibrary_reportsItRefused_andTheDictationSaysSo() {
        let engine = engine(library: ["cipote"])
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples))
        socket.say(Self.problem("input_error"))
        socket.drop(DictationSocketEnd(closeCode: 1000))
        XCTAssertEqual(outcomes, [.refused])
        engine.finish { [unowned self] in textResult = $0 }
        guard case .failure(let failure)? = textResult else { return XCTFail("expected a failure") }
        XCTAssertEqual(failure.code, "cloud input_error")
        XCTAssertTrue(engine.checks.contains("ElevenLabs refused the keyterm library (cloud input_error)"))
        XCTAssertFalse(engine.checks.joined().contains("SECRET"))
    }

    /// Engines a test made, kept alive until it ends (an engine let go hears nothing more).
    private var kept: [CloudDictationEngine] = []

    /// A started engine whose library just went, on its own socket.
    private func libraryOut(_ socket: FakeSocket = FakeSocket()) -> (CloudDictationEngine, FakeSocket) {
        let engine = engine(library: ["cipote"], socket: socket)
        kept.append(engine)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples))
        return (engine, socket)
    }

    func test_engine_eachRefusalType_soonAfterTheLibrary_blamesIt() {
        for type in ["input_error", "invalid_request", "chunk_size_exceeded"] {
            outcomes = []
            let (_, socket) = libraryOut()
            clock.advance(0.2)
            socket.say(Self.problem(type))
            XCTAssertEqual(outcomes, [.refused], type)
        }
    }

    func test_engine_refusalLaterThanTheWindow_isOnlyNoAnswer() {
        let (engine, socket) = libraryOut()
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples * 40))
        clock.advance(CloudDictationEngine.libraryBlameWindow + 0.5)
        socket.say(Self.problem("input_error"))
        XCTAssertEqual(outcomes, [.noAnswer])
    }

    func test_engine_refusalAfterText_isntTheLibrarys() {
        let (_, socket) = libraryOut()
        socket.say(Self.partial)
        socket.say(Self.problem("input_error"))
        socket.say(Self.problem("invalid_request"))
        XCTAssertEqual(outcomes, [.started])
    }

    func test_engine_problemsAboutTheKeyOrTheLoad_sayNothingAboutTheLibrary() {
        for type in ["auth_error", "quota_exceeded", "rate_limited", "commit_throttled", "queue_overflow",
                     "resource_exhausted", "unaccepted_terms", "session_time_limit_exceeded", "insufficient_audio_activity"] {
            outcomes = []
            let (_, socket) = libraryOut()
            socket.say(Self.problem(type))
            socket.drop(DictationSocketEnd(closeCode: 1000))
            XCTAssertEqual(outcomes, [], type)
        }
    }

    func test_engine_anyOtherProblemAfterTheLibrary_isNoAnswer() {
        for type in ["error", "transcriber_error", "some_new_error", "something_exceeded"] {
            outcomes = []
            let (_, socket) = libraryOut()
            socket.say(Self.problem(type))
            XCTAssertEqual(outcomes, [.noAnswer], type)
        }
    }

    func test_engine_connectionClosedWithoutAWordAfterTheLibrary_isNoAnswer() {
        for code in [1000, 1008, 1009, 1011] {
            outcomes = []
            let (engine, socket) = libraryOut()
            socket.drop(DictationSocketEnd(closeCode: code))
            XCTAssertEqual(outcomes, [.noAnswer], "\(code) while listening")
            XCTAssertTrue(engine.checks.contains("no text after the keyterm library"))
        }
        outcomes = []
        let (engine, socket) = libraryOut()
        engine.finish { [unowned self] in textResult = $0 }
        socket.drop(DictationSocketEnd(closeCode: 1008))
        XCTAssertEqual(outcomes, [.noAnswer], "after done")
    }

    func test_engine_keyboardGivesUpWaitingForTheText_isNoAnswer() {
        let (engine, _) = libraryOut()
        engine.finish { [unowned self] in textResult = $0 }
        engine.cancel()
        XCTAssertEqual(outcomes, [.noAnswer])
    }

    func test_engine_stoppedWhileListening_saysNothingAboutTheLibrary() {
        let (engine, _) = libraryOut()
        engine.cancel()
        XCTAssertEqual(outcomes, [])
    }

    func test_engine_reportsOnce_evenWhenMoreComes() {
        let (engine, socket) = libraryOut()
        socket.say(Self.partial)
        socket.say(Self.problem("input_error"))
        engine.finish { [unowned self] in textResult = $0 }
        socket.drop(DictationSocketEnd(closeCode: 1008))
        XCTAssertEqual(outcomes, [.started])
    }

    func test_engine_afterTheRetryWithoutLanguages_theLibraryGoesOnThatConnection() {
        let unheld = FakeSocket()
        let engine = engine(library: ["cipote"], unheld: unheld)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.problem("invalid_request"))
        XCTAssertEqual(unheld.opened, 1)
        unheld.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples * 2))
        XCTAssertEqual(libraries(in: socket), [])
        XCTAssertEqual(libraries(in: unheld), [["cipote"], nil])
        // The refusal before the session was the languages' retry, not the library's.
        XCTAssertEqual(outcomes, [])
        unheld.say(Self.partial)
        XCTAssertEqual(outcomes, [.started])
    }

    // MARK: Whether it goes

    private var suites: [String] = []

    private func defaults() -> UserDefaults {
        let name = "KeytermLibraryTests-\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        super.tearDown()
    }

    private let lists = KeytermLibrary.build(lists: ["cipote\nHabacuc\n"], skip: "")

    func test_gate_goesUntilRefused_thenStaysOffInLaterProcessesOfThisBuild() {
        let store = defaults()
        let gate = KeytermLibraryGate(library: lists, build: "27", defaults: store)
        XCTAssertEqual(gate.takeTurn().terms, ["cipote", "Habacuc"])
        gate.note(.started)
        XCTAssertNil(store.string(forKey: KeytermLibraryGate.refusedKey), "taken never writes anything")
        gate.note(.refused)
        XCTAssertEqual(gate.takeTurn().terms, [])
        XCTAssertEqual(gate.takeTurn().note, "off (ElevenLabs refused this list)")
        // A new keyboard process, same build, same list.
        let later = KeytermLibraryGate(library: lists, build: "27", defaults: store)
        XCTAssertEqual(later.takeTurn().terms, [])
    }

    func test_gate_refusedList_isTriedAgainInANewBuild_orWhenTheListChanges() {
        let store = defaults()
        KeytermLibraryGate(library: lists, build: "27", defaults: store).note(.refused)
        XCTAssertEqual(KeytermLibraryGate(library: lists, build: "28", defaults: store).takeTurn().terms.count, 2)
        let changed = KeytermLibrary.build(lists: ["cipote\nHabacuc\npisto\n"], skip: "")
        XCTAssertEqual(KeytermLibraryGate(library: changed, build: "27", defaults: store).takeTurn().terms.count, 3)
    }

    func test_gate_noAnswer_skipsTheNext_twiceInARow_offForThisProcessOnly() {
        let store = defaults()
        let gate = KeytermLibraryGate(library: lists, build: "27", defaults: store)
        gate.note(.noAnswer)
        XCTAssertEqual(gate.summary, "the next dictation goes without")
        let skipped = gate.takeTurn()
        XCTAssertEqual(skipped.terms, [])
        XCTAssertEqual(skipped.note, "skipped once (no answer with it last time)")
        XCTAssertEqual(gate.takeTurn().terms.count, 2)
        gate.note(.noAnswer)
        XCTAssertEqual(gate.takeTurn().terms, [])
        XCTAssertEqual(gate.takeTurn().note, "off (no answer 2 times with it)")
        XCTAssertNil(store.string(forKey: KeytermLibraryGate.refusedKey))
        XCTAssertEqual(KeytermLibraryGate(library: lists, build: "27", defaults: store).takeTurn().terms.count, 2)
    }

    func test_gate_textInBetween_resetsTheNoAnswers() {
        let gate = KeytermLibraryGate(library: lists, build: "27", defaults: defaults())
        gate.note(.noAnswer)
        _ = gate.takeTurn()
        XCTAssertEqual(gate.takeTurn().terms.count, 2)
        gate.note(.started)
        gate.note(.noAnswer)
        _ = gate.takeTurn()
        XCTAssertEqual(gate.takeTurn().terms.count, 2, "one no-answer since the last text: still on")
        XCTAssertEqual(gate.summary, "on")
    }

    func test_gate_noLists_sendsNothing_andSaysSo() {
        let gate = KeytermLibraryGate(library: .empty, build: "27", defaults: defaults())
        XCTAssertEqual(gate.takeTurn().terms, [])
        XCTAssertEqual(gate.takeTurn().note, "none in this build")
    }

    func test_engine_refusalWithoutALibrary_isNotReportedAsTheLibrarys() {
        let engine = engine(library: [])
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.started)
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples))
        socket.say(Self.problem("input_error"))
        XCTAssertEqual(outcomes, [])
    }
}
