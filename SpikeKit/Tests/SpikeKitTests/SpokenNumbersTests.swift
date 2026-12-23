import XCTest
@testable import SpikeKit

/// Build 21: small counts as digits. NOT USED BY THE KEYBOARD since build 24; kept with the code.
final class SpokenNumbersTests: XCTestCase {
    private func check(_ input: String, _ expected: String, language: String? = nil, numbers: Int? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        let result = SpokenCleanup.clean(input, language: language)
        XCTAssertEqual(result.text, expected, file: file, line: line)
        if let numbers { XCTAssertEqual(result.numbers, numbers, "numbers", file: file, line: line) }
    }

    func testSmallCountsBecomeDigits() {
        check("Somos tres personas y dos perros.", "Somos 3 personas y 2 perros.", numbers: 2)
        check("They have three kids and two dogs.", "They have 3 kids and 2 dogs.", numbers: 2)
        check("Leemos el Salmo veintitrés.", "Leemos el Salmo 23.", numbers: 1)
        check("Cumple treinta y cinco años.", "Cumple 35 años.", numbers: 1)
        check("Cuarenta y una personas, treinta y un días.", "41 personas, 31 días.", numbers: 2)
        check("It costs twenty-five dollars.", "It costs 25 dollars.", numbers: 1)
        check("We were twenty one people.", "We were 21 people.", numbers: 1)
        check("Los doce apóstoles y los dieciséis capítulos.", "Los 12 apóstoles y los 16 capítulos.", numbers: 2)
        check("¿Tres? Sí, tres.", "¿3? Sí, 3.", numbers: 2)
        check("Dos, tres, cuatro.", "2, 3, 4.", numbers: 3)
        check("Las dos y media.", "Las 2 y media.", numbers: 1)
        check("Dos y tres son cinco.", "2 y 3 son 5.", numbers: 3)
        check("Veintiún días.", "21 días.", numbers: 1)
    }

    func testEverydayWordsStay() {
        check("Uno nunca sabe.", "Uno nunca sabe.", numbers: 0)
        check("Una casa y un perro.", "Una casa y un perro.", numbers: 0)
        check("No one came, just one guy.", "No one came, just one guy.", numbers: 0)
        check("A two-year-old and a two-way street.", "A two-year-old and a two-way street.", numbers: 0)
    }

    func testSayingsStay() {
        check("Un pastel de tres leches.", "Un pastel de tres leches.", numbers: 0)
        check("Está dos que tres.", "Está dos que tres.", numbers: 0)
        check("Lo hizo en un dos por tres.", "Lo hizo en un dos por tres.", numbers: 0)
        check("Vinieron cuatro gatos.", "Vinieron cuatro gatos.", numbers: 0)
        check("Give me a high five!", "Give me a high five!", numbers: 0)
        check("I'm on cloud nine.", "I'm on cloud nine.", numbers: 0)
        check("Tres personas comieron tres leches.", "3 personas comieron tres leches.", numbers: 1)
    }

    func testBigNumbersAndDigitListsAreElevenLabsToWrite() {
        check("En dos mil veinticinco.", "En dos mil veinticinco.", numbers: 0)
        check("Two hundred people.", "Two hundred people.", numbers: 0)
        check("Doscientos tres.", "Doscientos tres.", numbers: 0)
        check("Mi número es cinco cinco cinco.", "Mi número es cinco cinco cinco.", numbers: 0)
        check("Already 10:30 and $25.", "Already 10:30 and $25.", numbers: 0)
        check("uno dos\u{202E} tres", "uno dos\u{202E} tres", numbers: 0)   // a mark nobody sees doesn't split it
    }

    func testTenAndOnceDependOnTheLanguage() {
        check("Ten cuidado.", "Ten cuidado.", language: "es", numbers: 0)
        check("Ten minutes.", "10 minutes.", language: "en", numbers: 1)
        check("Ten minutes.", "Ten minutes.", language: nil, numbers: 0)
        check("I did it once.", "I did it once.", language: "en", numbers: 0)
        check("Llegamos a las once.", "Llegamos a las 11.", language: "es", numbers: 1)
        check("Llegamos a las once.", "Llegamos a las once.", language: nil, numbers: 0)
        check("Ten cuidado.", "Ten cuidado.", language: "spa", numbers: 0)
    }

