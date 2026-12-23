import SwiftUI
import UIKit

extension View {
    /// Keeps the line being typed in clear of the keyboard, everywhere in the app (once, on the root view).
    ///
    /// iOS brings a keyboard from outside up in steps (44, 268, then this one's 317 pt on the folded Duo) and the page makes
    /// room for each a moment after it, so the field ended up behind the bar over the keys. And a field that grows while
    /// typing (a hot key's text) grew down behind the keys, with nothing to follow it. So after each step, and each letter,
    /// the field's own scroll view moves by what's still covered.
    func keepsTypingInSight() -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { note in
            guard let keyboard = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // Put away, it may be said to be at 0, 0 (Prefer Cross-Fade Transitions): that isn't one at the top of the screen.
            TypingInSight.keyboard = keyboard.minY > 0 ? keyboard : .null
            TypingInSight.uncover()
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { _ in TypingInSight.uncoverSoon() }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { _ in TypingInSight.uncoverSoon() }
    }

    /// A sheet's Cancel and Save stay where they are (on the folded Duo iOS lets them scroll away with the page).
    @ViewBuilder func barStays() -> some View {
        if #available(iOS 27, *) {
            toolbarMinimizationBehavior(.never, for: .navigationBar).scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

@MainActor
private enum TypingInSight {
    private static let wholeField: CGFloat = 120
    /// Its frame on the screen, as last heard.
    static var keyboard = CGRect.null

    /// Once the page has made the field as tall as its text is now.
    static func uncoverSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { uncover() }
    }

    static func uncover() {
        guard !keyboard.isNull, let field = UIResponder.typedInto as? UIView, let window = field.window,
              let scroll = sequence(first: field, next: \.superview).dropFirst().lazy.compactMap({ $0 as? UIScrollView }).first else { return }
        // The whole field where it's a few lines, else the line the cursor is on.
        var line = field.bounds
        if line.height > wholeField, let input = field as? UITextInput, let cursor = input.selectedTextRange?.end {
            line = input.caretRect(for: cursor)
        }
        guard !line.isNull, !line.isInfinite else { return }
        let top = window.screen.coordinateSpace.convert(keyboard, to: window).minY
        let covered = field.convert(line, to: window).maxY + Theme.Space.md - top
        // The page's own room for the keyboard may still be the step before's: at least what's under it now counts.
        let under = scroll.convert(scroll.bounds, to: window).maxY - top
        let lowest = scroll.contentSize.height + max(scroll.adjustedContentInset.bottom, under) - scroll.bounds.height
        guard covered > 0, scroll.contentOffset.y < lowest else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(scroll.contentOffset.y + covered, lowest)), animated: true)
    }
}

private extension UIResponder {
    private static weak var found: UIResponder?

    /// The view the keyboard types into: UIKit hands an action with no target to it first.
    static var typedInto: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(sayHere), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func sayHere() { Self.found = self }
}
