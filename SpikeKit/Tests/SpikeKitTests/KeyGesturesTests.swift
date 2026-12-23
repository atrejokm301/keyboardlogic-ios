import XCTest
@testable import SpikeKit

/// Build 32: the space bar's cursor pad and delete's slide to take whole words away.
final class KeyGesturesTests: XCTestCase {
    // MARK: Words for delete's slide

    func testLastWordTakesTheWordWithTheSpacesAndPunctuationAfterIt() {
        XCTAssertEqual(WordDelete.lastWordLength(in: "Cristo vive"), 4)            // "vive"
        XCTAssertEqual(WordDelete.lastWordLength(in: "Cristo vive "), 5)           // "vive "
        XCTAssertEqual(WordDelete.lastWordLength(in: "Cristo vive, amén."), 5)     // "amén."
        XCTAssertEqual(WordDelete.lastWordLength(in: "Cristo vive, "), 6)          // "vive, "
        XCTAssertEqual(WordDelete.lastWordLength(in: "¿Cómo estás?"), 6)           // "estás?"
        XCTAssertEqual(WordDelete.lastWordLength(in: "¿Cómo"), 4)                  // "Cómo"; the "¿" is the next step
        XCTAssertEqual(WordDelete.lastWordLength(in: "I don't"), 5)                // apostrophes are part of words
        XCTAssertEqual(WordDelete.lastWordLength(in: "Juan 3:16"), 2)              // "16", then ":" goes with "3"
        XCTAssertEqual(WordDelete.lastWordLength(in: "Juan 3:"), 2)                // "3:"
    }

    func testLineBreaksAreAStepOfTheirOwn() {
        XCTAssertEqual(WordDelete.lastWordLength(in: "hola\n"), 1)
        XCTAssertEqual(WordDelete.lastWordLength(in: "hola.\n  "), 3)              // the spaces and the line break
        XCTAssertEqual(WordDelete.lastWordLength(in: "hola\nmundo"), 5)            // the word stops at the line break
    }

    func testEmojiGoAsOneRunAndTheWholeTextCanGo() {
        XCTAssertEqual(WordDelete.lastWordLength(in: "jaja 😂😂"), 2)
        XCTAssertEqual(WordDelete.lastWordLength(in: "familia 👨‍👩‍👧"), 1)        // one character, however it's made
        XCTAssertEqual(WordDelete.lastWordLength(in: "hola"), 4)
        XCTAssertEqual(WordDelete.lastWordLength(in: "  "), 2)
        XCTAssertEqual(WordDelete.lastWordLength(in: "..."), 3)
        XCTAssertEqual(WordDelete.lastWordLength(in: ""), 0)
    }

    func testTakingWordsOneAfterAnotherEmptiesASentence() {
        var text = "Cristo vive, amén."
        var taken: [String] = []
        while !text.isEmpty {
            let count = WordDelete.lastWordLength(in: text)
            XCTAssertGreaterThan(count, 0)
            taken.append(String(text.suffix(count)))
            text.removeLast(count)
        }
        XCTAssertEqual(taken, ["amén.", "vive, ", "Cristo "])
        XCTAssertEqual(taken.reversed().joined(), "Cristo vive, amén.")   // put back in reverse order: the same text
    }

    func testReplayingAPresssEditsGivesTheTextBeforeTheCursor() {
        XCTAssertEqual(WordDelete.replay([.deleteBackward(1)], on: "vive"), "viv")
        // Delete undoing a correction: "the " back to "teh".
        XCTAssertEqual(WordDelete.replay([.deleteBackward(1), .deleteBackward(3), .insert("teh")], on: "I saw the "), "I saw teh")
        XCTAssertNil(WordDelete.replay([.deleteBackward(2)], on: "a"))
        XCTAssertEqual(WordDelete.replay([], on: "uno"), "uno")
    }

    // MARK: How far delete's finger slides

    func testSlideStartsAfterAShortSlideThenAWordPerStep() {
        let pitch = 40.0   // 0.45 × 40 = 18 pt to start, then 32 pt a word
        XCTAssertEqual(WordDelete.words(slidLeft: 0, pitch: pitch, now: 0), 0)
        XCTAssertEqual(WordDelete.words(slidLeft: 17, pitch: pitch, now: 0), 0)
        XCTAssertEqual(WordDelete.words(slidLeft: 18, pitch: pitch, now: 0), 1)
        XCTAssertEqual(WordDelete.words(slidLeft: 49, pitch: pitch, now: 1), 1)
        XCTAssertEqual(WordDelete.words(slidLeft: 50, pitch: pitch, now: 1), 2)
        XCTAssertEqual(WordDelete.words(slidLeft: 18 + 32 * 4, pitch: pitch, now: 0), 5)   // a fast slide jumps
        XCTAssertEqual(WordDelete.words(slidLeft: -30, pitch: pitch, now: 3), 0)            // back right of the key
    }

