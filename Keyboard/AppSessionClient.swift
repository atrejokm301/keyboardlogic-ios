import UIKit
import SpikeKit

/// Route 2 (App), keyboard side: talks to the Mic Test app's background recording session
/// through small files in the shared App Group's Library/MicTestState (heartbeat, request ID) and Darwin notifications
/// (request / done / stop). Darwin notifications are public, so each request carries a fresh ID
/// that only this keyboard and the app can write; the app ignores requests without one.
final class AppSessionClient {
    enum ClientError: LocalizedError {
        case noSharedFolder
        var errorDescription: String? { "no shared App Group folder (is Full Access on?)" }
    }

    private let state = SharedState.appGroup(MicTestIDs.appGroup)
    private var observer: DarwinObserver?
    private var timeoutWork: DispatchWorkItem?

    func isSessionAlive() -> Bool {
        Heartbeat.isAlive(lastBeat: state?.heartbeat(), now: Date().timeIntervalSince1970)
    }

    /// For the log: how old the app's last heartbeat is, and whether that counts as live.
    func heartbeatDescription() -> String {
        guard let state else { return "no shared folder (is Full Access on?)" }
        return Heartbeat.describe(lastBeat: state.heartbeat(), now: Date().timeIntervalSince1970)
    }

    /// Asks the app to turn its microphone off (used before tests 1 and 3).
    func stopAppSession() {
        DarwinSignal.post(MicTestIDs.captureStop)
    }

    /// Asks the app to record 3 s for `requestID`. `completion(true)` when the app says it's done.
    func requestCapture(requestID: String, timeout: Double, completion: @escaping (Bool) -> Void) throws {
        guard let state else { throw ClientError.noSharedFolder }
        try state.writeRequestID(requestID)
        cancel()
        var finished = false
        let finish: (Bool) -> Void = { [weak self] answered in
            guard !finished else { return }
            finished = true
            self?.cancel()
            completion(answered)
        }
        observer = DarwinObserver(name: MicTestIDs.captureDone) {
            DispatchQueue.main.async { finish(true) }
        }
        let work = DispatchWorkItem { finish(false) }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
        DarwinSignal.post(MicTestIDs.captureRequest)
    }

    /// Stops waiting for an answer (the app still finishes and saves on its side).
    func cancel() {
        timeoutWork?.cancel()
        timeoutWork = nil
        observer = nil
    }

    /// Tries both known ways for a keyboard to open its own app and reports which one worked.
    /// `done` is called exactly once, at the latest after 5 s.
    func openApp(from controller: UIInputViewController,
                 host: String = "start",
                 log: @escaping (String) -> Void,
                 done: @escaping (String) -> Void) {
        guard let url = URL(string: "\(MicTestIDs.urlScheme)://\(host)") else { return done("bad URL") }
        open(url, from: controller, log: log) { summary, _ in done(summary) }
    }

    /// Beta 25 (hot keys): any app or Shortcut by its link, the same two ways. `done` is called exactly once,
    /// at the latest after 5 s, with whether iOS opened it (nil: no answer by then). The link itself is never logged.
    func open(_ url: URL,
              from controller: UIInputViewController,
              log: @escaping (String) -> Void,
              done: @escaping (_ summary: String, _ opened: Bool?) -> Void) {
        var finished = false
        let finish: (String, Bool?) -> Void = { summary, opened in
            guard !finished else { return }
            finished = true
            done(summary, opened)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            finish("no answer from iOS within 5 s while opening the app", nil)
        }

        let viaResponderChain = {
            var responder: UIResponder? = controller
            while let current = responder, !(current is UIApplication) {
                responder = current.next
            }
            guard let application = responder as? UIApplication else {
                log("Responder chain: no UIApplication found")
                return finish("could not open the app (no UIApplication in the responder chain)", false)
            }
            // UIApplication.open is marked unavailable to extensions at compile time, so call it
            // through the Objective-C runtime. Whether iOS honors it is exactly what we're testing.
            let selector = NSSelectorFromString("openURL:options:completionHandler:")
            guard let method = class_getInstanceMethod(type(of: application), selector) else {
                log("Responder chain: UIApplication has no openURL:options:completionHandler:")
                return finish("could not open the app (method missing)", false)
            }
            typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary,
                                                (@convention(block) (Bool) -> Void)?) -> Void
            let open = unsafeBitCast(method_getImplementation(method), to: OpenURL.self)
            open(application, selector, url as NSURL, NSDictionary(), { opened in
                DispatchQueue.main.async {
                    log("UIApplication.open via the responder chain → \(opened ? "opened" : "refused")")
                    finish(opened ? "opened the app via the responder chain" : "both ways to open the app were refused", opened)
                }
            })
        }

        guard let context = controller.extensionContext else {
            log("No extensionContext")
            return viaResponderChain()
        }
        context.open(url) { opened in
            DispatchQueue.main.async {
                log("extensionContext.open → \(opened ? "opened" : "refused")")
                if opened { finish("opened the app via extensionContext", true) } else { viaResponderChain() }
            }
        }
    }
}
