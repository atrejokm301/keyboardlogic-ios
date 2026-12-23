import XCTest
@testable import SpikeKit

/// Build 15: which languages dictation may write.
final class DictationLanguagesTests: XCTestCase {
    func test_englishAndSpanish_beforeAnyPick_andThePickIsKept() {
        let name = "DictationLanguagesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(DictationLanguages.load(from: defaults), .both)
        DictationLanguages.spanish.save(to: defaults)
        XCTAssertEqual(DictationLanguages.load(from: defaults), .spanish)
        defaults.set("klingon", forKey: DictationLanguages.key)
        XCTAssertEqual(DictationLanguages.load(from: defaults), .both, "an unknown value is the default")
    }

    func test_neverMoreThanTwoLanguages() {
        for picked in DictationLanguages.allCases {
            XCTAssertLessThanOrEqual(picked.allowed?.count ?? 0, 2, picked.rawValue)
        }
        XCTAssertNil(DictationLanguages.auto.allowed)
        XCTAssertEqual(DictationLanguages.both.allowed.map(Set.init), [.spanish, .english])
        XCTAssertEqual(DictationLanguages.english.only, .english)
        XCTAssertEqual(DictationLanguages.spanish.only, .spanish)
        XCTAssertNil(DictationLanguages.both.only)
        XCTAssertNil(DictationLanguages.auto.only)
    }

    func test_theBarsLanguage_neverLeavesWhatWasPicked() {
        XCTAssertEqual(DictationLanguages.english.starting(saved: .spanish), .english, "the pick beats the last one used")
        XCTAssertEqual(DictationLanguages.spanish.starting(saved: .english), .spanish)
        XCTAssertEqual(DictationLanguages.both.starting(saved: .english), .english)
        XCTAssertEqual(DictationLanguages.both.starting(saved: nil), .spanish)
        XCTAssertEqual(DictationLanguages.auto.starting(saved: nil), .spanish)
        XCTAssertFalse(DictationLanguages.english.allows(.spanish))
        XCTAssertTrue(DictationLanguages.english.allows(.english))
        XCTAssertTrue(DictationLanguages.both.allows(.english))
        XCTAssertTrue(DictationLanguages.auto.allows(.spanish))
    }

    // MARK: ElevenLabs