    func testSmallKeysStillNeedFourteenPointsToStart() {
        XCTAssertEqual(WordDelete.words(slidLeft: 13, pitch: 20, now: 0), 0)
        XCTAssertEqual(WordDelete.words(slidLeft: 14, pitch: 20, now: 0), 1)
    }

    func testAFingerRestingOnAStepDoesNotFlicker() {
        let pitch = 40.0
        // Two words start at 50 pt; back to one only below 46.
        XCTAssertEqual(WordDelete.words(slidLeft: 48, pitch: pitch, now: 2), 2)
        XCTAssertEqual(WordDelete.words(slidLeft: 46, pitch: pitch, now: 2), 2)
        XCTAssertEqual(WordDelete.words(slidLeft: 45.9, pitch: pitch, now: 2), 1)
        XCTAssertEqual(WordDelete.words(slidLeft: 48, pitch: pitch, now: 1), 1)
        XCTAssertEqual(WordDelete.words(slidLeft: 15, pitch: pitch, now: 1), 1)              // the first one too
        XCTAssertEqual(WordDelete.words(slidLeft: 13.9, pitch: pitch, now: 1), 0)
    }

    // MARK: The space bar's cursor pad

    func testSlowTravelMovesACharacterEveryNinePoints() {
        var drag = CursorDrag(x: 100, time: 0)
        var moved = 0
        // 1 pt every 20 ms (50 pt/s): slow, no gain. 37 pt left: 4 characters, a ninth of one left over.
        for step in 1...37 { moved += drag.move(toX: 100 - Double(step), at: Double(step) * 0.02) }
        XCTAssertEqual(moved, -4)
        // Back right 19 pt: the ninth left over to the left is dropped, so 2 characters back at once.
        for step in 1...19 { moved += drag.move(toX: 63 + Double(step), at: 0.74 + Double(step) * 0.02) }
        XCTAssertEqual(moved, -2)
        // At the end of the text the caller drops what's left over: travel past it doesn't build up.
        drag.dropRemainder()
        for step in 1...8 { moved += drag.move(toX: 82 + Double(step), at: 1.12 + Double(step) * 0.02) }
        XCTAssertEqual(moved, -2)   // 8 pt: not a character yet
        moved += drag.move(toX: 91.5, at: 1.30)
        XCTAssertEqual(moved, -1)   // 9.5 pt: one
    }

    func testFastTravelMovesFurther() {
        var slow = CursorDrag(x: 0, time: 0), fast = CursorDrag(x: 0, time: 0)
        var slowMoved = 0, fastMoved = 0
        for step in 1...20 {
            slowMoved += slow.move(toX: Double(step) * 6, at: Double(step) * 0.06)     // 100 pt/s
            fastMoved += fast.move(toX: Double(step) * 6, at: Double(step) * 0.005)    // 1200 pt/s
        }
        XCTAssertEqual(slowMoved, 13)                   // 120 pt / 9
        XCTAssertGreaterThanOrEqual(fastMoved, 28)      // nearly ×2.5 once the speed is seen
        XCTAssertEqual(CursorDrag.gain(speed: 100), 1)
        XCTAssertEqual(CursorDrag.gain(speed: 900), 2.5)
        XCTAssertEqual(CursorDrag.gain(speed: 5000), 2.5)
    }

    func testMovesStayInsideTheTextTheFieldShows() {
        XCTAssertEqual(CursorDrag.clamp(-5, before: "ab", after: nil), -2)
        XCTAssertEqual(CursorDrag.clamp(-5, before: "", after: "x"), -1)     // maybe a paragraph's start: one step
        XCTAssertEqual(CursorDrag.clamp(4, before: "ab", after: ""), 1)
        XCTAssertEqual(CursorDrag.clamp(3, before: "ab", after: "x😀"), 2)
        XCTAssertEqual(CursorDrag.clamp(3, before: nil, after: nil), 3)       // a field that says nothing: up to it
        XCTAssertEqual(CursorDrag.clamp(-3, before: nil, after: ""), -3)
    }

    // MARK: Taking the held space back

    func testAPlainSpaceIsTakenBack() {
        let typed = TypedOnTouch(text: " ", before: "Cristo", edits: [.insert(" ")], editCount: 1, field: nil)
        XCTAssertEqual(typed.undo, [.deleteBackward(1)])
        var session = ComposingSession()
        XCTAssertEqual(session.takeBackAll(typed, editCount: 1, field: nil, textBefore: "Cristo "), [.deleteBackward(1)])
    }

