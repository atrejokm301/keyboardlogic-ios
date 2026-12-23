import XCTest
@testable import SpikeKit

final class FieldTextTests: XCTestCase {
    func test_typingLandsBeforeTheCursor() {
        var text = FieldText(before: "Hola ", after: " amigo")
        text.insert("mi")
        XCTAssertEqual(text, FieldText(before: "Hola mi", after: " amigo"))
    }

    func test_typingInAnEmptyField_startsItsText() {
        var text = FieldText()
        text.insert("a")
        XCTAssertEqual(text.before, "a")
        XCTAssertNil(text.after)
    }

    func test_typingReplacesASelection() {
        var text = FieldText(before: "un ", after: "", selected: "perro")
        text.insert("gato")
        XCTAssertEqual(text, FieldText(before: "un gato", after: ""))
    }

    func test_deleteTakesOneCharacter_orTheSelection_orNothing() {
        var text = FieldText(before: "sí 👨‍👩‍👧", after: nil)
        text.deleteBackward()
        XCTAssertEqual(text.before, "sí ", "an emoji is one character")
        text.selected = "todo"
        text.deleteBackward()
        XCTAssertEqual(text, FieldText(before: "sí "), "only the selection goes")
        var empty = FieldText(before: "")
        empty.deleteBackward()
        XCTAssertEqual(empty.before, "")
        var unknown = FieldText()
        unknown.deleteBackward()
        XCTAssertEqual(unknown, FieldText(), "nothing known: nothing made up")
    }

    func test_theCursorMovesAsFarAsTheTextKnownGoes() {
        var text = FieldText(before: "casa", after: " azul")
        text.move(by: -2)
        XCTAssertEqual(text, FieldText(before: "ca", after: "sa azul"))
        text.move(by: 4)
        XCTAssertEqual(text, FieldText(before: "casa a", after: "zul"))
        text.move(by: 99)
        XCTAssertEqual(text, FieldText(before: "casa azul", after: ""))
        text.move(by: 0)
        XCTAssertEqual(text, FieldText(before: "casa azul", after: ""))
    }
}
