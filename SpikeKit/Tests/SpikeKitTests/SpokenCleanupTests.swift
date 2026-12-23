import XCTest
@testable import SpikeKit

/// NOT USED BY THE KEYBOARD since build 24; kept with the code. ElevenLabs' text without "uh" / "eh", and
/// words said again right after only once. The first group is what ElevenLabs really sent back, word for word,
/// for clips read by a Mac's voices, which is how the keyboard asks again since build 23 (its own clean-up,
/// `no_verbatim`, made casual words formal).
final class SpokenCleanupTests: XCTestCase {
    private func check(_ input: String, _ expected: String, hesitations: Int? = nil, repeated: Int? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        let result = SpokenCleanup.clean(input)
        XCTAssertEqual(result.text, expected, file: file, line: line)
        if let hesitations { XCTAssertEqual(result.hesitations, hesitations, "hesitations", file: file, line: line) }
        if let repeated { XCTAssertEqual(result.repeatedWords, repeated, "repeated words", file: file, line: line) }
    }

    func testSampleSentences() {
        // ElevenLabs' real answers for the Mac-voice clips (2026-12-09, verbatim mode)
        check("Um, can you, uh, can you send me the file before the meeting tomorrow?",
              "Can you send me the file before the meeting tomorrow?", hesitations: 2, repeated: 2)
        check("I want to go to the... I want to go to the store after work, uh, if that's okay",
              "I want to go to the store after work, if that's okay", hesitations: 1, repeated: 6)
        check("Let's meet on Tuesday. No, Wednesday at noon.", "Let's meet on Tuesday. No, Wednesday at noon.", hesitations: 0, repeated: 0)
        check("Eh, mañana vamos a la iglesia a las diez.", "Mañana vamos a la iglesia a las 10.", hesitations: 1, repeated: 0)
        check("Quería decirte que, em, quería decirte que ya llegué a la casa.", "Quería decirte que ya llegué a la casa.", hesitations: 1, repeated: 3)
        check("Vos, eh, ahorita voy, Cabal. Está bien chivo. A saber qué onda.", "Vos, ahorita voy, Cabal. Está bien chivo. A saber qué onda.")
        check("Mañana vamos a la iglesia, ¿eh? And then, uh, and then we can go to the store.",
              "Mañana vamos a la iglesia, ¿eh? And then we can go to the store.", hesitations: 1, repeated: 2)
        check("Mañana vamos a la, eh, mañana vamos a la iglesia a las diez.", "Mañana vamos a la iglesia a las 10.")

        // Said on purpose: stays
        check("Te amo, te amo.", "Te amo, te amo.")
        check("Te amo, te amo, te amo mucho.", "Te amo, te amo, te amo mucho.")
        check("I love you. I love you so much.", "I love you. I love you so much.")
        check("Did you get it? It was fine.", "Did you get it? It was fine.")
        check("No, no, no, eso no.", "No, no, no, eso no.")
        check("Sí, sí, claro que sí.", "Sí, sí, claro que sí.")
        check("My, my, what a surprise.", "My, my, what a surprise.")
        check("Yo, yo, what's up", "Yo, yo, what's up")
        check("¡Para, para, que me caigo!", "¡Para, para, que me caigo!")
        check("I had had enough of it.", "I had had enough of it.")
        check("It's a long long way.", "It's a long long way.")
        check("Bye bye, see you.", "Bye bye, see you.")
        check("Let's get em tomorrow.", "Let's get em tomorrow.")
        check("Let's get 'em.", "Let's get 'em.")
        check("Uh-huh, that works.", "Uh-huh, that works.")
        check("Mm-hmm, sounds good.", "Mm-hmm, sounds good.")
        check("Ah, I see. Oh, okay. Hmm, maybe.", "Ah, I see. Oh, okay. Hmm, maybe.")
        check("Nice day, eh?", "Nice day, eh?")
        check("¡Eh! Ven acá.", "¡Eh! Ven acá.")
        check("Is it you, is it me, or is it us?", "Is it you, is it me, or is it us?")
        check("We went to the beach, we went to the park.", "We went to the beach, we went to the park.")
        check("Dijo que qué hacía.", "Dijo que qué hacía.")
        check("  odd   spacing stays  ", "  odd   spacing stays  ")
        check("", "")
        check("Thank you. Thank you so much.", "Thank you. Thank you so much.")

        // Hesitations
        check("Okay, uh.", "Okay.", hesitations: 1)
        check("I think, uh...", "I think...", hesitations: 1)
        check("Um.", "", hesitations: 1)
        check("Uh, um, so we're leaving.", "So we're leaving.", hesitations: 2)
        check("Hello uh, John.", "Hello John.", hesitations: 1)
        check("We should go, ummm, tomorrow.", "We should go, tomorrow.", hesitations: 1)
        check("Ehh, la verdad no sé.", "La verdad no sé.", hesitations: 1)
        check("Que, ehm, no puedo.", "Que, no puedo.", hesitations: 1)
        check("Bueno, em, vamos.", "Bueno, vamos.", hesitations: 1)
        check("Em, vamos.", "Vamos.", hesitations: 1)
        check("¿Eh, me puedes mandar el archivo?", "¿Me puedes mandar el archivo?", hesitations: 1)
        check("the store, uh", "the store", hesitations: 1)
        check("so (uh) we left", "so we left", hesitations: 1)
        check("Erm, ahm, right.", "Right.", hesitations: 2)

        // Words said again
        check("We went to the, to the store.", "We went to the store.", repeated: 2)
        check("I, I think so.", "I think so.", repeated: 1)
        check("Put it on the the table.", "Put it on the table.", repeated: 1)
        check("Dijo que que no venía.", "Dijo que no venía.", repeated: 1)
        check("¿Me puedes, me puedes mandar el archivo?", "¿Me puedes mandar el archivo?", repeated: 2)
        check("I want, I want, I want to go.", "I want, I want, I want to go.")
        check("I want to go — I want to go to the store.", "I want to go to the store.", repeated: 4)
        check("Can you, um, can you, can you call me?", "Can you, can you, can you call me?")
        check("The plan is, the plan is to leave early.", "The plan is to leave early.", repeated: 3)
        check("Voy a, a la tienda.", "Voy a la tienda.", repeated: 1)
        check("Thank you, thank you so much.", "Thank you so much.", repeated: 2)

    }

