import XCTest
@testable import SpikeKit

/// Beta 37: Transcribe Live.
final class TranscribeLiveTests: XCTestCase {
    static let key = "AQ.test-" + String(repeating: "k", count: 45)

    static func final(_ text: String, language: String = "es") -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: ["serverContent": ["inputTranscription": ["text": text, "languageCode": language]],
                                                                       "usageMetadata": ["promptTokenCount": 40]]), as: UTF8.self)
    }

    static func interim(_ text: String) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: ["serverContent": ["interimInputTranscription": ["text": text]]]), as: UTF8.self)
    }

    static let setupComplete = #"{"setupComplete":{}}"#
    static let generationComplete = #"{"serverContent":{"generationComplete":true}}"#
    static let turnComplete = #"{"serverContent":{"turnComplete":true}}"#

    // MARK: The messages

    func test_request_keyOnlyInItsHeader() throws {
        let request = TranscribeLive.request(key: Self.key)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(url.path, "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        XCTAssertNil(url.query, "review of beta 37: never in the address")
        XCTAssertFalse(url.absoluteString.contains(Self.key))
        XCTAssertEqual(request.allHTTPHeaderFields, ["x-goog-api-key": Self.key], "the key header and nothing else")
        XCTAssertEqual(URLSessionDictationSocket(request: request).requestForChecks.value(forHTTPHeaderField: "x-goog-api-key"), Self.key)
        XCTAssertNil(URLSessionDictationSocket(request: request).requestForChecks.value(forHTTPHeaderField: "xi-api-key"))
    }

    func test_setupMessage_isRoundOnes() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(TranscribeLive.setupMessage(vocabulary: ["cipote", "Jehová"]).utf8)) as? NSDictionary)
        let expected: NSDictionary = ["setup": ["model": "models/gemini-transcribe-live-1",
                                                "generationConfig": ["responseModalities": ["TEXT"]],
                                                "inputAudioTranscription": ["languageCodes": [String](), "mode": "VERBATIM",
                                                                            "customVocabulary": ["cipote", "Jehová"]]]]
        XCTAssertEqual(object, expected)
        let none = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(TranscribeLive.setupMessage(vocabulary: []).utf8)) as? [String: Any])
        let transcription = ((none["setup"] as? [String: Any])?["inputAudioTranscription"] as? [String: Any]) ?? [:]
        XCTAssertNil(transcription["customVocabulary"], "no list: left out, as round 1 did")
        XCTAssertEqual(transcription["mode"] as? String, "VERBATIM", "never SMART")
    }

    func test_vocabulary_starredFirst_thenTheLibrary_once_upTo1000() {
        let library = ["Abed-nego", "cipote", "Mefi-boset", String(repeating: "x", count: 51)] + (0..<1_200).map { "término\($0)" }
        let (terms, starred) = TranscribeLive.vocabulary(starred: ["Cipote", "  va   pues ", "", "chucho"], library: library)
        XCTAssertEqual(Array(terms.prefix(5)), ["Cipote", "va pues", "chucho", "Abed-nego", "Mefi-boset"],
                       "★ first, one line each; the library's \"cipote\" isn't there twice")
        XCTAssertEqual(starred, 3)
        XCTAssertEqual(terms.count, TranscribeLive.vocabularyLimit)
        XCTAssertFalse(terms.contains(String(repeating: "x", count: 51)), "over 50 characters: left out")
        XCTAssertEqual(TranscribeLive.vocabulary(starred: [], library: []).terms, [])
    }

    func test_audioMessage_100msOfPCM() throws {
        let message = TranscribeLive.audioMessage([Float](repeating: 0.5, count: 1_600)[...])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any])
        let audio = try XCTUnwrap((object["realtimeInput"] as? [String: Any])?["audio"] as? [String: Any])
        XCTAssertEqual(audio["mimeType"] as? String, "audio/pcm;rate=16000")
        XCTAssertEqual((audio["data"] as? String).flatMap { Data(base64Encoded: $0) }, Scribe.pcm16([Float](repeating: 0.5, count: 1_600)[...]))
        XCTAssertEqual(TranscribeLive.streamEnd, #"{"realtimeInput":{"audioStreamEnd":true}}"#)
    }

    func test_parse() {
        XCTAssertEqual(TranscribeLive.parse(Self.setupComplete), [.setupComplete])
        XCTAssertEqual(TranscribeLive.parse(Self.interim("Fijate que")), [.interim(hasWords: true)])
        XCTAssertEqual(TranscribeLive.parse(Self.interim(" ")), [.interim(hasWords: false)])
        XCTAssertEqual(TranscribeLive.parse(Self.final("Fijate que ya voy.")), [.final(text: "Fijate que ya voy.", language: "es")])
        XCTAssertEqual(TranscribeLive.parse(Self.generationComplete), [.complete])
        XCTAssertEqual(TranscribeLive.parse(Self.turnComplete), [.complete])
        XCTAssertEqual(TranscribeLive.parse(#"{"serverContent":{"inputTranscription":{"text":"Ya."},"generationComplete":true}}"#),
                       [.final(text: "Ya.", language: nil), .complete], "one message, two things")
        XCTAssertEqual(TranscribeLive.parse(#"{"voiceActivity":{"type":"ACTIVITY_START","audioOffset":"0.6s"}}"#), [.voiceActivity("activity_start")])
        XCTAssertEqual(TranscribeLive.parse(#"{"goAway":{"timeLeft":"10s"}}"#), [.goAway])
        if case .problem(let failure) = TranscribeLive.parse(#"{"error":{"code":400,"status":"INVALID_ARGUMENT","message":"ya voy"}}"#).first {
            XCTAssertEqual(failure.code, "cloudRefused transcribe error 400 invalid_argument")
        } else { XCTFail("an error object") }
        XCTAssertEqual(TranscribeLive.parse("not json"), [.other])
        XCTAssertEqual(TranscribeLive.parse(#"{"usageMetadata":{}}"#), [.other])
    }

    func test_failures_keepNumbersOnly() {
        XCTAssertEqual(TranscribeLive.failure(before: DictationSocketEnd(closeCode: 1008)).code, "cloudKey transcribe closed 1008",
                       "how Google refused a made-up key on 2026-12-21")
        XCTAssertTrue(DictationFallback.needsUser(TranscribeLive.failure(before: DictationSocketEnd(closeCode: 1008)).code))
        XCTAssertEqual(TranscribeLive.failure(before: DictationSocketEnd(httpStatus: 403)).code, "cloudKey transcribe http 403")
        XCTAssertEqual(TranscribeLive.failure(before: DictationSocketEnd(httpStatus: 429)).code, "cloudBusy transcribe http 429")
        XCTAssertEqual(TranscribeLive.failure(before: DictationSocketEnd(closeCode: 1011)).code, "cloudBusy transcribe closed 1011")
        XCTAssertEqual(TranscribeLive.failure(before: DictationSocketEnd(closeCode: 1007)).code, "cloudClosed transcribe 1007")
        XCTAssertEqual(TranscribeLive.failure(before: DictationSocketEnd(errorCode: -1009, errorDomain: "URL")).code, "cloudOffline transcribe -1009")
    }

    func test_typed_joinsFinals_andCleansUpOnlyWithTheSwitch() {
        XCTAssertEqual(TranscribeLive.typed(["Uh, mañana voy a, mañana voy a ir.", "Decile que sí."], cleansUp: true).text,
                       GentleCleanup.clean("Uh, mañana voy a, mañana voy a ir. Decile que sí.").text)
        XCTAssertEqual(TranscribeLive.typed(["Uh, ya voy.", "Ya llegué."], cleansUp: false).text, "Uh, ya voy. Ya llegué.",
                       "pieces that don't end in a space get one between them")
        XCTAssertEqual(TranscribeLive.typed([], cleansUp: true).text, "")
    }

    // MARK: The engine, in a dictation

    var clock: ManualClock!
    var recorder: FakeRecorder!
    var sockets: [FakeSocket] = []
    var requests: [URLRequest] = []
    var ends: [DictationEnd] = []
    var offline = false

    override func setUp() {
        clock = ManualClock()
        recorder = FakeRecorder()
        sockets = []
        requests = []
        ends = []
        offline = false
    }

    var socket: FakeSocket { sockets[0] }

    func session(key: Result<String, DictationFailure> = .success(TranscribeLiveTests.key), cleansUp: Bool = true) -> DictationSession {
        let session = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: { [unowned self] in
            TranscribeLiveDictationEngine(key: key, vocabulary: ["cipote"], starred: 1, cleansUp: cleansUp,
                                          isOffline: { [unowned self] in self.offline }, makeSocket: { [unowned self] request in
                                              self.requests.append(request)
                                              let socket = FakeSocket()
                                              self.sockets.append(socket)
                                              return socket
                                          }, clock: self.clock)
        }, hearsBothLanguages: true), clock: clock)
        session.onEnd = { [unowned self] in self.ends.append($0) }
        return session
    }

    /// Tapped, Google's setup complete, `seconds` said.
    func talking(_ seconds: Double = 1, cleansUp: Bool = true) -> DictationSession {
        let session = session(cleansUp: cleansUp)
        session.start()
        socket.say(Self.setupComplete)
        recorder.speak(seconds: seconds)
        return session
    }

    func test_noKey_orOffline_neverConnects_norOpensTheMic() {
        session(key: GeminiKey.forDictation(.none)).start()
        XCTAssertEqual(ends.first?.failure?.code, "cloudKey gemini missing")
        offline = true
        session().start()
        XCTAssertEqual(ends.last?.failure, TranscribeLive.offline)
        XCTAssertTrue(sockets.isEmpty)
        XCTAssertEqual(recorder.starts, 0)
    }

    func test_setupFirst_micOnlyOnceGoogleSaysComplete() throws {
        let session = session()
        session.start()
        XCTAssertEqual(socket.opened, 1)
        XCTAssertEqual(socket.sent.count, 1, "the setup goes first")
        XCTAssertTrue(socket.sent[0].hasPrefix(#"{"setup""#))
        XCTAssertNil(requests.first?.url?.query)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "x-goog-api-key"), Self.key)
        XCTAssertEqual(recorder.starts, 0, "no mic before the setup is complete")
        socket.say(Self.setupComplete)
        XCTAssertEqual(recorder.starts, 1)
    }

    func test_refusedKey_endsBeforeTheMic_andSaysWhy() {
        let session = session()
        session.start()
        socket.drop(DictationSocketEnd(closeCode: 1008))
        XCTAssertEqual(recorder.starts, 0)
        XCTAssertEqual(ends.first?.failure?.message, "Google didn't accept the Gemini key. Check it in the app, under Account.")
    }

    func test_noSetupIn4s_failsBeforeTheMic() {
        let session = session()
        session.start()
        clock.advance(3.9)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(0.2)
        XCTAssertEqual(ends.first?.failure?.code, "cloudNoAnswer transcribe")
        XCTAssertEqual(socket.closes, 1)
        XCTAssertEqual(recorder.starts, 0)
    }

    func test_audioGoesIn100msPieces_thenTheRest_thenStreamEnd() throws {
        let session = talking(0.25)   // 12 mic pieces, 3,840 samples: two pieces of 1,600, then 640 at done
        let audio = socket.sent.dropFirst().filter { $0.contains("audio/pcm") }
        XCTAssertEqual(audio.count, 2)
        session.finish()
        let all = socket.sent.dropFirst()
        XCTAssertEqual(all.filter { $0.contains("audio/pcm") }.count, 3)
        XCTAssertEqual(all.last, TranscribeLive.streamEnd)
        let sizes = all.compactMap { message -> Int? in
            guard let object = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any],
                  let base64 = ((object["realtimeInput"] as? [String: Any])?["audio"] as? [String: Any])?["data"] as? String else { return nil }
            return (Data(base64Encoded: base64)?.count ?? 0) / 2
        }
        XCTAssertEqual(sizes, [1_600, 1_600, 640])
    }

    func test_finalsArrivingAfterDone_endAtTheCompletion() {
        let session = talking()
        socket.say(Self.interim("Uh, el cipote"))
        session.finish()
        clock.advance(0.3)
        socket.say(Self.final("Uh, el cipote ya llegó."))
        XCTAssertTrue(ends.isEmpty, "waits for the completion (or quiet)")
        socket.say(Self.generationComplete)
        XCTAssertEqual(ends.first?.text, "El cipote ya llegó.", "the keyboard's clean-up took the uh")
        XCTAssertEqual(ends.first?.report.textMilliseconds, 300)
        XCTAssertEqual(socket.closes, 1)
    }

    func test_textFinishedBeforeDone_endsAfterTheQuietWait() {
        let session = talking()
        socket.say(Self.interim("Ya voy"))
        socket.say(Self.final("Ya voy, esperame."))
        socket.say(Self.generationComplete)
        session.finish()
        clock.advance(TranscribeLive.quietAfterDone - 0.01)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(0.02)
        XCTAssertEqual(ends.first?.text, "Ya voy, esperame.")
        XCTAssertTrue(ends.first?.report.line.contains("nothing more for 800 ms") ?? false)
    }

    func test_anUnfinishedPieceAtDone_waitsForItsFinal() {
        let session = talking()
        socket.say(Self.final("Primero esto."))
        socket.say(Self.interim("y después"))
        session.finish()
        clock.advance(1.0)
        XCTAssertTrue(ends.isEmpty, "the quiet wait doesn't end it while a piece is unfinished")
        socket.say(Self.final("Y después esto."))
        clock.advance(TranscribeLive.quietAfterDone + 0.01)
        XCTAssertEqual(ends.first?.text, "Primero esto. Y después esto.")
    }

    func test_aCompletion_whileANewerPieceIsUnfinished_doesntEndIt() {
        let session = talking()
        session.finish()
        socket.say(Self.final("Primero esto."))
        socket.say(Self.interim("y después"))
        socket.say(Self.generationComplete)
        XCTAssertTrue(ends.isEmpty, "that completion was the first piece's")
        socket.say(Self.final("Y después esto."))
        socket.say(Self.generationComplete)
        XCTAssertEqual(ends.first?.text, "Primero esto. Y después esto.")
    }

    func test_anUnfinishedPieceThatNeverFinishes_typesTheFinalsInHand() {
        let session = talking()
        socket.say(Self.final("Primero esto."))
        socket.say(Self.interim("y algo que nunca"))
        session.finish()
        clock.advance(TranscribeLive.longestAfterDone + 0.01)
        XCTAssertEqual(ends.first?.text, "Primero esto.", "an unfinished piece is never typed")
        XCTAssertTrue(ends.first?.report.line.contains("a final still owed was left out") ?? false)
    }

    func test_cleanUpOff_typesTheTextExactly() {
        let session = talking(cleansUp: false)
        session.finish()
        socket.say(Self.final("Uh, voy a, voy a ir."))
        socket.say(Self.turnComplete)
        XCTAssertEqual(ends.first?.text, "Uh, voy a, voy a ir.")
    }

    func test_quietRecording_typesNothing() {
        let session = session()
        session.start()
        socket.say(Self.setupComplete)
        for _ in 0..<50 { recorder.speakQuietly() }
        socket.say(Self.final("Hey."))
        session.finish()
        XCTAssertEqual(ends.first?.failure?.code, "noWords", "under -50 dBFS nothing is typed, whatever came")
        XCTAssertFalse(socket.sent.contains(TranscribeLive.streamEnd))
        XCTAssertTrue(ends.first?.report.line.contains("too quiet: nothing typed") ?? false)
    }

    func test_nothingHeard_isNoWords() {
        let session = talking()
        session.finish()
        clock.advance(TranscribeLive.quietAfterDone + 0.01)
        XCTAssertTrue(ends.isEmpty, "a loud last second owes a final: it waits")
        clock.advance(TranscribeLive.longestAfterDone)
        XCTAssertEqual(ends.first?.failure?.code, "noWords")
    }

    // MARK: Review of beta 37: its probes, now regression tests

    func test_review_lateFinal_noInterim_isTyped() {
        let session = talking()
        session.finish()
        clock.advance(0.85)
        socket.say(Self.final("Gracias."))
        socket.say(Self.generationComplete)
        XCTAssertEqual(ends.first?.text, "Gracias.", "a loud last second owes a final, even without an interim")
    }

    func test_review_lateFinal_afterAnEarlierFinal_isTyped() {
        let session = talking()
        socket.say(Self.final("Ya voy saliendo."))
        socket.say(Self.generationComplete)
        clock.advance(0.1)
        recorder.speak(seconds: 0.6)
        session.finish()
        clock.advance(0.85)
        socket.say(Self.final("Gracias."))
        socket.say(Self.generationComplete)
        XCTAssertEqual(ends.first?.text, "Ya voy saliendo. Gracias.")
    }

    func test_review_completionStraddlingDone_keepsTheLastPhrase() {
        let session = talking()
        socket.say(Self.final("Ya voy saliendo."))
        clock.advance(0.1)
        recorder.speak(seconds: 0.6)
        session.finish()
        clock.advance(0.002)
        socket.say(Self.generationComplete)
        XCTAssertTrue(ends.isEmpty, "the earlier phrase's completion doesn't end it")
        clock.advance(0.36)
        socket.say(Self.final("Gracias."))
        socket.say(Self.generationComplete)
        XCTAssertEqual(ends.first?.text, "Ya voy saliendo. Gracias.")
    }

    func test_review_voiceActivityStart_withNoEnd_owesAFinal() {
        let session = talking()
        socket.say(Self.final("Primero esto."))
        socket.say(Self.generationComplete)
        socket.say(#"{"voiceActivity":{"type":"ACTIVITY_END"}}"#)
        clock.advance(1.5)   // no loud last second: only Google's voice activity says more is coming
        socket.say(#"{"voiceActivity":{"type":"ACTIVITY_START"}}"#)
        session.finish()
        clock.advance(TranscribeLive.quietAfterDone + 0.5)
        XCTAssertTrue(ends.isEmpty, "speech started and not ended: its final is owed")
        socket.say(Self.final("Y esto."))
        socket.say(Self.generationComplete)
        XCTAssertEqual(ends.first?.text, "Primero esto. Y esto.")
    }

    func test_review_finishedBeforeDone_andQuietSince_endsAfterTheQuietWait() {
        let session = talking()
        clock.advance(0.3)
        socket.say(Self.final("Ya llegué."))
        socket.say(Self.generationComplete)
        socket.say(#"{"voiceActivity":{"type":"ACTIVITY_END"}}"#)
        clock.advance(0.5)
        session.finish()
        clock.advance(TranscribeLive.quietAfterDone + 0.01)
        XCTAssertEqual(ends.first?.text, "Ya llegué.", "nothing owed: no 3 s wait")
    }

    func test_review_lostWhileTalking_typesTheFinalsInHand_andWarns() {
        let session = talking(2)
        socket.say(Self.final("Cuarenta segundos de texto ya terminado."))
        socket.say(Self.generationComplete)
        socket.drop(DictationSocketEnd(errorCode: -1005, errorDomain: "url"))
        recorder.speak(seconds: 1)
        session.finish()
        XCTAssertEqual(ends.first?.text, "Cuarenta segundos de texto ya terminado.")
        XCTAssertEqual(ends.first?.warning, TranscribeLive.endMayBeMissing, "the bar says the end may be missing")
        XCTAssertTrue(ends.first?.report.line.contains("the connection was lost while listening") ?? false)
    }

    func test_review_engineKeepsNoAudio() {
        let engine = TranscribeLiveDictationEngine(key: .success(Self.key), makeSocket: { [unowned self] _ in
            let socket = FakeSocket()
            self.sockets.append(socket)
            return socket
        }, clock: clock)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Self.setupComplete)
        for _ in 0..<(60 * 50) { engine.append([Float](repeating: 0.05, count: 320)) }
        let kept = Mirror(reflecting: engine).children.reduce(0) { total, child in
            total + ((child.value as? [Float])?.count ?? 0) + ((child.value as? ArraySlice<Float>)?.count ?? 0)
        }
        XCTAssertLessThanOrEqual(kept, 2 * TranscribeLive.chunkSamples, "only the piece in hand and the last one sent, not 60 s")
        engine.cancel()
    }

    func test_closedWhileTalking_failsAtDone_andSaysWhy() {
        let session = talking()
        socket.drop(DictationSocketEnd(closeCode: 1011))
        recorder.speak(seconds: 0.5)
        session.finish()
        XCTAssertEqual(ends.first?.failure?.code, "cloudBusy transcribe closed 1011")
        XCTAssertEqual(sockets.count, 1, "no second try")
    }

    func test_closedAfterDone_withFinals_typesThem() {
        let session = talking()
        session.finish()
        socket.say(Self.final("Ya llegué."))
        socket.drop(DictationSocketEnd(closeCode: 1000))
        XCTAssertEqual(ends.first?.text, "Ya llegué.")
    }

    func test_cancelWhileWaiting_closes_andNothingComesAfter() {
        let session = talking()
        session.finish()
        session.cancel(reason: "the keyboard closed")
        XCTAssertEqual(socket.closes, 1)
        socket.sayLate(Self.final("tarde"))
        socket.sayLate(Self.generationComplete)
        socket.dropLate(DictationSocketEnd(closeCode: 1000))
        clock.advance(5)
        XCTAssertEqual(ends.count, 1)
        XCTAssertNil(ends.first?.text)
    }

    func test_logLine_countsAndCodes_neverWordsKeyOrAddress() {
        let session = talking()
        socket.say(#"{"voiceActivity":{"type":"ACTIVITY_START"}}"#)
        socket.say(Self.interim("Fijate que el chucho"))
        session.finish()
        clock.advance(0.35)
        socket.say(Self.final("Fijate que el chucho ya comió."))
        socket.say(Self.generationComplete)
        let line = ends.first?.report.line ?? ""
        XCTAssertTrue(line.contains("engine Gemini Transcribe Live 1"), line)
        XCTAssertTrue(line.contains("vocabulary 1 terms (1 ★), clean-up on"), line)
        XCTAssertTrue(line.contains("text 350 ms after done (completed), 6 words heard"), line)
        XCTAssertTrue(line.contains("1 finals, 1 interims, 1 completions"), line)
        XCTAssertTrue(line.contains("voice activity: activity_start 1"), line)
        XCTAssertTrue(line.contains("language heard: es"), line)
        for word in ["chucho", "comió", "cipote", Self.key, "key=", "googleapis"] {
            XCTAssertFalse(line.lowercased().contains(word.lowercased()), "\(word) in \(line)")
        }
    }

    // MARK: The pill

    func test_transcribeLivePill_inTheCloudRow() {
        XCTAssertEqual(DictationChoice.transcribeLive.rawValue, "transcribeLive", "saved under this name: never rename it")
        XCTAssertEqual(DictationChoice.transcribeLive.title, "Transcribe Live")
        XCTAssertFalse(DictationChoice.transcribeLive.isOnDevice)
        XCTAssertEqual(DictationChoice.offered, [.auto, .elevenLabs, .gemini, .transcribeLive, .parakeet, .kirinki])
        XCTAssertEqual(DictationLanguages.auto.note(for: .transcribeLive), "Transcribe Live writes whatever language it hears.")
        XCTAssertEqual(DictationLanguages.both.note(for: .transcribeLive),
                       "Transcribe Live isn't held to a language: it writes each word in the language you said it.")
    }
}
