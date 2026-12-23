import Security
import XCTest
@testable import SpikeKit

/// A pretend Gemini: keeps each request and answers when told. A cancelled request's answer can still be pushed through
/// (`late`), to show the engine ignores it.
final class FakeGeminiTransport: GeminiTransport {
    var requests: [URLRequest] = []
    var cancels = 0
    private var done: ((GeminiReply) -> Void)?

    func send(_ request: URLRequest, done: @escaping (GeminiReply) -> Void) {
        requests.append(request)
        self.done = done
    }

    func cancel() { cancels += 1 }

    func reply(_ reply: GeminiReply) {
        let done = self.done
        self.done = nil
        done?(reply)
    }

    func answer(speech: Bool = true, heard: String, clean: String, finish: String? = "STOP") {
        reply(.answered(status: 200, body: GeminiDictationTests.response(speech: speech, heard: heard, clean: clean, finish: finish)))
    }

    func late(_ reply: GeminiReply) { done?(reply) }
}

/// Beta 36: Gemini dictation.
final class GeminiDictationTests: XCTestCase {
    /// Not a real key: the shape of one.
    static let key = "AQ.test-" + String(repeating: "k", count: 45)

    static func response(speech: Bool, heard: String, clean: String, finish: String? = "STOP", thought: Bool = false) -> Data {
        let inner = try! JSONSerialization.data(withJSONObject: ["speech": speech, "heard": heard, "clean": clean])
        var parts: [[String: Any]] = [["text": String(decoding: inner, as: UTF8.self)]]
        if thought { parts.insert(["text": "Thinking about what was said.", "thought": true], at: 0) }
        var candidate: [String: Any] = ["content": ["parts": parts, "role": "model"], "index": 0]
        if let finish { candidate["finishReason"] = finish }
        let object: [String: Any] = ["candidates": [candidate], "modelVersion": "gemini-3.5-flash",
                                     "usageMetadata": ["promptTokenCount": 1722, "candidatesTokenCount": 22, "totalTokenCount": 1744]]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    static func errorBody(_ code: Int, _ status: String, reason: String? = nil, quotaId: String? = nil,
                          message: String = "Something that was said: ya voy") -> Data {
        var details: [[String: Any]] = []
        if let reason { details.append(["@type": "type.googleapis.com/google.rpc.ErrorInfo", "reason": reason, "domain": "googleapis.com"]) }
        if let quotaId {
            details.append(["@type": "type.googleapis.com/google.rpc.QuotaFailure",
                            "violations": [["quotaMetric": "generativelanguage.googleapis.com/generate_content_requests", "quotaId": quotaId]]])
        }
        return try! JSONSerialization.data(withJSONObject: ["error": ["code": code, "message": message, "status": status, "details": details]])
    }

    // MARK: The prompt

    func test_prompt_isTheFileInPrompts_characterForCharacter() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Prompts/gemini-listen.txt")
        XCTAssertEqual(Gemini.prompt, try String(contentsOf: file, encoding: .utf8))
    }

    func test_prompt_withoutStarWords_isTheFile() {
        XCTAssertEqual(Gemini.prompt(with: []), Gemini.prompt)
        XCTAssertEqual(Gemini.prompt(with: ["", "  ", "\n"]), Gemini.prompt, "blank words make no line")
        XCTAssertEqual(Gemini.starCount([]), 0)
    }

    func test_prompt_starWords_oneLineUnderTheSpellingNotes() {
        XCTAssertEqual(Gemini.prompt.components(separatedBy: Gemini.lastSpellingNote).count, 2, "the anchor is there exactly once")
        let text = Gemini.prompt(with: ["cipote", "Mefi-boset", "va pues"])
        let lines = text.components(separatedBy: "\n")
        let casual = try? XCTUnwrap(lines.firstIndex { $0.hasPrefix("- Casual English as said: ") })
        XCTAssertEqual(casual.map { lines[$0 + 1] }, "- Their own words, spelling only: cipote, Mefi-boset, va pues.")
        XCTAssertEqual(casual.map { lines[$0 + 2] }, "", "then the blank line before HOW TO WRITE IT")
        XCTAssertEqual(text.replacingOccurrences(of: "\n- Their own words, spelling only: cipote, Mefi-boset, va pues.", with: ""),
                       Gemini.prompt, "nothing else changes")
        XCTAssertEqual(Gemini.starCount(["cipote", "Mefi-boset", "va pues"]), 3)
    }

