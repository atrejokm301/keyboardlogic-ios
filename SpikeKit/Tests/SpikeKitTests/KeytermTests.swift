import XCTest
@testable import SpikeKit

/// The ★ words as ElevenLabs keyterms (build 13): what goes in the address, and that a dictation never
/// depends on them. The refusal's shape is the one ElevenLabs gave for 130 keyterms: an "invalid_request"
/// message, then close code 1008, 0.16 s after connecting.
final class KeytermTests: XCTestCase {
    private let started = #"{"message_type":"session_started","session_id":"s1","config":{"sample_rate":16000}}"#
    private let invalid = #"{"message_type":"invalid_request","message":"SECRET server words"}"#

    private var clock = ManualClock()
    private var first = FakeSocket()
    private var second = FakeSocket()
    private var retries = 0
    private var outcomes: [KeytermPolicy.Outcome] = []
    private var events: [String] = []
    private var readyResult: Result<DictationEngineInfo, DictationFailure>?

    private func engine(withRetry: Bool = true) -> CloudDictationEngine {
        let engine = CloudDictationEngine(socket: first, withoutKeyterms: withRetry ? { [unowned self] in
            retries += 1
            return second
        } : nil, clock: clock)
        engine.onKeyterms = { [unowned self] in outcomes.append($0) }
        return engine
    }

    private func start(_ engine: CloudDictationEngine) {
        engine.start(language: .spanish, found: { [unowned self] in events.append("found") },
                     ready: { [unowned self] in
                         events.append("ready")
                         readyResult = $0
                     })
    }

    private var failureCode: String? {
        if case .failure(let failure)? = readyResult { return failure.code }
        return nil
    }

    // MARK: The address

    func test_keyterms_keepTheFirst100_and1000Characters() {
        let many = (0..<130).map { "palabra\($0)" }
        XCTAssertEqual(Scribe.keyterms(from: many).count, 100)
        XCTAssertEqual(Scribe.keyterms(from: many).first, "palabra0")
        // 30 words of 50 characters: only 20 fit in 1,000, and a shorter one after them still does not.
        let long = (0..<30).map { String(repeating: "a", count: 48) + String(format: "%02d", $0) }
        XCTAssertEqual(Scribe.keyterms(from: long).count, 20)
        XCTAssertEqual(Scribe.keyterms(from: long + ["x"]).count, 20, "1,000 characters is the limit")
        XCTAssertEqual(Scribe.keyterms(from: ["  ", "", " vos "]), ["vos"])
    }

