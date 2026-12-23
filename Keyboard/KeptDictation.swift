import UIKit
import SpikeKit

/// A dictation whose keyboard closed under it, kept for a moment in case the very same keyboard comes straight back.
///
/// Turning an iPhone Duo does that: iOS closes the keyboard and opens the same one again about 0.4 s later, and what had
/// been said was thrown away. The mic still goes off the moment the keyboard closes. What was heard is written meanwhile,
/// and typed once the keyboard is back; a tap on the mic starts a new dictation.
///
/// "Back" means this keyboard, in the very same text field. iOS gives a field a new ID each time it is picked, so the same
/// ID means the app never let go of it (measured on the simulated Duo: a turn leaves the ID as it was). Anything else ends
/// the dictation with nothing typed, as before.
final class KeptDictation {
    /// On a Duo a turn closes the keyboard for 0.2–0.5 s.
    static let longest: TimeInterval = 2

    /// Finishing or already over; nobody listens to it while it's kept.
    let session: DictationSession
    let languages: DictationLanguages
    let hearsBothLanguages: Bool
    /// The text field it was for, and what kind of text that field asks for: the boxes of a sign-in form can share an ID.
    let field: UUID
    var content: UITextContentType?
    private let watch: FootprintWatch?
    private let closedAt = CACurrentMediaTime()
    private var note: (String) -> Void = { _ in }
    private var gone: () -> Void = {}
    private var background: NSObjectProtocol?
    private var isWaiting = true

    init(_ session: DictationSession, languages: DictationLanguages, hearsBothLanguages: Bool, field: UUID, watch: FootprintWatch?) {
        self.session = session
        self.languages = languages
        self.hearsBothLanguages = hearsBothLanguages
        self.field = field
        self.watch = watch
    }

    /// From here on it ends by itself: after `longest`, or when the app goes to the background. The wait holds it, so it ends
    /// properly even if iOS lets the keyboard go meanwhile. `note` takes its log line, `gone` hears it can't be taken up.
    func wait(note: @escaping (String) -> Void, gone: @escaping () -> Void) {
        self.note = note
        self.gone = gone
        background = NotificationCenter.default.addObserver(
            forName: .NSExtensionHostDidEnterBackground, object: nil, queue: .main
        ) { _ in self.drop("the app went to the background") }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longest) { self.drop("the keyboard closed") }
    }

    /// The keyboard is back. Nil when it's too late (asleep meanwhile, say); else how long it was closed, and the memory
    /// watch to go on with.
    func takeUp() -> (closedFor: TimeInterval, watch: FootprintWatch?)? {
        guard isWaiting else { return nil }
        let closedFor = CACurrentMediaTime() - closedAt
        guard closedFor <= Self.longest else {
            drop("the keyboard closed")
            return nil
        }
        stopWaiting()
        return (closedFor, watch)
    }

    /// It ends with nothing typed, also if the text was written already; the log gets its line.
    func drop(_ reason: String) {
        guard isWaiting else { return }
        stopWaiting()
        session.cancel(reason: reason)
        let note = self.note, peak = watch?.stop()
        session.onEnd = { note($0.report.line + TypingKeyboardView.memoryNote() + TypingKeyboardView.peakNote(peak)) }
        gone()
    }

    private func stopWaiting() {
        isWaiting = false
        if let background { NotificationCenter.default.removeObserver(background) }
        background = nil
    }
}
