import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Watches every touch that lands on the view it is put on and takes none of them: it never recognizes,
/// never holds a touch back and never cancels one, so the keys get their touches exactly as before.
/// It only says when a touch landed, moved and ended. One sits on the typing screen, so that screen can
/// count touches iOS gave the keyboard but never passed on to the keys; since build 25 a second one sits
/// on the keyboard's window, for touches that go to anything else. What is logged from them is counts,
/// times, sizes and which third of the width: never a key.
final class TouchWitness: UIGestureRecognizer {
    var onLanded: ((UITouch) -> Void)?
    var onEnded: ((UITouch, _ cancelled: Bool) -> Void)?
    /// Build 25 (diagnostics): a finger it is watching moved or changed its contact. Optional.
    var onMoved: ((UITouch) -> Void)?
    private var down = Set<ObjectIdentifier>()
    /// Build 25: fingers down right now, the one just reported included.
    var fingersDown: Int { down.count }

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            down.insert(ObjectIdentifier(touch))
            onLanded?(touch)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let onMoved else { return }
        touches.forEach(onMoved)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, cancelled: true)
    }

    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        for touch in touches {
            down.remove(ObjectIdentifier(touch))
            onEnded?(touch, cancelled)
        }
        // With every finger up it fails, so UIKit resets it for the next touches. It never reaches a
        // state that would let UIKit take touches from the keys.
        if down.isEmpty { state = .failed }
    }

    // Never stopped by another recognizer, and never stops one: when one of iOS's recognizers takes a
    // touch, the witness still sees it end, so that touch is counted (build 10's review).
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func reset() {
        super.reset()
        down.removeAll()
    }
}