    private func stays(_ input: String, file: StaticString = #filePath, line: UInt = #line) {
        check(input, input, hesitations: 0, repeated: 0, file: file, line: line)
    }

    /// Build 23: casual Salvadoran Spanish and casual English, as ElevenLabs wrote clips read by a Mac's
    /// voices, word for word (with the casual spelling where it wrote "Fíjate", "Déjame", "Avísame",
    /// "vayunca", "Puchica"). The tidying never changes a word of them, whichever language ElevenLabs says it
    /// heard.
    func testCasualSpeechStaysAsSaid() {
        for sentence in ["Fijate que ahorita voy saliendo. ¿Querés que te lleve algo de comer o ya comiste vos?",
                         "Mirá vos, fijate que el cipote ese anda bien bayunco. A saber qué onda con él. Pero bueno, va, ahí lo dejamos.",
                         "Mirá, no. O sea, lo que te quería decir es que ya no hay pisto para eso.",
                         "No, pues sí, tenés razón. Decile que ahorita le caigo y que traiga las chunches.",
                         "Hey, I'm gonna be like 10 minutes late. You wanna grab something to eat or nah?",
                         "Yeah. I dunno. I kind of feel like we should just stay home tonight. It ain't worth the drive"] {
            for language in ["es", "en"] {
                XCTAssertEqual(SpokenCleanup.clean(sentence, language: language).text, sentence, language)
            }
        }
        stays("Fijate que ahorita voy saliendo. ¿Querés que te lleve algo de comer o ya comiste vos?")
        stays("Púchica, se me olvidó. Ahí te aviso cuando llegue, ¿va?")
        stays("Vos, deciles que mañana no vamos a poder ir, porque hay que chambear.")
        stays("Qué chivo, cabal. Dejame ver si tengo pisto y te compro unas pupusas.")
        stays("No seas bayunca. Mirá, andá a traer a los cipotes y nos vemos en el parque.")
        stays("Simón, ahorita no puedo, estoy bien ocupado, pero al ratito te llamo.")
        stays("Ya vengo. Voy a ir a la tienda a comprar unas cositas. ¿Vos querés algo? Avisame, pues.")
        stays("Hey, I'm gonna be like 10 minutes late. You wanna grab something to eat or nah?")
        stays("Yeah. I dunno. I kind of feel like we should just stay home tonight. It ain't worth the drive")
        // Only the hesitation sound and the words said again go; "este" and "¿va?" stay.
        check("Eh, mirá, este, yo creo que, yo creo que mejor vamos mañana, ¿va? Porque hoy ya es bien noche.",
              "Mirá, este, yo creo que mejor vamos mañana, ¿va? Porque hoy ya es bien noche.", hesitations: 1, repeated: 3)
    }

