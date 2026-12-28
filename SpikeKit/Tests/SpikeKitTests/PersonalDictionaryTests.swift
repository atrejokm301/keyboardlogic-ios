import CoreGraphics
import XCTest
@testable import SpikeKit

final class PersonalDictionaryTests: XCTestCase {
    // MARK: - The list

    func testCleaningKeepsAccentsAndCapitals() {
        XCTAssertEqual(PersonalDictionary.clean("  sabés \n"), "sabés")
        XCTAssertEqual(PersonalDictionary.clean("\"Dios  le   bendiga\""), "Dios le bendiga")
        XCTAssertEqual(PersonalDictionary.clean("sabe\u{301}s"), "sabés", "an accent typed as two characters is composed")
        XCTAssertNil(PersonalDictionary.clean("   "))
        XCTAssertNil(PersonalDictionary.clean("123"), "no letter")
        XCTAssertNil(PersonalDictionary.clean(String(repeating: "a", count: 51)), "over ElevenLabs' 50 characters")
        XCTAssertNil(PersonalDictionary.clean("ci\u{0}pote"))
    }

    func testDuplicatesIgnoreCapitalsButNotAccents() {
        var dictionary = PersonalDictionary()
        XCTAssertEqual(dictionary.add("Cipote"), .added)
        XCTAssertEqual(dictionary.add("cipote"), .duplicate)
        XCTAssertEqual(dictionary.add("sabes"), .added)
        XCTAssertEqual(dictionary.add("sabés"), .added, "a different word")
        XCTAssertEqual(dictionary.add("sabe\u{301}s"), .duplicate, "the same word, typed with a combining accent")
        XCTAssertEqual(dictionary.add(""), .invalid)
        XCTAssertEqual(dictionary.entries.map(\.text), ["Cipote", "sabes", "sabés"])
    }

    func testBulkAddCountsWhatHappened() {
        var dictionary = PersonalDictionary()
        dictionary.add("chivo")
        let outcome = dictionary.addMany(["cipote", "Chivo", "cipote", "  ", "pupusa"])
        XCTAssertEqual(outcome.added, 2)
        XCTAssertEqual(outcome.duplicates, 2, "one already there, one twice in the list")
        XCTAssertEqual(outcome.invalid, 1)
        XCTAssertEqual(dictionary.entries.count, 3)
    }

    func testEditAndRemove() {
        var dictionary = PersonalDictionary()
        dictionary.add("cipot", forDictation: true)
        dictionary.add("chivo")
        XCTAssertEqual(dictionary.replace("cipot", with: "cipote"), .added)
        XCTAssertEqual(dictionary.entries.first?.text, "cipote")
        XCTAssertEqual(dictionary.entries.first?.forDictation, true, "the mark stays")
        XCTAssertEqual(dictionary.replace("cipote", with: "Chivo"), .duplicate)
        XCTAssertEqual(dictionary.replace("cipote", with: "Cipote"), .added, "a capital change of the same word is fine")
        XCTAssertTrue(dictionary.remove("CHIVO"))
        XCTAssertFalse(dictionary.contains("chivo"))
        XCTAssertEqual(dictionary.add("chivo"), .added, "can come back after a removal")
    }

    func testDictationMarksKeepElevenLabsLimits() {
        var dictionary = PersonalDictionary()
        let words = (0..<120).map { "palabra\($0)" }
        let outcome = dictionary.addMany(words, forDictation: true)
        XCTAssertEqual(outcome.added, 120)
        XCTAssertEqual(dictionary.dictationCount, 100)
        XCTAssertEqual(outcome.overDictationLimit, 20)
        XCTAssertFalse(dictionary.setForDictation("palabra110", true), "the limit is reached")
        XCTAssertTrue(dictionary.setForDictation("palabra0", false))
        XCTAssertTrue(dictionary.setForDictation("palabra110", true))
        XCTAssertEqual(dictionary.dictationWords.count, 100)

        var long = PersonalDictionary()
        _ = long.addMany((0..<30).map { "palabralarga\($0)" + String(repeating: "x", count: 30) }, forDictation: true)
        XCTAssertLessThanOrEqual(long.dictationCharacters, PersonalDictionary.dictationCharacterLimit)
        XCTAssertLessThan(long.dictationCount, 30, "the 1,000-character total stops it first")
    }

