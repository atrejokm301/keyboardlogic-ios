import XCTest
@testable import SpikeKit

/// A pretend connection to ElevenLabs: it keeps what the engine sends, and says what it's told to.
final class FakeSocket: DictationSocket {
    private(set) var opened = 0
    private(set) var closes = 0
    private(set) var sent: [String] = []
    private var received: ((String) -> Void)?
    private var closed: ((DictationSocketEnd) -> Void)?
    /// The handlers as first given, kept after `close()`, to check the engine ignores late news itself.
    private var firstReceived: ((String) -> Void)?
    private var firstClosed: ((DictationSocketEnd) -> Void)?

    func open(received: @escaping (String) -> Void, closed: @escaping (DictationSocketEnd) -> Void) {
        opened += 1
        self.received = received
        self.closed = closed
        firstReceived = received
        firstClosed = closed
    }

    func send(_ message: String) {
        sent.append(message)
    }

    func close() {
        closes += 1
        received = nil
        closed = nil
    }

    /// A message from ElevenLabs, while the connection is open.
    func say(_ json: String) {
        received?(json)
    }

    /// A message that arrives after the engine closed the connection.
    func sayLate(_ json: String) {
        firstReceived?(json)
    }

    /// The connection ends by itself.
    func drop(_ end: DictationSocketEnd) {
        let closed = self.closed
        received = nil
        self.closed = nil
        closed?(end)
    }

    func dropLate(_ end: DictationSocketEnd) {
        firstClosed?(end)
    }

    struct Audio: Equatable {
        var samples: Int
        var commit: Bool
        var silent: Bool
    }

    /// The audio messages sent, decoded.
    var audio: [Audio] {
        sent.compactMap { message in
            guard let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any],
                  object["message_type"] as? String == "input_audio_chunk",
                  let base64 = object["audio_base_64"] as? String,
                  let data = Data(base64Encoded: base64) else { return nil }
            return Audio(samples: data.count / 2, commit: object["commit"] as? Bool ?? false,
                         silent: data.allSatisfy { $0 == 0 })
        }
    }
}

private enum Server {
    static let started = #"{"message_type":"session_started","session_id":"s1","config":{"sample_rate":16000}}"#
    static func partial(_ text: String) -> String {
        #"{"message_type":"partial_transcript","text":"\#(text)"}"#
    }
    static func committed(_ text: String, _ language: String = "es") -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return #"{"message_type":"committed_transcript","text":"\#(escaped)","language_code":"\#(language)"}"#
    }
    /// The same commit as ElevenLabs also sends it, with the timings (as seen 2026-12-11).
    static func timestamped(_ text: String, _ language: String = "es") -> String {
        String(committed(text, language).replacingOccurrences(of: #""committed_transcript""#,
                                                              with: #""committed_transcript_with_timestamps""#)
            .dropLast()) + #","words":[{"text":"x","start":0.1,"end":0.2,"type":"word"}]}"#
    }
    static func problem(_ type: String) -> String {
        #"{"message_type":"\#(type)","message":"SECRET server words","error":"SECRET"}"#
    }
}

final class CloudDictationTests: XCTestCase {
    private var clock = ManualClock()
    private var socket = FakeSocket()
    private lazy var engine = CloudDictationEngine(socket: socket, clock: clock)
    private var events: [String] = []
    private var readyResult: Result<DictationEngineInfo, DictationFailure>?
    private var textResult: Result<String, DictationFailure>?

    private func start() {
        engine.start(language: .spanish, found: { [unowned self] in
            events.append("found")
        }, ready: { [unowned self] result in
            events.append("ready")
            readyResult = result
        })
    }

    private func startStreaming() {
        start()
        socket.say(Server.started)
    }

    private func finish() {
        engine.finish { [unowned self] in textResult = $0 }
    }

    private func audio(_ count: Int) -> [Float] {
        [Float](repeating: 0.05, count: count)
    }

    private var readyFailure: DictationFailure? {
        if case .failure(let failure)? = readyResult { return failure }
        return nil
    }

    private var textFailure: DictationFailure? {
        if case .failure(let failure)? = textResult { return failure }
        return nil
    }

    // MARK: The key

    private let realShape = "sk_" + String(repeating: "a1", count: 24)

    func test_key_anElevenLabsKeyPasses_withoutWhatPastingAdds() {
        XCTAssertEqual(realShape.count, 51)
        XCTAssertEqual(CloudKey.check(realShape), .key(realShape))
        XCTAssertEqual(CloudKey.check("  \(realShape)\n"), .key(realShape))
    }

    func test_key_whatIsntAKeyIsRefused() {
        XCTAssertEqual(CloudKey.check(" \n"), .problem("Paste the key first."))
        for text in ["a1b2", "xi_" + String(repeating: "a1", count: 24), "sk_short",
                     "sk_" + String(repeating: "a1", count: 12) + " " + String(repeating: "b2", count: 12),
                     "sk_" + String(repeating: "ñ", count: 48), "sk_" + String(repeating: "a", count: 200)] {
            guard case .problem = CloudKey.check(text) else { return XCTFail("\(text.count) characters passed") }
        }
    }

