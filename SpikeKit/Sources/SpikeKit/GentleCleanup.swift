import Foundation

/// Kirinki's clean-up (beta 31), a gentle one. Only three things go, and no word is ever changed or added:
/// - "uh", "um" and their longer spellings, and an "ah" or "er" where nothing else can be meant ("the ah, the demo");
/// - a stutter: a small word said twice in a row ("the the", "I, I think"), or the same words twice when the first time stops
///   where no sentence can ("I was gonna, I was gonna text you", "did you did you feed the dog");
/// - a number or date taken back with a clear "sorry" or "no", when the sentence starts over with the same words ("starting at
///   nine, sorry, starting at ten" → "starting at ten"). Everything else stays as said: "I love you, I love you so much", "Come
///   on, come on", "Very, very good", "no, no", "over and over and over", "I'm on my way, sorry, my bad", "See you on Friday.
///   Wait, on Saturday we have church", everything after "I mean", and take-backs that don't start over ("at seven, actually
///   eight thirty"). When in doubt it leaves the words: an extra word costs less than a missing one. (Each wider version broke
///   everyday sentences.)
///
/// Beta 34 (for Parakeet as well as Kirinki): the same three in Spanish, in a sentence whose words are Spanish
/// (`spanishSentences`; Parakeet writes no language). There "eh" and "em" go too, as the ElevenLabs Clean up takes them out,
/// except a tag at the end ("Cuídate, eh."); Parakeet's "EHH" as well. The Spanish small words go when said twice ("Y, y
/// después", "Que, que no"), and several words when the first time stops where no Spanish sentence can ("Voy a, voy a ir", "Ya
/// te, ya te mandé", "Ella me, ella me dijo"); a number, day or month taken back with "perdón" when the sentence starts over
/// ("a las tres, no, perdón, a las cuatro"). What stays: "Te amo, te amo", "que no, que no", "Ya voy, ya voy", "De cierto, de
/// cierto", "Ja ja ja", "Ya, ya", "Sí, sí", "Para, para", "La La Land", "este", "o sea", "pues", "va", "digo", and "Compré dos,
/// no, perdón, tres libras" (no start over).
///
/// Kirinki comes with its own clean-up model (Kirinki-Edit-14M), which isn't used. On the Mac it was as sure about deleting a
/// meant "I love you," (1.00) as about a real stutter, so no setting made it gentle; it missed plain ones ("I I", "if if"); and
/// of 24 real take-backs it got 7 right, sometimes keeping only the mistake.
public enum GentleCleanup {
    public struct Result: Equatable, Sendable {
        public let text: String
        /// Counts only, for the log.
        public let hesitations: Int
        public let stutters: Int
        public let takeBacks: Int

        public var changed: Bool { hesitations + stutters + takeBacks > 0 }
    }

    typealias Token = SpokenCleanup.Token

