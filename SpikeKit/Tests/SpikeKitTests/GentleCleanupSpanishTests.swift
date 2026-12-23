import XCTest
@testable import SpikeKit

/// Beta 34: the gentle clean-up for Parakeet, in Spanish too. The "said" sentences are Parakeet's own text for clips read by a
/// Mac's voices, spelling and punctuation as it wrote them.
final class GentleCleanupSpanishTests: XCTestCase {
    private func clean(_ text: String) -> String { GentleCleanup.clean(text).text }

    func test_parakeetsOwnText() {
        for (said, typed) in [
            ("Eh, nos vemos mañana a las 3, no, perdón, a las cuatro en el café.", "Nos vemos mañana a las cuatro en el café."),
            ("Mañana voy a, mañana voy a ir temprano al culto, va.", "Mañana voy a ir temprano al culto, va."),
            ("EHH, este, mira, ya llegué.", "Este, mira, ya llegué."),
            ("Ella me, ella me dijo que sí.", "Ella me dijo que sí."),
            ("Eh, mira, M, yo creo que sí.", "Mira, M, yo creo que sí."),
            ("No sé, eh, decile que mañana.", "No sé, decile que mañana."),
            ("Voy a, voy a ir al súper ahorita.", "Voy a ir al súper ahorita."),
            ("Este, ya te, ya te mandé el mensaje.", "Este, ya te mandé el mensaje."),
            ("La, la reunión es a las tres, no, perdón, a las cuatro.", "La reunión es a las cuatro."),
            ("Que, que no se te olvide traer el pan.", "Que no se te olvide traer el pan."),
            ("Y, y después nos vamos al culto.", "Y después nos vamos al culto."),
            ("Nos vemos el lunes, perdón, el martes en la noche.", "Nos vemos el martes en la noche."),
            ("The the meeting is at 9, sorry, at 10.", "The meeting is at 10."),
            ("Um, can you, can you send me that?", "Can you send me that?"),
            ("I, I think we are good, uh, for tomorrow.", "I think we are good, for tomorrow."),
            ("Uh, I think, um, we should leave at five.", "I think, we should leave at five."),
            ("So, um, yeah, I'll call you later.", "So, yeah, I'll call you later."),
            ("I was gonna, I was gonna text you but my phone died.", "I was gonna text you but my phone died."),
        ] { XCTAssertEqual(clean(said), typed, said) }
    }

