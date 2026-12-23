import CoreGraphics
import XCTest
@testable import SpikeKit

/// The word being typed, corrections, undo and suggestion taps, against a pretend text field.
final class ComposingSessionTests: XCTestCase {
    /// A text field: text before the cursor, changed only by edits.
    private struct Field {
        var text = ""

        mutating func apply(_ edits: [TextEdit]) {
            for edit in edits {
                switch edit {
                case .deleteBackward(let count): text = String(text.dropLast(count))
                case .insert(let string): text += string
                }
            }
        }
    }

    private var session = ComposingSession()
    private var field = Field()

    private func type(_ word: String) {
        for character in word {
            session.sync(textBefore: field.text)
            field.text.append(character)
            session.typed(TypedLetter(String(character), origin: .unknown))
        }
    }

    private func separator(_ text: String = " ", correction: String?) {
        session.sync(textBefore: field.text)
        field.apply(session.separator(text, correction: correction, textBefore: field.text))
    }

    private func delete(isRepeat: Bool = false) {
        session.sync(textBefore: field.text)
        field.apply(session.delete(isRepeat: isRepeat, textBefore: field.text))
    }

    func test_aCorrection_replacesTheWord_thenTheSeparator() {
        type("teh")
        separator(correction: "the")
        XCTAssertEqual(field.text, "the ")
        XCTAssertTrue(session.canUndoCorrection)
        XCTAssertEqual(session.word, "")
    }

    func test_noCorrection_justTheSeparator() {
        type("hola")
        separator(".", correction: nil)
        XCTAssertEqual(field.text, "hola.")
        XCTAssertFalse(session.canUndoCorrection)
        type("x")
        separator(correction: "x")
        XCTAssertEqual(field.text, "hola.x ", "a correction equal to the word changes nothing")
    }

    func test_delete_rightAfterACorrection_putsTheTypedWordBack_once() {
        field.text = "ya "
        type("teh")
        separator(correction: "the")
        delete()
        XCTAssertEqual(field.text, "ya teh")
        XCTAssertEqual(session.word, "teh", "the typed word is being typed again")
        XCTAssertTrue(session.rejected.contains("teh"))
        delete()
        XCTAssertEqual(field.text, "ya te", "the second delete is a plain delete")
    }

    func test_heldDelete_neverUndoes() {
        type("teh")
        separator(correction: "the")
        delete(isRepeat: true)
        XCTAssertEqual(field.text, "the")
        XCTAssertFalse(session.canUndoCorrection)
    }

    func test_anyOtherKey_endsTheChanceToUndo() {
        type("teh")
        separator(correction: "the")
        type("a")
        XCTAssertFalse(session.canUndoCorrection)
        delete()
        XCTAssertEqual(field.text, "the ")
    }

    func test_undo_onlyIfTheFieldStillShowsTheCorrection() {
        type("teh")
        separator(correction: "the")
        field.text += "!"          // something else changed the text
        delete()
        XCTAssertEqual(field.text, "the ", "plain delete: the correction is no longer right before the cursor")
    }

    func test_aSecondSpace_afterACorrection_isNotUndoable() {
        type("teh")
        separator(correction: "the")
        session.endWord()         // the keyboard turned two spaces into a period
        field.text = "the. "
        delete()
        XCTAssertEqual(field.text, "the.")
    }

    func test_nothingIsReplaced_whenTheFieldDoesNotShowTheWord() {
        type("teh")
        let edits = session.separator(" ", correction: "the", textBefore: "something else")
        XCTAssertEqual(edits, [.insert(" ")])
        XCTAssertFalse(session.canUndoCorrection)
        type("teh")
        XCTAssertEqual(session.separator(" ", correction: "the", textBefore: nil), [.insert(" ")])
    }

    func test_sync_takesTheWordFromTheField_whenTheCursorMoved() {
        type("hola")
        session.sync(textBefore: "otra cosa")
        XCTAssertEqual(session.word, "cosa")
        XCTAssertEqual(session.letters.first?.origin, .unknown)
        session.sync(textBefore: "otra cosa ")
        XCTAssertEqual(session.word, "")
        session.sync(textBefore: nil)
        XCTAssertEqual(session.word, "")
    }