    func test_key_messagesNeverRepeatWhatWasPasted() {
        for text in ["hunter2-password", "sk_hunter2", "sk_" + String(repeating: "hunter2", count: 6) + "!"] {
            guard case .problem(let message) = CloudKey.check(text) else { return XCTFail(text) }
            XCTAssertFalse(message.contains("hunter2"), message)
        }
        XCTAssertEqual(CloudKey.describe(realShape), "sk_…, 51 characters")
    }

    func test_key_keychainItem_sharedGroup_neverSynced_thisDeviceOnly() {
        let query = CloudKey.baseQuery(accessGroup: "group.test")
        XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, "group.test")
        XCTAssertEqual(query[kSecAttrService as String] as? String, "kb-dictation-elevenlabs")
        XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
        let item = CloudKey.newItem(realShape, accessGroup: "group.test")
        XCTAssertEqual(item[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(item[kSecValueData as String] as? Data, Data(realShape.utf8))
    }

    // MARK: What goes to ElevenLabs

    func test_url_hasTheSettings_andNeverTheKey() {
        let url = Scribe.url().absoluteString
        XCTAssertTrue(url.hasPrefix("wss://api.elevenlabs.io/v1/speech-to-text/realtime?"), url)
        for part in ["model_id=scribe_v3_live", "audio_format=pcm_16000", "commit_strategy=manual", "multilang_mode=true"] {
            XCTAssertTrue(url.contains(part), part)
        }
        // Build 23: word for word. ElevenLabs' own clean-up (`no_verbatim`) rewrote casual words as
        // formal ones, so no connection asks for it, whatever the languages or keyterms.
        for languages in DictationLanguages.allCases {
            for main in [DictationLanguage.spanish, .english] {
                let address = Scribe.url(keyterms: ["fijate", "púchica"], languages: languages, main: main).absoluteString
                XCTAssertFalse(address.contains("verbatim"), address)
            }
        }
        for never in ["sk_", "key", "token"] {
            XCTAssertFalse(url.contains(never), never)
        }
    }

    func test_pcm16_littleEndian_andClamped() {
        let data = Scribe.pcm16([0, 1, -1, 2, -2, 0.5, .nan][...])
        let values = stride(from: 0, to: data.count, by: 2).map {
            Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8)
        }
        XCTAssertEqual(values, [0, 32767, -32767, 32767, -32767, 16384, 0])
    }