    /// Parakeet's text that must come out exactly as it went in.
    func test_parakeetsOwnText_thatStays() {
        for line in [
            "I'm gonna grab food, wanna come or not? Like, I don't know, you know?", "Send it to Mark, wait, no, to Luis.",
            "No, I mean it. Can you translate this to Spanish for me?", "Let's meet on Monday, I mean Tuesday, at the church.",
            "Hmm, okay, so, what time is it?", "Come on, come on, we're gonna be late.", "Try it, it works.",
            "Fíjate que vos tenés razón, este carro está bien chivo.", "Te amo, te amo mucho. No, no, no, eso no fue lo que te dije.",
            "O sea, no sé, pues, bueno, mañana vemos.", "Vamos al súper, digo, al mercado.",
            "No, mejor no vamos hoy. Decirle que no, que no vamos.",
            "De cierto, de cierto te digo que el que no naciere de nuevo, no puede ver el reino de Dios.",
            "Púchica, ya voy tarde para el meeting con el boss.", "Compré dos, no, perdón, tres libras de frijoles.",
            "Es que yo, es que yo no sabía, vos.", "Ya voy, ya voy, esperame tantito.", "Le dije que sí, que sí iba a llegar.",
            "Mira, ya te dije que ya, que ya voy.", "Ja ja ja ja, no puede ser.", "Él, el carro de mi papá está bien bonito.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    /// What is meant when said twice, the sentences earlier clean-ups broke, and Spanish where a word only looks like a stutter
    /// or a sound.
    func test_whatWasMeant_staysInSpanish() {
        for line in [
            "Te amo, te amo, mi amor.", "Decile que no, que no vamos.", "Ya está, ya está.", "Ya, ya, ya entendí.", "Sí, sí, ya voy.",
            "Si, si, ya voy.", "¡Para, para!", "Ya pará, ya pará.", "Ya para, ya para.", "Pará, pará, esperame.", "No, no, no.",
            "Lo que es, es.", "Ja ja ja.", "La la la, cantaba toda la noche.", "Vimos La La Land ayer.", "La La Land es buena.",
            "Santo, santo, santo es el Señor.", "Aleluya, aleluya.", "Poco a poco.", "De vez en cuando, de vez en cuando lo veo.",
            "Dame una, dame una nada más.", "¿Por qué? Porque sí.", "Yo, yo lo hice.", "Va, va, nos vemos.", "Pues, pues sí.",
            "Mirá, mirá, qué bonito.", "Este, este carro es mío.", "Cuídate, eh.", "Está bueno, eh.", "Ya voy, ¿eh?", "¿Eh?",
            "Ahí nos vemos, ¿eh?", "Ah, ya entendí.", "Ah, ¿sí?", "Mmm, no sé.", "Hmm, qué raro.", "Uno a uno, uno a uno pasaron.",
            "Cara a cara.", "Más y más y más.", "Una y otra vez.", "Fue él, fue él.", "¿Y tú? ¿Y vos?",
            "A la una, a las dos, a las tres.", "Dos más dos, dos más dos son cuatro.", "Que sí, que sí.", "Que no, que no.",
            "Nos vemos a las tres, perdón, a las tres y media.", "Llegué tarde, perdón, yo estaba en el tráfico.",
            "Lo siento, perdón, no fue mi intención.", "Nos vemos el lunes, perdón, el lunes no puedo.", "Ni modo, ni modo.",
            "Al, Al, vení.", "Hola, Al, ¿cómo estás?", "Es la verdad, es la verdad.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    func test_spanishStuttersGo() {
        for (said, typed) in [
            ("El el carro está afuera.", "El carro está afuera."),
            ("Fuimos a la, a la tienda.", "Fuimos a la tienda."),
            ("Es que, es que no puedo.", "Es que no puedo."),
            ("Lo que, lo que pasa es que llegué tarde.", "Lo que pasa es que llegué tarde."),
            ("Pero, pero no me dijiste nada.", "Pero no me dijiste nada."),
            ("Hay que, hay que ir temprano.", "Hay que ir temprano."),
            ("Ya las, ya las compré.", "Ya las compré."),
            ("Eh, el, el culto empieza a las seis.", "El culto empieza a las seis."),
            ("Vamos con, vamos con mi mamá.", "Vamos con mi mamá."),
        ] { XCTAssertEqual(clean(said), typed, said) }
    }

    func test_spanishTakeBacks() {
        for (said, typed) in [
            ("Llego a las cinco, perdón, a las seis de la tarde.", "Llego a las seis de la tarde."),
            ("Es el capítulo tres, perdón, el capítulo cuatro.", "Es el capítulo cuatro."),
            ("El culto es el domingo, no, perdón, el sábado.", "El culto es el sábado."),
            ("Nos vemos en enero, perdón, en febrero.", "Nos vemos en febrero."),
            // An English "sorry" in a Spanish sentence.
            ("Llego a las cinco, sorry, a las seis.", "Llego a las seis."),
        ] { XCTAssertEqual(clean(said), typed, said) }
        // A new thought after the right number stays: "a las seis tengo trabajo".
        // Missed on purpose: "una" can be "one" ("dame una, dame una"), and "piso" isn't known to go on after a number.
        for line in ["Llego a las cinco, perdón, a las seis tengo trabajo.", "Te veo el lunes. Perdón, el martes tengo culto.",
                     "Tengo una, tengo una pregunta.", "Está en el segundo, perdón, en el tercer piso.", "Dijo que se, que se iba."] {
            XCTAssertEqual(clean(line), line)
        }
    }

    /// The first review of beta 34: a word that stays is never changed (a kept "UMM", "¿eh?"), singing stays, "se" may be "sé".
    func test_review_keptWordsNeverChange() {
        for (said, typed) in [
            ("Uh, she said UMM a lot.", "She said UMM a lot."), ("Uh, what was that, UHH? Never mind.", "What was that, UHH? Never mind."),
            ("Uh, I said UHH oh no.", "I said UHH oh no."), ("Eh, que te vaya bien \"EHH\", dijo ella.", "Que te vaya bien \"EHH\", dijo ella."),
            ("Y yo como que ¿eh? Bueno, eh, ya voy.", "Y yo como que ¿eh? Bueno, ya voy."),
            ("Eh, le dije que ¿eh? y se rió.", "Le dije que ¿eh? y se rió."),
            ("Eh, ella me dijo de \"ah\" nada.", "Ella me dijo de \"ah\" nada."),
            ("Eh, y cantaba la la la todo el día.", "Y cantaba la la la todo el día."),
            ("Eh, el, el, el carro está afuera.", "El carro está afuera."),
            ("Eh, no se, se fue temprano.", "No se, se fue temprano."),
            ("Uh, once I, once I get there I'll call.", "Once I get there I'll call."),  // as before beta 34
        ] { XCTAssertEqual(clean(said), typed, said) }
    }

    /// The second review of beta 34 (247 everyday sentences): words it took that were meant.
    func test_review2_meantWordsStay() {
        for line in [
            "We took him to the ER last night, he's okay now.", "She's an ER nurse at the hospital downtown.",
            "Lo llevamos al ER anoche pero ya está bien.", "Génesis 38 habla de Er y de Onán.",
            "Judá tuvo tres hijos, Er, Onán y Sela, y Er era malo ante los ojos del Señor.",
            "Cantaba la la y se reía.", "Se puso a cantar la la la la con la guitarra.", "Do re mi, do re mi fa sol, cantaba la niña.",
            "Solo quiero una, una nada más, no seas así.", "Dame una, una sola tortilla, que ya comí mucho.",
            "Y ah, se me olvidaba, compré pan dulce.", "Pero ah, qué rico estaba el almuerzo.", "And ah, I almost forgot.",
            "But eh, what can you do.", "It was good and eh, kinda long.", "Para mi, mi mama es la mejor cocinera del mundo.",
            "Ya lo se, se lo dije ayer.", "Y tu, tu mama como esta?", "Eh, José said no.",
        ] { XCTAssertEqual(clean(line), line) }
    }

    /// The English rules are as they were: "Eh" in English stays a word.
    func test_englishUnchanged() {
        for line in ["Eh, it was okay.", "Eh it's fine", "Em, come here.", "Hey, Em, come here.", "See ya, see ya later.", "Tell me, tell me."] {
            XCTAssertEqual(clean(line), line)
        }
        XCTAssertEqual(clean("UMM, I think so."), "I think so.")
        XCTAssertEqual(clean("EHH, I think so."), "EHH, I think so.")
    }

    func test_sentenceLanguage() {
        func flags(_ text: String) -> [Bool] {
            GentleCleanup.spanishSentences(text.split(whereSeparator: \.isWhitespace).map { SpokenCleanup.Token(String($0)) })
        }
        XCTAssertEqual(flags("Eh, nos vemos. Eh, it was okay."), [true, true, true, false, false, false, false])
        XCTAssertEqual(flags("Eh, okay."), [false, false])
        XCTAssertEqual(flags("Púchica, ya voy tarde para el meeting con el boss."), Array(repeating: true, count: 10))
    }

    func test_countsWhatWent() {
        let result = GentleCleanup.clean("Eh, y, y después, a las tres, perdón, a las cuatro.")
        XCTAssertEqual(result.text, "Y después, a las cuatro.")
        XCTAssertEqual([result.hesitations, result.stutters, result.takeBacks], [1, 1, 1])
    }
}