    func test_sync_keepsFingerPositions_whileTheFieldAgrees() {
        session.typed(TypedLetter("h", origin: .touch(CGPoint(x: 1, y: 2))))
        session.sync(textBefore: "ya h")
        XCTAssertEqual(session.letters, [TypedLetter("h", origin: .touch(CGPoint(x: 1, y: 2)))])
    }

    func test_pick_replacesTheWord_andAddsASpace() {
        field.text = "di "
        type("grac")
        session.sync(textBefore: field.text)
        field.apply(session.pick("gracias", keepsTypedWord: false, textBefore: field.text))
        XCTAssertEqual(field.text, "di gracias ")
        XCTAssertEqual(session.word, "")
    }

    func test_pick_theTypedWord_keepsIt_andNeverCorrectsItAgain() {
        type("chivo")
        field.apply(session.pick("chivo", keepsTypedWord: true, textBefore: field.text))
        XCTAssertEqual(field.text, "chivo ")
        XCTAssertTrue(session.rejected.contains("chivo"))
    }

    func test_pick_withNoWord_insertsIt_andWithAMismatch_doesNothing() {
        XCTAssertEqual(session.pick("hola", keepsTypedWord: false, textBefore: ""), [.insert("hola ")])
        type("grac")
        XCTAssertEqual(session.pick("gracias", keepsTypedWord: false, textBefore: "different"), [])
    }

    func test_delete_shortensTheWord() {
        type("hola")
        delete()
        XCTAssertEqual(session.word, "hol")
        XCTAssertEqual(field.text, "hol")
    }

    func test_clear_forgetsEverything() {
        type("teh")
        separator(correction: "the")
        delete()
        session.clear()
        XCTAssertEqual(session.word, "")
        XCTAssertTrue(session.rejected.isEmpty)
        XCTAssertFalse(session.canUndoCorrection)
    }

    func test_counts_areCharacters_soAccentsDeleteOnce() {
        type("cancion")
        separator(correction: "canción")
        XCTAssertEqual(field.text, "canción ")
        delete()
        XCTAssertEqual(field.text, "cancion")
    }

    func test_undo_checksTheField_itself_evenWithoutARead() {
        type("teh")
        separator(correction: "the")
        XCTAssertTrue(session.canUndoCorrection)
        // Delete arrives with a field that no longer ends with the correction, and no read in between.
        XCTAssertEqual(session.delete(isRepeat: false, textBefore: "the !"), [.deleteBackward(1)])
        XCTAssertFalse(session.canUndoCorrection)
        XCTAssertTrue(session.rejected.isEmpty, "nothing was put back, so nothing is remembered as rejected")
    }

    func test_undo_needsTheFieldToEndExactlyAsAfterTheFix_notJustTheSameWord() {
        field.text = "I am here. "
        type("i")
        separator(correction: "I")
        XCTAssertEqual(field.text, "I am here. I ")
        // Tapping "am" puts the cursor right after the first "I ": the text before it ends the same way.
        XCTAssertEqual(session.delete(isRepeat: false, textBefore: "I "), [.deleteBackward(1)])
        XCTAssertTrue(session.rejected.isEmpty)
    }

    func test_sync_dropsTheUndo_whenTheCursorMovedToASpotEndingTheSame() {
        field.text = "I am here. "
        type("i")
        separator(correction: "I")
        session.sync(textBefore: "I ")
        XCTAssertFalse(session.canUndoCorrection, "only the exact spot right after the fix keeps it")
    }

    func test_fieldChanged_keepsTheUndo_onlyWhileTheFieldShowsTheFix() {
        type("teh")
        separator(correction: "the")
        session.fieldChanged(textBefore: field.text)
        XCTAssertTrue(session.canUndoCorrection, "our own edit, reported back by the field")
        session.fieldChanged(textBefore: "the")
        XCTAssertFalse(session.canUndoCorrection, "the cursor moved")
    }

    func test_theSeparator_isInsertedOnItsOwn_soReturnStillReachesSearchFields() {
        type("teh")
        XCTAssertEqual(session.separator("\n", correction: "the", textBefore: field.text),
                       [.deleteBackward(3), .insert("the"), .insert("\n")])
    }