    private func stays(_ input: String, language: String?, file: StaticString = #filePath, line: UInt = #line) {
        check(input, input, language: language, numbers: 0, file: file, line: line)
    }

    /// From the review of build 21 (2026-12-09).
    func testOneInAListOrAReference() {
        check("One, two, three, go!", "1, 2, 3, go!", language: "en", numbers: 3)
        check("Un, dos, tres.", "1, 2, 3.", language: "es", numbers: 3)
        check("Una o dos veces.", "1 o 2 veces.", language: "es", numbers: 2)
        check("Cuenta de uno a cinco.", "Cuenta de 1 a 5.", language: "es", numbers: 2)
        check("Capítulo uno, capítulo dos.", "Capítulo 1, capítulo 2.", language: "es", numbers: 2)
        check("Leemos Juan uno y Juan dos.", "Leemos Juan 1 y Juan 2.", language: "es", numbers: 2)
        check("Read John one and Romans eight.", "Read John 1 and Romans 8.", language: "en", numbers: 2)
        // …but not one that's a word.
        check("Llegué a las dos a una reunión.", "Llegué a las 2 a una reunión.", language: "es", numbers: 1)
        check("I want the one, two of them work.", "I want the one, 2 of them work.", language: "en", numbers: 1)
        check("Add two to one of them.", "Add 2 to one of them.", language: "en", numbers: 1)
        check("Cada uno trae dos.", "Cada uno trae 2.", language: "es", numbers: 1)
        check("Compré un kilo y dos libras.", "Compré un kilo y 2 libras.", language: "es", numbers: 1)
        stays("Mark one as done.", language: "en")
        // A book that is also a first name: only a reference that ends there (second review, 2026-12-09).
        stays("Le dije a Pedro una cosa.", language: "es")
        stays("Le mandé a Daniel una foto.", language: "es")
        stays("Santiago una vez me dijo que sí.", language: "es")
        stays("Juan uno de estos días viene.", language: "es")
        stays("John one day said no.", language: "en")
        stays("Ask Peter one more time.", language: "en")
        stays("Juan uno nueve.", language: "es")
        check("Juan uno, versículo nueve.", "Juan 1, versículo 9.", language: "es", numbers: 2)
        check("Leemos el Salmo uno.", "Leemos el Salmo 1.", language: "es", numbers: 1)
        check("Chapter one of the book.", "Chapter 1 of the book.", language: "en", numbers: 1)
        check("You're my number one fan.", "You're my number 1 fan.", language: "en", numbers: 1)
    }

    func testBigNumbersStayWhole() {
        check("We drove five miles.", "We drove 5 miles.", language: "en", numbers: 1)
        stays("Miles de personas.", language: "es")
        stays("A hundred and twenty people.", language: "en")
        stays("Two thousand and five.", language: "en")
        check("Veinte y cinco.", "25.", language: "es", numbers: 1)
    }

    func testSpanglish() {
        stays("Ya llegué, once I park I'll call you.", language: "es")
        stays("Once in a while viene.", language: "es")
        stays("Voy al gym once a week.", language: "es")
        check("Abrimos de diez a once.", "Abrimos de 10 a 11.", language: "es", numbers: 2)
        stays("Tell her ten cuidado, okay?", language: "en")
        stays("Okay, ten paciencia.", language: "en")
        stays("I bought quince jam.", language: "en")
        stays("The dos and don'ts.", language: "en")
        check("Tiene dos hermanos y quince primos.", "Tiene 2 hermanos y 15 primos.", language: "es", numbers: 2)
    }

    func testNamesAndMoreSayings() {
        stays("Hablé con el profe Diez.", language: "es")
        stays("I used DOS back then.", language: "en")
        stays("I love Twenty One Pilots.", language: "en")
        stays("Sigue en sus trece.", language: "es")
        stays("No hay dos sin tres.", language: "es")
        stays("No le busques tres pies al gato.", language: "es")
        stays("Lo hizo en dos patadas.", language: "es")
        stays("Cuatro ojos.", language: "es")
        stays("He went the whole nine yards.", language: "en")
    }

    func testWithTheRestOfTheCleanup() {
        check("Eh, somos tres, eh, somos tres personas.", "Somos 3 personas.", numbers: 1)
    }
}