    private func query(_ url: URL) -> [String: [String]] {
        var found: [String: [String]] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            found[item.name, default: []].append(item.value ?? "")
        }
        return found
    }

    func test_elevenLabs_auto_isTheAddressOfBuild14() {
        XCTAssertEqual(Scribe.url(languages: .auto), Scribe.url())
        let items = query(Scribe.url())
        XCTAssertNil(items["language_code"])
        XCTAssertNil(items["secondary_languages"])
        XCTAssertEqual(items["multilang_mode"], ["true"])
    }

    func test_elevenLabs_both_namesAMainLanguageAndTheOther() {
        var items = query(Scribe.url(languages: .both))
        XCTAssertEqual(items["language_code"], ["es"])
        XCTAssertEqual(items["secondary_languages"], ["en"])
        XCTAssertEqual(items["multilang_mode"], ["true"], "Spanish and English in one sentence still")
        items = query(Scribe.url(languages: .both, main: .english))
        XCTAssertEqual(items["language_code"], ["en"])
        XCTAssertEqual(items["secondary_languages"], ["es"])
    }

    func test_elevenLabs_one_namesOnlyThat() {
        var items = query(Scribe.url(languages: .english))
        XCTAssertEqual(items["language_code"], ["en"], "even though the main language defaults to Spanish")
        XCTAssertNil(items["secondary_languages"])
        XCTAssertEqual(items["multilang_mode"], ["false"])
        items = query(Scribe.url(keyterms: ["Jehová"], languages: .spanish))
        XCTAssertEqual(items["language_code"], ["es"])
        XCTAssertNil(items["secondary_languages"])
        XCTAssertEqual(items["keyterms"], ["Jehová"])
        XCTAssertEqual(items["model_id"], [Scribe.model])
    }

    // MARK: The settings line

    func test_theSettingsLine_saysWhatParakeetCannotDo() {
        for picked in [DictationLanguages.both, .english, .spanish] {
            let line = picked.note(for: .parakeet)
            XCTAssertTrue(line.contains("no language setting") && line.contains("Latin letters"), line)
        }
        XCTAssertEqual(DictationLanguages.auto.note(for: .parakeet), "Parakeet writes whatever language it hears.")
        XCTAssertEqual(DictationLanguages.both.note(for: .elevenLabs), "ElevenLabs picks between English and Spanish only.")
        XCTAssertEqual(DictationLanguages.spanish.note(for: .elevenLabs), "ElevenLabs is held to Spanish.")
        XCTAssertEqual(DictationLanguages.auto.note(for: .elevenLabs), "ElevenLabs writes whatever language it hears.")
        XCTAssertEqual(DictationLanguages.english.note(for: .apple), "Apple's engine always hears English.")
        XCTAssertTrue(DictationLanguages.both.note(for: .apple).contains("ES/EN on the bar"))
        // Beta 31: Kirinki only knows English, and says so when only Spanish is picked.
        for picked in [DictationLanguages.both, .english, .auto] { XCTAssertEqual(picked.note(for: .kirinki), "Kirinki only writes English.") }
        XCTAssertTrue(DictationLanguages.spanish.note(for: .kirinki).contains("For Spanish, pick another engine."))
    }

    // MARK: A refusal with the languages held

    private let started = #"{"message_type":"session_started","session_id":"s1","config":{"sample_rate":16000}}"#
    private let invalid = #"{"message_type":"invalid_request","message":"SECRET server words"}"#

    private final class Run {
        let clock = ManualClock()
        let first = FakeSocket(), noKeyterms = FakeSocket(), unheld = FakeSocket()
        var outcomes: [KeytermPolicy.Outcome] = []
        var ready: Result<DictationEngineInfo, DictationFailure>?
        var engine: CloudDictationEngine!

        init(keyterms: Bool) {
            engine = CloudDictationEngine(socket: first,
                                          withoutKeyterms: keyterms ? { [unowned self] in noKeyterms } : nil,
                                          withoutLanguages: { [unowned self] in unheld }, clock: clock)
            engine.onKeyterms = { [unowned self] in outcomes.append($0) }
            engine.start(language: .spanish, found: {}, ready: { [unowned self] in ready = $0 })
        }

        var isReady: Bool { if case .success? = ready { return true } else { return false } }
    }

    func test_refusedWithLanguagesHeld_theSameTapGoesOnUnheld() {
        let run = Run(keyterms: false)
        run.first.say(invalid)
        XCTAssertEqual(run.first.closes, 1)
        XCTAssertEqual(run.unheld.opened, 1)
        XCTAssertNil(run.ready, "no failure is said: the dictation goes on")
        run.unheld.say(started)
        XCTAssertTrue(run.isReady)
        XCTAssertTrue(run.engine.checks.contains("no session with the languages held (cloud invalid_request): trying once without"),
                      "\(run.engine.checks)")
        XCTAssertFalse(run.engine.checks.joined().contains("SECRET"), "the server's words never reach the log")
    }

    func test_refusedTwice_withKeytermsAndLanguages_theKeytermsAreNotBlamed() {
        let run = Run(keyterms: true)
        run.first.say(invalid)
        XCTAssertEqual(run.outcomes, [], "it may be the languages: nothing is held against the keyterms yet")
        XCTAssertEqual(run.noKeyterms.opened, 1)
        run.noKeyterms.say(invalid)
        XCTAssertEqual(run.unheld.opened, 1, "still refused without keyterms: once more, unheld")
        run.unheld.say(started)
        XCTAssertTrue(run.isReady)
        XCTAssertEqual(run.outcomes, [], "the keyterms were never shown to be at fault")
    }

    func test_refusedOnce_withKeytermsAndLanguages_thenFine_itWasTheKeyterms() {
        let run = Run(keyterms: true)
        run.first.say(invalid)
        run.noKeyterms.say(started)
        XCTAssertTrue(run.isReady)
        XCTAssertEqual(run.outcomes, [.refused], "the languages were in both connections; only the keyterms differed")
        XCTAssertEqual(run.unheld.opened, 0)
    }

    func test_refusedWithKeyterms_thenTheRetryEndsAnotherWay_theKeytermsAreBlamedAsBefore() {
        let run = Run(keyterms: true)
        run.first.say(invalid)
        XCTAssertEqual(run.outcomes, [])
        // The connection without keyterms (languages still held) just drops: not a refusal.
        run.noKeyterms.drop(DictationSocketEnd(closeCode: 1006, errorCode: 57, errorDomain: "posix"))
        XCTAssertEqual(run.outcomes, [.refused], "the languages were not refused there, so it was the keyterms")
        XCTAssertEqual(run.unheld.opened, 0, "no unheld try for a dropped connection")
        guard case .failure? = run.ready else { return XCTFail("\(String(describing: run.ready))") }
    }

    func test_unheldRefusedToo_endsLikeAnyRefusal() {
        let run = Run(keyterms: false)
        run.first.say(invalid)
        run.unheld.say(invalid)
        guard case .failure? = run.ready else { return XCTFail("\(String(describing: run.ready))") }
        XCTAssertEqual(run.unheld.closes, 1)
    }

    func test_aStartedSession_neverTriesUnheld() {
        let run = Run(keyterms: true)
        run.first.say(started)
        XCTAssertTrue(run.isReady)
        XCTAssertEqual(run.outcomes, [.started])
        XCTAssertEqual(run.noKeyterms.opened + run.unheld.opened, 0)
    }
}