    func test_prompt_starWords_capped_likeElevenLabsKeyterms_andKeptToOneLine() {
        let many = (0..<150).map { "palabra\($0)" }
        let line = Gemini.starLine(many) ?? ""
        XCTAssertEqual(Gemini.starCount(many), Scribe.keyterms(from: many).count)
        XCTAssertLessThanOrEqual(Gemini.starCount(many), PersonalDictionary.dictationLimit)
        XCTAssertFalse(line.contains("palabra149"), "past the cap, left out")
        XCTAssertEqual(Gemini.starLine(["dos\nlíneas", "  tab\there  "]), "- Their own words, spelling only: dos líneas, tab here.")
        XCTAssertFalse(Gemini.prompt(with: ["a\nb"]).contains("a\nb"), "a word never breaks the prompt's lines")
    }

    // MARK: The request

    func test_request_keyGoesInTheHeaderOnly() throws {
        let request = Gemini.request(body: Data("{}".utf8), key: Self.key)
        XCTAssertEqual(request.url, Gemini.endpoint)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent")
        XCTAssertFalse(request.url?.absoluteString.contains(Self.key) ?? true)
        XCTAssertNil(request.url?.query, "no ?key= in the address")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), Self.key)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertGreaterThanOrEqual(request.timeoutInterval, Gemini.textLimit(audioSeconds: Gemini.longestSeconds),
                                    "the request outlasts the session's own wait, which cancels it first")
    }

    func test_body_isListenPysBody() throws {
        let samples = (0..<8_000).map { Float(sin(Double($0) / 9)) * 0.3 }
        let wav = Gemini.wav(samples[...])
        let body = Gemini.body(wav: wav, prompt: Gemini.prompt(with: ["cipote"]))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["systemInstruction", "contents", "generationConfig"])
        let system = try XCTUnwrap(object["systemInstruction"] as? [String: Any])
        XCTAssertEqual((system["parts"] as? [[String: Any]])?.first?["text"] as? String, Gemini.prompt(with: ["cipote"]))
        let contents = try XCTUnwrap(object["contents"] as? [[String: Any]])
        XCTAssertEqual(contents.count, 1)
        XCTAssertEqual(contents[0]["role"] as? String, "user")
        let parts = try XCTUnwrap(contents[0]["parts"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0]["text"] as? String, "Write down this dictation.")
        let inline = try XCTUnwrap(parts[1]["inlineData"] as? [String: Any])
        XCTAssertEqual(inline["mimeType"] as? String, "audio/wav")
        XCTAssertEqual((inline["data"] as? String).flatMap { Data(base64Encoded: $0) }, wav)
        let config = try XCTUnwrap(object["generationConfig"] as? [String: Any])
        XCTAssertEqual(Set(config.keys), ["responseMimeType", "responseSchema", "thinkingConfig"], "no temperature")
        XCTAssertEqual(config["responseMimeType"] as? String, "application/json")
        XCTAssertEqual((config["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String, "minimal")
        let schema = try XCTUnwrap(config["responseSchema"] as? [String: Any])
        XCTAssertEqual(schema["type"] as? String, "OBJECT")
        XCTAssertEqual(schema["required"] as? [String], ["speech", "heard", "clean"])
        XCTAssertEqual(schema["propertyOrdering"] as? [String], ["speech", "heard", "clean"])
        let properties = try XCTUnwrap(schema["properties"] as? [String: [String: String]])
        XCTAssertEqual(properties, ["speech": ["type": "BOOLEAN"], "heard": ["type": "STRING"], "clean": ["type": "STRING"]])
        // The properties are written in that order too.
        let raw = String(decoding: body, as: UTF8.self)
        let speech = try XCTUnwrap(raw.range(of: #""speech":{"type""#)?.lowerBound)
        let heard = try XCTUnwrap(raw.range(of: #""heard":{"type""#)?.lowerBound)
        let clean = try XCTUnwrap(raw.range(of: #""clean":{"type""#)?.lowerBound)
        XCTAssertTrue(speech < heard && heard < clean)
        XCTAssertFalse(raw.contains(Self.key))
        XCTAssertEqual(Gemini.body(wav: wav, prompt: Gemini.prompt(with: [])).count < body.count, true, "the ★ line is the difference")
    }

    func test_body_starLine_presentOnlyWithWords() throws {
        let wav = Gemini.wav([Float](repeating: 0.1, count: 160)[...])
        func systemText(_ words: [String]) throws -> String {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Gemini.body(wav: wav, prompt: Gemini.prompt(with: words))) as? [String: Any])
            return try XCTUnwrap(((object["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String)
        }
        XCTAssertTrue(try systemText(["chucho", "Jehová"]).contains("\n- Their own words, spelling only: chucho, Jehová.\n"))
        XCTAssertFalse(try systemText([]).contains("Their own words"))
    }

    func test_body_base64JoinsUpAcrossPieces() throws {
        // Longer than one 48 KB piece, and not a multiple of 3 bytes.
        let samples = (0..<70_000).map { Float(($0 % 200) - 100) / 100 }
        let wav = Gemini.wav(samples[...])
        XCTAssertNotEqual(wav.count % 3, 0)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Gemini.body(wav: wav, prompt: "p")) as? [String: Any])
        let data = (((object["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])?.last?["inlineData"] as? [String: Any])?["data"] as? String
        XCTAssertEqual(data, wav.base64EncodedString())
    }

    func test_wav_16kMono16bit() {
        let wav = Gemini.wav([0, 1, -1, 0.5, 2, -3, .nan][...])
        XCTAssertEqual(wav.count, 44 + 14)
        func u32(_ at: Int) -> UInt32 { wav[at..<at + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) } }
        func u16(_ at: Int) -> UInt16 { UInt16(wav[at]) | UInt16(wav[at + 1]) << 8 }
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(u32(4), 36 + 14)
        XCTAssertEqual(String(decoding: wav[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(u32(16), 16)
        XCTAssertEqual(u16(20), 1, "PCM")
        XCTAssertEqual(u16(22), 1, "mono")
        XCTAssertEqual(u32(24), 16_000)
        XCTAssertEqual(u32(28), 32_000)
        XCTAssertEqual(u16(32), 2)
        XCTAssertEqual(u16(34), 16)
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(u32(40), 14)
        let values = stride(from: 44, to: 58, by: 2).map { Int16(bitPattern: u16($0)) }
        XCTAssertEqual(values, [0, 32_767, -32_767, 16_384, 32_767, -32_767, 0], "clamped, NaN as 0")
    }

    // MARK: The answer

    func test_answer_readsTheThreeFields_andTheTokens() {
        let answer = try? Gemini.answer(from: Self.response(speech: true, heard: "Uh, ya voy.", clean: "Ya voy.", thought: true)).get()
        XCTAssertEqual(answer, Gemini.Answer(speech: true, heard: "Uh, ya voy.", clean: "Ya voy.", finishReason: "STOP",
                                             promptTokens: 1722, outputTokens: 22), "a thought part is never read as the answer")
        let none = try? Gemini.answer(from: Self.response(speech: false, heard: "", clean: "")).get()
        XCTAssertEqual(none?.speech, false)
    }

    func test_answer_failures_haveCodes() {
        func code(_ data: Data) -> String? {
            if case .failure(let failure) = Gemini.answer(from: data) { return failure.code }
            return nil
        }
        XCTAssertEqual(code(Data("not json".utf8)), "gemini badAnswer not json")
        XCTAssertEqual(code(Data(#"{"candidates":[]}"#.utf8)), "gemini noCandidate")
        XCTAssertEqual(code(Data(#"{"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}"#.utf8)), "gemini blocked prohibited_content")
        XCTAssertEqual(code(Self.response(speech: true, heard: "a", clean: "a", finish: "MAX_TOKENS")), "gemini finish max_tokens")
        XCTAssertEqual(code(Self.response(speech: true, heard: "a", clean: "a", finish: "SAFETY")), "gemini finish safety")
        XCTAssertEqual(code(Self.response(speech: true, heard: "a", clean: "a", finish: nil)), "gemini finish none")
        // The text isn't the JSON asked for, or a field is missing.
        let prose = try! JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["text": "Ya voy."]]], "finishReason": "STOP"]]])
        XCTAssertEqual(code(prose), "gemini badAnswer")
        let missing = try! JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["text": #"{"speech":true,"heard":"x"}"#]]], "finishReason": "STOP"]]])
        XCTAssertEqual(code(missing), "gemini badAnswer")
    }

    func test_httpErrors_mapToCodes_withoutGooglesWords() {
        let badKey = Gemini.failure(status: 400, body: Self.errorBody(400, "INVALID_ARGUMENT", reason: "API_KEY_INVALID"))
        XCTAssertEqual(badKey.code, "cloudKey gemini http 400 invalid_argument api_key_invalid")
        XCTAssertTrue(badKey.message.contains("key"))
        XCTAssertTrue(DictationFallback.needsUser(badKey.code))
        XCTAssertEqual(Gemini.failure(status: 403, body: Self.errorBody(403, "PERMISSION_DENIED")).code,
                       "cloudKey gemini http 403 permission_denied")
        XCTAssertTrue(Gemini.failure(status: 401, body: Data()).code.hasPrefix("cloudKey"))
        let daily = Gemini.failure(status: 429, body: Self.errorBody(429, "RESOURCE_EXHAUSTED",
                                                                     quotaId: "GenerateRequestsPerDayPerProjectPerModel-FreeTier"))
        XCTAssertEqual(daily.code, "quota gemini http 429 resource_exhausted per day")
        XCTAssertTrue(DictationFallback.needsUser(daily.code))
        let busy = Gemini.failure(status: 429, body: Self.errorBody(429, "RESOURCE_EXHAUSTED",
                                                                    quotaId: "GenerateRequestsPerMinutePerProjectPerModel"))
        XCTAssertEqual(busy.code, "cloudBusy gemini http 429 resource_exhausted")
        XCTAssertFalse(DictationFallback.needsUser(busy.code))
        XCTAssertTrue(Gemini.failure(status: 400, body: Self.errorBody(400, "FAILED_PRECONDITION")).code.hasPrefix("quota "))
        XCTAssertEqual(Gemini.failure(status: 503, body: Self.errorBody(503, "UNAVAILABLE")).code, "cloudRefused gemini http 503 unavailable")
        XCTAssertEqual(Gemini.failure(status: 500, body: Data("<html>".utf8)).code, "cloudRefused gemini http 500")
        XCTAssertEqual(Gemini.failure(status: 404, body: Self.errorBody(404, "NOT_FOUND")).code, "cloudRefused gemini http 404 not_found")
        XCTAssertEqual(Gemini.failure(status: 400, body: Self.errorBody(400, "INVALID_ARGUMENT")).code,
                       "cloudRefused gemini http 400 invalid_argument")
        for status in [400, 401, 403, 404, 429, 500, 503] {
            let failure = Gemini.failure(status: status, body: Self.errorBody(status, "X"))
            XCTAssertFalse(failure.code.contains("ya voy") || failure.message.contains("ya voy"), "\(status): the server's words stay out")
        }
        let offline = Gemini.failure(error: URLError(.notConnectedToInternet))
        XCTAssertEqual(offline.code, "cloudOffline gemini -1009")
    }

    // MARK: What's typed (the measured rule, 2026-12-21)

    func test_cleanUp_takesGeminisClean_whenOnlySoundsGo() {
        let answer = Gemini.Answer(speech: true, heard: "Uh, I think, um, we should leave at five.", clean: "I think, we should leave at five.")
        let typed = Gemini.typed(answer, cleansUp: true)
        XCTAssertEqual(typed.text, GentleCleanup.clean("I think, we should leave at five.").text)
        XCTAssertEqual(typed.text, "I think, we should leave at five.")
        XCTAssertEqual(typed.notes.first, "Gemini's clean accepted (2 words left out)")
    }

    func test_cleanUp_keepsWhatItHeard_aroundTheWordsLeftOut() {
        // Review of beta 36: the check compares words only, so an accepted clean must not bring its own punctuation.
        let question = Gemini.typed(Gemini.Answer(speech: true, heard: "Uh, ¿vas a venir?", clean: "Vas a venir."), cleansUp: true)
        XCTAssertEqual(question.text, "¿Vas a venir?")
        XCTAssertEqual(question.notes.first, "Gemini's clean accepted (1 word left out)")
        let time = Gemini.typed(Gemini.Answer(speech: true, heard: "Nos vemos a las 4:30, eh, en el café.",
                                              clean: "Nos vemos a las 4.30 en el café!"), cleansUp: true)
        XCTAssertTrue(time.text.contains("4:30") && !time.text.contains("4.30") && !time.text.contains("!"), time.text)
        XCTAssertFalse(time.text.contains("eh"), time.text)
        let quoted = Gemini.typed(Gemini.Answer(speech: true, heard: "Um, ya voy.", clean: "\u{201C}Ya voy.\u{201D}"), cleansUp: true)
        XCTAssertEqual(quoted.text, "Ya voy.")
    }

    func test_cleanUp_keepsEste_whenGeminiCutsIt() {
        // Gemini's own clean-up deletes "este" against the prompt: the check refuses it, and the keyboard cleans what it heard.
        let answer = Gemini.Answer(speech: true, heard: "Eh, este, mirá, ya llegué.", clean: "Mirá, ya llegué.")
        let typed = Gemini.typed(answer, cleansUp: true)
        XCTAssertEqual(typed.text, GentleCleanup.clean("Eh, este, mirá, ya llegué.").text)
        XCTAssertTrue(typed.text.lowercased().contains("este"), typed.text)
        XCTAssertFalse(typed.text.lowercased().hasPrefix("eh"), "the keyboard's own clean-up still takes the eh: \(typed.text)")
        XCTAssertEqual(typed.notes.first, "Gemini's clean refused (cut a word that's no sound or stumble)")
    }

    func test_cleanUp_refusesAChangedWord_andKeepsTheVos() {
        let answer = Gemini.Answer(speech: true, heard: "Uh, fijate que ya voy.", clean: "Fíjate que ya voy.")
        let typed = Gemini.typed(answer, cleansUp: true)
        XCTAssertEqual(typed.text, GentleCleanup.clean("Uh, fijate que ya voy.").text)
        XCTAssertTrue(typed.text.contains("ijate") && !typed.text.contains("íjate"), typed.text)
        XCTAssertEqual(typed.notes.first, "Gemini's clean refused (changed or added a word)")
    }

    func test_cleanUp_emptyClean() {
        // Only sounds said: nothing to type.
        XCTAssertEqual(Gemini.typed(Gemini.Answer(speech: true, heard: "Uh, um.", clean: ""), cleansUp: true).text, "")
        // Words said but none in "clean": refused, and the words as heard are typed.
        let typed = Gemini.typed(Gemini.Answer(speech: true, heard: "Ya voy.", clean: ""), cleansUp: true)
        XCTAssertEqual(typed.text, "Ya voy.")
        XCTAssertEqual(typed.notes.first, "Gemini's clean refused (cut a word that's no sound or stumble)")
        XCTAssertEqual(Gemini.typed(Gemini.Answer(speech: true, heard: "", clean: "Hola."), cleansUp: true).text, "",
                       "nothing heard: nothing typed, whatever clean says")
    }

    func test_cleanUpOff_typesHeardExactly() {
        let answer = Gemini.Answer(speech: true, heard: "Uh, voy a, voy a ir.", clean: "Voy a ir.")
        XCTAssertEqual(Gemini.typed(answer, cleansUp: false).text, "Uh, voy a, voy a ir.")
    }

    func test_noSpeech_typesNothing() {
        let answer = Gemini.Answer(speech: false, heard: "Hey, tell him I'm ready.", clean: "Hey, tell him I'm ready.")
        XCTAssertEqual(Gemini.typed(answer, cleansUp: true).text, "")
        XCTAssertEqual(Gemini.typed(answer, cleansUp: false).text, "")
    }

    // MARK: How long the session waits

    func test_textLimit_dependsOnLength() {
        XCTAssertEqual(Gemini.textLimit(audioSeconds: 0), 15)
        XCTAssertEqual(Gemini.textLimit(audioSeconds: 2), 15)
        XCTAssertEqual(Gemini.textLimit(audioSeconds: 35), 15)
        XCTAssertEqual(Gemini.textLimit(audioSeconds: 40), 16, accuracy: 1e-9)
        XCTAssertEqual(Gemini.textLimit(audioSeconds: 60), 20, accuracy: 1e-9)
        XCTAssertEqual(Gemini.textLimit(audioSeconds: 61), 20.2, accuracy: 1e-9)
    }

    // MARK: The engine, in a dictation

    var clock: ManualClock!
    var recorder: FakeRecorder!
    var transport: FakeGeminiTransport!
    var engines: [GeminiDictationEngine] = []
    var ends: [DictationEnd] = []
    var offline = false

    override func setUp() {
        clock = ManualClock()
        recorder = FakeRecorder()
        transport = FakeGeminiTransport()
        engines = []
        ends = []
        offline = false
    }

    func session(key: Result<String, DictationFailure> = .success(GeminiDictationTests.key), words: [String] = ["cipote"],
                 cleansUp: Bool = true) -> DictationSession {
        let session = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: { [unowned self] in
            let engine = GeminiDictationEngine(key: key, words: words, cleansUp: cleansUp, isOffline: { [unowned self] in self.offline },
                                               transport: self.transport, clock: self.clock)
            self.engines.append(engine)
            return engine
        }, hearsBothLanguages: true, textLimit: Gemini.textLimit(audioSeconds:)), clock: clock)
        session.onEnd = { [unowned self] in self.ends.append($0) }
        return session
    }

    func test_noKey_endsBeforeTheMic_andSaysSo() {
        let session = session(key: GeminiKey.forDictation(.none))
        session.start()
        XCTAssertEqual(recorder.starts, 0, "the mic never opened")
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends.first?.failure?.code, "cloudKey gemini missing")
        XCTAssertEqual(ends.first?.failure?.message, "No Gemini key saved. Add one in the app, under Account.")
        XCTAssertNil(ends.first?.text)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(GeminiKey.forDictation(.failed("Keychain status -25300")).failureCode, "cloudKey gemini unreadable")
    }

    func test_offlineAtTheTap_endsBeforeTheMic() {
        offline = true
        session().start()
        XCTAssertEqual(recorder.starts, 0)
        XCTAssertEqual(ends.first?.failure, Gemini.offline)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func test_dictation_sendsOnce_atDone_andTypesTheCheckedText() throws {
        let session = session()
        session.start()
        XCTAssertEqual(recorder.starts, 1, "ready at once: the mic opens")
        recorder.speak(seconds: 2)
        XCTAssertTrue(transport.requests.isEmpty, "nothing goes during the talking")
        session.finish()
        XCTAssertEqual(transport.requests.count, 1)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), Self.key)
        let body = try XCTUnwrap(request.httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let system = ((object["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String
        XCTAssertEqual(system, Gemini.prompt(with: ["cipote"]))
        let data = (((object["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])?.last?["inlineData"] as? [String: Any])?["data"] as? String
        XCTAssertEqual(data.flatMap { Data(base64Encoded: $0) }?.count, 44 + 2 * 32_000, "2 s of 16-bit audio")
        clock.advance(1.8)
        transport.answer(heard: "Uh, el cipote ya llegó.", clean: "El cipote ya llegó.")
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends.first?.text, "El cipote ya llegó.")
        XCTAssertEqual(ends.first?.report.engine, "Gemini 3.5 Flash")
        XCTAssertEqual(ends.first?.report.textMilliseconds, 1_800)
        XCTAssertEqual(transport.requests.count, 1, "sent once")
    }

    func test_logLine_countsAndCodes_neverWords() {
        let session = session()
        session.start()
        recorder.speak(seconds: 1)
        session.finish()
        clock.advance(2.1)
        transport.answer(heard: "Eh, este, mirá, el chucho ya comió.", clean: "Mirá, el chucho ya comió.")
        let line = ends.first?.report.line ?? ""
        XCTAssertTrue(line.contains("gemini: speech yes, 7 words heard, Gemini's clean refused (cut a word that's no sound or stumble)"), line)
        XCTAssertTrue(line.contains("answer after 2100 ms"), line)
        XCTAssertTrue(line.contains("tokens 1722 in, 22 out"), line)
        XCTAssertTrue(line.contains("finish STOP"), line)
        XCTAssertTrue(line.contains("1 ★ words in the prompt, clean-up on"), line)
        XCTAssertTrue(line.contains("loudest"), line)
        for word in ["chucho", "mirá", "comió", "cipote", Self.key] {
            XCTAssertFalse(line.lowercased().contains(word.lowercased()), "\(word) in \(line)")
        }
    }

    func test_quietRecording_isNotSent_andTypesNothing() {
        let session = session()
        session.start()
        for _ in 0..<50 { recorder.speakQuietly() }
        session.finish()
        XCTAssertTrue(transport.requests.isEmpty, "Gemini invents a line on silence: nothing that quiet goes")
        XCTAssertEqual(ends.first?.failure?.code, "noWords")
        XCTAssertTrue(ends.first?.report.line.contains("too quiet: not sent to Gemini") ?? false)
    }

    func test_noSpeech_endsAsNoWords() {
        let session = session()
        session.start()
        recorder.speak(seconds: 1)
        session.finish()
        transport.answer(speech: false, heard: "", clean: "")
        XCTAssertNil(ends.first?.text)
        XCTAssertEqual(ends.first?.failure?.code, "noWords")
        XCTAssertTrue(ends.first?.report.line.contains("gemini: speech no") ?? false)
    }

    func test_httpError_endsWithItsMessage_andNoSecondTry() {
        let session = session()
        session.start()
        recorder.speak(seconds: 1)
        session.finish()
        transport.reply(.answered(status: 400, body: Self.errorBody(400, "INVALID_ARGUMENT", reason: "API_KEY_INVALID")))
        XCTAssertEqual(ends.first?.failure?.code, "cloudKey gemini http 400 invalid_argument api_key_invalid")
        XCTAssertEqual(ends.first?.failure?.message, "Gemini didn't accept the key. Check it in the app, under Account.")
        XCTAssertEqual(transport.requests.count, 1, "no retry")
        XCTAssertTrue(ends.first?.report.line.contains("gemini: cloudKey gemini http 400") ?? false)
    }

    func test_badAnswer_andNetworkFailure_endTheDictation() {
        var session = self.session()
        session.start()
        recorder.speak(seconds: 1)
        session.finish()
        transport.answer(heard: "a", clean: "a", finish: "MAX_TOKENS")
        XCTAssertEqual(ends.last?.failure?.code, "gemini finish max_tokens")
        session = self.session()
        session.start()
        recorder.speak(seconds: 1)
        session.finish()
        transport.reply(.failed(URLError(.networkConnectionLost)))
        XCTAssertEqual(ends.last?.failure?.code, "cloudOffline gemini -1005")
        XCTAssertEqual(ends.last?.failure?.message, "Couldn't reach Gemini. Check the internet and try again.")
        XCTAssertEqual(transport.requests.count, 2, "one each")
    }

    func test_sessionWaits_lengthBasedLimit_thenGivesUp_andStopsTheRequest() {
        let session = session()
        session.start()
        recorder.speak(seconds: 60)   // the session stops itself at 60 s
        XCTAssertEqual(session.phase, .finishing)
        XCTAssertEqual(transport.requests.count, 1)
        clock.advance(19.9)
        XCTAssertTrue(ends.isEmpty, "60 s of audio gets 20 s")
        clock.advance(0.2)
        XCTAssertEqual(ends.first?.failure?.code, "textTimeout")
        XCTAssertEqual(transport.cancels, 1)
        XCTAssertTrue(ends.first?.report.line.contains("gemini: no answer, stopped by the keyboard after 20100 ms") ?? false)
        transport.late(.answered(status: 200, body: Self.response(speech: true, heard: "tarde", clean: "tarde")))
        XCTAssertEqual(ends.count, 1, "a late answer is ignored")
    }

    func test_sessionWaits15s_forAShortOne() {
        let session = session()
        session.start()
        recorder.speak(seconds: 3)
        session.finish()
        clock.advance(14.9)
        XCTAssertTrue(ends.isEmpty)
        clock.advance(0.2)
        XCTAssertEqual(ends.first?.failure?.code, "textTimeout")
    }

    func test_otherEngines_keepTheirLimits() {
        // No textLimit: 15 s, and 6 s with a backup, as before.
        var ended: [DictationEnd] = []
        let engine = FakeEngine()
        let plain = DictationSession(language: .spanish, parts: DictationParts(recorder: recorder, makeEngine: { engine }), clock: clock)
        plain.onEnd = { ended.append($0) }
        plain.start()
        engine.becomeReady()
        recorder.speak(seconds: 60)
        clock.advance(14.9)
        XCTAssertTrue(ended.isEmpty)
        clock.advance(0.2)
        XCTAssertEqual(ended.first?.failure?.code, "textTimeout")
    }

    func test_cancel_stopsTheRequest_andNothingComesAfter() {
        let session = session()
        session.start()
        recorder.speak(seconds: 1)
        session.finish()
        session.cancel(reason: "the keyboard closed")
        XCTAssertEqual(transport.cancels, 1)
        transport.late(.answered(status: 200, body: Self.response(speech: true, heard: "hola", clean: "hola")))
        XCTAssertEqual(ends.count, 1)
        XCTAssertNil(ends.first?.text)
    }

    func test_pastTheLongest_isLeftOut() throws {
        let engine = GeminiDictationEngine(key: .success(Self.key), transport: transport, clock: clock)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        engine.append([Float](repeating: 0.05, count: 62 * 16_000))
        engine.finish { _ in }
        let body = try XCTUnwrap(transport.requests.first?.httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let data = (((object["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])?.last?["inlineData"] as? [String: Any])?["data"] as? String
        XCTAssertEqual(data.flatMap { Data(base64Encoded: $0) }?.count, 44 + 2 * 61 * 16_000)
        XCTAssertTrue(engine.checks.contains("1.0 s past 61 s left out"), "\(engine.checks)")
    }

    // MARK: The key

    func test_keyShape() {
        XCTAssertEqual(GeminiKey.check("  \(Self.key)\n"), .key(Self.key), "trimmed")
        XCTAssertEqual(GeminiKey.check("AIza" + String(repeating: "x", count: 35)), .key("AIza" + String(repeating: "x", count: 35)))
        guard case .problem = GeminiKey.check("") else { return XCTFail("empty") }
        guard case .problem = GeminiKey.check(String(repeating: "a", count: 30)) else { return XCTFail("30 characters is too short") }
        guard case .key = GeminiKey.check(String(repeating: "a", count: 31)) else { return XCTFail("31 is fine") }
        guard case .problem = GeminiKey.check("AQ.abc def" + String(repeating: "x", count: 30)) else { return XCTFail("a space inside") }
        guard case .problem = GeminiKey.check("AQ.abc\ndef" + String(repeating: "x", count: 30)) else { return XCTFail("a line break inside") }
        guard case .problem = GeminiKey.check("AQ.ñ" + String(repeating: "x", count: 30)) else { return XCTFail("not plain characters") }
        guard case .problem = GeminiKey.check(String(repeating: "x", count: 257)) else { return XCTFail("too long for a header") }
        if case .problem(let message) = GeminiKey.check("hunter2-but-longer-than-thirty x") {
            XCTAssertFalse(message.contains("hunter2"), "the problem never quotes what was pasted")
        }
    }

    func test_keyIsShownAsItsLengthOnly() {
        XCTAssertEqual(GeminiKey.describe(Self.key), "53 characters")
        XCTAssertFalse(GeminiKey.describe(Self.key).contains("AQ"))
    }

    // MARK: The key dropped in a file

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gemini-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Library"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func test_import_noFile_doesNothing() throws {
        var saved: [String] = []
        let file = GeminiKeyImport.file(inContainer: try folder())
        XCTAssertEqual(file.lastPathComponent, "import-gemini-key.txt")
        XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, "Library")
        XCTAssertNil(GeminiKeyImport.run(file: file) { saved.append($0); return errSecSuccess })
        XCTAssertTrue(saved.isEmpty)
    }

    func test_import_aKey_isSaved_andTheFileDeleted() throws {
        var saved: [String] = []
        let file = GeminiKeyImport.file(inContainer: try folder())
        try Data((Self.key + "\n").utf8).write(to: file)
        let result = GeminiKeyImport.run(file: file) { saved.append($0); return errSecSuccess }
        XCTAssertEqual(result?.outcome, .imported)
        XCTAssertEqual(result?.removed, true)
        XCTAssertEqual(saved, [Self.key], "trimmed, saved once")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(GeminiKeyImport.line(.imported, removed: true), "Gemini key imported")
    }

    func test_import_notAKey_isRefused_andTheFileStillDeleted() throws {
        for junk in ["short", "two words " + String(repeating: "x", count: 30), ""] {
            var saved: [String] = []
            let file = GeminiKeyImport.file(inContainer: try folder())
            try Data(junk.utf8).write(to: file)
            let result = GeminiKeyImport.run(file: file) { saved.append($0); return errSecSuccess }
            XCTAssertEqual(result?.outcome, .refused, junk)
            XCTAssertTrue(saved.isEmpty, junk)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), junk)
        }
        XCTAssertEqual(GeminiKeyImport.line(.refused, removed: true), "Gemini key file refused (shape)")
    }

    func test_import_notText_orTooBig_isRefused_andDeleted() throws {
        let folder = try folder()
        let file = GeminiKeyImport.file(inContainer: folder)
        try Data([0xFF, 0xFE, 0x00, 0x41] + [UInt8](repeating: 0x41, count: 40)).write(to: file)
        XCTAssertEqual(GeminiKeyImport.run(file: file) { _ in errSecSuccess }?.outcome, .refused)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try Data(String(repeating: "k", count: 5_000).utf8).write(to: file)
        XCTAssertEqual(GeminiKeyImport.run(file: file) { _ in errSecSuccess }?.outcome, .refused)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func test_import_keychainSaysNo_fileStillDeleted_andTheLineNeverHoldsTheKey() throws {
        let file = GeminiKeyImport.file(inContainer: try folder())
        try Data(Self.key.utf8).write(to: file)
        let result = GeminiKeyImport.run(file: file) { _ in errSecInteractionNotAllowed }
        XCTAssertEqual(result?.outcome, .notSaved(errSecInteractionNotAllowed))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        for outcome in [GeminiKeyImport.Outcome.imported, .refused, .notSaved(-25308)] {
            for removed in [true, false] {
                XCTAssertFalse(GeminiKeyImport.line(outcome, removed: removed).contains(Self.key))
            }
        }
        XCTAssertEqual(GeminiKeyImport.line(.notSaved(-25308), removed: false),
                       "Gemini key file not saved: Keychain status -25308 · the file couldn't be deleted")
    }

    // MARK: The engine pick

    func test_geminiPill_inTheCloudRow() {
        XCTAssertEqual(DictationChoice.gemini.title, "Gemini")
        XCTAssertFalse(DictationChoice.gemini.isOnDevice)
        XCTAssertEqual(DictationChoice(rawValue: "gemini"), .gemini)
        XCTAssertEqual(DictationChoice.offered, [.auto, .elevenLabs, .gemini, .transcribeLive, .parakeet, .kirinki])
        let defaults = UserDefaults(suiteName: "gemini-pick-\(UUID().uuidString)")!
        DictationChoice.gemini.save(to: defaults)
        XCTAssertEqual(DictationChoice.load(from: defaults), .gemini, "a saved pick keeps loading")
        XCTAssertNil(DictationChoice.replacement(in: defaults))
        defaults.set("somethingNew", forKey: DictationChoice.key)
        XCTAssertEqual(DictationChoice.load(from: defaults), .elevenLabs, "unknown picks load as before")
    }

    func test_languagesNote_saysGeminiIsntHeld() {
        XCTAssertEqual(DictationLanguages.auto.note(for: .gemini), "Gemini writes whatever language it hears.")
        for languages in [DictationLanguages.both, .english, .spanish] {
            XCTAssertEqual(languages.note(for: .gemini), "Gemini isn't held to a language: it writes each word in the language you said it.")
        }
    }
}

private extension Result where Failure == DictationFailure {
    var failureCode: String? {
        if case .failure(let failure) = self { return failure.code }
        return nil
    }
}