    func test_typedLetters_countOnlyIfTheWholeWordBeforeTheCursorMatches() {
        type("the")
        // The cursor moved to the end of "bathe": the text ends with "the", but the word there is longer.
        session.sync(textBefore: "bathe")
        XCTAssertEqual(session.word, "bathe")
        XCTAssertTrue(session.letters.allSatisfy { $0.origin == .unknown })
        var other = ComposingSession()
        other.typed(TypedLetter("t", origin: .unknown))
        other.typed(TypedLetter("h", origin: .unknown))
        other.typed(TypedLetter("e", origin: .unknown))
        XCTAssertEqual(other.separator(" ", correction: "then", textBefore: "bathe"), [.insert(" ")])
        other.typed(TypedLetter("o", origin: .unknown))
        XCTAssertEqual(other.pick("of", keepsTypedWord: false, textBefore: "solo"), [], "the word there is \"solo\"")
    }

    // MARK: Taking back a letter typed on touch (its accent was picked)

    private let thisField = UUID()

    /// A key that typed on touch, as the keyboard notes it: the field before it plus its own edits.
    private func touched(_ text: String, before: String?, editCount: Int = 1) -> TypedOnTouch {
        TypedOnTouch(text: text, before: before, edits: [.insert(text)], editCount: editCount, field: thisField)
    }

    func test_takeBack_removesExactlyWhatTheKeyTyped() {
        type("hol")
        let key = touched("a", before: field.text)
        type("a")
        let edits = session.takeBack(key, editCount: 1, field: thisField, textBefore: field.text)
        XCTAssertEqual(edits, [.deleteBackward(1)])
        field.apply(edits)
        XCTAssertEqual(field.text, "hol")
        XCTAssertEqual(session.word, "hol", "the word being typed loses the letter too")
    }

    func test_takeBack_doesNothing_afterAnyOtherEdit_orInAnotherField() {
        type("hol")
        let key = touched("a", before: field.text)
        type("a")
        XCTAssertEqual(session.takeBack(key, editCount: 2, field: thisField, textBefore: field.text), [])
        XCTAssertEqual(session.takeBack(key, editCount: 1, field: UUID(), textBefore: field.text), [],
                       "another field that happens to end the same")
        XCTAssertEqual(session.takeBack(key, editCount: 1, field: nil, textBefore: field.text), [])
        XCTAssertEqual(session.word, "hola")
    }

    func test_takeBack_doesNothing_unlessTheFieldShowsExactlyWhatTheKeyLeft() {
        type("casa")
        // A full field: the key's "a" never arrived, though the field still ends with an "a".
        let refused = touched("a", before: field.text)
        XCTAssertEqual(refused.fieldAfter, "casaa")
        XCTAssertEqual(session.takeBack(refused, editCount: 1, field: thisField, textBefore: field.text), [])
        let typed = touched("a", before: "hola cas")
        XCTAssertEqual(session.takeBack(typed, editCount: 1, field: thisField, textBefore: "una casa"), [],
                       "the cursor moved to another word ending in a")
        XCTAssertEqual(session.takeBack(typed, editCount: 1, field: thisField, textBefore: nil), [],
                       "a field that hides its text")
        XCTAssertEqual(session.takeBack(touched("", before: "hola"), editCount: 1, field: thisField, textBefore: "hola"), [])
        XCTAssertEqual(session.word, "casa")
    }

    func test_takeBack_ofAPunctuationMark_thatAppliedACorrection_keepsTheCorrection() {
        type("teh")
        let before = field.text
        session.sync(textBefore: field.text)
        let edits = session.separator("?", correction: "the", textBefore: field.text)
        field.apply(edits)
        XCTAssertEqual(field.text, "the?")
        let key = TypedOnTouch(text: "?", before: before, edits: edits, editCount: 1, field: thisField)
        XCTAssertEqual(key.fieldAfter, "the?")
        XCTAssertFalse(key.isPlainInsert, "a cancelled touch leaves this one alone")
        let back = session.takeBack(key, editCount: 1, field: thisField, textBefore: field.text)
        XCTAssertEqual(back, [.deleteBackward(1)])
        field.apply(back)
        XCTAssertEqual(field.text, "the")
        XCTAssertFalse(session.canUndoCorrection, "the field no longer shows the correction as made")
    }