    func testADoubleSpacePeriodGoesBackToTheFirstSpace() {
        // "vive " + space: the first space became ". ".
        let typed = TypedOnTouch(text: " ", before: "vive ", edits: [.deleteBackward(1), .insert(". ")], editCount: 3, field: nil)
        XCTAssertEqual(typed.undo, [.deleteBackward(2), .insert(" ")])
        var session = ComposingSession()
        XCTAssertEqual(session.takeBackAll(typed, editCount: 3, field: nil, textBefore: "vive. "), [.deleteBackward(2), .insert(" ")])
    }

    func testACorrectionTheSpaceMadeGoesBackToWhatWasTyped() {
        let typed = TypedOnTouch(text: " ", before: "I saw teh", edits: [.deleteBackward(3), .insert("the"), .insert(" ")],
                                 editCount: 9, field: nil)
        XCTAssertEqual(typed.undo, [.deleteBackward(1), .deleteBackward(3), .insert("teh")])
        var after = "I saw the "
        for edit in typed.undo ?? [] {
            switch edit {
            case .insert(let text): after += text
            case .deleteBackward(let count): after.removeLast(count)
            }
        }
        XCTAssertEqual(after, "I saw teh")
    }

    func testTheCorrectionAsTheKeyboardMakesItGoesBack() {
        // The keyboard deletes one character at a time (`deleteBackwardOnce`), so that's how a key's edits read.
        let typed = TypedOnTouch(text: " ", before: "I saw teh",
                                 edits: [.deleteBackward(1), .deleteBackward(1), .deleteBackward(1), .insert("the"), .insert(" ")],
                                 editCount: 9, field: nil)
        var session = ComposingSession()
        let undo = session.takeBackAll(typed, editCount: 9, field: nil, textBefore: "I saw the ")
        XCTAssertEqual(undo, [.deleteBackward(1), .deleteBackward(3), .insert("t"), .insert("e"), .insert("h")])
        var after = "I saw the "
        for edit in undo {
            switch edit {
            case .insert(let text): after += text
            case .deleteBackward(let count): after.removeLast(count)
            }
        }
        XCTAssertEqual(after, "I saw teh")
    }

    func testNothingIsTakenBackOnceTheFieldChanged() {
        let typed = TypedOnTouch(text: " ", before: "Cristo", edits: [.insert(" ")], editCount: 1, field: nil)
        var session = ComposingSession()
        XCTAssertEqual(session.takeBackAll(typed, editCount: 2, field: nil, textBefore: "Cristo "), [])   // another edit
        XCTAssertEqual(session.takeBackAll(typed, editCount: 1, field: nil, textBefore: "Cristo"), [])    // the space isn't there
        XCTAssertEqual(session.takeBackAll(typed, editCount: 1, field: UUID(), textBefore: "Cristo "), []) // another field
    }

    func testAnUnknownDeleteCanNotBeUndone() {
        // The field showed no text, so what the delete removed isn't known.
        let typed = TypedOnTouch(text: " ", before: nil, edits: [.deleteBackward(1), .insert(". ")], editCount: 1, field: nil)
        XCTAssertNil(typed.undo)
    }

    // MARK: Build 33: the slide's looks

    func testSlideProgressFillsTowardTheNextWord() {
        let pitch = 44.0
        let first = WordDelete.boundary(1, pitch: pitch), second = WordDelete.boundary(2, pitch: pitch)
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: 0, words: 0, pitch: pitch), 0)
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: first / 2, words: 0, pitch: pitch), 0.5, accuracy: 1e-9)
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: first, words: 1, pitch: pitch), 0, accuracy: 1e-9)
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: (first + second) / 2, words: 1, pitch: pitch), 0.5, accuracy: 1e-9)
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: -30, words: 0, pitch: pitch), 0, "slid right of where it landed")
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: 5 * second, words: 1, pitch: pitch), 1, "never past full")
        // Within the hysteresis after turning back, the count still says 1: the ring shows empty, not negative.
        XCTAssertEqual(DeleteSlideLook.progress(slidLeft: first - 2, words: 1, pitch: pitch), 0)
    }

    func testEveryLookHasItsOwnNameAndSavesByName() {
        let looks = DeleteSlideLook.allCases
        XCTAssertEqual(looks.count, 14)
        XCTAssertEqual(Set(looks.map(\.title)).count, looks.count)
        XCTAssertEqual(looks.first, .tint, "build 32's look stays first (the default)")
        for look in looks { XCTAssertEqual(DeleteSlideLook(rawValue: look.rawValue), look) }
        XCTAssertNil(DeleteSlideLook(rawValue: "halo"), "a look dropped in round 3 falls back to the default")
    }
}
