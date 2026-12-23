import Foundation

/// Numbers in ElevenLabs' text (build 21). NOT USED BY THE KEYBOARD since build 24, with `SpokenCleanup`.
///
/// ElevenLabs already writes most numbers as digits (10:30, $25, phone numbers, "capítulo 3"); the small counts
/// it leaves in words become digits too: "tres personas" → "3 personas", "Salmo veintitrés" → "Salmo 23",
/// "twenty-five dollars" → "25 dollars", "treinta y cinco" → "35". Left alone:
/// - "one" / "uno" / "una" / "un" on their own: everyday words too ("una casa", "no one"); but one in a list or
///   range with digits ("una o dos veces" → "1 o 2 veces"), or after "capítulo", "page" or a book of the Bible
///   ("Juan uno" → "Juan 1"), becomes 1 too;
/// - anything next to "mil", "cien", "hundred"…: ElevenLabs writes those itself ("dos mil veinticinco", "a
///   hundred and twenty");
/// - digits read out one by one ("cinco cinco cinco") and other runs that aren't one number;
/// - sayings ("tres leches", "dos que tres", "en un dos por tres", "no hay dos sin tres", "high five");
/// - names and titles: a capital in mid-sentence ("el profe Diez", "Twenty One Pilots") or all capitals ("DOS");
/// - "ten" unless the dictation was English, and never before "cuidado", "paciencia"… ("¡ten cuidado!"); "once"
///   unless it was Spanish, and never beside English ("once I park", "at once"); "quince" and "dos" not in
///   English ("quince jam", "dos and don'ts").
extension SpokenCleanup {
    static let englishUnits: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    static let englishSmall: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    static let englishTens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    static let spanishUnits: [String: Int] = [
        "uno": 1, "una": 1, "un": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7,
        "ocho": 8, "nueve": 9,
    ]
    static let spanishSmall: [String: Int] = [
        "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciséis": 16,
        "dieciseis": 16, "diecisiete": 17, "dieciocho": 18, "diecinueve": 19, "veinte": 20, "veintiuno": 21,
        "veintiuna": 21, "veintiún": 21, "veintidós": 22, "veintidos": 22, "veintitrés": 23, "veintitres": 23,
        "veinticuatro": 24, "veinticinco": 25, "veintiséis": 26, "veintiseis": 26, "veintisiete": 27,
        "veintiocho": 28, "veintinueve": 29,
    ]
    static let spanishTens: [String: Int] = [
        "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90,
    ]
    /// Next to one of these the number is ElevenLabs' to write: the whole run is left alone.
    static let bigWords: Set<String> = [
        "hundred", "hundreds", "thousand", "thousands", "million", "millions", "billion", "billions",
        "cien", "ciento", "cientos", "doscientos", "doscientas", "trescientos", "trescientas", "cuatrocientos",
        "cuatrocientas", "quinientos", "quinientas", "seiscientos", "seiscientas", "setecientos", "setecientas",
        "ochocientos", "ochocientas", "novecientos", "novecientas", "mil", "millón", "millon", "millones",
        "billón", "billones",
    ]
    /// Everyday words as well as numbers: only inside a bigger number ("twenty-one", "treinta y uno").
    static let neverAlone: Set<String> = ["one", "uno", "una", "un"]
    /// Sayings, kept in words.
    static let sayings: [[String]] = [
        ["tres", "leches"], ["dos", "que", "tres"], ["dos", "por", "tres"], ["cuatro", "gatos"], ["cuatro", "ojos"],
        ["en", "sus", "trece"], ["no", "hay", "dos", "sin", "tres"], ["tres", "pies", "al", "gato"],
        ["en", "dos", "patadas"], ["high", "five"], ["cloud", "nine"], ["whole", "nine", "yards"],
    ]
    /// English beside "once" means the English word ("once I park", "all at once"). Not "a", which is Spanish
    /// too ("de diez a once"): "once a week" is checked on its own.
    static let englishBesideOnce: Set<String> = [
        "i", "you", "we", "they", "he", "she", "it", "in", "the", "upon", "again", "more", "and", "or", "is",
        "was", "at", "all", "just", "only", "for", "than", "but", "if", "when", "i'm", "i'll", "you're", "that",
    ]
    static let onceATimes: Set<String> = ["week", "day", "month", "year", "while", "time", "lifetime", "night"]
    /// After "ten" these make it Spanish ("ten cuidado").
    static let spanishAfterTen: Set<String> = [
        "cuidado", "paciencia", "fe", "calma", "miedo", "razón", "razon", "en", "que", "la", "el", "un", "una",
        "mucho", "esto", "eso", "lo", "le", "me", "te", "piedad", "misericordia", "presente",
    ]
    /// Words a 1 always follows ("capítulo uno" → "capítulo 1", "página uno", "number one", "Salmo uno").
    static let numberNouns: Set<String> = [
        "capítulo", "capitulo", "versículo", "versiculo", "chapter", "verse", "página", "pagina", "page",
        "number", "número", "numero", "salmo", "salmos", "psalm", "psalms",
    ]
    /// The books of the Bible (not those that are everyday English: "Mark", "Acts", "Job", "Numbers"…). Many are
    /// first names too ("le dije a Pedro uno de esos"), so "uno" / "one" after one is a 1 only when it ends
    /// there ("Juan uno.", "Juan uno, versículo…", "Juan uno y Juan dos"); never "una".
    static let bibleBooks: Set<String> = [
        "génesis", "genesis", "éxodo", "exodo", "levítico", "levitico", "números", "deuteronomio", "josué", "josue",
        "jueces", "rut", "samuel", "reyes", "crónicas", "cronicas", "esdras", "nehemías", "nehemias", "ester",
        "proverbios", "eclesiastés", "eclesiastes", "cantares", "isaías", "isaias", "jeremías",
        "jeremias", "lamentaciones", "ezequiel", "daniel", "oseas", "joel", "amós", "abdías", "abdias", "jonás",
        "jonas", "miqueas", "nahúm", "nahum", "habacuc", "sofonías", "sofonias", "hageo", "zacarías", "zacarias",
        "malaquías", "malaquias", "mateo", "marcos", "lucas", "juan", "hechos", "romanos", "corintios", "gálatas",
        "galatas", "efesios", "filipenses", "colosenses", "tesalonicenses", "timoteo", "tito", "filemón", "filemon",
        "hebreos", "santiago", "pedro", "judas", "apocalipsis",
        "exodus", "leviticus", "deuteronomy", "joshua", "ruth", "chronicles", "ezra", "nehemiah", "esther",
        "proverbs", "ecclesiastes", "isaiah", "jeremiah", "lamentations", "ezekiel", "hosea",
        "obadiah", "jonah", "micah", "habakkuk", "zephaniah", "haggai", "zechariah", "malachi", "matthew", "luke",
        "john", "romans", "corinthians", "galatians", "ephesians", "philippians", "colossians", "thessalonians",
        "timothy", "titus", "philemon", "hebrews", "james", "peter", "jude", "revelation",
    ]
    /// After a book's "uno", these keep the reference going ("Juan uno versículo nueve").
    static let referenceWords: Set<String> = [
        "y", "and", "versículo", "versiculo", "versículos", "versiculos", "verse", "verses", "capítulo", "capitulo",
        "chapter",
    ]
    /// Words between numbers in a list or range ("1 o 2", "de 1 a 5"). "a" only when "uno" comes first ("de
    /// uno a cinco"): after a number it's "to" a place ("a las 2 a una reunión").
    static let listJoiners: Set<String> = ["or", "o", "and", "y", "to"]
    static let listJoinersWithA: Set<String> = listJoiners.union(["a"])
    /// Before "one" / "una" these make it a word, not a count ("the one", "no one", "la una", "cada uno").
    static let oneDeterminers: Set<String> = [
        "the", "this", "that", "which", "each", "every", "any", "no", "some", "another", "a", "el", "la", "cada",
        "ese", "esa", "este", "esta", "aquel", "aquella", "otro", "otra", "cuál", "cual", "ningún", "algún",
    ]