    func test_whatAKeyTypedOnTouch_isWorkedOutFromTheFieldBeforeIt_andItsOwnEdits() {
        let long = String(repeating: "x", count: 50) + "hol"
        let key = TypedOnTouch(text: "a", before: long, edits: [.insert("a")], editCount: 3, field: thisField)
        XCTAssertEqual(key.fieldAfter.count, 40)
        XCTAssertTrue(key.isPlainInsert)
        XCTAssertTrue(key.stillShows(textBefore: long + "a", editCount: 3, field: thisField))
        XCTAssertFalse(key.stillShows(textBefore: long + "a", editCount: 4, field: thisField))
        XCTAssertTrue(TypedOnTouch(text: "a", before: nil, edits: [.insert("a")], editCount: 1, field: nil)
                        .stillShows(textBefore: "a", editCount: 1, field: nil),
                      "an empty field can report no text before the first letter")
        XCTAssertEqual(TypedOnTouch(text: " ", before: "ok", edits: [.deleteBackward(9)], editCount: 1, field: nil).fieldAfter, "",
                       "deleting more than there is stops at the start")
    }
}

final class TapCalibrationTests: XCTestCase {
    private let metrics = KeyboardMetrics.forSize(.two, width: 440, compactHeight: false)
    private lazy var layout = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false)

    /// Taps on letters `low` key heights below centre, `right` widths to the right on the left half and
    /// `rightOnRight` on the right half.
    private func records(count: Int, low: CGFloat, right: CGFloat, rightOnRight: CGFloat) -> [TapRecord] {
        let letters = Array("qwertyuiopasdfghjklzxcvbnm")
        return (0..<count).map { index in
            let key = layout.key(id: String(letters[index % letters.count]))!
            let leftHalf = key.frame.midX < 220
            let point = CGPoint(x: key.frame.midX + (leftHalf ? right : rightOnRight) * key.frame.width,
                                y: key.frame.midY + low * key.frame.height)
            return TapRecord(expected: key, hit: layout.key(at: point), point: point)
        }
    }

    func test_calibration_measuresUpDown_andEachHalfSideways() throws {
        let calibration = try XCTUnwrap(TapCalibration(records: records(count: 40, low: 0.2, right: 0.1, rightOnRight: -0.1),
                                                       viewWidth: 440))
        XCTAssertEqual(calibration.dy, 0.2, accuracy: 1e-6)
        XCTAssertEqual(calibration.dxLeft, 0.1, accuracy: 1e-6)
        XCTAssertEqual(calibration.dxRight, -0.1, accuracy: 1e-6)
        XCTAssertEqual(calibration.taps, 40)
        XCTAssertTrue(calibration.summary.hasPrefix("On: taps land 20% of a key too low"), calibration.summary)
    }

    func test_calibration_needs30LetterTaps_andIgnoresSpaceAndWildTaps() throws {
        XCTAssertNil(TapCalibration(records: records(count: 29, low: 0.2, right: 0, rightOnRight: 0), viewWidth: 440))
        let space = try XCTUnwrap(layout.key(id: "space"))
        let spaces = (0..<40).map { _ in TapRecord(expected: space, hit: space, point: CGPoint(x: space.frame.midX, y: space.frame.midY)) }
        XCTAssertNil(TapCalibration(records: spaces, viewWidth: 440))
        let q = try XCTUnwrap(layout.key(id: "q"))
        let wild = TapRecord(expected: q, hit: nil, point: CGPoint(x: 400, y: q.frame.midY))
        let calibration = try XCTUnwrap(TapCalibration(records: records(count: 30, low: 0.1, right: 0, rightOnRight: 0) + [wild],
                                                       viewWidth: 440))
        XCTAssertEqual(calibration.taps, 30)
        XCTAssertEqual(calibration.dxRight, 0, accuracy: 1e-6, "the wild tap isn't counted")
    }

    func test_correction_movesTapsBack_perHalf() throws {
        let calibration = TapCalibration(dy: 0.2, dxLeft: 0.1, dxRight: -0.1, taps: 40)
        // g sits exactly in the middle; f is on the left half, k on the right.
        let f = try XCTUnwrap(layout.key(id: "f")), k = try XCTUnwrap(layout.key(id: "k"))
        let left = calibration.corrected(CGPoint(x: f.frame.midX, y: f.frame.midY), in: metrics)
        XCTAssertEqual(left.y, f.frame.midY - 0.2 * metrics.keyHeight, accuracy: 1e-6)
        XCTAssertEqual(left.x, f.frame.midX - 0.1 * metrics.unit, accuracy: 1e-6)
        let right = calibration.corrected(CGPoint(x: k.frame.midX, y: k.frame.midY), in: metrics)
        XCTAssertEqual(right.x, k.frame.midX + 0.1 * metrics.unit, accuracy: 1e-6)
    }

    func test_correction_neverMovesATapOntoTheBar_orOffTheKeys() throws {
        let calibration = TapCalibration(dy: 0.3, dxLeft: 0.3, dxRight: -0.3, taps: 40)
        let q = try XCTUnwrap(layout.key(id: "q"))
        let top = calibration.corrected(CGPoint(x: q.frame.midX, y: metrics.touchTop + 1), in: metrics)
        XCTAssertGreaterThanOrEqual(top.y, metrics.touchTop)
        XCTAssertEqual(layout.key(at: top)?.id, "q", "still the top row, not the bar")
        let bar = CGPoint(x: 100, y: metrics.touchTop - 2)
        XCTAssertEqual(calibration.corrected(bar, in: metrics), bar, "bar taps stay on the bar")
        let edge = calibration.corrected(CGPoint(x: 0.5, y: 200), in: metrics)
        XCTAssertGreaterThanOrEqual(edge.x, 0)
        let low = TapCalibration(dy: -0.3, dxLeft: 0, dxRight: 0, taps: 40)
        XCTAssertLessThanOrEqual(low.corrected(CGPoint(x: 220, y: metrics.totalHeight - 1), in: metrics).y, metrics.totalHeight)
    }

    func test_correction_isCappedAtAThirdOfAKey() {
        let wild = TapCalibration(dy: 2, dxLeft: -2, dxRight: 2, taps: 40)
        let point = CGPoint(x: 100, y: 150)
        let moved = wild.corrected(point, in: metrics)
        XCTAssertEqual(moved.y, 150 - TapCalibration.maximumShift * metrics.keyHeight, accuracy: 1e-6)
        XCTAssertEqual(moved.x, 100 + TapCalibration.maximumShift * metrics.unit, accuracy: 1e-6)
    }

    func test_savedPerKeySize_andPerKeyboardWidth() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SpikeKitTests-\(UUID().uuidString)"))
        let calibration = TapCalibration(dy: 0.1, dxLeft: 0, dxRight: 0.05, taps: 33)
        calibration.save(for: .three, width: 466, to: defaults)
        XCTAssertEqual(TapCalibration.load(for: .three, width: 466, from: defaults), calibration)
        XCTAssertNil(TapCalibration.load(for: .two, width: 466, from: defaults))
        // The iPhone Duo's other screen is another keyboard: wider keys, another reach.
        XCTAssertNil(TapCalibration.load(for: .three, width: 951, from: defaults))
        XCTAssertNil(TapCalibration.load(for: .three, width: 669, from: defaults))
        let inner = TapCalibration(dy: -0.05, dxLeft: 0.2, dxRight: -0.2, taps: 60)
        inner.save(for: .three, width: 951, to: defaults)
        XCTAssertEqual(TapCalibration.load(for: .three, width: 466, from: defaults), calibration, "each keeps its own")
        XCTAssertEqual(TapCalibration.load(for: .three, width: 951, from: defaults), inner)
        TapCalibration.reset(for: .three, width: 466, in: defaults)
        XCTAssertNil(TapCalibration.load(for: .three, width: 466, from: defaults))
        XCTAssertEqual(TapCalibration.load(for: .three, width: 951, from: defaults), inner, "resetting one leaves the other")
        defaults.set(Data("junk".utf8), forKey: "tapCalibration.size1.w466")
        XCTAssertNil(TapCalibration.load(for: .one, width: 466, from: defaults), "unreadable data is ignored")
    }

    func test_aHabitSavedBeforeBuild13_stillCountsOnThe17ProMax_andNowhereElse() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SpikeKitTests-\(UUID().uuidString)"))
        let old = TapCalibration(dy: 0.2, dxLeft: 0.1, dxRight: -0.1, taps: 40)
        defaults.set(try JSONEncoder().encode(old), forKey: "tapCalibration.size2")
        XCTAssertEqual(TapCalibration.load(for: .two, width: 440, from: defaults), old)
        XCTAssertNil(TapCalibration.load(for: .two, width: 466, from: defaults))
        XCTAssertNil(TapCalibration.load(for: .two, width: 956, from: defaults))
        // A new test at that width replaces it; resetting removes both.
        let new = TapCalibration(dy: 0.1, dxLeft: 0, dxRight: 0, taps: 50)
        new.save(for: .two, width: 440, to: defaults)
        XCTAssertEqual(TapCalibration.load(for: .two, width: 440, from: defaults), new)
        TapCalibration.reset(for: .two, width: 440, in: defaults)
        XCTAssertNil(TapCalibration.load(for: .two, width: 440, from: defaults))
    }
}

