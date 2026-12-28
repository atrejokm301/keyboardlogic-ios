import UIKit
import WebKit
import SpikeKit

/// Dictation's microphone: route 1 from the Mic Test (a hidden 1×1 web view records with getUserMedia,
/// proven on a real iPhone), here with no time limit. It's made when the mic is tapped, and the web view
/// is gone as soon as the dictation stops, so nothing runs between dictations.
final class WebMicRecorder: NSObject, DictationRecorder, WKUIDelegate, WKNavigationDelegate, ScriptMessageTarget {
    /// The view the hidden web view goes in. It must be in the keyboard's window, or WebKit throttles it.
    private weak var host: UIView?
    private var webView: WKWebView?
    private var closing: Closing?
    private var heartbeat: Timer?
    private var onAudio: (([Float]) -> Void)?
    private var onFailed: ((DictationFailure) -> Void)?
    /// Which of iOS's voice processing WebKit gave the mic (build 11), for the log.
    private(set) var startNote: String?

    /// iOS's voice processing (echo cancellation with Apple's gain and noise cleanup): on unless the app's test
    /// switch turned it off (2026-12-11, to compare whispers with the raw microphone).
    private let voiceProcessing: Bool

    init(host: UIView, voiceProcessing: Bool = true) {
        self.host = host
        self.voiceProcessing = voiceProcessing
    }

    deinit {
        heartbeat?.invalidate()
        if let webView { Self.close(webView) }
    }

    func start(audio: @escaping ([Float]) -> Void, failed: @escaping (DictationFailure) -> Void) {
        guard webView == nil else { return }
        guard let host else {
            return failed(DictationFailure(code: "noView", message: "The keyboard isn't on screen."))
        }
        onAudio = audio
        onFailed = failed
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(WeakScriptHandler(self), name: "capture")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.uiDelegate = self
        webView.navigationDelegate = self
        host.addSubview(webView)
        host.sendSubviewToBack(webView)
        self.webView = webView
        webView.loadHTMLString(WebMicProbe.page, baseURL: WebMicProbe.baseURL)
    }

    func stop() { stop {} }

    /// Mic off: the page stops its tracks, WebKit is told to stop capturing, and the web view goes once
    /// WebKit confirms (at most 1 s later): that's when `closed` is called (beta 45).
    func stop(closed: @escaping () -> Void) {
        onAudio = nil
        onFailed = nil
        heartbeat?.invalidate()
        heartbeat = nil
        if let webView {
            self.webView = nil
            closing = Self.close(webView)
        }
        // Closing already, after a failure of its own say: `closed` waits for that. Never opened: at once.
        if let closing { closing.whenOver(closed) } else { closed() }
    }

    /// A microphone on its way off, and who waits for it. On the main thread, as everything WebKit calls back.
    private final class Closing {
        private var isOver = false
        private var waiting: [() -> Void] = []

        func whenOver(_ then: @escaping () -> Void) {
            if isOver { then() } else { waiting.append(then) }
        }

        func finish() {
            isOver = true
            let waiting = self.waiting
            self.waiting = []
            waiting.forEach { $0() }
        }
    }

    @discardableResult
    private static func close(_ webView: WKWebView) -> Closing {
        let closing = Closing()
        webView.evaluateJavaScript("stopCapture(); 0")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "capture")
        webView.uiDelegate = nil
        webView.navigationDelegate = nil
        let remove = Once<Void> { _ in
            webView.stopLoading()
            webView.removeFromSuperview()
            closing.finish()
        }
        webView.setMicrophoneCaptureState(.none) { remove(()) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { remove(()) }
        return closing
    }

    // MARK: Messages from the page

    func handle(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        switch type {
        case "ready":
            startCapture()
        case "started":
            // Names and on/off only, made by the page: "echoCancellation on, …, voiceIsolation n/a". Since
            // build 27 the note starts with WebKit's own rate, which the page turns into 16 kHz.
            let rate = (message["sampleRate"] as? NSNumber).map { "\($0.intValue) Hz, " } ?? ""
            startNote = (message["processing"] as? String).map { "mic: " + rate + String($0.prefix(160)) }
        case "audio":
            guard let base64 = message["data"] as? String, let values = PCM16.decodeBase64LE(base64) else { return }
            onAudio?(PCM16.floats(from: values))
        case "interrupted", "failed":
            // The reason is WebKit's (an error name, or what interrupted it): never anything said.
            let reason = (message["reason"] as? String).map { String($0.prefix(80)) } ?? "unknown"
            let notAllowed = reason.hasPrefix("NotAllowedError")
            fail(DictationFailure(code: "\(type): \(reason)",
                                  message: notAllowed ? "The microphone isn't allowed: open \(KeyboardSettingsView.appName) and tap Allow microphone."
                                                      : "The microphone stopped. Try again."))
        default:
            break
        }
    }

    private func startCapture() {
        guard let webView else { return }
        // .common mode: keeps beating while something scrolls (the default mode would pause it). If the
        // keyboard stops beating for 3 s, the page turns the mic off by itself.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.webView?.evaluateJavaScript("captureHeartbeat(); 0")
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
        webView.evaluateJavaScript("startCapture(\(voiceProcessing ? "false" : "true")); 0") { [weak self] _, error in
            if error != nil {
                self?.fail(DictationFailure(code: "startCapture", message: "The microphone didn't start. Try again."))
            }
        }
    }

    private func fail(_ failure: DictationFailure) {
        let failed = onFailed
        stop()
        failed?(failure)
    }

    // MARK: WKUIDelegate / WKNavigationDelegate

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Skips WebKit's own prompt only, for our page's microphone; iOS's microphone permission still applies.
        let ours = type == .microphone && frame.isMainFrame && origin.host == WebMicProbe.baseURL?.host
        decisionHandler(ours ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only our inline page may load; nothing else can navigate this web view.
        let url = navigationAction.request.url
        let isOurPage = url?.absoluteString == "about:blank" || url?.host == WebMicProbe.baseURL?.host
        decisionHandler(isOurPage ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(DictationFailure(code: "pageFailed", message: "The microphone didn't start. Try again."))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail(DictationFailure(code: "webKitEnded", message: "The microphone stopped. Try again."))
    }
}

/// On the simulator, dictation never opens a microphone: it would be the Mac's.
final class NoMicRecorder: DictationRecorder {
    func start(audio: @escaping ([Float]) -> Void, failed: @escaping (DictationFailure) -> Void) {
        failed(DictationFailure(code: "simulator", message: "No microphone on the simulator."))
    }

    func stop() {}
}