    /// English small words nobody says twice on purpose, with a comma between or without. Not "it" ("try it it works"),
    /// "that", "had", "is" (all said twice in good sentences), nor "no", "so", "very", "my", "he" ("he he"), nor any that can
    /// end a clause before the next begins with it ("someone to talk to to feel better", "what it's for, for now").
    static let smallWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "i", "we", "she", "they", "i'm", "we're", "they're", "he's", "she's", "it's",
        "that's", "there's", "i'll", "we'll", "i've", "i'd",
    ]
    /// After these the first "I" or "we" ends its clause ("so do I I love it", "my mom and I, I think").
    static let endsWithSubject: Set<String> = SpokenCleanup.inverters.union([
        "and", "or", "nor", "neither", "who's", "where's", "what's", "how's", "when's", "who're", "where're", "what're", "how're",
    ])
    /// Several words said twice count as a stutter only when they stop on one of these: no sentence ends there. Not
    /// "you", "it", "me", "on", "do", "was"…, where one can ("I love you, I love you", "come on, come on", "I do, I do").
    static let unfinished: Set<String> = [
        "the", "a", "an", "my", "your", "our", "their", "to", "of", "and", "or", "but", "if", "because", "from", "with", "at",
        "i", "we", "he", "she", "they", "i'm", "we're", "he's", "she's", "they're", "it's", "that's", "there's",
        "i'll", "we'll", "i've", "i'd", "gonna", "wanna", "gotta", "tryna",
    ]
    /// A question that only just began ("can you, can you send me that", "did you did you…").
    static let questionStarts: Set<String> = [
        "can", "could", "would", "will", "should", "did", "do", "does", "have", "has", "are", "is", "was", "were",
    ]
    static let askedPronouns: Set<String> = ["you", "we", "i", "he", "she", "they", "it"]
    /// A question may only just begin after these; after others it's the end of one ("how are you are you feeling better").
    static let beforeQuestion: Set<String> = ["and", "but", "so", "or", "hey", "well", "okay", "ok", "oh", "then"]

    /// What takes something back, between two marks: always with "sorry" or "no" in it. Not "I mean" or "wait", which start new
    /// thoughts as often ("I love the beach, I mean, the water is so clear"), nor a bare "no" ("the red one, no, the blue one is better").
    static let takeBackCues: [[String]] = [
        ["no", "wait", "sorry"], ["wait", "no", "sorry"], ["sorry", "i", "mean"], ["no", "i", "mean"],
        ["wait", "no"], ["no", "wait"], ["no", "sorry"], ["sorry", "no"], ["sorry"],
        // Beta 34: the Spanish "perdón" (not "digo", which is as often "I say").
        ["no", "perdón"], ["perdón", "no"], ["perdón"], ["no", "perdon"], ["perdon", "no"], ["perdon"],
    ]
    /// What can only be put right, not added to. One kind can't put right another ("every second", "every one").
    enum Exact { case count, order, day, month, digits }
    static let counts: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty",
        "ninety", "hundred", "thousand", "million",
        // Beta 34: Spanish.
        "uno", "una", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "doce", "trece", "catorce",
        "quince", "dieciséis", "diecisiete", "dieciocho", "diecinueve", "veinte", "veintiuno", "veintidós", "veintitrés",
        "veinticuatro", "veinticinco", "treinta", "cuarenta", "cincuenta", "sesenta", "setenta", "ochenta", "noventa", "cien",
        "ciento", "doscientos", "trescientos", "quinientos", "mil",
    ]
    static let orders: Set<String> = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth",
        "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth", "twentieth", "thirtieth",
        "primero", "primera", "segundo", "segunda", "tercero", "tercera", "tercer", "cuarto", "cuarta", "quinto", "quinta", "sexto",
        "sexta", "séptimo", "séptima", "octavo", "octava", "noveno", "novena", "décimo", "décima",
    ]
    static let days: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "lunes", "martes", "miércoles", "miercoles", "jueves", "viernes", "sábado", "sabado", "domingo",
    ]
    static let months: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "setiembre", "octubre", "noviembre",
        "diciembre",
    ]
    /// "once" is eleven only in Spanish ("once I get there": review of beta 34).
    static func exact(_ word: String, spanish: Bool = false) -> Exact? {
        if counts.contains(word) || (spanish && word == "once") { return .count }
        if orders.contains(word) { return .order }
        if days.contains(word) { return .day }
        if months.contains(word) { return .month }
        return word.contains(where: \.isNumber) ? .digits : nil
    }
    static func sameKind(_ a: String, _ b: String, spanish: Bool = false) -> Bool {
        guard let a = exact(a, spanish: spanish), let b = exact(b, spanish: spanish) else { return false }
        return a == b || a == .digits || b == .digits
    }
    /// What may follow the right number when the sentence just goes on. Anything else may be a new thought ("at six I have work").
    static let goesOn: Set<String> = [
        "at", "in", "on", "for", "with", "from", "to", "until", "and", "or", "but", "because", "when", "while", "so", "if", "after", "before",
        "am", "pm", "a.m", "p.m", "o'clock", "percent", "dollars", "bucks", "minutes", "hours", "days", "weeks", "months", "years", "people",
        "please", "instead", "tonight", "tomorrow", "today", "sharp",
    ]
    /// The same in a Spanish sentence (beta 34): "a las cuatro en el café", "el martes en la noche".
    static let goesOnSpanish: Set<String> = [
        "en", "de", "con", "para", "por", "hasta", "desde", "y", "o", "pero", "porque", "cuando", "después", "antes", "del", "al",
        "am", "pm", "a.m", "p.m", "horas", "hora", "minutos", "días", "semanas", "meses", "años", "personas", "dólares", "libras",
        "favor", "mejor", "hoy", "mañana", "temprano", "tarde", "noche", "entonces", "exactamente", "mismo",
    ]
    /// The same start in these is a new sentence, not the same one over ("I was late, sorry, I was stuck in traffic").
    static let subjects: Set<String> = [
        "i", "you", "he", "she", "it", "we", "they", "this", "that", "there", "i'm", "you're", "he's", "she's", "it's", "we're",
        "they're", "that's", "there's", "i'll", "i've", "i'd", "don't", "can't", "let's", "no", "not", "yes", "yeah", "and", "but", "so",
        // Beta 34: "llegué tarde, perdón, yo estaba en el tráfico".
        "yo", "tú", "vos", "él", "ella", "ellos", "ellas", "nosotros", "usted", "ustedes", "eso", "esto", "sí", "y", "pero", "hay",
        "me", "te", "se", "le", "lo", "les", "nos", "ya", "estoy", "estaba", "voy", "va", "vamos", "tengo", "es", "está",
    ]
    static let negations: Set<String> = [
        "not", "no", "never", "isn't", "wasn't", "aren't", "don't", "didn't", "doesn't", "without", "nunca", "ni", "sin", "tampoco",
    ]

    // MARK: Spanish (beta 34)

    /// Words only Spanish has (or almost): a sentence with more of these than of `englishMarks` is Spanish. Words both languages
    /// write ("a", "me", "no", "con", "son", "come", "he", "once", "ya", "hay", "era", "sea", "sus") count for neither.
    static let spanishMarks: Set<String> = [
        "el", "la", "los", "las", "un", "una", "unos", "unas", "del", "al", "de", "en", "por", "para", "que", "y", "pero", "porque",
        "como", "más", "muy", "es", "está", "están", "estoy", "estaba", "voy", "vas", "va", "vamos", "yo", "tú", "vos", "él",
        "ella", "ellos", "ellas", "nosotros", "usted", "ustedes", "se", "te", "lo", "le", "les", "nos", "mi", "mis", "tu", "tus", "su",
        "este", "esta", "eso", "esto", "esa", "ese", "aquí", "ahí", "allá", "sí", "también", "bien", "hoy", "mañana",
        "ahorita", "cuando", "donde", "dónde", "qué", "cómo", "tengo", "tiene", "fue", "mira", "mirá", "pues",
        "bueno", "nada", "todo", "todos", "algo", "hace", "dijo", "dije", "decile", "sé", "creo", "quiero", "puedo", "podés", "tenés",
    ]
    static let englishMarks: Set<String> = [
        "the", "and", "you", "is", "are", "to", "of", "it", "that", "this", "what", "with", "for", "on", "my", "your", "i", "i'm",
        "we", "they", "she", "was", "be", "have", "do", "don't", "can", "will", "just", "so", "but", "if", "at", "in", "it's",
        "here", "there", "okay", "yeah", "like", "know", "think", "going", "gonna", "wanna", "get", "got", "how", "why", "when",
        "where", "who", "an", "or", "not", "all", "about", "out", "up", "she's", "he's", "that's", "we're", "they're", "you're",
        "said", "says", "told", "tell", "would", "could", "should", "did", "does", "has", "had", "were", "been",
    ]

    /// For each word, whether its sentence is Spanish: more of its words are Spanish than English (an accent, ñ, ¿ or ¡ counts
    /// for Spanish). A tie, and a sentence of sounds only ("Eh, okay"), are English, as before.
    static func spanishSentences(_ tokens: [Token]) -> [Bool] {
        var flags = [Bool](repeating: false, count: tokens.count)
        var start = 0
        while start < tokens.count {
            var end = start
            while end < tokens.count - 1, !tokens[end].endsSentence { end += 1 }
            var spanish = 0, english = 0
            for index in start...end {
                let token = tokens[index], key = token.key
                // An accent counts unless it's a name in mid-sentence ("Eh, José said no").
                let named = token.core.first?.isUppercase == true && index != start
                if spanishMarks.contains(key) || (!named && key.contains(where: { "áéíóúñü".contains($0) }))
                    || token.lead.contains(where: { $0 == "¿" || $0 == "¡" }) {
                    spanish += 1
                } else if englishMarks.contains(key) {
                    english += 1
                }
            }
            for index in start...end { flags[index] = spanish > english }
            start = end + 1
        }
        return flags
    }

    /// Spanish small words nobody says twice on purpose ("el el", "y, y después", "que, que no"). Not "ya" ("ya, ya"), "sí"/"si",
    /// "no", "es" ("lo que es, es"), "yo", "va", "para" ("¡para, para!"), "pues", "este", "mira", "ja", "una"/"unos"/"unas"
    /// ("quiero una, una nada más"), nor "se", "mi", "tu" (Parakeet may drop the accent of sé, mí, tú: "No sé, se fue", "para
    /// mí, mi mamá"; second review of beta 34).
    static let smallWordsSpanish: Set<String> = [
        "el", "la", "los", "las", "un", "del", "al", "de", "en", "con", "por", "sin", "que", "y", "o", "pero",
        "porque", "mis", "tus", "su", "sus", "te", "me", "lo", "le", "les", "nos",
    ]
    /// Sung, not stuttered: these go only with a comma between ("La, la reunión"), never in "cantaba la la" or "la la la".
    static let sung: Set<String> = ["la"]
    /// Words that join two thoughts: after them "ah" is a word ("Y ah, se me olvidaba", "But eh, what can you do").
    static let joiners: Set<String> = ["and", "or", "but", "because", "if", "so", "y", "o", "pero", "que", "porque", "si"]
    /// Spanish words no sentence or clause ends on ("voy a,", "ya te,", "ella me,"), for several words said twice. Not "una"/"unos"
    /// ("dame una, dame una"), "para" ("ya pará, ya pará"), "porque" ("¿por qué? porque"), "cuando" ("de vez en cuando"), "si",
    /// "como", "yo", "tú", "él", "se", "mi", "tu" (an accent Parakeet may drop; "do re mi, do re mi").
    static let unfinishedSpanish: Set<String> = [
        "el", "la", "los", "las", "un", "del", "al", "a", "de", "en", "con", "por", "sin", "que", "y", "o", "pero", "mis",
        "tus", "su", "sus", "te", "me", "lo", "le", "les", "nos",
    ]

    /// Parakeet writes a long "eh" in capitals ("EHH, este, mira"): that's a sound, not a name. Two letters in capitals ("EH",
    /// "UM") may be one, so only three or more with the last letter held.
    static func isHeldSoundInCapitals(_ token: Token) -> Bool {
        guard token.core.count >= 3, token.core.allSatisfy({ $0.isUppercase }) else { return false }
        let runs = SpokenCleanup.letterRuns(token.key)
        return (runs.last?.count ?? 0) >= 2 && ["uh", "um", "uhm", "eh", "ehm", "em"].contains(String(runs.map(\.letter)))
    }

    /// "eh", "ehh", "ehm", "em", "emm".
    private static func isEh(_ word: String) -> Bool { ["eh", "ehm", "em"].contains(String(SpokenCleanup.letterRuns(word).map(\.letter))) }

    static let longestStutter = 5
    static let longestTakeBack = 4
    static let mostWords = 3_000

    public static func clean(_ text: String) -> Result {
        let untouched = Result(text: text, hesitations: 0, stutters: 0, takeBacks: 0)
        var tokens = text.split(whereSeparator: \.isWhitespace).map { Token(String($0)) }
        guard !tokens.isEmpty, tokens.count <= mostWords else { return untouched }
        let hesitations = dropHesitations(&tokens)
        let takeBacks = dropTakeBacks(&tokens)
        let stutters = dropStutters(&tokens)
        guard hesitations + takeBacks + stutters > 0, !tokens.isEmpty else { return untouched }
        return Result(text: tokens.map(\.text).joined(separator: " "), hesitations: hesitations, stutters: stutters,
                      takeBacks: takeBacks)
    }

    private static func dropHesitations(_ tokens: inout [Token]) -> Int {
        var spanish = spanishSentences(tokens)
        // Parakeet's "UHH" and, in Spanish, "EHH" (beta 34): written small, so they go like any other. Only one that goes: a
        // word that stays is never changed (not an "EHH." at the end, a tag like "eh.").
        // (Review of beta 34: decided with the same tests that drop it below, so a kept "UMM" never becomes "Umm".)
        for index in tokens.indices where isHeldSoundInCapitals(tokens[index]) {
            var small = tokens[index]
            small.core = String(small.core.prefix(1)) + small.core.dropFirst().lowercased()
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            let said = index > 0 && tokens[index - 1].trail.isEmpty && ["say", "says", "said", "saying", "word"].contains(tokens[index - 1].key)
            let answer = small.trail.isEmpty && ["huh", "hmm", "hm", "hum", "uh"].contains(next?.key ?? "")
            let goes = (isUm(small.key) && !said && !answer) || (spanish[index] && isEh(small.key) && !small.endsSentence && next != nil)
            if goes, SpokenCleanup.isHesitation(small, before: nil, after: next) { tokens[index] = small }
        }
        // A dictation that is nothing but "um" keeps it.
        guard tokens.contains(where: { !$0.core.isEmpty && !SpokenCleanup.isHesitation($0, before: nil, after: nil) }) else { return 0 }
        // Kirinki writes the "uh-huh" and "um-hmm" that mean yes, and the "uh-uh" that means no, as two words: held together
        // while the others go.
        var index = 0
        while index + 1 < tokens.count {
            // Only written small ("the ER", "de Er": words), and not after "and", "but", "y", "pero"…, where "ah" means "oh, I
            // remember" ("Y ah, se me olvidaba") and English "eh" stays a word (second review of beta 34).
            if index > 0, ["ah", "er", "erm", "eh"].contains(tokens[index].key), tokens[index].core == tokens[index].key,
               tokens[index - 1].trail.isEmpty, !joiners.contains(tokens[index - 1].key),
               unfinished.contains(tokens[index - 1].key) || (spanish[index] && unfinishedSpanish.contains(tokens[index - 1].key)) {
                // "The ah, the demo", "to er, to call", "el ah, el carro": after a word like that it's only a sound. Only
                // when that "uh" goes: never "que ¿eh?" → "que ¿uh?" (review of beta 34).
                var uh = tokens[index]
                uh.core = "uh"
                if SpokenCleanup.isHesitation(uh, before: nil, after: tokens[index + 1]),
                   !(uh.trail.isEmpty && ["huh", "hmm", "hm", "hum", "uh"].contains(tokens[index + 1].key)) { tokens[index] = uh }
            }
            let word = tokens[index].key, next = tokens[index + 1].key
            if isUm(word), index > 0, tokens[index - 1].trail.isEmpty, ["say", "says", "said", "saying", "word"].contains(tokens[index - 1].key) {
                // "She said um a lot."
                tokens[index].core += joint
            } else if word == "uh" || word == "um", tokens[index].trail.isEmpty,
               ["huh", "hmm", "hm", "hum", "uh"].contains(next) {
                tokens[index].core += joint + tokens[index + 1].core
                tokens[index].trail = tokens[index + 1].trail
                tokens.remove(at: index + 1)
                spanish.remove(at: index + 1)
            } else if !isUm(word), !(spanish[index] && isEh(word)),
                      SpokenCleanup.isHesitation(tokens[index], before: nil, after: tokens[index + 1]) {
                // "Eh, it was okay", "Em, come here": words in English, so only uh and um go. In Spanish "eh" and "em" go
                // too ("Eh, nos vemos mañana"), unless a tag ends the sentence: that `SpokenCleanup` keeps ("Cuídate,
                // eh.").
                tokens[index].core += joint
            }
            index += 1
        }
        if let last = tokens.indices.last, !isUm(tokens[last].key), !(spanish[last] && isEh(tokens[last].key)),
           SpokenCleanup.isHesitation(tokens[last], before: nil, after: nil) {
            tokens[last].core += joint
        }
        let dropped = SpokenCleanup.dropHesitations(&tokens)
        for index in tokens.indices where tokens[index].core.contains(joint) {
            tokens[index].core = tokens[index].core.components(separatedBy: joint).filter { !$0.isEmpty }.joined(separator: " ")
        }
        return dropped
    }

    /// "uh", "um", "uhm", "uhhh", "ummm".
    private static func isUm(_ word: String) -> Bool { ["uh", "um", "uhm"].contains(String(SpokenCleanup.letterRuns(word).map(\.letter))) }

    /// Holds an answer together as one word, or marks a word that stays; a mark no model writes.
    private static let joint = "\u{2060}"

    // MARK: Stutters

    private static func dropStutters(_ tokens: inout [Token]) -> Int {
        var dropped = 0
        var start = 0
        var spanish = spanishSentences(tokens)
        while start < tokens.count {
            if let length = stutter(tokens, at: start, spanish: spanish[start]) {
                drop(&tokens, first: start..<(start + length), before: start + length)
                // Each sentence keeps the language its words had as heard (and no recount after each cut: review of beta 34).
                spanish.removeSubrange(start..<(start + length))
                dropped += 1
                // "I I I" and "I was I was gonna": look again from just before.
                start = max(0, start - longestStutter)
            } else {
                start += 1
            }
        }
        return dropped
    }

    /// How many words at `start` are said again right after, when the first time is cut off.
    private static func stutter(_ tokens: [Token], at start: Int, spanish: Bool) -> Int? {
        for length in stride(from: min(longestStutter, (tokens.count - start) / 2), through: 1, by: -1) {
            let first = start..<(start + length), second = (start + length)..<(start + 2 * length)
            guard zip(first, second).allSatisfy({ !tokens[$0].key.isEmpty && tokens[$0].key == tokens[$1].key }) else { continue }
            // Marks only between the two, and only a comma, a dash or "…"; the sentence goes on after the second.
            guard first.dropLast().allSatisfy({ tokens[$0].trail.isEmpty }), second.allSatisfy({ tokens[$0].lead.isEmpty }),
                  second.allSatisfy({ tokens[$0].trail.isEmpty }), second.upperBound < tokens.count else { continue }
            let between = tokens[first.upperBound - 1]
            guard !between.endsSentence, between.trail.allSatisfy({ ",-–—…. ".contains($0) }) else { continue }
            // A capital in mid-sentence is another word ("Plan A, a cheaper one").
            let startsSentence = start == 0 || tokens[start - 1].endsSentence
            if !startsSentence, tokens[start].core != tokens[start + length].core, tokens[start].key != "i" { continue }
            let before = start > 0 ? tokens[start - 1] : nil
            if length == 1, !smallWords.contains(tokens[start].key) {
                // Beta 34: "el el", "Y, y después", "Que, que no". Not a song or a title ("la la la", "La La Land"), nor a name.
                let key = tokens[start].key, after = tokens[second.upperBound]
                guard spanish, smallWordsSpanish.contains(key), after.key != key,
                      !(sung.contains(key) && (before?.key == key || tokens[start].trail.isEmpty)),
                      startsSentence || tokens[start].core.first?.isUppercase != true,
                      after.core.first?.isUppercase != true else { continue }
                return 1
            }
            if length == 1 {
                // "So do I, I love it", "my mom and I I think", "didn't I, I said so": there the first one ends a clause.
                if askedPronouns.contains(tokens[start].key), let before,
                   endsWithSubject.contains(before.key) || before.key.hasSuffix("n't") || before.key.hasSuffix("n’t") { continue }
                return 1
            }
            // A third time begins, or this is the middle of a longer phrase said again: on purpose ("over and over and over",
            // "a friend of a friend of a friend").
            if tokens[second.upperBound].key == tokens[start].key { continue }
            // One word over and over is sung or meant ("la la, la la", "no no, no no"): beta 34's second review.
            if Set(first.map { tokens[$0].key }).count == 1 { continue }
            if let before, before.key == tokens[first.upperBound - 1].key { continue }
            let last = tokens[first.upperBound - 1].key
            if questionStarts.contains(tokens[start].key), askedPronouns.contains(last) {
                // "Can you can you send me that", only at the start of its sentence or clause ("how is she is she okay").
                // Between two commas it's a tag ("you're not mad, are you, are you sure").
                let opens = startsSentence || before.map { beforeQuestion.contains($0.key) || ($0.trail.contains(",") && between.trail.isEmpty) } ?? true
                guard length == 2, opens else { continue }
                return length
            }
            // "Come if you want to, if you want to stay": a condition said whole. "Two and two and one": a sum.
            // "Si querés, si querés venir" too; "una" is a number or "a" ("tengo una, tengo una pregunta").
            if ["if", "when", "whenever", "unless", "because"].contains(tokens[start].key)
                || (spanish && ["si", "cuando", "aunque"].contains(tokens[start].key))
                || first.contains(where: { exact(tokens[$0].key, spanish: spanish) != nil && !["un", "una"].contains(tokens[$0].key) }) { continue }
            // "Who is he, who is he with", "you and I, you and I": the first one is whole too.
            let secondLast = tokens[first.upperBound - 2].key
            if askedPronouns.contains(last), questionStarts.contains(secondLast) || ["and", "or"].contains(secondLast) { continue }
            if unfinished.contains(last) || (spanish && unfinishedSpanish.contains(last)) { return length }
        }
        return nil
    }

    // MARK: Take-backs

    private static func dropTakeBacks(_ tokens: inout [Token]) -> Int {
        var dropped = 0
        var at = 0
        var spanish = spanishSentences(tokens)
        while at < tokens.count {
            if let found = takeBack(tokens, cueAt: at, spanish: spanish[at]) {
                drop(&tokens, first: found.lowerBound..<found.upperBound, before: found.upperBound)
                spanish.removeSubrange(found)
                dropped += 1
                at = found.lowerBound
            } else {
                at += 1
            }
        }
        return dropped
    }

    /// "starting at nine, sorry, starting at ten": the first try and its "sorry", when what follows begins with the same
    /// words and differs in the one after them, and can't be a new thought.
    private static func takeBack(_ tokens: [Token], cueAt cue: Int, spanish: Bool) -> Range<Int>? {
        guard cue > 1, !tokens[cue - 1].trail.isEmpty else { return nil }
        for words in takeBackCues {
            let after = cue + words.count
            guard after + 1 < tokens.count, zip(cue..<after, words).allSatisfy({ tokens[$0].key == $1 }) else { continue }
            for length in stride(from: min(longestTakeBack, cue), through: 2, by: -1) {
                let first = (cue - length)..<cue
                let same = length - 1
                guard after + same < tokens.count,
                      (0..<same).allSatisfy({ !tokens[first.lowerBound + $0].key.isEmpty
                          && tokens[first.lowerBound + $0].key == tokens[after + $0].key }) else { continue }
                // One try, with no sentence or comma inside it, and nothing inside the shared words of the second.
                guard !subjects.contains(tokens[first.lowerBound].key), first.dropLast().allSatisfy({ tokens[$0].trail.isEmpty }),
                      (0..<same).allSatisfy({ tokens[after + $0].trail.isEmpty }) else { continue }
                if first.lowerBound > 0, negations.contains(tokens[first.lowerBound - 1].key) { continue }
                guard isPutRight(tokens, wrong: cue - 1, right: after + same,
                                 monthSaidAgain: months.contains(tokens[cue - 2].key), spanish: spanish) else { continue }
                return first.lowerBound..<after
            }
        }
        return nil
    }

    /// The word at `right` puts right the one at `wrong`, and nothing new begins after it.
    private static func isPutRight(_ tokens: [Token], wrong: Int, right: Int, monthSaidAgain: Bool, spanish: Bool) -> Bool {
        let before = tokens[wrong], now = tokens[right]
        guard !before.key.isEmpty, !now.key.isEmpty else { return false }
        // Any other word may as well start something new ("my way, sorry, my bad").
        guard sameKind(before.key, now.key, spanish: spanish) else { return false }
        // Kirinki may end a sentence before "sorry"; then only a month said again shows it's the same one ("november second.
        // Sorry, november third"; not "at five. Sorry, at six I have work").
        guard !before.endsSentence || monthSaidAgain else { return false }
        // The whole number: "twenty two", "four point three", "five thirty".
        var last = right
        while tokens[last].trail.isEmpty, last + 1 < tokens.count, exact(tokens[last + 1].key, spanish: spanish) != nil || tokens[last + 1].key == "point" { last += 1 }
        guard last > right || before.key != now.key else { return false }
        guard last + 1 < tokens.count, !tokens[last].endsSentence else { return true }
        // "On Sunday, I can't": a comma, and someone starts.
        let next = tokens[last + 1].key
        return tokens[last].trail.isEmpty ? goesOn.contains(next) || (spanish && goesOnSpanish.contains(next)) : !subjects.contains(next)
    }

    /// Takes the first try out; the second keeps its place, with the capital and the opening mark of the first.
    private static func drop(_ tokens: inout [Token], first: Range<Int>, before next: Int) {
        let opening = tokens[first.lowerBound]
        let startsSentence = first.lowerBound == 0 || tokens[first.lowerBound - 1].endsSentence
        if tokens[next].lead.isEmpty { tokens[next].lead = opening.lead }
        if startsSentence, opening.core.first?.isUppercase == true { tokens[next].capitalize() }
        tokens.removeSubrange(first)
    }
}