final class HapticSettingsTests: XCTestCase {
    func test_strength_andSpecialKeys() {
        var settings = HapticSettings()
        settings.strength = 0.5
        XCTAssertEqual(settings.intensity(specialKey: false), 0.5, accuracy: 1e-9)
        XCTAssertEqual(settings.intensity(specialKey: true), 0.5, accuracy: 1e-9)
        settings.specialKeys = .lighter
        XCTAssertEqual(settings.intensity(specialKey: true), 0.3, accuracy: 1e-9)
        settings.specialKeys = .stronger
        XCTAssertEqual(settings.intensity(specialKey: true), 0.75, accuracy: 1e-9)
        settings.strength = 0.9
        XCTAssertEqual(settings.intensity(specialKey: true), 1, accuracy: 1e-9, "never above full strength")
        settings.strength = 0
        settings.specialKeys = .lighter
        XCTAssertEqual(settings.intensity(specialKey: true), HapticSettings.minimumStrength, accuracy: 1e-9,
                       "never so weak it can't be felt")
    }

    func test_savedAndLoaded_withDefaultsForMissingOrBrokenData() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SpikeKitTests-\(UUID().uuidString)"))
        XCTAssertEqual(HapticSettings.load(from: defaults), HapticSettings())
        var settings = HapticSettings()
        settings.feel = .crisp
        settings.strength = 0.4
        settings.enabled = false
        settings.deleteRepeatTaps = false
        settings.save(to: defaults)
        XCTAssertEqual(HapticSettings.load(from: defaults), settings)
        defaults.set(Data("junk".utf8), forKey: "hapticSettings")
        XCTAssertEqual(HapticSettings.load(from: defaults), HapticSettings())
    }

    func test_titles() {
        XCTAssertEqual(HapticSettings.Feel.allCases.map(\.title), ["Soft", "Light", "Medium", "Firm", "Crisp"])
        XCTAssertEqual(HapticSettings.SpecialKeys.allCases.map(\.title), ["Same", "Lighter", "Stronger"])
    }
}