    func test_audioMessage_isTheJSONElevenLabsTakes() throws {
        let message = Scribe.audioMessage(audio(1600)[...], commit: true)
        let object = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(message.utf8))) as? [String: Any])
        XCTAssertEqual(object["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(object["commit"] as? Bool, true)
        XCTAssertEqual(object["sample_rate"] as? Int, 16000)
        let audio = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(object["audio_base_64"] as? String)))
        XCTAssertEqual(audio.count, 3200)
        XCTAssertEqual(Scribe.audioMessage(self.audio(10)[...], commit: false).contains("\"commit\":false"), true)
    }

    func test_parse_eachKindOfMessage() {
        XCTAssertEqual(Scribe.parse(Server.started), .started)
        XCTAssertEqual(Scribe.parse(Server.partial("hola")), .partial(hasWords: true))
        XCTAssertEqual(Scribe.parse(Server.partial(" ")), .partial(hasWords: false))
        XCTAssertEqual(Scribe.parse(Server.committed("Hola.")), .committed(text: "Hola.", language: "es"))
        XCTAssertEqual(Scribe.parse(#"{"message_type":"committed_transcript_with_timestamps","text":"Hi.","language_code":"en","words":[]}"#),
                       .committed(text: "Hi.", language: "en", timestamped: true))
        XCTAssertEqual(Scribe.parse(Server.timestamped("Hola.")), .committed(text: "Hola.", language: "es", timestamped: true))
        XCTAssertEqual(Scribe.parse(#"{"message_type":"committed_transcript","text":"Hi."}"#),
                       .committed(text: "Hi.", language: nil))
        XCTAssertEqual(Scribe.parse(#"{"message_type":"something_new"}"#), .other)
        XCTAssertEqual(Scribe.parse("not json"), .other)
        XCTAssertEqual(Scribe.parse(#"{"text":"no type"}"#), .other)
        XCTAssertEqual(Scribe.parse("[1, 2]"), .other)
    }

    func test_problems_byType_neverWithTheServersWords() {
        let cases: [(type: String, words: String)] = [
            ("auth_error", "key"), ("quota_exceeded", "credits"), ("rate_limited", "busy"),
            ("commit_throttled", "busy"), ("queue_overflow", "busy"), ("resource_exhausted", "busy"),
            ("unaccepted_terms", "terms"), ("session_time_limit_exceeded", "too long"),
            ("insufficient_audio_activity", "No words"), ("transcriber_error", "had a problem"),
            ("input_error", "had a problem"), ("chunk_size_exceeded", "had a problem"),
        ]
        for (type, words) in cases {
            guard case .problem(let failure) = Scribe.parse(Server.problem(type)) else {
                XCTFail(type)
                continue
            }
            XCTAssertEqual(failure.code, "cloud " + type)
            XCTAssertTrue(failure.message.contains(words), "\(type): \(failure.message)")
            XCTAssertFalse(failure.message.contains("SECRET") || failure.code.contains("SECRET"), type)
        }
    }

    func test_problemCodes_areMadeSafeForTheLog() {
        guard case .problem(let failure) = Scribe.parse(#"{"message_type":"Weird: <b>\n\"x\"_Error"}"#) else {
            return XCTFail()
        }
        XCTAssertEqual(failure.code, "cloud weirdbx_error")
        XCTAssertEqual(Scribe.parse(#"{"message_type":"usage_limit_notice"}"#), .other, "a notice that isn't a problem")
    }

    func test_refusedConnections() {
        XCTAssertEqual(Scribe.failure(before: DictationSocketEnd(httpStatus: 401)).code, "cloudKey http 401")
        XCTAssertTrue(Scribe.failure(before: DictationSocketEnd(httpStatus: 403)).message.contains("key"))
        XCTAssertTrue(Scribe.failure(before: DictationSocketEnd(httpStatus: 429)).message.contains("busy"))
        XCTAssertEqual(Scribe.failure(before: DictationSocketEnd(httpStatus: 500)).code, "cloudRefused http 500")
        let offline = Scribe.failure(before: DictationSocketEnd(errorCode: -1009))
        XCTAssertEqual(offline.code, "cloudOffline -1009")
        XCTAssertTrue(offline.message.contains("internet"))
        let closed = Scribe.failure(before: DictationSocketEnd(closeCode: 1008, errorCode: 57))
        XCTAssertEqual(closed.code, "cloudClosed 1008", "a server that closed isn't 'no internet'")
        XCTAssertTrue(closed.message.contains("closed"))
    }

    // MARK: The engine

    func test_engine_isReadyOnlyOnceElevenLabsStartsTheSession() {
        start()
        XCTAssertEqual(socket.opened, 1)
        XCTAssertEqual(events, [], "nothing (so no mic) before ElevenLabs answers")
        clock.advance(0.2)
        socket.say(Server.started)
        XCTAssertEqual(events, ["found", "ready"])
        guard case .success(let info)? = readyResult else { return XCTFail() }
        XCTAssertEqual(info.engine, "ElevenLabs Scribe v3 Live")
        XCTAssertTrue(engine.checks.contains("ElevenLabs session in 200 ms"), "\(engine.checks)")
        socket.say(Server.started)
        XCTAssertEqual(events, ["found", "ready"], "said once")
    }

    func test_engine_sends100msMessages_andTheRestWithTheCommit() {
        startStreaming()
        for _ in 0..<10 { engine.append(audio(341)) }
        XCTAssertEqual(socket.audio, [.init(samples: 1600, commit: false, silent: false),
                                      .init(samples: 1600, commit: false, silent: false)])
        finish()
        XCTAssertEqual(socket.audio.map(\.samples), [1600, 1600, 210])
        XCTAssertEqual(socket.audio.map(\.commit), [false, false, true])
        XCTAssertNil(textResult)
        clock.advance(0.1)
        socket.say(Server.committed("Hola, ¿cómo estás?"))
        XCTAssertEqual(try? textResult?.get(), "Hola, ¿cómo estás?")
        XCTAssertEqual(socket.closes, 1)
        XCTAssertTrue(engine.checks.contains("text 100 ms after the commit"), "\(engine.checks)")
        XCTAssertTrue(engine.checks.contains("language heard: es"))
        XCTAssertTrue(engine.checks.contains("0.2 s of audio sent in 3 messages"), "\(engine.checks)")
    }

    func test_engine_withNothingLeftToSend_commitsWith20msOfSilence() {
        startStreaming()
        engine.append(audio(1600))
        finish()
        XCTAssertEqual(socket.audio, [.init(samples: 1600, commit: false, silent: false),
                                      .init(samples: 320, commit: true, silent: true)])
    }

    // Build 24: ElevenLabs' text is typed exactly as it comes. These are the three things build 21
    // changed; each now stays as sent, and the log has no "tidied" note.

    func test_engine_keepsHesitationsAndRepeats_asElevenLabsWroteThem() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Um, can you,", "en"))
        finish()
        socket.say(Server.committed("uh, can you send me the file?", "en"))
        XCTAssertEqual(try? textResult?.get(), "Um, can you, uh, can you send me the file?")
        XCTAssertFalse(engine.checks.contains { $0.hasPrefix("tidied") }, "\(engine.checks)")
        XCTAssertFalse(engine.checks.joined(separator: " ").contains("file"), "the log never holds words")
    }

    func test_engine_keepsNumberWords_asElevenLabsWroteThem() {
        startStreaming()
        engine.append(audio(2000))
        finish()
        socket.say(Server.committed("Somos tres personas, llegamos a las once.", "es"))
        XCTAssertEqual(try? textResult?.get(), "Somos tres personas, llegamos a las once.")
        XCTAssertFalse(engine.checks.contains { $0.hasPrefix("tidied") }, "\(engine.checks)")
    }

    /// Build 37: the quotation marks go, the words stay.
    func test_engine_leavesOutQuotationMarks_keepsTheWords() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("\"I want to go to the store after work.\""))
        finish()
        socket.say(Server.committed("He said \"hi\" twice."))
        XCTAssertEqual(try? textResult?.get(), "I want to go to the store after work. He said hi twice.")
        XCTAssertTrue(engine.checks.contains("4 quotation marks left out"), "\(engine.checks)")
        XCTAssertFalse(engine.checks.contains { $0.hasPrefix("tidied") }, "\(engine.checks)")
    }

    func test_withoutQuotes_whatElevenLabsWrote() {
        // As ElevenLabs wrote them in the 2026-12-11 Mac tests.
        XCTAssertEqual(Scribe.withoutQuotes(#"Ya le mandé el email al cliente, pero todavía no me ha dado un "call back"."#).text,
                       "Ya le mandé el email al cliente, pero todavía no me ha dado un call back.")
        XCTAssertEqual(Scribe.withoutQuotes(#"Oye, mañana tengo un "meeting" con mi "boss", so no puedo ir al "lunch"."#).text,
                       "Oye, mañana tengo un meeting con mi boss, so no puedo ir al lunch.")
        XCTAssertEqual(Scribe.withoutQuotes(#""I'll be there in like 10 minutes". Pero primero voy a pasar por las pupusas."#).text,
                       "I'll be there in like 10 minutes. Pero primero voy a pasar por las pupusas.")
        // Curly and Spanish marks, a space left before punctuation, and nothing to do.
        XCTAssertEqual(Scribe.withoutQuotes("Dijo “ya voy” y «nada» más.").text, "Dijo ya voy y nada más.")
        XCTAssertEqual(Scribe.withoutQuotes("Le dicen \" el chele \" .").text, "Le dicen el chele.")
        XCTAssertEqual(Scribe.withoutQuotes(#"Me dio un"call back"ayer."#).text, "Me dio un call back ayer.", "words never run together")
        XCTAssertEqual(Scribe.withoutQuotes(#"¿"Qué"? (¡"Ya"!)"#).text, "¿Qué? (¡Ya!)")
        XCTAssertEqual(Scribe.withoutQuotes("Hola, ¿cómo estás?").dropped, 0)
        XCTAssertEqual(Scribe.withoutQuotes("Hola, ¿cómo estás?").text, "Hola, ¿cómo estás?")
    }

    /// Review of build 37: only the spot a mark leaves is tidied; the rest of the text stays as written.
    func test_withoutQuotes_touchesOnlyWhereAMarkWas() {
        XCTAssertEqual(Scribe.withoutQuotes(#"uso .NET y "Swift""#).text, "uso .NET y Swift")
        XCTAssertEqual(Scribe.withoutQuotes(#"sube a .5 el "gain""#).text, "sube a .5 el gain")
        XCTAssertEqual(Scribe.withoutQuotes(#"el archivo .txt "final" ( ok )"#).text, "el archivo .txt final ( ok )")
        XCTAssertEqual(Scribe.withoutQuotes(#"the "boss"'s car, un "call"-back"#).text, "the boss's car, un call-back")
        XCTAssertEqual(Scribe.withoutQuotes(#""call back"… y ["call"] —"Hola"—dijo"#).text, "call back… y [call] —Hola—dijo")
        // No-break spaces (U+00A0, U+202F) around French-style marks.
        XCTAssertEqual(Scribe.withoutQuotes("un «\u{00A0}call back\u{202F}».").text, "un call back.")
        XCTAssertEqual(Scribe.withoutQuotes("Dijo „hola‟ y ＂ya＂.").text, "Dijo hola y ya.")
        // Two marks in a row, and lines kept as they are.
        XCTAssertEqual(Scribe.withoutQuotes(#"Dijo "" nada."#).text, "Dijo nada.")
        XCTAssertEqual(Scribe.withoutQuotes("Hola\n\"call back\"\nadiós").text, "Hola\ncall back\nadiós")
        XCTAssertEqual(Scribe.withoutQuotes("un \"call\"").dropped, 2)
    }

    /// The log line holds a count, never words; one mark says "mark".
    func test_engine_quoteCount_holdsNoWords() {
        startStreaming()
        engine.append(audio(2000))
        finish()
        socket.say(Server.committed("Un \"call back\" y \"meeting"))
        XCTAssertEqual(try? textResult?.get(), "Un call back y meeting")
        XCTAssertTrue(engine.checks.contains("3 quotation marks left out"), "\(engine.checks)")
        XCTAssertFalse(engine.checks.joined(separator: " ").contains("call"), "the log never holds words")
    }

    func test_engine_oneQuote_saysMark() {
        startStreaming()
        engine.append(audio(2000))
        finish()
        socket.say(Server.committed("Es un \"boss."))
        XCTAssertEqual(try? textResult?.get(), "Es un boss.")
        XCTAssertTrue(engine.checks.contains("1 quotation mark left out"), "\(engine.checks)")
    }

    func test_withoutQuotes_neverTouchesApostrophes() {
        XCTAssertEqual(Scribe.withoutQuotes("I don't know, it's Daniel's.").text, "I don't know, it's Daniel's.")
        XCTAssertEqual(Scribe.withoutQuotes("I don’t know, it’s “fine”.").text, "I don’t know, it’s fine.")
        XCTAssertEqual(Scribe.withoutQuotes("I don’t know, it’s “fine”.").dropped, 2)
    }

    /// What our own pass used to drop: words that were meant. They stay.
    func test_engine_keepsMeantRepeats() {
        let said = ["Te amo, te amo mucho, mi amor.", "Decile que que no, que no vamos a ir.",
                    "De cierto, de cierto te digo que no.", "Eh vos, pasame eso.", "Nosotros dos vamos a ir."]
        startStreaming()
        engine.append(audio(2000))
        for piece in said.dropLast() { socket.say(Server.committed(piece, "es")) }
        finish()
        socket.say(Server.committed(said[4], "es"))
        XCTAssertEqual(try? textResult?.get(), said.joined(separator: " "))
        XCTAssertFalse(engine.checks.contains { $0.hasPrefix("tidied") }, "\(engine.checks)")
    }

    func test_engine_leavesCleanTextAlone() {
        startStreaming()
        engine.append(audio(2000))
        finish()
        socket.say(Server.committed("Vos, ahorita voy, cabal."))
        XCTAssertEqual(try? textResult?.get(), "Vos, ahorita voy, cabal.")
        XCTAssertFalse(engine.checks.contains { $0.hasPrefix("tidied") }, "\(engine.checks)")
    }

    func test_engine_joinsEveryCommittedPiece() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Primero,"))
        XCTAssertNil(textResult, "the text is final only after done")
        finish()
        socket.say(Server.committed("segundo."))
        XCTAssertEqual(try? textResult?.get(), "Primero, segundo.")
    }

    // MARK: A commit sent twice (2026-12-11: a 52 s clip typed its first 35 s twice)

    /// ElevenLabs' own commit mid-dictation, as traced: the plain message, then its twin with timings.
    func test_engine_skipsTheTimestampedTwinOfACommit() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Mirá vos, ahí lo dejamos."))
        socket.say(Server.timestamped("Mirá vos, ahí lo dejamos."))
        finish()
        socket.say(Server.timestamped("Es que, este, yo iba a ir."))
        XCTAssertEqual(try? textResult?.get(), "Mirá vos, ahí lo dejamos. Es que, este, yo iba a ir.")
        XCTAssertTrue(engine.checks.contains("1 repeated commit skipped"), "\(engine.checks)")
    }

    func test_engine_skipsTheTwin_whicheverComesFirst() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.timestamped("Primero,"))
        socket.say(Server.committed(" Primero, "))
        finish()
        socket.say(Server.committed("segundo."))
        XCTAssertEqual(try? textResult?.get(), "Primero, segundo.")
    }

    /// The twin of the earlier commit arriving after done must not end the dictation without the last words.
    func test_engine_twinAfterDone_waitsForTheLastCommit() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Primero,"))
        finish()
        socket.say(Server.timestamped("Primero,"))
        XCTAssertNil(textResult, "a twin isn't the commit done asked for")
        socket.say(Server.timestamped("segundo."))
        XCTAssertEqual(try? textResult?.get(), "Primero, segundo.")
    }

    /// The same words said again are a new commit (a new pair), and stay.
    func test_engine_sameWordsSaidAgain_stay() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Sí."))
        socket.say(Server.timestamped("Sí."))
        socket.say(Server.committed("Sí."))
        socket.say(Server.timestamped("Sí."))
        finish()
        socket.say(Server.committed("Bueno."))
        XCTAssertEqual(try? textResult?.get(), "Sí. Sí. Bueno.")
        XCTAssertTrue(engine.checks.contains("2 repeated commits skipped"), "\(engine.checks)")
    }

    /// Only one kind of message (no twins): every piece stays, even the same words twice in a row.
    func test_engine_oneKindOnly_keepsEveryPiece() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.timestamped("Uno."))
        socket.say(Server.timestamped("Uno."))
        finish()
        socket.say(Server.timestamped("Dos."))
        XCTAssertEqual(try? textResult?.get(), "Uno. Uno. Dos.")
        XCTAssertFalse(engine.checks.contains { $0.contains("repeated commit") }, "\(engine.checks)")
    }

    /// Build 35 review: an empty commit without a twin, then (after done) an empty commit of the other kind
    /// much later, must still end the dictation with what was heard, not wait for a commit that never comes.
    func test_engine_lateEmptyCommitAfterDone_isNotATwin_andEndsTheDictation() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("A."))
        socket.say(Server.timestamped("A."))
        socket.say(Server.committed(""))
        clock.advance(2)
        finish()
        socket.say(Server.timestamped(""))
        XCTAssertEqual(try? textResult?.get(), "A.")
    }

    /// The same words of the other kind more than `twinWindow` later are a commit of their own.
    func test_engine_sameWordsOfTheOtherKind_later_stay() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Sí."))
        clock.advance(CloudDictationEngine.twinWindow + 0.5)
        socket.say(Server.timestamped("Sí."))
        finish()
        socket.say(Server.committed("Bueno."))
        XCTAssertEqual(try? textResult?.get(), "Sí. Sí. Bueno.")
    }

    /// Twins that differ only in their spaces are still twins.
    func test_engine_twinWithOtherSpacing_isSkipped() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Hola,  vos."))
        socket.say(Server.timestamped("Hola, vos."))
        finish()
        socket.say(Server.committed("Adiós."))
        XCTAssertEqual(try? textResult?.get(), "Hola,  vos. Adiós.")
        XCTAssertTrue(engine.checks.contains("1 repeated commit skipped"), "\(engine.checks)")
    }

    /// A text with "}" in it still makes a well-formed timestamped message.
    func test_timestampedHelper_keepsBraces() {
        XCTAssertEqual(Scribe.parse(Server.timestamped("a } b")), .committed(text: "a } b", language: "es", timestamped: true))
    }

    /// A different text with the other message type is not a twin.
    func test_engine_otherTextWithTheOtherKind_isNotATwin() {
        startStreaming()
        engine.append(audio(2000))
        socket.say(Server.committed("Uno."))
        socket.say(Server.timestamped("Dos."))
        finish()
        socket.say(Server.committed("Tres."))
        XCTAssertEqual(try? textResult?.get(), "Uno. Dos. Tres.")
    }

    /// Build 9 on a real iPhone: ✓ tapped with 0.0 s of audio, ElevenLabs answered "commit_throttled",
    /// and the bar said it was busy. Now nothing is committed and it's "No words heard".
    func test_engine_doneBeforeAnyRealAudio_isNoWords_withoutCommitting() {
        startStreaming()
        engine.append(audio(341))
        finish()
        XCTAssertEqual(textFailure?.code, "cloudTooShort")
        XCTAssertEqual(textFailure?.message, "No words heard. Try again.")
        XCTAssertEqual(socket.audio, [], "nothing sent, so no commit for ElevenLabs to refuse")
        XCTAssertEqual(socket.closes, 1)
        XCTAssertTrue(engine.checks.contains("done before 0.1 s of audio: nothing sent to be written"), "\(engine.checks)")
        socket.sayLate(Server.committed("late"))
        XCTAssertEqual(textFailure?.code, "cloudTooShort", "said once")
    }

    func test_engine_doneWithOneMessageOfAudio_stillCommits() {
        startStreaming()
        engine.append(audio(1600))
        finish()
        XCTAssertEqual(socket.audio.map(\.commit), [false, true])
        XCTAssertNil(textResult)
    }

    func test_engine_noWords_givesEmptyText() {
        startStreaming()
        engine.append(audio(2000))
        finish()
        socket.say(Server.committed(""))
        XCTAssertEqual(try? textResult?.get(), "")
    }

    func test_engine_noSessionIn4s_failsWithItsOwnMessage() {
        start()
        clock.advance(3.9)
        XCTAssertNil(readyResult)
        clock.advance(0.1)
        XCTAssertEqual(readyFailure?.code, "cloudNoAnswer")
        XCTAssertTrue(readyFailure?.message.contains("ElevenLabs") ?? false)
        XCTAssertEqual(socket.closes, 1)
        socket.sayLate(Server.started)
        XCTAssertEqual(events, ["ready"], "the mic never opened, and a late session changes nothing")
    }

    func test_engine_refusedKey() {
        start()
        socket.drop(DictationSocketEnd(httpStatus: 401, errorCode: -1011))
        XCTAssertEqual(readyFailure?.code, "cloudKey http 401")
        XCTAssertTrue(readyFailure?.message.contains("key") ?? false)
        XCTAssertEqual(events, ["ready"])
        XCTAssertTrue(engine.checks.contains("connection ended before the session: HTTP 401, error -1011"), "\(engine.checks)")
        clock.advance(10)
        XCTAssertEqual(events, ["ready"], "the 4 s limit was stopped")
    }

    func test_engine_noInternet() {
        start()
        socket.drop(DictationSocketEnd(errorCode: -1009))
        XCTAssertEqual(readyFailure?.code, "cloudOffline -1009")
    }

    func test_engine_authErrorBeforeTheSession() {
        start()
        socket.say(Server.problem("auth_error"))
        XCTAssertEqual(readyFailure?.code, "cloud auth_error")
        XCTAssertEqual(socket.closes, 1)
    }

    func test_engine_problemWhileListening_stopsTheAudio_andDoneReportsIt() {
        startStreaming()
        engine.append(audio(1600))
        socket.say(Server.problem("quota_exceeded"))
        engine.append(audio(3200))
        XCTAssertEqual(socket.audio.count, 1, "no audio after a problem")
        finish()
        XCTAssertEqual(textFailure?.code, "cloud quota_exceeded")
        XCTAssertEqual(socket.audio.count, 1, "no commit either")
        XCTAssertEqual(socket.closes, 1)
    }

    func test_engine_connectionLostWhileListening_doneReportsIt() {
        startStreaming()
        engine.append(audio(1600))
        socket.drop(DictationSocketEnd(closeCode: 1006))
        finish()
        XCTAssertEqual(textFailure?.code, "cloudClosed")
        XCTAssertTrue(engine.checks.contains("connection ended while listening: close code 1006"), "\(engine.checks)")
    }

    func test_engine_connectionLostBeforeTheText() {
        startStreaming()
        engine.append(audio(1600))
        finish()
        socket.drop(DictationSocketEnd(closeCode: 1011))
        XCTAssertEqual(textFailure?.code, "cloudClosed")
    }

    func test_engine_problemAfterDone() {
        startStreaming()
        engine.append(audio(1600))
        finish()
        socket.say(Server.problem("transcriber_error"))
        XCTAssertEqual(textFailure?.code, "cloud transcriber_error")
        socket.sayLate(Server.committed("tarde"))
        XCTAssertEqual(textFailure?.code, "cloud transcriber_error", "answered once")
    }

    func test_engine_finishBeforeReady_failsAtOnce() {
        start()
        finish()
        XCTAssertEqual(textFailure?.code, "cloudNotReady")
    }

    func test_engine_cancel_closes_andNothingIsSaidAfter() {
        startStreaming()
        engine.append(audio(2000))
        finish()
        engine.cancel()
        XCTAssertEqual(socket.closes, 1)
        socket.sayLate(Server.committed("tarde"))
        socket.dropLate(DictationSocketEnd(closeCode: 1000))
        XCTAssertNil(textResult)
        XCTAssertTrue(engine.checks.contains("stopped by the keyboard"))
        engine.cancel()
        XCTAssertEqual(engine.checks.filter { $0 == "stopped by the keyboard" }.count, 1)
    }

    func test_engine_afterCancel_finishSaysNothing() {
        startStreaming()
        engine.append(audio(2000))
        engine.cancel()
        finish()
        XCTAssertNil(textResult)
        XCTAssertEqual(socket.audio.count, 1, "no commit after cancel")
    }

    func test_engine_whenOpeningTheMicEndsTheDictation_readyIsNeverSaid() {
        engine.start(language: .spanish, found: { [unowned self] in
            events.append("found")
            engine.cancel()   // as the session does when the mic can't start
        }, ready: { [unowned self] result in
            events.append("ready")
            readyResult = result
        })
        socket.say(Server.started)
        XCTAssertEqual(events, ["found"])
        XCTAssertEqual(socket.closes, 1)
    }

    func test_socketEnd_fromTheSystem_keepsNumbersAndAShortDomain() {
        let end = DictationSocketEnd.from(httpStatus: 101, closeCode: nil, error: URLError(.networkConnectionLost))
        XCTAssertNil(end.httpStatus, "101 is the connection working, not a refusal")
        XCTAssertEqual(end.errorCode, -1005)
        XCTAssertEqual(end.errorDomain, "url")
        XCTAssertEqual(end.line, "error -1005 (url)")
        let refused = DictationSocketEnd.from(httpStatus: 401, closeCode: nil,
                                              error: NSError(domain: NSPOSIXErrorDomain, code: 57))
        XCTAssertEqual(refused.line, "HTTP 401, error 57 (posix)")
    }

    func test_engine_cancelWhileConnecting_stopsTheLimitToo() {
        start()
        engine.cancel()
        clock.advance(10)
        XCTAssertNil(readyResult)
        XCTAssertEqual(socket.closes, 1)
    }

    func test_engine_letGoMidDictation_closesTheConnection() {
        let socket = FakeSocket()
        var engine: CloudDictationEngine? = CloudDictationEngine(socket: socket, clock: clock)
        engine?.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(Server.started)
        engine?.append(audio(500))
        engine = nil
        XCTAssertEqual(socket.closes, 1)
    }

    func test_engine_checksNeverHoldWhatWasSaid() {
        startStreaming()
        clock.advance(0.1)
        engine.append(audio(3000))
        clock.advance(0.4)
        socket.say(Server.partial("PALABRASECRETA uno"))
        finish()
        socket.say(Server.committed("PALABRASECRETA dos"))
        let all = engine.checks.joined(separator: " ")
        XCTAssertFalse(all.contains("PALABRASECRETA"))
        XCTAssertTrue(all.contains("first words 400 ms after the first audio"), all)
        XCTAssertTrue(all.contains("1 partial texts"), all)
    }

    // MARK: With a dictation

    private func session(_ socket: FakeSocket, _ recorder: FakeRecorder, _ clock: ManualClock) -> DictationSession {
        DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: {
            CloudDictationEngine(socket: socket, clock: clock)
        }, hearsBothLanguages: true), clock: clock)
    }

    func test_dictation_withElevenLabs_typesTheText_theMicWaitingForTheSession() throws {
        let recorder = FakeRecorder()
        let session = session(socket, recorder, clock)
        var end: DictationEnd?
        session.onEnd = { end = $0 }
        session.start()
        XCTAssertEqual(recorder.starts, 0, "the mic waits for ElevenLabs")
        clock.advance(0.25)
        socket.say(Server.started)
        XCTAssertEqual(recorder.starts, 1)
        recorder.speak(seconds: 1)
        XCTAssertEqual(socket.audio.count, 10)
        session.finish()
        XCTAssertEqual(socket.audio.last, .init(samples: 320, commit: true, silent: true))
        clock.advance(0.1)
        socket.say(Server.committed("Vos sabés que sí."))
        let ended = try XCTUnwrap(end)
        XCTAssertEqual(ended.text, "Vos sabés que sí.")
        XCTAssertEqual(ended.report.engine, "ElevenLabs Scribe v3 Live")
        XCTAssertEqual(ended.report.textMilliseconds, 100)
        XCTAssertFalse(ended.report.line.contains("sabés"), ended.report.line)
        XCTAssertTrue(ended.report.line.contains("ElevenLabs session in 250 ms"), ended.report.line)
        XCTAssertEqual(socket.closes, 1)
    }

    func test_dictation_refusedKey_neverOpensTheMic() throws {
        let recorder = FakeRecorder()
        let session = session(socket, recorder, clock)
        var end: DictationEnd?
        session.onEnd = { end = $0 }
        session.start()
        socket.drop(DictationSocketEnd(httpStatus: 401))
        let ended = try XCTUnwrap(end)
        XCTAssertEqual(ended.failure?.code, "cloudKey http 401")
        XCTAssertEqual(recorder.starts, 0)
        XCTAssertNil(ended.report.engine, "so the keyboard doesn't save the language")
    }

    func test_dictation_noAnswer_showsElevenLabsMessage_notApples() throws {
        let session = session(socket, FakeRecorder(), clock)
        var end: DictationEnd?
        session.onEnd = { end = $0 }
        session.start()
        clock.advance(4)
        XCTAssertEqual(try XCTUnwrap(end).failure?.code, "cloudNoAnswer")
        XCTAssertEqual(socket.closes, 1)
    }

    func test_dictation_cancelled_closesTheConnection() throws {
        let recorder = FakeRecorder()
        let session = session(socket, recorder, clock)
        session.start()
        socket.say(Server.started)
        recorder.speak(seconds: 0.5)
        session.cancel(reason: "the keyboard closed")
        XCTAssertEqual(socket.closes, 1)
        XCTAssertFalse(recorder.isOn)
    }

    func test_dictation_typesNoLineBreaksOrDirectionMarks() throws {
        let recorder = FakeRecorder()
        let session = session(socket, recorder, clock)
        var end: DictationEnd?
        session.onEnd = { end = $0 }
        session.start()
        socket.say(Server.started)
        recorder.speak(seconds: 0.5)
        session.finish()
        socket.say(#"{"message_type":"committed_transcript","text":"uno\ndos\u202E tres\r\n","language_code":"es"}"#)
        XCTAssertEqual(try XCTUnwrap(end).text, "uno dos tres")
    }

    func test_typeable_keepsTheWords_dropsWhatCouldActOrHide() {
        XCTAssertEqual(DictationText.typeable("uno\ndos"), "uno dos")
        XCTAssertEqual(DictationText.typeable("uno\r\n\tdos  tres\u{2028}"), "uno dos tres ")
        XCTAssertEqual(DictationText.typeable("abc\u{202E}def\u{2066}g\u{200F}"), "abcdefg")
        XCTAssertEqual(DictationText.typeable("a\u{0007}b\u{0000}c"), "abc")
        XCTAssertEqual(DictationText.typeable("¿Qué onda, vos? Está chivo. I'll call you later."),
                       "¿Qué onda, vos? Está chivo. I'll call you later.")
        XCTAssertEqual(DictationText.typeable("👨‍👩‍👧 ok"), "👨‍👩‍👧 ok", "joined emoji stay whole")
    }

    func test_language_codesAreShort() {
        XCTAssertEqual(Scribe.parse(#"{"message_type":"committed_transcript","text":"Hi.","language_code":"englishenglishenglish"}"#),
                       .committed(text: "Hi.", language: "englishe"))
    }

    func test_parts_hearBothLanguagesOnlyWhenSaid() {
        XCTAssertFalse(DictationParts(recorder: FakeRecorder(), makeEngine: { FakeEngine() }).hearsBothLanguages)
    }
}
