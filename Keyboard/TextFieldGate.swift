import UIKit
import SpikeKit

/// The only door to the text field: whatever the keyboard reads from it or types into it goes through here (build-release.sh
/// checks that nothing else in Keyboard/ names `textDocumentProxy` or `needsInputModeSwitchKey`).
///
/// Why: iOS hands a keyboard each new state of the text field on a thread of its own, in three steps: `textWillChange` here
/// on the main thread, the swap over there, `textDidChange` here. Its copy can't be touched during the swap: a read then
/// gets the address 0x400000000000bad0, which iOS leaves there meanwhile, and the keyboard is gone. Delayed work (the bar's
/// update) often runs right after `textWillChange`, so it met the swap, and the keyboard closed.
///
/// So between those two calls the keyboard never touches iOS's copy. It reads from its own, taken in `textWillChange` (iOS's
/// thread waits for that call to end, so nothing is being swapped), and what it types waits for `textDidChange`, in order.
final class TextFieldGate {
    private struct Copy {
        var text: FieldText
        let id: UUID?
        let returnKey: UIReturnKeyType?
        let capitals: UITextAutocapitalizationType?
        let correction: UITextAutocorrectionType?
        let keyboard: UIKeyboardType?
        let content: UITextContentType?
        let appearance: UIKeyboardAppearance?
        let isSecure: Bool
        let showsGlobe: Bool
        /// Which `textWillChange` it's from, and when that was.
        let number: Int
        let taken: TimeInterval
    }

    /// `textDidChange` always follows at once. Should it ever not, the keyboard would go on with old text: after this long
    /// (and half a second more, so iOS's thread has surely had its turn) iOS's copy is used again, and the log says so.
    private static let patience: TimeInterval = 1

    private unowned let controller: UIInputViewController
    /// A line for the keyboard's log, never with any text.
    private let note: (String) -> Void
    private var copy: Copy?
    private var waiting: [(UITextDocumentProxy) -> Void] = []
    private var changes = 0
    private var checkedOn = 0

    init(_ controller: UIInputViewController, note: @escaping (String) -> Void) {
        self.controller = controller
        self.note = note
    }

    private var iOS: UITextDocumentProxy { controller.textDocumentProxy }

    // MARK: iOS is swapping its copy

    /// From `textWillChange`.
    func willChange() {
        if copy != nil { didChange() }
        changes += 1
        let iOS = self.iOS
        copy = Copy(text: FieldText(before: iOS.documentContextBeforeInput, after: iOS.documentContextAfterInput, selected: iOS.selectedText),
                    id: identifier(of: iOS), returnKey: iOS.returnKeyType, capitals: iOS.autocapitalizationType,
                    correction: iOS.autocorrectionType, keyboard: iOS.keyboardType, content: iOS.textContentType ?? nil,
                    appearance: iOS.keyboardAppearance, isSecure: iOS.isSecureTextEntry == true,
                    showsGlobe: controller.needsInputModeSwitchKey, number: changes, taken: CACurrentMediaTime())
    }

    /// From `textDidChange`, before anything else there: iOS's copy is whole again, and what was typed meanwhile goes in.
    func didChange() {
        copy = nil
        let typed = waiting
        waiting = []
        typed.forEach { $0(iOS) }
    }

    private var kept: Copy? {
        if let copy, copy.number != checkedOn, CACurrentMediaTime() - copy.taken > Self.patience { checkOn(copy, after: 0.5) }
        return copy
    }

    private func checkOn(_ old: Copy, after delay: TimeInterval) {
        checkedOn = old.number
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.copy?.number == old.number else { return }
            self.note("The text field's change never ended: \(self.waiting.count) edits were waiting, iOS's copy is used again")
            self.didChange()
        }
    }

    // MARK: Reading

    var before: String? { kept.map(\.text.before) ?? iOS.documentContextBeforeInput }
    var after: String? { kept.map(\.text.after) ?? iOS.documentContextAfterInput }
    var selected: String? { kept.map(\.text.selected) ?? iOS.selectedText }
    var id: UUID? { kept.map(\.id) ?? identifier(of: iOS) }
    var returnKey: UIReturnKeyType? { kept.map(\.returnKey) ?? iOS.returnKeyType }
    var capitals: UITextAutocapitalizationType? { kept.map(\.capitals) ?? iOS.autocapitalizationType }
    var correction: UITextAutocorrectionType? { kept.map(\.correction) ?? iOS.autocorrectionType }
    var keyboard: UIKeyboardType? { kept.map(\.keyboard) ?? iOS.keyboardType }
    var content: UITextContentType? { kept.map(\.content) ?? (iOS.textContentType ?? nil) }
    var appearance: UIKeyboardAppearance? { kept.map(\.appearance) ?? iOS.keyboardAppearance }
    var isSecure: Bool { kept?.isSecure ?? (iOS.isSecureTextEntry == true) }
    /// Whether the keyboard must show the globe: iOS keeps that in the same copy.
    var showsGlobe: Bool { kept?.showsGlobe ?? controller.needsInputModeSwitchKey }

    /// The field's ID. iOS's header promises one, but there is none until the keyboard reaches a field
    /// (in viewDidLoad): reading Swift's `documentIdentifier` then stops the keyboard, which is how build 5
    /// crashed on opening. Asked through Objective-C, a missing ID is just nil.
    private func identifier(of iOS: UITextDocumentProxy) -> UUID? {
        let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
        guard iOS.responds(to: getter) else { return nil }
        return iOS.perform(getter)?.takeUnretainedValue() as? UUID
    }

    // MARK: Typing

    func insert(_ text: String) {
        type({ $0.insertText(text) }) { $0.insert(text) }
    }

    func deleteBackward() {
        type({ $0.deleteBackward() }) { $0.deleteBackward() }
    }

    /// Build 32: one step is one character as Swift counts them (an emoji is one): measured on the simulator.
    func moveCursor(by offset: Int) {
        type({ $0.adjustTextPosition(byCharacterOffset: offset) }) { $0.move(by: offset) }
    }

    private func type(_ edit: @escaping (UITextDocumentProxy) -> Void, _ shown: (inout FieldText) -> Void) {
        guard let old = copy else { return edit(iOS) }
        waiting.append(edit)
        shown(&copy!.text)
        if checkedOn != old.number { checkOn(old, after: Self.patience + 0.5) }
    }
}