    func test_url_carriesEachKeyterm_spellingKept() throws {
        let url = Scribe.url(keyterms: ["Jehová", "Dios le bendiga", "C++", "a&b=c"])
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.filter { $0.name == "keyterms" }.map(\.value),
                       ["Jehová", "Dios le bendiga", "C++", "a&b=c"])
        let text = url.absoluteString
        XCTAssertTrue(text.contains("keyterms=C%2B%2B"), "a plain + would arrive as a space: \(text)")
        XCTAssertTrue(text.contains("keyterms=a%26b%3Dc"), text)
        XCTAssertTrue(text.contains("model_id=scribe_v3_live"), "the settings stay: \(text)")
        XCTAssertEqual(Scribe.url(keyterms: []), Scribe.url())
    }

    func test_blame_byCode() {
        for code in ["cloud invalid_request", "cloudClosed 1008", "cloudRefused http 400", "cloudRefused http 422"] {
            XCTAssertEqual(Scribe.keytermBlame(for: code), .refused, code)
        }
        for code in ["cloudClosed 1006", "cloudClosed 0", "cloudRefused http 500", "cloud input_error", "cloud error"] {
            XCTAssertEqual(Scribe.keytermBlame(for: code), .maybe, code)
        }
        for code in ["cloudKey http 401", "cloudBusy http 429", "cloudOffline -1009", "cloudNoAnswer",
                     "cloud auth_error", "cloud quota_exceeded", "cloud rate_limited"] {
            XCTAssertEqual(Scribe.keytermBlame(for: code), .unrelated, code)
        }
    }

    func test_parse_invalidRequestIsAProblem_withoutTheServersWords() {
        guard case .problem(let failure) = Scribe.parse(invalid) else { return XCTFail() }
        XCTAssertEqual(failure.code, "cloud invalid_request")
        XCTAssertFalse(failure.message.contains("SECRET"))
    }

    // MARK: The engine's one retry

    func test_refused_theSameTapGoesOnWithoutKeyterms() {
        let engine = engine()
        start(engine)
        clock.advance(0.16)
        first.say(invalid)
        XCTAssertEqual(outcomes, [.refused])
        XCTAssertEqual(first.closes, 1, "the refused connection is closed")
        XCTAssertEqual(retries, 1)
        XCTAssertEqual(second.opened, 1)
        XCTAssertNil(readyResult, "no failure is said: the dictation goes on")
        // What the first connection still says is not heard.
        first.dropLate(DictationSocketEnd(closeCode: 1008))
        first.sayLate(started)
        XCTAssertEqual(events, [])
        clock.advance(0.2)
        second.say(started)
        XCTAssertEqual(events, ["found", "ready"])
        guard case .success? = readyResult else { return XCTFail("\(String(describing: readyResult))") }
        XCTAssertEqual(outcomes, [.refused], "the second connection carried none: nothing more to report")
        XCTAssertTrue(engine.checks.contains("no session with keyterms (cloud invalid_request): trying once without"),
                      "\(engine.checks)")
        // The audio goes to the connection that started.
        engine.append([Float](repeating: 0.05, count: Scribe.chunkSamples))
        XCTAssertEqual(second.audio.count, 1)
        XCTAssertEqual(first.audio.count, 0)
    }

    func test_closedWith1008_alsoCountsAsRefused() {
        let engine = engine()
        start(engine)
        first.drop(DictationSocketEnd(closeCode: 1008, errorCode: 57, errorDomain: "posix"))
        XCTAssertEqual(outcomes, [.refused])
        XCTAssertEqual(second.opened, 1)
        second.say(started)
        XCTAssertEqual(events, ["found", "ready"])
    }

    func test_anotherEarlyEnd_isTriedOnceWithout_butNotHeldAgainstTheKeyterms() {
        let engine = engine()
        start(engine)
        first.drop(DictationSocketEnd(closeCode: 1006))
        XCTAssertEqual(outcomes, [], "it may have been the network")
        XCTAssertEqual(second.opened, 1)
        second.say(started)
        guard case .success? = readyResult else { return XCTFail() }
    }

    func test_theRetryFailingToo_endsTheDictation() {
        let engine = engine()
        start(engine)
        first.say(invalid)
        second.drop(DictationSocketEnd(closeCode: 1008))
        XCTAssertEqual(failureCode, "cloudClosed 1008")
        XCTAssertEqual(retries, 1, "one retry, never a loop")
        XCTAssertEqual(events, ["ready"], "the mic never opened")
        XCTAssertEqual(second.closes, 1)
    }

    func test_theRetry_staysInsideTheSame4Seconds() {
        let engine = engine()
        start(engine)
        clock.advance(3)
        first.say(invalid)
        clock.advance(0.9)
        XCTAssertNil(readyResult)
        clock.advance(0.1)
        XCTAssertEqual(failureCode, "cloudNoAnswer", "the limit counts from the tap, not from the retry")
        XCTAssertEqual(outcomes, [.refused], "the retry carried no keyterms, so its silence isn't theirs")
    }

    func test_theKeyOrTheInternet_isNeverRetried() {
        for end in [DictationSocketEnd(httpStatus: 401), DictationSocketEnd(httpStatus: 429), DictationSocketEnd(errorCode: -1009)] {
            first = FakeSocket()
            second = FakeSocket()
            readyResult = nil
            let engine = engine()
            start(engine)
            first.drop(end)
            XCTAssertNotNil(failureCode, "\(end)")
            XCTAssertEqual(second.opened, 0, "\(end)")
        }
        XCTAssertEqual(outcomes, [])
    }

    func test_noAnswerWithKeyterms_isReported_notRetried() {
        let engine = engine()
        start(engine)
        clock.advance(4)
        XCTAssertEqual(failureCode, "cloudNoAnswer")
        XCTAssertEqual(outcomes, [.noAnswer])
        XCTAssertEqual(second.opened, 0, "4 s are gone: a retry would run past the dictation's own limit")
    }

    func test_sessionWithKeyterms_isReported() {
        let engine = engine()
        start(engine)
        first.say(started)
        XCTAssertEqual(outcomes, [.started])
        XCTAssertEqual(retries, 0)
    }

    func test_withoutKeyterms_nothingIsReportedOrRetried() {
        let engine = engine(withRetry: false)
        start(engine)
        first.say(invalid)
        XCTAssertEqual(failureCode, "cloud invalid_request")
        XCTAssertEqual(outcomes, [])
        XCTAssertEqual(first.closes, 1)
    }

    func test_cancelDuringTheRetry_closesIt_andSaysNothing() {
        let engine = engine()
        start(engine)
        first.say(invalid)
        engine.cancel()
        XCTAssertEqual(second.closes, 1)
        second.sayLate(started)
        clock.advance(10)
        XCTAssertEqual(events, [])
    }

    // MARK: The policy across dictations

    func test_policy_refused_offForThisProcess() {
        var policy = KeytermPolicy()
        XCTAssertTrue(policy.takeTurn())
        policy.note(.refused)
        XCTAssertTrue(policy.isOff)
        XCTAssertFalse(policy.takeTurn())
        XCTAssertFalse(policy.takeTurn())
        policy.note(.started)
        XCTAssertFalse(policy.takeTurn(), "a refusal isn't forgotten")
        XCTAssertEqual(policy.summary, "off (ElevenLabs refused them)")
    }

    func test_policy_oneNoAnswer_skipsOneDictation_thenTriesAgain() {
        var policy = KeytermPolicy()
        XCTAssertTrue(policy.takeTurn())
        policy.note(.noAnswer)
        XCTAssertFalse(policy.isOff)
        XCTAssertEqual(policy.summary, "skipped once (no answer with them last time)")
        XCTAssertFalse(policy.takeTurn(), "the next dictation goes without")
        XCTAssertTrue(policy.takeTurn(), "and the one after tries them again")
        policy.note(.started)
        XCTAssertEqual(policy.noAnswers, 0, "a slow network is forgotten once they work")
        XCTAssertEqual(policy.summary, "on")
    }

    func test_policy_twoNoAnswersInARow_offForThisProcess() {
        var policy = KeytermPolicy()
        _ = policy.takeTurn()
        policy.note(.noAnswer)
        XCTAssertFalse(policy.takeTurn())
        XCTAssertTrue(policy.takeTurn())
        policy.note(.noAnswer)
        XCTAssertTrue(policy.isOff)
        XCTAssertFalse(policy.takeTurn())
        XCTAssertFalse(policy.takeTurn())
        XCTAssertEqual(policy.summary, "off (no answer 2 times with them)")
    }
}