    /// From the review of build 21: words that were meant stay.
    func testMeantWordsStay() {
        // One small word twice across a clause: both are meant.
        stays("I don't want to, to be honest.")
        stays("Try it, it works!")
        stays("Come in, in fact, sit down.")
        stays("What's it for, for example?")
        stays("I'll check in in a minute.")
        stays("So do I, I love it.")
        stays("You and me, me and you.")
        stays("Plan A, a cheaper one, is fine.")
        // Said again on purpose with more after it: a comma after the second time too.
        stays("Te amo, te amo, mi amor.")
        stays("Come on, come on, let's go!")
        stays("Yes, sir, yes, sir, right away.")
        stays("Happy birthday to you, happy birthday to you, happy birthday dear friend.")
        stays("Cristo vive, Cristo vive, aleluya, Cristo vive, Cristo vive, aleluya.")
        // Digits read out.
        stays("My code is 1 2, 1 2 3 4.")
        stays("Mi número es 5 5, 5 5 0 1 0.")
        // Start-overs still go.
        check("I, I think so.", "I think so.", repeated: 1)
        check("And I, I think so.", "And I think so.", repeated: 1)
        check("We, we need to talk.", "We need to talk.", repeated: 1)
        check("Lo que, lo que pasa es que no puedo.", "Lo que pasa es que no puedo.", repeated: 2)
        check("I was going to, I was going to call you.", "I was going to call you.", repeated: 4)
        check("¿Eh, me puedes, me puedes ayudar?", "¿Me puedes ayudar?", hesitations: 1, repeated: 2)
    }

    func testHesitationsTakeNothingElse() {
        // Names and acronyms that look like one.
        check("Um, iPhone 17 is out.", "iPhone 17 is out.", hesitations: 1)
        check("Eh, iOS 27 fixed it.", "iOS 27 fixed it.", hesitations: 1)
        stays("I went to UH, then moved.")
        stays("We need to update the ERM, I think.")
        stays("Let's get em, guys.")
        stays("Hey Em, are you there?")
        stays("Hey, Em, are you there?")
        stays("Okay. Em is here.")
        check("Que, em, no sé.", "Que, no sé.", hesitations: 1)
        // Quotes and brackets stay in pairs, and the end of the sentence stays.
        check("He said \"um, okay\" and left.", "He said \"okay\" and left.", hesitations: 1)
        check("We left (I think, uh) at noon.", "We left (I think) at noon.", hesitations: 1)
        check("\"Uh, the store,\" she said.", "\"The store,\" she said.", hesitations: 1)
        check("He said “fine,” uh.", "He said “fine.”", hesitations: 1)
        check("(I think) uh.", "(I think).", hesitations: 1)
        check("(Um) okay.", "Okay.", hesitations: 1)
        // Words, not sounds.
        stays("Uh oh, I forgot.")
        stays("Cuídate, eh.")
        stays("Está bueno eh")
        check("Okay, eh, vamos.", "Okay, vamos.", hesitations: 1)
        check("Um 👍", "👍", hesitations: 1)
        // Second review (2026-12-09).
        check("¿Uh, “qué” dijiste?", "¿“Qué” dijiste?", hesitations: 1)
        check("Eh. Mañana vamos.", "Mañana vamos.", hesitations: 1)
        stays("The word “uh” is a filler.")
        stays("I said ‘uh’ twice.")
    }

    /// ElevenLabs' clean-up sometimes quotes a whole piece (2026-12-09).
    func testQuotesAroundItAll() {
        XCTAssertEqual(SpokenCleanup.unquoted("\"I want to go.\""), "I want to go.")
        XCTAssertEqual(SpokenCleanup.unquoted(" “See you at 8:00.” "), " See you at 8:00. ")
        XCTAssertEqual(SpokenCleanup.unquoted("\"See you\"."), "See you.")
        XCTAssertEqual(SpokenCleanup.unquoted("\"See you.\"."), "See you.")
        XCTAssertNil(SpokenCleanup.unquoted("He said \"hi\"."))
        XCTAssertNil(SpokenCleanup.unquoted("\"Hi,\" she said."))
        XCTAssertNil(SpokenCleanup.unquoted("\"Yes\" and \"no\""))
        XCTAssertNil(SpokenCleanup.unquoted("\"\""))
        XCTAssertNil(SpokenCleanup.unquoted("\""))
        XCTAssertNil(SpokenCleanup.unquoted("\" … \""))
        XCTAssertNil(SpokenCleanup.unquoted("No quotes."))
    }

    func testUnchangedTextIsReturnedAsItWas() {
        let result = SpokenCleanup.clean("  odd   spacing stays  ")
        XCTAssertEqual(result.text, "  odd   spacing stays  ")
        XCTAssertFalse(result.changed)
    }

    func testALongDictationIsQuick() {
        let long = Array(repeating: "uh, I want to go to the, I want to go to the store and then we can talk.", count: 150)
            .joined(separator: " ")
        let started = Date()
        let result = SpokenCleanup.clean(long)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        XCTAssertEqual(result.hesitations, 150)
        XCTAssertEqual(result.repeatedWords, 900)
        XCTAssertFalse(result.text.contains("the, I"))
    }
}