final class KeyTimingTests: XCTestCase {
    private let kinds: [KeyKind] = [.character("a"), .character("1"), .space, .returnKey, .shift, .delete,
                                    .page(.numbers), .page(.letters), .globe, .emoji]

    func test_onTouch_lettersSpaceAndPagesActAtOnce_returnWaits() {
        let acts = kinds.map { KeyTiming.touch.actsOnTouch($0, inPrivateField: false) }
        XCTAssertEqual(acts, [true, true, true, false, true, true, true, true, false, false])
    }

    func test_onLift_onlyShiftAndDeleteActAtOnce() {
        let acts = kinds.map { KeyTiming.lift.actsOnTouch($0, inPrivateField: false) }
        XCTAssertEqual(acts, [false, false, false, false, true, true, false, false, false, false])
    }

    func test_passwordFields_keepLift_whateverTheSetting() {
        for timing in KeyTiming.allCases {
            let acts = kinds.map { timing.actsOnTouch($0, inPrivateField: true) }
            XCTAssertEqual(acts, [false, false, false, false, true, true, false, false, false, false], "\(timing)")
        }
    }

    func test_savedAndLoaded_onTouchByDefault() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SpikeKitTests-\(UUID().uuidString)"))
        XCTAssertEqual(KeyTiming.load(from: defaults), .touch)
        KeyTiming.lift.save(to: defaults)
        XCTAssertEqual(KeyTiming.load(from: defaults), .lift)
        defaults.set("sideways", forKey: "keyTiming")
        XCTAssertEqual(KeyTiming.load(from: defaults), .touch)
        XCTAssertEqual(KeyTiming.allCases.map(\.title), ["On touch", "On lift"])
    }
}

