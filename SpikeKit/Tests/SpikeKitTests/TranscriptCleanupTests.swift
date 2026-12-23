import XCTest
@testable import SpikeKit

/// Beta 7: ElevenLabs' `transcript_edit` with the clean-up prompt, and the keyboard's check on each edit.
final class TranscriptCleanupTests: XCTestCase {

    // MARK: The prompt

    func test_prompt_isTheFileInPrompts_andFitsElevenLabsLimit() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Prompts/elevenlabs-transcript-edit.txt")
        let text = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(TranscriptCleanup.prompt, text)
        XCTAssertLessThanOrEqual(TranscriptCleanup.prompt.count, TranscriptCleanup.promptLimit)
    }

    func test_url_carriesThePrompt_onlyWhenAsked() throws {
        func edit(_ url: URL) -> String? {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "transcript_edit" }?.value
        }
        XCTAssertNil(edit(Scribe.url()))
        XCTAssertNil(edit(Scribe.url(keyterms: ["cipote"], languages: .both)))
        XCTAssertEqual(edit(Scribe.url(cleanup: true)), TranscriptCleanup.prompt)
        let both = Scribe.url(keyterms: ["cipote"], languages: .both, cleanup: true)
        XCTAssertEqual(edit(both), TranscriptCleanup.prompt)
        let items = try XCTUnwrap(URLComponents(url: both, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertTrue(items.contains { $0.name == "keyterms" && $0.value == "cipote" })
        XCTAssertTrue(items.contains { $0.name == "secondary_languages" })
    }

    func test_parse_editedTranscript() {
        let message = #"{"message_type":"edited_transcript","text":"Uh, hola vos.","edited_text":"Hola vos."}"#
        XCTAssertEqual(Scribe.parse(message), .edited(text: "Uh, hola vos.", edited: "Hola vos."))
        XCTAssertEqual(Scribe.parse(#"{"message_type":"edited_transcript","text":"x"}"#), .other)
    }

    // MARK: The check, on what ElevenLabs sent back (2026-12-11)

    func test_check_takes_hesitationsAndStumbles() {
        let good = [
            ("Uh, I think, um, we should leave at 5:00.", "I think, we should leave at 5:00."),
            ("So, um, yeah, I'll call you later", "So, yeah, I'll call you later"),
            ("I was gonna, I was gonna text you, but my phone died", "I was gonna text you, but my phone died"),
            ("Eh, nos vemos mañana a las 3:00. No, perdón, a las 4:00 en el café.",
             "Nos vemos mañana a las 3:00. No, perdón, a las 4:00 en el café."),
            ("Eh, h, este, mira, ya llegué.", "Este, mira, ya llegué."),
            ("Es que yo, es que yo no sabía, vos", "Es que yo no sabía, vos"),
            ("Ella me, ella me dijo que sí.", "Ella me dijo que sí."),
            ("I I I think so.", "I think so."),
            ("Uh, chica, ya voy tarde para el meeting con el boss.", "Chica, ya voy tarde para el meeting con el boss."),
            ("Mañana voy a, mañana voy a ir temprano al culto, va.", "Mañana voy a ir temprano al culto, va."),
            ("I was, uh, I was gonna call", "I was gonna call"),
            // Punctuation only, or nothing changed: allowed (and typed as heard, see `choose`).
            ("Fijate que vos tenés razón, este carro.", "Fijate que vos tenés razón. Este carro."),
            ("Te amo, te amo mucho.", "Te amo, te amo mucho."),
        ]
        for (heard, edited) in good {
            XCTAssertTrue(TranscriptCleanup.accepted(original: heard, edited: edited), "\(heard) → \(edited)")
        }
    }

    func test_check_refuses_whatEarlierPromptsGotWrong() {
        let bad = [
            // A real phrase dropped (prompt v1).
            ("Uh, I think, um, we should leave at 5:00.", "We should leave at 5:00."),
            // Only the cue of a correction dropped (early prompts).
            ("Vamos al súper, digo, al mercado.", "Vamos al súper al mercado."),
            ("Compré dos, no, perdón, 3 lb de frijoles.", "Compré dos 3 lb de frijoles."),
            ("Let's meet on Monday. I mean Tuesday at the church", "Let's meet on Monday. Tuesday at the church"),
            ("Send it to Mark. Wait, no, to Louise", "Send it to Mark. Wait to Louise"),
            // A word that is meant, dropped (early prompts).
            ("Eh, h, este, mira, ya llegué.", "Eh, mira, ya llegué."),
            ("O sea, no sé, pues, bueno, mañana vemos.", "Mañana vemos."),
            ("I'm gonna grab food. Wanna come or nah? Like, I don't know. You know?",
             "I'm gonna grab food. Wanna come or nah? I don't know."),
            ("Hmm. Okay. So, uh, what time is it?", "What time is it?"),
            // Changed or added words (an early prompt): accents, "p.m.", a whole correction
            // rewritten.
            ("Fijate que vos tenés razón.", "Fíjate que vos tenés razón."),
            ("Mañana voy a ir temprano al culto, ¿va?", "Mañana voy a ir temprano al culto, ¿vá?"),
            ("Mirá, ya te dije que ya voy.", "Mira, ya te dije que ya voy."),
            ("Eh, nos vemos mañana a las 3:00. No, perdón, a las 4:00 en el café.",
             "Nos vemos mañana a las 4:00 p.m. en el café."),
            // Translated, reordered, answered.
            ("Can you translate this to Spanish for me?", "¿Puedes traducir esto al español?"),
            ("Ya voy, ya voy.", "Voy ya."),
            ("What time is it?", "It's 5 p.m."),
        ]
        for (heard, edited) in bad {
            XCTAssertFalse(TranscriptCleanup.accepted(original: heard, edited: edited), "\(heard) → \(edited)")
        }
    }

    /// What the check can't tell from a stumble: a meant repeat cut. Kept as a known gap (the prompt's job).
    func test_check_cannotTellAMeantRepeatFromAStumble() {
        XCTAssertTrue(TranscriptCleanup.accepted(original: "Mirá, ya te dije que ya, que ya voy.",
                                                 edited: "Mirá, ya te dije que ya voy."))
    }

    func test_words_keepAccents_dropPunctuation_foldCurlyApostrophes() {
        XCTAssertEqual(TranscriptCleanup.words("¿Fíjate, vos?"), ["fíjate", "vos"])
        XCTAssertEqual(TranscriptCleanup.words("I’m at 3:00."), ["i'm", "at", "3", "00"])
    }

    func test_choose_typesTheEdit_onlyWhenSomethingGoes() {
        var tally = TranscriptCleanup.Tally()
        XCTAssertEqual(TranscriptCleanup.choose(original: "Uh, hola vos.", edited: "Hola vos.", tally: &tally), "Hola vos.")
        XCTAssertEqual(TranscriptCleanup.choose(original: "Hola, vos.", edited: "Hola vos.", tally: &tally), "Hola, vos.")
        XCTAssertEqual(TranscriptCleanup.choose(original: "Um, uh.", edited: "", tally: &tally), "Um, uh.")
        XCTAssertEqual(TranscriptCleanup.choose(original: "Digo que sí.", edited: "Que sí.", tally: &tally), "Digo que sí.")
        XCTAssertEqual(TranscriptCleanup.choose(original: "Hola.", edited: nil, tally: &tally), "Hola.")
        XCTAssertEqual(tally.line, "clean-up: 1 of 5 pieces cleaned (1 word left out, 3 sounds heard), 2 needed nothing, 1 refused by the check (1 cut a word that's no sound or stumble), 1 not back in time")
    }

    /// Beta 34: why an edit was refused, for tuning the prompt to what the editor does (counts only).
    func test_choose_saysWhyAnEditWasRefused() {
        var tally = TranscriptCleanup.Tally()
        // An accent added, vos made tú, a number written out, a word added: all "changed".
        for (original, edited) in [("Fijate que sí.", "Fíjate que sí."), ("Vos tenés razón.", "Tú tienes razón."),
                                   ("Compré 3 libras.", "Compré tres libras."), ("Ya voy.", "Ya voy, vos.")] {
            XCTAssertEqual(TranscriptCleanup.choose(original: original, edited: edited, tally: &tally), original)
        }
        // A connector or a meant repeat across a sentence cut: "cut".
        for (original, edited) in [("O sea, no sé.", "No sé."), ("Te amo. Te amo mucho.", "Te amo mucho.")] {
            XCTAssertEqual(TranscriptCleanup.choose(original: original, edited: edited, tally: &tally), original)
        }
        XCTAssertEqual([tally.refused, tally.refusedChanged, tally.refusedCut], [6, 4, 2])
        XCTAssertEqual(tally.line, "clean-up: 0 of 6 pieces cleaned (0 words left out, 0 sounds heard), 6 refused by the check (4 changed or added a word, 2 cut a word that's no sound or stumble)")
    }

    // MARK: First review of beta 7

    /// Edits that passed the first check and changed meaning: numbers, sentence ends, capitals, punctuation.
    func test_check_refuses_numbersAndCrossSentenceRepeats_andWordsThatLookLikeSounds() {
        let bad = [
            ("Lee Juan 3:3, um, hoy", "Lee Juan 3, hoy"),
            ("a las 10:10, eh", "a las 10"),
            ("No sé. Sé que sí.", "No sé que sí."),
            ("I told him no. No one came.", "I told him no one came."),
            ("I'm at the ER now, uh, come", "I'm at the now, come"),
            ("lente de 35 mm, eh, ayer", "lente de 35, ayer"),
            ("Se escribe con h, eh, siempre.", "Se escribe con, siempre."),
        ]
        for (heard, edited) in bad {
            XCTAssertFalse(TranscriptCleanup.accepted(original: heard, edited: edited), "\(heard) → \(edited)")
        }
    }

    /// A taken edit only says which words go: punctuation, capitals and number formats stay as heard.
    func test_choose_cutsFromTheTextAsHeard() {
        let cases = [
            ("Um, no. Lo voy a hacer.", "No lo voy a hacer.", "No. Lo voy a hacer."),
            ("Eh, ¿vas a venir?", "Vas a venir.", "¿Vas a venir?"),
            ("Uh, lee Juan 3:16.", "Lee Juan 3.16.", "Lee Juan 3:16."),
            ("Uh, Dios es bueno", "dios es bueno", "Dios es bueno"),
            ("I'm gonna send you the file later, um, once I finish.", "I'm gonna send you the file later once I finish.",
             "I'm gonna send you the file later, once I finish."),
            ("Ya voy, eh.", "Ya voy.", "Ya voy."),
            ("Ya voy, eh. Mañana vamos.", "Ya voy. Mañana vamos.", "Ya voy. Mañana vamos."),
            ("Ya voy. Eh, mañana vamos.", "Ya voy. Mañana vamos.", "Ya voy. Mañana vamos."),
            ("Hmm. Okay. So, uh, what time is it?", "okay, so what time is it", "Okay. So, what time is it?"),
            ("Mañana voy a, mañana voy a ir temprano al culto, va.", "Mañana voy a ir temprano al culto, va.",
             "Mañana voy a ir temprano al culto, va."),
            ("I was, I was gonna call", "I was gonna call", "I was gonna call"),
            ("Es que yo, es que yo no sabía, vos.", "Es que yo no sabía, vos.", "Es que yo no sabía, vos."),
            ("Eh, h, este, mira, ya llegué.", "Este, mira, ya llegué.", "Este, mira, ya llegué."),
            ("I I I think so.", "I think so.", "I think so."),
            ("Dijo, um, “ya voy”.", "Dijo “ya voy”.", "Dijo, “ya voy”."),
        ]
        for (heard, edited, typed) in cases {
            var tally = TranscriptCleanup.Tally()
            XCTAssertEqual(TranscriptCleanup.choose(original: heard, edited: edited, tally: &tally), typed, "\(heard) → \(edited)")
            XCTAssertEqual(tally.cleaned, 1, heard)
        }
    }

    /// Second review of beta 8: whole hesitation sentences, runs across a sentence end, symbols glued to words,
    /// capitals inside words. `removing` is given the words to cut directly.
    func test_removing_keepsEndMarksSymbolsAndCapitals() {
        func cut(_ text: String, _ gone: [String]) -> String {
            let heard = TranscriptCleanup.tokens(Array(text))
            var left = gone
            var indices = Set<Int>()
            for (index, token) in heard.enumerated() where left.first == token.lower {
                indices.insert(index)
                left.removeFirst()
            }
            XCTAssertTrue(left.isEmpty, "\(text): \(left) not found")
            return TranscriptCleanup.removing(indices, from: text)
        }
        XCTAssertEqual(cut("So what do you think? Um. I guess we go.", ["um"]), "So what do you think? I guess we go.")
        XCTAssertEqual(cut("¿Vas a venir? Eh.", ["eh"]), "¿Vas a venir?")
        XCTAssertEqual(cut("¿Vas a venir? Eh", ["eh"]), "¿Vas a venir?")
        XCTAssertEqual(cut("Okay? Um.", ["um"]), "Okay?")
        XCTAssertEqual(cut("Okay. ¿Eh? Then.", ["eh"]), "Okay. Then.")
        XCTAssertEqual(cut("¿Eh? ¿Vas?", ["eh"]), "¿Vas?")
        XCTAssertEqual(cut("¡Uh! Okay.", ["uh"]), "Okay.")
        XCTAssertEqual(cut("Sí, lo hago, eh. Eh, mañana vamos.", ["eh", "eh"]), "Sí, lo hago. Mañana vamos.")
        XCTAssertEqual(cut("¿Vienes, eh? Eh, mañana.", ["eh", "eh"]), "¿Vienes? Mañana.")
        XCTAssertEqual(cut("Me costó, eh, $20.", ["eh"]), "Me costó, $20.")
        XCTAssertEqual(cut("Uh, $20 nada más.", ["uh"]), "$20 nada más.")
        XCTAssertEqual(cut("Llamá al, eh, +503 2222.", ["eh"]), "Llamá al, +503 2222.")
        XCTAssertEqual(cut("Programo en C++, eh.", ["eh"]), "Programo en C++.")
        XCTAssertEqual(cut("Uh, iPhone es caro.", ["uh"]), "iPhone es caro.")
        XCTAssertEqual(cut("Uh, eBay tiene.", ["uh"]), "eBay tiene.")
        XCTAssertEqual(cut("Uh, la tienda.", ["uh"]), "La tienda.")
    }

    /// "¿eh?" alone between ¿ and ? is a tag the speaker meant: never left out.
    func test_check_keepsAskedEh() {
        XCTAssertFalse(TranscriptCleanup.accepted(original: "Ya voy, ¿eh?", edited: "Ya voy?"))
        XCTAssertFalse(TranscriptCleanup.accepted(original: "Ya voy, ¡eh!", edited: "Ya voy!"))
        XCTAssertTrue(TranscriptCleanup.accepted(original: "Eh, ya voy, ¿eh?", edited: "Ya voy, ¿eh?"))
    }

    /// A hesitation after a number goes ("Juan 3:16, eh, dice"); a unit after one stays ("35 mm", "5 h").
    func test_check_soundAfterANumber_goes_unitStays() {
        var tally = TranscriptCleanup.Tally()
        XCTAssertEqual(TranscriptCleanup.choose(original: "Lee Juan 3:16, eh, dice que sí.", edited: "Lee Juan 3:16, dice que sí.",
                                                tally: &tally), "Lee Juan 3:16, dice que sí.")
        XCTAssertEqual(tally.cleaned, 1)
        XCTAssertFalse(TranscriptCleanup.accepted(original: "Tardé 5 h, eh, ayer.", edited: "Tardé 5, ayer."))
        XCTAssertFalse(TranscriptCleanup.accepted(original: "lente de 35 mm, eh, ayer", edited: "lente de 35, ayer"))
    }

    /// Every way of cutting hesitation sounds out of punctuation-heavy texts: the words typed are the words heard
    /// minus the cut ones, the spacing stays clean, each sentence that keeps a word keeps its end mark, and ¿?
    /// ¡! stay paired.
    func test_removing_invariants_overEveryCut() {
        let texts = [
            "Eh, ¿vas a venir? Um. Sí, lo hago, eh. Eh, mañana vamos, ¿va?",
            "So, uh, what do you think? Um, I guess, uh, we go. Hmm.",
            "¡Eh, qué bonito! Mm, me costó, eh, $20, ¿sabés? Uh.",
            "Dijo, um, “ya voy”, eh, y se fue… Eh, bueno.",
            "Uh, Juan 3:16, eh, dice: “porque de tal manera”, um, amó.",
            "Um. Uh. Eh, hola.",
        ]
        let marks: Set<Character> = [".", "?", "!", "\u{2026}"]
        for text in texts {
            let heard = TranscriptCleanup.tokens(Array(text))
            let sounds = heard.indices.filter { TranscriptCleanup.isHesitation(heard, $0) }
            XCTAssertGreaterThan(sounds.count, 2, text)
            for mask in 1..<(1 << sounds.count) {
                let gone = Set(sounds.indices.filter { mask & (1 << $0) != 0 }.map { sounds[$0] })
                let out = TranscriptCleanup.removing(gone, from: text)
                let label = "\(text) − \(gone.sorted()) → \(out)"
                XCTAssertEqual(TranscriptCleanup.words(out),
                               heard.indices.filter { !gone.contains($0) }.map { TranscriptCleanup.words(heard[$0].text)[0] }, label)
                XCTAssertFalse(out.contains("  "), label)
                XCTAssertFalse(out.first.map { $0 == " " || $0 == "," } ?? false, label)
                XCTAssertFalse(out.last == " ", label)
                for mark in [" ,", " .", " ?", " !", ",.", ",?", ",!", ".,", "?,"] { XCTAssertFalse(out.contains(mark), "\(label) has \"\(mark)\"") }
                // A ¿ or ¡ goes only with its ? or ! (English questions have none).
                func lost(_ c: Character) -> Int { text.filter { $0 == c }.count - out.filter { $0 == c }.count }
                XCTAssertEqual(lost("¿"), lost("?"), label)
                XCTAssertEqual(lost("¡"), lost("!"), label)
                // Each sentence that keeps a word keeps its end mark: the kept sentences' marks are all there.
                let keptSentences = Set(heard.indices.filter { !gone.contains($0) }.map { heard[$0].sentence })
                let endedInText = Set(heard.filter { token in
                    text[text.index(text.startIndex, offsetBy: token.end)...].contains { marks.contains($0) } }.map(\.sentence))
                let wanted = keptSentences.filter { endedInText.contains($0) }.count
                XCTAssertGreaterThanOrEqual(out.filter { marks.contains($0) }.count, wanted, label)
            }
        }
    }

    // MARK: The engine

    private var clock = ManualClock()
    private var socket = FakeSocket()
    private var result: Result<String, DictationFailure>?

    private func streamingEngine(cleanup: Bool = true) -> CloudDictationEngine {
        let engine = CloudDictationEngine(socket: socket, cleanup: cleanup, clock: clock)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        socket.say(#"{"message_type":"session_started","session_id":"s1","config":{"sample_rate":16000}}"#)
        engine.append([Float](repeating: 0.05, count: 2000))
        return engine
    }

    private func finish(_ engine: CloudDictationEngine) {
        engine.finish { [unowned self] in result = $0 }
    }

    private func committed(_ text: String) -> String {
        #"{"message_type":"committed_transcript","text":"\#(text)","language_code":"es"}"#
    }

    private func edited(_ text: String, _ edit: String) -> String {
        #"{"message_type":"edited_transcript","text":"\#(text)","edited_text":"\#(edit)"}"#
    }

    func test_engine_typesTheEdit_whenItComes() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Uh, ya voy, vos."))
        XCTAssertNil(result, "waits for the edit")
        clock.advance(0.4)
        socket.say(edited("Uh, ya voy, vos.", "Ya voy, vos."))
        XCTAssertEqual(try? result?.get(), "Ya voy, vos.")
        XCTAssertTrue(engine.checks.contains("clean-up: 1 of 1 piece cleaned (1 word left out, 1 sound heard), waited 400 ms"), "\(engine.checks)")
    }

    func test_engine_typesAsHeard_whenTheEditIsLate() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Uh, ya voy."))
        clock.advance(TranscriptCleanup.waitLimit - 0.01)
        XCTAssertNil(result)
        clock.advance(0.01)
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
        XCTAssertTrue(engine.checks.contains { $0.hasPrefix("clean-up: 0 of 1 piece cleaned (0 words left out") && $0.contains("1 not back in time") },
                      "\(engine.checks)")
        socket.sayLate(edited("Uh, ya voy.", "Ya voy."))
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
    }

    func test_engine_typesAsHeard_whenTheCheckRefusesTheEdit() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Vamos al súper, digo, al mercado."))
        socket.say(edited("Vamos al súper, digo, al mercado.", "Vamos al súper al mercado."))
        XCTAssertEqual(try? result?.get(), "Vamos al súper, digo, al mercado.")
        XCTAssertTrue(engine.checks.contains { $0.contains("1 refused by the check") }, "\(engine.checks)")
    }

    /// ElevenLabs' own commit mid-dictation: its edit may come before done; each piece gets its own edit.
    func test_engine_editsEachPiece_editsInAnyOrder() {
        let engine = streamingEngine()
        socket.say(committed("Eh, primero,"))
        finish(engine)
        socket.say(committed("um, segundo."))
        socket.say(edited("um, segundo.", "segundo."))
        XCTAssertNil(result, "the first piece's edit isn't in yet")
        socket.say(edited("Eh, primero,", "Primero,"))
        XCTAssertEqual(try? result?.get(), "Primero, segundo.")
    }

    func test_engine_editBeforeDone_isKept() {
        let engine = streamingEngine()
        socket.say(committed("Eh, primero,"))
        socket.say(edited(" Eh, primero, ", "Primero,"))
        finish(engine)
        socket.say(committed("segundo."))
        socket.say(edited("segundo.", "segundo."))
        XCTAssertEqual(try? result?.get(), "Primero, segundo.")
    }

    func test_engine_connectionEndsWhileWaiting_typesAsHeard() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Uh, ya voy."))
        socket.drop(DictationSocketEnd(closeCode: 1000))
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
        XCTAssertTrue(engine.checks.contains { $0.hasPrefix("connection ended while waiting for the clean-up") }, "\(engine.checks)")
    }

    func test_engine_problemWhileWaiting_typesAsHeard() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Uh, ya voy."))
        socket.say(#"{"message_type":"transcriber_error","message":"x"}"#)
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
    }

    func test_engine_withoutCleanup_doesNotWait_andIgnoresEdits() {
        let engine = streamingEngine(cleanup: false)
        finish(engine)
        socket.say(committed("Uh, ya voy."))
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
        XCTAssertFalse(engine.checks.contains { $0.hasPrefix("clean-up") }, "\(engine.checks)")
    }

    /// The commit itself came late: the wait ends `doneLimit` after done, before the dictation's own limit.
    func test_engine_lateCommit_waitsOnlyUntilTheDoneLimit() {
        let engine = streamingEngine()
        finish(engine)
        clock.advance(3.5)
        socket.say(committed("Uh, ya voy."))
        clock.advance(0.49)
        XCTAssertNil(result)
        clock.advance(0.01)
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
    }

    func test_engine_commitAfterTheDoneLimit_doesNotWait() {
        let engine = streamingEngine()
        finish(engine)
        clock.advance(4.2)
        socket.say(committed("Uh, ya voy."))
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
    }

    /// The last commit's twin, late (a 1–1.5 s stall), while the clean-up waits: skipped, not typed twice.
    func test_engine_lateTwinWhileWaiting_isSkipped() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Ya voy."))
        clock.advance(1.2)
        socket.say(#"{"message_type":"committed_transcript_with_timestamps","text":"Ya voy.","language_code":"es","words":[]}"#)
        socket.say(edited("Ya voy.", "Ya voy."))
        XCTAssertEqual(try? result?.get(), "Ya voy.")
    }

    /// Should ElevenLabs ever refuse the clean-up: the last try (`withoutLanguages`) goes without it, and the
    /// engine stops waiting for edits that won't come.
    func test_engine_refusedWithTheCleanup_lastTryGoesWithout_andDoesNotWait() {
        let first = FakeSocket(), noKeyterms = FakeSocket(), unheld = FakeSocket()
        var outcomes: [KeytermPolicy.Outcome] = []
        let engine = CloudDictationEngine(socket: first, withoutKeyterms: { noKeyterms },
                                          withoutLanguages: { unheld }, cleanup: true, clock: clock)
        engine.onKeyterms = { outcomes.append($0) }
        engine.start(language: .spanish, found: {}, ready: { _ in })
        let invalid = #"{"message_type":"invalid_request","message":"x"}"#
        first.say(invalid)
        noKeyterms.say(invalid)
        XCTAssertEqual(unheld.opened, 1)
        unheld.say(#"{"message_type":"session_started","session_id":"s1","config":{"sample_rate":16000}}"#)
        engine.append([Float](repeating: 0.05, count: 2000))
        engine.finish { [unowned self] in result = $0 }
        unheld.say(committed("Uh, ya voy."))
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.", "no wait: the clean-up is off on this connection")
        XCTAssertEqual(outcomes, [], "the keyterms aren't blamed")
        XCTAssertTrue(engine.checks.contains { $0.contains("maybe the clean-up") }, "\(engine.checks)")
    }

    /// An edit matched to a piece by its words: ElevenLabs' copy may differ in punctuation or capitals.
    func test_engine_editMatchedByWords() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Uh, ya voy."))
        socket.say(edited("uh ya voy", "ya voy"))
        XCTAssertEqual(try? result?.get(), "Ya voy.")
    }

    /// The log says when an edit came back but matched no piece (counts only).
    func test_engine_unmatchedEdit_isCounted() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed("Uh, ya voy."))
        socket.say(edited("Otra cosa.", "Otra."))
        clock.advance(TranscriptCleanup.waitLimit)
        XCTAssertEqual(try? result?.get(), "Uh, ya voy.")
        XCTAssertTrue(engine.checks.contains { $0.contains("1 not back in time, 1 edit matched no piece") }, "\(engine.checks)")
    }

    /// A failure that may be a refusal (an input error) gets the last try without the clean-up too.
    func test_engine_maybeRefusedWithTheCleanup_lastTryGoesWithout() {
        let first = FakeSocket(), unheld = FakeSocket()
        let engine = CloudDictationEngine(socket: first, withoutKeyterms: nil,
                                          withoutLanguages: { unheld }, cleanup: true, clock: clock)
        engine.start(language: .spanish, found: {}, ready: { _ in })
        first.say(#"{"message_type":"input_error","message":"x"}"#)
        XCTAssertEqual(unheld.opened, 1, "\(engine.checks)")
    }

    func test_engine_noWords_doesNotWait() {
        let engine = streamingEngine()
        finish(engine)
        socket.say(committed(""))
        XCTAssertEqual(try? result?.get(), "")
    }
}