    func testWordsForTyping() {
        var dictionary = PersonalDictionary()
        _ = dictionary.addMany(["Cipote", "Dios le bendiga", "sabés"])
        XCTAssertEqual(dictionary.typingWords, ["Cipote", "sabés"], "a phrase can't be typed as one word")
        XCTAssertEqual(dictionary.protectedWords, ["cipote", "dios", "le", "bendiga", "sabés"])
    }

    func testParseListTakesLinesAndCSVAndSkipsCommentsAndUnsureWords() {
        let text = """
        # Salvadoran words. DRAFT. A "?" at the end: not sure.
        ## Vos
        sos
        tenés

        chiche ?
        > a note
        cipote, chivo;pupusa\tchamba
        "Dios le bendiga"
        """
        XCTAssertEqual(PersonalDictionary.parseList(text),
                       ["sos", "tenés", "cipote", "chivo", "pupusa", "chamba", "\"Dios le bendiga\""])
    }

    func testTheDraftListsLoadWithoutTheUnsureEntries() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../WordLists").standardizedFileURL
        var dictionary = PersonalDictionary()
        var unsure = 0
        for name in ["salvadoreno", "biblia"] {
            let text = try String(contentsOf: folder.appendingPathComponent("\(name).txt"), encoding: .utf8)
            unsure += text.components(separatedBy: .newlines).filter { $0.hasSuffix(" ?") && !$0.hasPrefix("#") }.count
            _ = dictionary.addMany(PersonalDictionary.parseList(text))
        }
        let dictado = try String(contentsOf: folder.appendingPathComponent("dictado.txt"), encoding: .utf8)
        let keyterms = PersonalDictionary.parseList(dictado)
        for term in keyterms { dictionary.setForDictation(term, true) }
        XCTAssertEqual(unsure, 10)
        XCTAssertFalse(dictionary.contains("chiche"))
        XCTAssertTrue(dictionary.contains("sabés"))
        XCTAssertGreaterThan(dictionary.entries.count, 550)
        XCTAssertEqual(dictionary.dictationCount, keyterms.count, "every keyterm is in the lists and fits")
    }

    func testTheWordBeforeTheCursor() {
        XCTAssertEqual(PersonalDictionary.lastWord(in: "le dije al cipote"), "cipote")
        XCTAssertEqual(PersonalDictionary.lastWord(in: "le dije al cipote, "), "cipote")
        XCTAssertEqual(PersonalDictionary.lastWord(in: "¿sabés?"), "sabés")
        XCTAssertNil(PersonalDictionary.lastWord(in: "son las 10 "))
        XCTAssertNil(PersonalDictionary.lastWord(in: ""))
        XCTAssertNil(PersonalDictionary.lastWord(in: nil))
    }

    // MARK: - The file

    func testStoreKeepsChangesFromBothSides() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = DictionaryStore(folder: folder)
        let keyboard = DictionaryStore(folder: folder)
        XCTAssertTrue(app.load().entries.isEmpty, "no file yet: empty")
        try app.update { $0.add("cipote", forDictation: true) }
        try keyboard.update { $0.add("chivo") }
        let both = app.load()
        XCTAssertEqual(both.entries.map(\.text), ["cipote", "chivo"])
        XCTAssertEqual(both.dictationWords, ["cipote"])
        XCTAssertNotNil(app.modificationDate())
    }

    func testAnUnreadableFileIsSetAsideNotOverwritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = DictionaryStore(folder: folder)
        try Data("{ not json".utf8).write(to: store.url)
        XCTAssertTrue(store.load().entries.isEmpty)
        try store.update { $0.add("cipote") }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("words.unreadable-") }, "\(names)")
        XCTAssertEqual(store.load().entries.map(\.text), ["cipote"])
    }

    // MARK: - Typing

    private let metrics = KeyboardMetrics.forSize(.two, width: 440, compactHeight: false)
    private lazy var layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)
    private lazy var keys = LetterKeys(metrics: metrics)

    private func taps(_ word: String) -> [TypedLetter] {
        word.map { character in
            let base = Letters.base(character)
            guard let key = layout.key(id: String(base)) else { return TypedLetter(String(character), origin: .exact) }
            return TypedLetter(String(character), origin: .touch(CGPoint(x: key.frame.midX, y: key.frame.midY)))
        }
    }

    private func corrector(with words: [String]) -> Autocorrector {
        var dictionary = PersonalDictionary()
        _ = dictionary.addMany(words)
        return RealWords.corrector(keys, lexicon: UserLexicon().adding(dictionary))
    }

    func testOwnWordsAreOfferedWhileTyping() {
        let corrector = corrector(with: ["chucho", "Romanos", "Laura"])
        let strip = corrector.strip(for: taps("chuc"), textBefore: "un ", autocorrect: true)
        XCTAssertEqual(strip.slots.middle, "chucho")
        XCTAssertNil(strip.correction, "a completion is offered, never applied")
        let name = corrector.strip(for: taps("Rom"), textBefore: "", autocorrect: true)
        XCTAssertTrue(name.others.contains("Romanos"), "\(name)")
    }

    func testOwnWordsComeBeforeTheDictionarys() {
        var dictionary = PersonalDictionary()
        dictionary.add("chiquimula")
        let corrector = RealWords.corrector(keys, lexicon: UserLexicon().adding(dictionary))
        let strip = corrector.strip(for: taps("chiq"), textBefore: "un ", autocorrect: true)
        XCTAssertEqual(strip.slots.middle, "chiquimula", "\(strip)")
        XCTAssertNotNil(strip.slots.right, "and an everyday word keeps the other place")
    }

    /// With the starter lists loaded, three personal words took the whole bar ("si" showed Silo and
    /// Sion instead of "sí"; "q" showed querés and quizás instead of "que").
    func testWithTheStarterLists_everydayWordsKeepAPlaceInTheBar() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../WordLists").standardizedFileURL
        var dictionary = PersonalDictionary()
        for name in ["salvadoreno", "biblia"] {
            let text = try String(contentsOf: folder.appendingPathComponent("\(name).txt"), encoding: .utf8)
            _ = dictionary.addMany(PersonalDictionary.parseList(text))
        }
        let corrector = RealWords.corrector(keys, lexicon: UserLexicon().adding(dictionary))
        let plain = RealWords.corrector(keys)
        func bar(_ word: String) -> [String] {
            corrector.strip(for: taps(word), textBefore: "y ", autocorrect: true).others
        }
        func without(_ word: String) -> [String] {
            plain.strip(for: taps(word), textBefore: "y ", autocorrect: true).others
        }
        func isOwn(_ word: String) -> Bool { dictionary.contains(word) }
        // A whole everyday word: its accent twin first, then one personal word.
        XCTAssertEqual(bar("si").first, "sí", "\(bar("si"))")
        XCTAssertEqual(bar("el").first, "él", "\(bar("el"))")
        XCTAssertEqual(bar("si").filter(isOwn).count, 1, "\(bar("si"))")
        // Half-typed: one personal word first, then the word the bar showed first without the
        // lists.
        for word in ["q", "t", "man", "sab", "pr", "tom", "hol"] {
            let with = bar(word), before = without(word)
            XCTAssertEqual(with.count, 2, word)
            XCTAssertEqual(with.filter(isOwn).count, 1, "\(word): \(with)")
            XCTAssertTrue(with.contains(before[0]) || isOwn(before[0]), "\(word): \(with) lost \(before)")
        }
        XCTAssertEqual(bar("sab").first, "sabés")
        // After a whole word with no twin, the everyday longer word keeps the first place and the personal
        // one is second.
        let after = bar("la")
        XCTAssertEqual(after.first, "las", "\(after)")
        XCTAssertEqual(after.count, 2)
        XCTAssertTrue(after.count == 2 && isOwn(after[1]), "\(after)")
    }

    func testOwnWordsAreNeverCorrectedAway() {
        let with = corrector(with: ["Dulcinea", "chucho", "Dios le bendiga"])
        for word in ["dulcinea", "chucho", "bendiga"] {
            XCTAssertNil(with.strip(for: taps(word), textBefore: "le dije ", autocorrect: true).correction, word)
        }
    }

    func testANearMissOfAnOwnWordIsFixed() {
        let corrector = corrector(with: ["chucho"])
        // One tap on a neighbouring key: x for c.
        let strip = corrector.strip(for: taps("chuxho"), textBefore: "un ", autocorrect: true)
        XCTAssertEqual(strip.correction, "chucho", "\(strip)")
        XCTAssertNil(corrector.strip(for: taps("chicho"), textBefore: "un ", autocorrect: true).correction, "a word of its own")
    }

    /// Beta 54 (until then such a word was only offered).
    func testAnOwnWordThatOnlyAddsAccentsIsPutIn() {
        let corrector = corrector(with: ["púchica", "Jehová"])
        XCTAssertEqual(corrector.strip(for: taps("jehova"), textBefore: "", autocorrect: true).correction, "Jehová")
        XCTAssertNil(corrector.strip(for: taps("puchica"), textBefore: "", autocorrect: true).correction, "a word without it too: offered")
    }

    /// (Independent review, 2026-12-26: with the user's vos forms and Bible names in it, the personal dictionary turned "mi mama
    /// anda" into "andá".)
    func testOwnWordsNeverTakeAnEverydayWordsPlace() {
        let own = corrector(with: ["andá", "tomá", "mirá", "buscá", "preocupés", "creés", "Números", "Harán", "Tomás", "Caná", "Simón"])
        for level in [CorrectionLevel.standard, .aggressive] {
            var own = own
            own.rules = level.rules
            for (word, before) in [("anda", "mi mamá "), ("toma", "el "), ("mira", "que "), ("busca", ""), ("preocupes", "no te "), ("crees", "tu "),
                                   ("tomas", "que "), ("simon", "")] {
                XCTAssertNil(own.strip(for: taps(word), textBefore: before, autocorrect: true).correction, "\(level): \(before)\(word)")
            }
            XCTAssertEqual(own.strip(for: taps("numeros"), textBefore: "los ", autocorrect: true).correction, "números")
            XCTAssertEqual(own.strip(for: taps("haran"), textBefore: "ellos ", autocorrect: true).correction, "harán")
        }
    }

    // MARK: - After the review of 2026-12-07

    func testTheAddButtonNeverTakesAFragmentOrASentenceStartCapital() {
        XCTAssertNil(PersonalDictionary.wordToAdd(before: "le dije al cipo", after: "te que"), "the cursor is inside the word")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "le dije al cipote", after: " que"), "cipote")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "le dije al cipote ", after: "que"), "cipote",
                       "the cursor is between two words")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "Cipote"), "cipote", "only the sentence start made it a capital")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "Ya vine. Cipote, "), "cipote")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "¿Cipote"), "cipote")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "le dije a Laura"), "Laura", "a capital typed mid-sentence stays")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "McDonald"), "McDonald", "more than a sentence-start capital")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "USA"), "USA")
        XCTAssertNil(PersonalDictionary.wordToAdd(before: "son las 10 "))
        XCTAssertNil(PersonalDictionary.wordToAdd(before: nil))
    }

    /// Second review, 2026-12-07.
    func testTheAddButtonLeavesQuoteMarksOut() {
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "dijo 'cipote'"), "cipote")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "dijo ‘cipote’"), "cipote")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "dijo \"cipote'"), "cipote")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "vamos pa'"), "pa'", "its own apostrophe stays")
        XCTAssertEqual(PersonalDictionary.wordToAdd(before: "y'all"), "y'all")
        XCTAssertNil(PersonalDictionary.wordToAdd(before: "dijo ''"))
    }

    func testEverySlipOfAnOwnWordIsStillFound() {
        // The quick check by length and letters must never rule out what one or two slips give.
        let corrector = corrector(with: ["chucho", "cipote", "bayunco", "Laura", "púchica", "chivo", "vergón"])
        let slips: [(typed: String, meant: String)] = [
            ("chuxho", "chucho"),      // a neighbouring key
            ("cipoet", "cipote"),      // two letters swapped
            ("cipte", "cipote"),       // a letter missing
            ("cipoote", "cipote"),     // a letter doubled
            ("cupite", "cipote"),      // two neighbouring keys
            ("bayinco", "bayunco"),
            ("laira", "Laura"),
            ("puchics", "púchica"),    // the accent skipped and a neighbouring key
            ("chibo", "chivo"),
            ("vergom", "vergón"),
        ]
        for slip in slips {
            let strip = corrector.strip(for: taps(slip.typed), textBefore: "un ", autocorrect: true)
            let offered = [strip.correction].compactMap { $0 } + strip.others
            XCTAssertTrue(offered.contains(slip.meant), "\(slip.typed): \(strip)")
        }
    }

    /// Words built from Spanish-like syllables, so they share letters the way real words do.
    private func madeUpWords(_ count: Int) -> [String] {
        var seed: UInt64 = 42
        func next(_ below: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(below))
        }
        let consonants = ["b", "c", "ch", "d", "f", "g", "j", "l", "ll", "m", "n", "ñ", "p", "qu", "r", "s", "t", "v", "y", "z",
                          "br", "tr", "pr", "cr", "gr", "bl", "pl"]
        let vowels = ["a", "a", "e", "e", "o", "o", "i", "u", "á", "é", "í", "ó", "ia", "ue", "io"]
        let endings = ["", "", "", "s", "n", "r", "l"]
        var words: Set<String> = []
        while words.count < count {
            var word = ""
            for _ in 0..<(2 + next(3)) { word += consonants[next(consonants.count)] + vowels[next(vowels.count)] }
            words.insert(word + endings[next(endings.count)])
        }
        return words.sorted()
    }

    func testTypingStaysFastWithAFullDictionary() {
        // 5,000 own words, the most the dictionary takes. Scoring each one against every keystroke took
        // 15 ms on average and up to 84 (review, Release build): ruled out by length and letters first,
        // few are left to score. (With a small dictionary beside them: the walk over the whole one is timed in the Release build,
        // by the typing bench.)
        var dictionary = PersonalDictionary()
        XCTAssertEqual(dictionary.addMany(madeUpWords(PersonalDictionary.maxEntries)).added, PersonalDictionary.maxEntries)
        let corrector = Autocorrector(dictionary: RealWords.small(spanish: ["quiero": 180, "trabajando": 150]), keys: keys, lexicon: UserLexicon().adding(dictionary))
        let typed = ["chicho", "bayunco", "qiero", "puchica", "vergon", "cipotw", "trabajandp", "llegamoz"].map(taps)
        var worst = 0.0, total = 0.0, strips = 0
        for _ in 0..<3 {
            for word in typed {
                for length in 1...word.count {
                    let start = Date()
                    _ = corrector.strip(for: Array(word.prefix(length)), textBefore: "un ", autocorrect: true)
                    let took = Date().timeIntervalSince(start) * 1000
                    worst = max(worst, took)
                    total += took
                    strips += 1
                }
            }
        }
        let mean = total / Double(strips)
        print(String(format: "full dictionary: %.2f ms a keystroke on average, %.2f at worst (%d keystrokes)",
                     mean, worst, strips))
        XCTAssertLessThan(mean, 8, "ms a keystroke, in a debug build")
    }

    func testACapitalisedEntryThatIsAlsoAnEverydayWordFollowsWhatWasTyped() {
        let corrector = corrector(with: ["Hechos", "Reyes", "Jehová"])
        // Typed in lowercase in mid-sentence: the everyday word, and no capital put in.
        XCTAssertEqual(corrector.strip(for: taps("hech"), textBefore: "los ", autocorrect: true).slots.middle, "hechos")
        XCTAssertEqual(corrector.strip(for: taps("hechoz"), textBefore: "los ", autocorrect: true).correction, "hechos")
        // Typed with a capital: the book.
        XCTAssertEqual(corrector.strip(for: taps("Hech"), textBefore: "en ", autocorrect: true).slots.middle, "Hechos")
        // A name that only exists with its capital keeps it.
        XCTAssertEqual(corrector.strip(for: taps("jeho"), textBefore: "a ", autocorrect: true).slots.middle, "Jehová")
    }

    func testAnOwnWordIsNeverTurnedIntoAContraction() {
        XCTAssertEqual(corrector(with: []).strip(for: taps("yall"), textBefore: "hey ", autocorrect: true).correction, "y'all")
        XCTAssertNil(corrector(with: ["yall"]).strip(for: taps("yall"), textBefore: "hey ", autocorrect: true).correction)
    }

    func testTheStoreSaysWhenAFileCantBeRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DictionaryStore(folder: folder)
        XCTAssertFalse(store.isUnreadable(), "no file isn't an unreadable file")
        XCTAssertEqual(store.setAsideCount(), 0)
        try store.update { $0.add("chucho") }
        XCTAssertFalse(store.isUnreadable())
        try Data("{ not json".utf8).write(to: store.url)
        XCTAssertTrue(store.isUnreadable())
        XCTAssertEqual(store.setAsideCount(), 0, "set aside only when the next change needs the place")
        try store.update { $0.add("cipote") }
        XCTAssertFalse(store.isUnreadable())
        XCTAssertEqual(store.setAsideCount(), 1)
    }

    func testAPickedFilesTextIsReadHoweverItWasSaved() {
        let list = "cipote\npúchica\nñoño"
        XCTAssertEqual(PersonalDictionary.text(fromFile: Data(list.utf8)), list)
        XCTAssertEqual(PersonalDictionary.text(fromFile: Data([0xEF, 0xBB, 0xBF]) + Data(list.utf8)), list, "UTF-8 with its mark")
        XCTAssertEqual(PersonalDictionary.text(fromFile: list.data(using: .utf16)!), list, "Excel's Unicode Text")
        XCTAssertEqual(PersonalDictionary.text(fromFile: list.data(using: .windowsCP1252)!), list, "Excel's plain CSV")
        XCTAssertEqual(PersonalDictionary.parseList(PersonalDictionary.text(fromFile: list.data(using: .utf16)!) ?? ""),
                       ["cipote", "púchica", "ñoño"])
        XCTAssertEqual(PersonalDictionary.text(fromFile: Data([0xFE, 0xFF]) + list.data(using: .utf16BigEndian)!), list,
                       "UTF-16 the other way round")
        XCTAssertNil(PersonalDictionary.text(fromFile: Data([0x00, 0x81, 0x8D, 0x90, 0xFF, 0x9D])), "not text at all")
    }

    /// Second review: an old Mac file reads as Windows text with wrong accents, so the app says it guessed.
    func testAFileThatIsNotUnicodeIsAGuess() {
        let list = "cipote\npúchica\nñoño"
        XCTAssertFalse(PersonalDictionary.isGuessedText(Data(list.utf8)))
        XCTAssertFalse(PersonalDictionary.isGuessedText(Data("cipote\nchivo".utf8)), "plain letters are UTF-8 too")
        XCTAssertFalse(PersonalDictionary.isGuessedText(list.data(using: .utf16)!))
        XCTAssertTrue(PersonalDictionary.isGuessedText(list.data(using: .windowsCP1252)!))
        let oldMac = list.data(using: .macOSRoman)!
        XCTAssertTrue(PersonalDictionary.isGuessedText(oldMac))
        XCTAssertNotEqual(PersonalDictionary.text(fromFile: oldMac), list, "its accents come out wrong, hence the warning")
    }

    func testTheWorkedOutWordsMatchTheDictionary() {
        var dictionary = PersonalDictionary()
        _ = dictionary.addMany(["Jehová", "Dios le bendiga", "x-ray", "McDonald", "ñoño"])
        let own = OwnWords(dictionary)
        XCTAssertEqual(own.words.map(\.text), ["Jehová", "x-ray", "McDonald", "ñoño"], "a phrase can't be typed as one word")
        XCTAssertEqual(own.protected, ["jehová", "dios", "le", "bendiga", "x-ray", "mcdonald", "ñoño"])
        XCTAssertEqual(own.words[0].folded, "jehova")
        XCTAssertTrue(own.words[0].onlyFirstCapital)
        XCTAssertFalse(own.words[2].onlyFirstCapital)
        XCTAssertTrue(own.words[1].hasHyphen)
        // One bit a letter, whatever its accent or capital; anything else shares one bit.
        XCTAssertEqual(OwnWords.letterBits("jehova"), OwnWords.letterBits(Autocorrector.fold("JEHOVÁ")))
        XCTAssertEqual(OwnWords.letterBits("aab").nonzeroBitCount, 2)
        XCTAssertEqual(OwnWords.letterBits("a-1'").nonzeroBitCount, 2)
    }
}