/// The keyboard changing width under a half-typed word (build 13: the iPhone Duo opening or closing).
final class KeysMovedTests: XCTestCase {
    private let outer = KeyboardMetrics.forSize(.two, width: 466, compactHeight: false)
    private let inner = KeyboardMetrics.forSize(.two, width: 951, compactHeight: false)
    private lazy var outerKeys = LetterKeys(metrics: outer)
    private lazy var innerKeys = LetterKeys(metrics: inner)

    private func centre(_ letter: String, _ metrics: KeyboardMetrics) -> CGPoint {
        let frame = KeyboardLayout(page: .letters, metrics: metrics, showsGlobe: false).key(id: letter)!.frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func test_aTapKeepsItsPlaceOnItsKey() throws {
        // On the centre of t: on the centre of t.
        let moved = try XCTUnwrap(outerKeys.point(centre("t", outer), typed: "t", on: innerKeys))
        XCTAssertEqual(moved.x, centre("t", inner).x, accuracy: 0.001)
        XCTAssertEqual(moved.y, centre("t", inner).y, accuracy: 0.001)
        // A quarter of a key right of t's centre: still a quarter of a (wider) key right of it.
        let off = CGPoint(x: centre("t", outer).x + outer.pitch / 4, y: centre("t", outer).y + 5)
        let movedOff = try XCTUnwrap(outerKeys.point(off, typed: "T", on: innerKeys))
        XCTAssertEqual(movedOff.x, centre("t", inner).x + inner.pitch / 4, accuracy: 0.001)
        XCTAssertEqual(movedOff.y, centre("t", inner).y + 5, accuracy: 0.001, "the rows are as tall as before")
        XCTAssertNil(outerKeys.point(off, typed: "7", on: innerKeys), "no key for it on the letters")
        // An accented letter lives on its plain key.
        XCTAssertNotNil(outerKeys.point(centre("e", outer), typed: "é", on: innerKeys))
    }

    func test_aHalfTypedWordIsReadTheSameAfterTheKeysMove() {
        func taps(_ word: String, _ metrics: KeyboardMetrics) -> [TypedLetter] {
            word.map { TypedLetter(String($0), origin: .touch(centre(String($0), metrics))) }
        }
        var session = ComposingSession()
        taps("teh", outer).forEach { session.typed($0) }
        let before = Autocorrector(source: RecordedSource(), keys: outerKeys)
            .strip(for: session.letters, textBefore: "", autocorrect: true)
        XCTAssertEqual(before.correction, "the")
        // Without carrying them over, the taps are judged against keys that moved away.
        XCTAssertNotEqual(TouchAlignment.literalCost(session.letters, keys: innerKeys),
                          TouchAlignment.literalCost(session.letters, keys: outerKeys), accuracy: 0.5,
                          "left where they were, the same taps look like slips")
        session.keysMoved(from: outerKeys, to: innerKeys)
        XCTAssertEqual(session.letters, taps("teh", inner), "each tap is on its own key again")
        XCTAssertEqual(session.word, "teh")
        let after = Autocorrector(source: RecordedSource(), keys: innerKeys)
            .strip(for: session.letters, textBefore: "", autocorrect: true)
        XCTAssertEqual(after, before)
    }

    func test_lettersWithoutATap_stayAsTheyAre() {
        var session = ComposingSession()
        session.typed(TypedLetter("é", origin: .exact))
        session.sync(textBefore: "hola")
        XCTAssertEqual(session.letters.map(\.origin), [.unknown, .unknown, .unknown, .unknown])
        session.keysMoved(from: outerKeys, to: innerKeys)
        XCTAssertEqual(session.letters.map(\.origin), [.unknown, .unknown, .unknown, .unknown])
    }

    func test_aWordReadFromTheTextField_scoresTheSameAtAnyWidth() {
        // Before the first layout the corrector has stand-in keys 440 pt wide: a word found in the text
        // field (no taps) must not depend on them.
        let letters = "teh".map { TypedLetter(String($0), origin: .unknown) }
        let narrow = Autocorrector(source: RecordedSource(), keys: LetterKeys(metrics: .forSize(.two, width: 440, compactHeight: false)))
        let wide = Autocorrector(source: RecordedSource(), keys: innerKeys)
        XCTAssertEqual(narrow.strip(for: letters, textBefore: "", autocorrect: true),
                       wide.strip(for: letters, textBefore: "", autocorrect: true))
    }
}