    static func isNumberWord(_ key: String) -> Bool {
        englishUnits[key] != nil || englishSmall[key] != nil || englishTens[key] != nil || spanishUnits[key] != nil
            || spanishSmall[key] != nil || spanishTens[key] != nil || bigWords.contains(key) || hyphenated(key) != nil
    }

    /// "twenty-one" → 21.
    static func hyphenated(_ key: String) -> Int? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let tens = englishTens[parts[0]], let unit = englishUnits[parts[1]] else { return nil }
        return tens + unit
    }

    /// The value of a run of number words, if it's one number written as digits here.
    static func value(of keys: [String], language: String?) -> Int? {
        let heard = language?.lowercased() ?? ""
        let spanish = heard.hasPrefix("es") || heard.hasPrefix("spa")
        let english = heard.hasPrefix("en")
        switch keys.count {
        case 1:
            let key = keys[0]
            if neverAlone.contains(key) || bigWords.contains(key) { return nil }
            if key == "ten" { return english ? 10 : nil }
            if key == "once" { return spanish ? 11 : nil }
            if key == "quince" || key == "dos" { return english ? nil : spanishSmall[key] ?? spanishUnits[key] }  // "quince jam", "dos and don'ts"
            return englishUnits[key] ?? englishSmall[key] ?? englishTens[key] ?? spanishUnits[key]
                ?? spanishSmall[key] ?? spanishTens[key] ?? hyphenated(key)
        case 2:
            guard let tens = englishTens[keys[0]], let unit = englishUnits[keys[1]] else { return nil }
            return tens + unit                                  // "twenty one"
        case 3:
            guard let tens = spanishTens[keys[0]] ?? (keys[0] == "veinte" ? 20 : nil), keys[1] == "y",
                  let unit = spanishUnits[keys[2]] else { return nil }
            return tens + unit                                  // "treinta y cinco", "veinte y cinco"
        default:
            return nil
        }
    }

    /// Writes the small numbers as digits; returns how many.
    static func writeNumbers(_ tokens: inout [Token], language: String?) -> Int {
        var written = 0
        var index = 0
        while index < tokens.count {
            guard isNumberWord(tokens[index].key) else {
                index += 1
                continue
            }
            // The run of number words here: nothing between them but a space (a comma ends it), and a "y"
            // only inside a Spanish number ("treinta y cinco"; "dos y tres" is two numbers).
            var end = index + 1
            while end < tokens.count, isBlank(tokens[end - 1].trail), isBlank(tokens[end].lead) {
                if isNumberWord(tokens[end].key) {
                    end += 1
                } else if tokens[end].key == "and" || tokens[end].key == "y", bigWords.contains(tokens[end - 1].key),
                          end + 1 < tokens.count, isBlank(tokens[end].trail), isBlank(tokens[end + 1].lead),
                          isNumberWord(tokens[end + 1].key) {
                    end += 2
                } else if tokens[end].key == "y", spanishTens[tokens[end - 1].key] != nil || tokens[end - 1].key == "veinte",
                          end + 1 < tokens.count,
                          isBlank(tokens[end].trail), isBlank(tokens[end + 1].lead),
                          spanishUnits[tokens[end + 1].key] != nil {
                    end += 2
                } else {
                    break
                }
            }
            let run = index..<end
            if let number = value(of: run.map { tokens[$0].key }, language: language), !inSaying(tokens, run),
               !isName(tokens, run), !isOtherLanguage(tokens, run) {
                var token = tokens[run.lowerBound]
                token.core = String(number)
                token.trail = tokens[run.upperBound - 1].trail
                tokens.replaceSubrange(run, with: [token])
                written += 1
                index += 1
            } else {
                index = end
            }
        }
        return written + writeOnes(&tokens)
    }

    /// A capital in mid-sentence ("el profe Diez", "Twenty One Pilots") or all capitals ("DOS"): a name.
    private static func isName(_ tokens: [Token], _ run: Range<Int>) -> Bool {
        let startsSentence = run.lowerBound == 0 || tokens[run.lowerBound - 1].endsSentence
        if !startsSentence, tokens[run.lowerBound].core.first?.isUppercase == true { return true }
        return run.contains { tokens[$0].core.count >= 2 && tokens[$0].core.allSatisfy(\.isUppercase) }
    }

    /// "once" beside English ("once I park") and "ten" before Spanish ("ten cuidado") are the other words.
    private static func isOtherLanguage(_ tokens: [Token], _ run: Range<Int>) -> Bool {
        guard run.count == 1 else { return false }
        let before = run.lowerBound > 0 ? tokens[run.lowerBound - 1].key : ""
        let after = run.upperBound < tokens.count ? tokens[run.upperBound].key : ""
        switch tokens[run.lowerBound].key {
        case "once":
            let afterNext = run.upperBound + 1 < tokens.count ? tokens[run.upperBound + 1].key : ""
            return englishBesideOnce.contains(before) || englishBesideOnce.contains(after)
                || (after == "a" && onceATimes.contains(afterNext))
        case "ten": return spanishAfterTen.contains(after)
        default: return false
        }
    }

    /// "uno" / "una" / "one" in a list or range with digits ("1, 2, 3", "1 o 2", "2 or 1") or after
    /// "capítulo", "salmo", "verse"…: written as 1 too. Returns how many.
    static func writeOnes(_ tokens: inout [Token]) -> Int {
        func isDigits(_ index: Int) -> Bool {
            index >= 0 && index < tokens.count && !tokens[index].core.isEmpty && tokens[index].core.allSatisfy(\.isNumber)
        }
        var written = 0
        for index in tokens.indices where ["one", "uno", "una", "un"].contains(tokens[index].key) {
            let token = tokens[index]
            guard !isName(tokens, index..<(index + 1)) else { continue }
            // After a chapter word or a book only "uno" / "one" ("capítulo una" isn't said; "un" only in a list).
            let before = index > 0 && isBlank(tokens[index - 1].trail) ? tokens[index - 1].key : ""
            let next = index + 1 < tokens.count ? tokens[index + 1].key : ""
            let endsReference = !isBlank(token.trail) || index + 1 == tokens.count || isDigits(index + 1)
                || referenceWords.contains(next)
            let afterNoun = (token.key == "uno" || token.key == "one")
                && (numberNouns.contains(before) || (bibleBooks.contains(before) && endsReference))
            // In a list it's a count, unless it's "the one", "la una", "one of them", "una de ellas".
            let aWord = (index > 0 && oneDeterminers.contains(tokens[index - 1].key))
                || (index + 1 < tokens.count && ["of", "de", "del"].contains(tokens[index + 1].key))
            let listAfter = (token.trail == "," && isDigits(index + 1))
                || (isBlank(token.trail) && index + 2 < tokens.count && listJoinersWithA.contains(tokens[index + 1].key)
                    && isBlank(tokens[index + 1].trail) && isDigits(index + 2))
            let listBefore = (index > 0 && isDigits(index - 1) && tokens[index - 1].trail == ",")
                || (index > 1 && listJoiners.contains(tokens[index - 1].key) && isBlank(tokens[index - 1].trail)
                    && isDigits(index - 2) && isBlank(tokens[index - 2].trail))
            guard afterNoun || (!aWord && (listAfter || listBefore)) else { continue }
            tokens[index].core = "1"
            written += 1
        }
        return written
    }

    /// Nothing, or only marks nobody sees (a text-direction mark, which the keyboard drops when it types).
    static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format || $0.properties.generalCategory == .control }
    }

    /// The run is part of a saying ("pastel de tres leches").
    private static func inSaying(_ tokens: [Token], _ run: Range<Int>) -> Bool {
        sayings.contains { saying in
            saying.indices.contains { offset in
                let start = run.lowerBound - offset
                guard start >= 0, start + saying.count <= tokens.count, start + saying.count >= run.upperBound else {
                    return false
                }
                return saying.indices.allSatisfy { tokens[start + $0].key == saying[$0] }
            }
        }
    }
}
