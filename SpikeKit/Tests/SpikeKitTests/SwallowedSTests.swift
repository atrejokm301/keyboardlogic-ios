import XCTest
@testable import SpikeKit

/// "Los cipotes" heard as "los hipotes" (beta 31).
final class SwallowedSTests: XCTestCase {
    private let words = HintWords([.init(["cipotes", "cipota", "semita", "sorbete", "pupusas", "Zoar", "Soar"], push: 6)])
    private func restored(_ text: String, real: Set<String> = []) -> String {
        SwallowedS.restore(text, words: words, isReal: { real.contains($0.lowercased()) }).text
    }

    func test_bringsBackTheFirstLetter_afterAWordEndingInS() {
        XCTAssertEqual(restored("andá a traer a los hipotes y nos vemos"), "andá a traer a los cipotes y nos vemos")
        XCTAssertEqual(restored("Esos hipotes, vos."), "Esos cipotes, vos.")
        XCTAssertEqual(restored("mis ipotes"), "mis cipotes")
        XCTAssertEqual(restored("dos orbete"), "dos sorbete")
    }

    func test_leavesEverythingElse() {
        XCTAssertEqual(restored("el hipotes"), "el hipotes", "no s before it")
        XCTAssertEqual(restored("los, hipotes"), "los, hipotes", "a stop between them")
        XCTAssertEqual(restored("los hijos", real: ["hijos"]), "los hijos")
        XCTAssertEqual(restored("los hipotes", real: ["hipotes"]), "los hipotes", "a real word is never touched")
        XCTAssertEqual(restored("los cipotes"), "los cipotes")
        XCTAssertEqual(restored("las hupusas"), "las hupusas", "only a swallowed s")
        XCTAssertEqual(restored("las hoar"), "las hoar", "two words fit: neither")
        XCTAssertEqual(restored("his hat is blue"), "his hat is blue")
        XCTAssertEqual(restored("Los Hipotes"), "Los Hipotes", "a capital: a name")
        for text in ["", " ", "los", "los  hola ", "¿los “hipo”?"] { XCTAssertEqual(restored(text), text) }
    }

    func test_countsTheChanges() {
        let result = SwallowedS.restore("los hipotes y las hipota", words: words, isReal: { _ in false })
        XCTAssertEqual(result, .init(text: "los cipotes y las cipota", changes: 2))
    }
}
