import AVFoundation
import UIKit
import WebKit
import SpikeKit

/// Route 1 (Web): a hidden 1×1 WKWebView records with getUserMedia. WebKit captures audio in its
/// own processes, so the keyboard's own microphone ban doesn't apply. The page streams 16 kHz
/// Int16 PCM back to Swift (made from WebKit's own rate by `MicResampler` since build 27).
///
/// Page logic adapted from stephancill/ios-keyboard-dictation (MIT License,
/// https://github.com/stephancill/ios-keyboard-dictation), including its dead-man's switch:
/// if this side stops sending heartbeats for 3 s, the page turns the microphone off by itself.
final class WebMicProbe: NSObject, WKUIDelegate, WKNavigationDelegate, ScriptMessageTarget {
    static let targetRate = 16_000
    /// Never fetched: it only gives the page the secure context getUserMedia needs. Dictation uses it too.
    static let baseURL = URL(string: "https://kbmictest.invalid/")

    private let seconds: Double
    private var result: ProbeResult
    private let onStep: (String) -> Void
    private let onLevel: (Double) -> Void
    /// Writes straight to the keyboard's log file, for lines that come after its screen is gone.
    private let lateNote: (String) -> Void
    /// Test 1b: the keyboard takes the audio focus before WebKit and lets go after.
    private let keepMusic: Bool
    private var completion: ((ProbeResult, Data?) -> Void)?

    private var webView: WKWebView?
    private var heartbeat: Timer?
    private var timeout: DispatchWorkItem?
    private var samples: [Float] = []
    private var accumulator = LevelAccumulator()
    private var chunkCount = 0
    private var tapTime = Date()
    private var lastLevelUpdate = Date.distantPast
    private var permissionDecision: String?
    private var cancelledReason: String?
    private var finished = false
    /// Delivers the result; set during the wind-down, nil once delivered.
    private var pendingDelivery: (() -> Void)?
    private var stoppedAt: Date?
    private var otherAudioBefore = false
    private var otherAudioLine: String?

    // Test 1b
    private var audioFocusHeld = false
    private var interruptionObserver: NSObjectProtocol?
    private var interruptedAt: Date?
    private var interruptionEndedAt: Date?
    private var onInterruptionEnded: (() -> Void)?

    /// Longest wait for WebKit to report the mic off before the keyboard switches it off itself.
    private static let micOffLimit = 2.0

    init(seconds: Double, result: ProbeResult, keepMusic: Bool = false,
         onStep: @escaping (String) -> Void, onLevel: @escaping (Double) -> Void,
         lateNote: @escaping (String) -> Void = { _ in }) {
        self.seconds = seconds
        self.result = result
        self.keepMusic = keepMusic
        self.onStep = onStep
        self.onLevel = onLevel
        self.lateNote = lateNote
    }

    /// The keyboard screen was released mid-test: stop our timers, switch the mic off, drop the web
    /// view and give the audio focus back. If anything survives, the page's own 3-s switch turns the
    /// mic off.
    deinit {
        heartbeat?.invalidate()
        timeout?.cancel()
        webView?.setMicrophoneCaptureState(.none)
        webView?.evaluateJavaScript("stopCapture(); 0")
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "capture")
        webView?.removeFromSuperview()
        if audioFocusHeld {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    /// Stops now (for example, the keyboard is closing). The result says CANCELLED, not FAIL. If the
    /// recording already finished and only the wind-down is left, that is cut short and the result
    /// (still OK) is delivered at once.
    func cancel(reason: String) {
        guard !finished else {
            guard pendingDelivery != nil else { return }
            result.notes.append("The keyboard closed during the wind-down (\(reason)); everything was finished at once")
            return closeNow()
        }
        cancelledReason = reason
        fail("Cancelled: \(reason)")
    }

    func run(in host: UIView, completion: @escaping (ProbeResult, Data?) -> Void) {
        self.completion = completion
        tapTime = Date()
        otherAudioBefore = AVAudioSession.sharedInstance().isOtherAudioPlaying
        if keepMusic { takeAudioFocusFirst() }
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(WeakScriptHandler(self), name: "capture")

        // It must stay inside the keyboard's window (not hidden, not detached) or WebKit throttles it.
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.uiDelegate = self
        webView.navigationDelegate = self
        host.addSubview(webView)
        host.sendSubviewToBack(webView)
        self.webView = webView

        step("Hidden web view added; loading the page")
        // An https base URL (never fetched) gives the page the secure context getUserMedia needs.
        webView.loadHTMLString(Self.page, baseURL: Self.baseURL)

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fail("Timed out: only \(self.chunkCount) audio chunks in \(Int(self.seconds + 10)) s")
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 10, execute: work)
    }

    // MARK: Messages from the page

    func handle(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        if type == "stopped" {
            // Log only: the page reports its track states after stopping them.
            step("Page stopped its microphone tracks (\(message["tracks"] as? String ?? "?"))")
            return
        }
        guard !finished else { return }
        switch type {
        case "ready":
            let secure = (message["secure"] as? Bool) == true ? "yes" : "NO"
            let media = (message["mediaDevices"] as? Bool) == true ? "yes" : "NO"
            step("Page ready (secure context: \(secure), mediaDevices: \(media)); calling getUserMedia")
            if keepMusic {
                step("Music test: other audio playing just before getUserMedia: "
                     + Self.yesNo(AVAudioSession.sharedInstance().isOtherAudioPlaying))
            }
            startCapture()
        case "started":
            step("getUserMedia OK; WebKit audio at \(message["sampleRate"] ?? "?") Hz; mic: \(message["track"] ?? "?"); "
                 + "processing: \(message["processing"] ?? "?")")
        case "audio":
            guard let base64 = message["data"] as? String, let values = PCM16.decodeBase64LE(base64) else { return }
            receive(PCM16.floats(from: values))
        case "interrupted", "failed":
            fail("\(type): \(message["reason"] as? String ?? "unknown")")
        default:
            break
        }
    }

    private func startCapture() {
        // .common mode: keeps beating while the log view scrolls (default mode would pause it).
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.webView?.evaluateJavaScript("captureHeartbeat(); 0")
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
        webView?.evaluateJavaScript("startCapture(); 0") { [weak self] _, error in
            if let error { self?.fail("startCapture failed: \(error.localizedDescription)") }
        }
    }

    private func receive(_ chunk: [Float]) {
        if chunkCount == 0 {
            let milliseconds = Date().timeIntervalSince(tapTime) * 1000
            result.firstAudioMilliseconds = milliseconds
            step(String(format: "First audio %.0f ms after the tap — speak now (WebKit says the mic is %@)",
                        milliseconds, Self.describe(webView?.microphoneCaptureState)))
        }
        chunkCount += 1

        if Date().timeIntervalSince(lastLevelUpdate) > 0.1 {
            lastLevelUpdate = Date()
            var chunkLevel = LevelAccumulator()
            chunkLevel.add(chunk)
            onLevel(LevelSummary.dbfs(chunkLevel.rms))
        }

        let target = Int(seconds * Double(Self.targetRate))
        let take = min(chunk.count, target - samples.count)
        guard take > 0 else { return }
        let part = chunk.prefix(take)
        samples.append(contentsOf: part)
        accumulator.add(part)
        if samples.count >= target { complete() }
    }

    // MARK: Finishing

    private func complete() {
        guard !finished else { return }
        finished = true
        var final = result
        final.level = accumulator.summary
        final.sampleRate = Double(Self.targetRate)
        final.capturedSeconds = Double(samples.count) / Double(Self.targetRate)
        final.capturedAudio = accumulator.summary.hasSignal
        if !final.capturedAudio { final.error = "Only digital silence (all zeros)" }
        final.notes.append("Audio chunks received: \(chunkCount)")
        final.notes.append("WebKit asked for mic permission: \(permissionDecision ?? "no")")
        final.notes.append("CPU numbers cover the keyboard only; WebKit's own processes are not included")
        let wav = samples.isEmpty ? nil : WAVEncoder.mono16(samples: samples, sampleRate: Self.targetRate)
        tearDown { [weak self] in self?.deliver(final, wav) }
    }

    private func fail(_ message: String) {
        guard !finished else { return }
        finished = true
        step("✗ " + message)
        var final = result
        final.error = message
        final.cancelledReason = cancelledReason
        final.capturedAudio = false
        if !samples.isEmpty {
            final.level = accumulator.summary
            final.notes.append("Partial audio before the failure: \(samples.count) samples")
        }
        tearDown { [weak self] in self?.deliver(final, nil) }
    }

    /// Stops the microphone and checks WebKit's own mic state every 50 ms from the stop until it
    /// says off; after 2 s the keyboard switches it off itself (and waits at most 1 s more for WebKit
    /// to confirm). Then removes the web view, hands audio back and delivers. When the keyboard is
    /// closing, all of that happens at once instead.
    private func tearDown(then done: @escaping () -> Void) {
        timeout?.cancel()
        timeout = nil
        heartbeat?.invalidate()
        heartbeat = nil
        pendingDelivery = done
        guard let webView else { return handBack() }
        stoppedAt = Date()
        step("Stopping the mic (WebKit says it is \(Self.describe(webView.microphoneCaptureState)) at the stop)")
        webView.evaluateJavaScript("stopCapture(); 0")
        if cancelledReason != nil { return closeNow() }
        checkMicOff(webView)
    }

    private func checkMicOff(_ webView: WKWebView) {
        guard pendingDelivery != nil, self.webView === webView, let stoppedAt else { return }
        switch MicOffCheck.decide(isOff: webView.microphoneCaptureState == .none,
                                  elapsed: Date().timeIntervalSince(stoppedAt), limit: Self.micOffLimit) {
        case .off(let milliseconds):
            step("Mic off: WebKit reports no capture \(milliseconds) ms after the stop")
            removeWebView()
            handBack()
        case .keepWaiting:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.checkMicOff(webView)
            }
        case .force(let milliseconds):
            let before = "WebKit still said the mic was \(Self.describe(webView.microphoneCaptureState)) "
                + "\(milliseconds) ms after the stop → switched it off from the keyboard"
            let finish = Once<String> { [weak self] line in
                guard let self, self.pendingDelivery != nil, self.webView === webView else { return }
                self.step(line)
                self.removeWebView()
                self.handBack()
            }
            webView.setMicrophoneCaptureState(.none) {
                finish(before + " (now \(Self.describe(webView.microphoneCaptureState)))")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                finish(before + " (WebKit did not confirm within 1 s)")
            }
        }
    }

    /// The keyboard is closing: mic off, web view out, audio focus given back and the result
    /// delivered, all now, while the keyboard screen still exists. WebKit's mic state is still
    /// watched for up to 2 s afterwards, for the log only.
    private func closeNow() {
        guard pendingDelivery != nil else { return }
        if let webView {
            webView.setMicrophoneCaptureState(.none)
            if let stoppedAt { Self.watchMicOff(webView, since: stoppedAt, note: lateNote) }
            removeWebView()
        }
        releaseAudioFocus(because: "the keyboard is closing")
        let seen = otherAudioLine ?? "Other audio (Music) playing: before the test \(Self.yesNo(otherAudioBefore))"
        result.notes.append(seen + " (not re-checked: the keyboard was closing)")
        deliverPending()
    }

    /// Log-only check after the keyboard closed. Holds the web view for at most about 2 s.
    private static func watchMicOff(_ webView: WKWebView, since stopped: Date, note: @escaping (String) -> Void) {
        switch MicOffCheck.decide(isOff: webView.microphoneCaptureState == .none,
                                  elapsed: Date().timeIntervalSince(stopped), limit: micOffLimit) {
        case .off(let milliseconds):
            note("Mic off (checked after the keyboard closed): WebKit reports no capture \(milliseconds) ms after the stop")
        case .keepWaiting:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { watchMicOff(webView, since: stopped, note: note) }
        case .force(let milliseconds):
            note("After the keyboard closed, WebKit still said the mic was \(describe(webView.microphoneCaptureState)) "
                 + "\(milliseconds) ms after the stop → switched it off again")
            webView.setMicrophoneCaptureState(.none)
        }
    }

    private func removeWebView() {
        guard let webView else { return }
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "capture")
        webView.uiDelegate = nil
        webView.navigationDelegate = nil
        webView.removeFromSuperview()
        self.webView = nil
        step("Web view removed")
    }

    private static func describe(_ state: WKMediaCaptureState?) -> String {
        guard let state else { return "unknown (no web view)" }
        switch state {
        case .none: return "off"
        case .active: return "ON"
        case .muted: return "muted"
        @unknown default: return "unknown"
        }
    }

    private static func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

    /// Records whether other audio (Music, Spotify) was playing before and after, and tries to hand
    /// audio back. Test 1 keeps build 2's attempt, which turned out to reach no one: a
    /// mixable session released with notifyOthersOnDeactivation. Test 1b lets go of the audio focus
    /// the keyboard took before WebKit did. Never fails the test.
    private func handBack() {
        guard pendingDelivery != nil else { return }
        otherAudioLine = "Other audio (Music) playing: before the test \(Self.yesNo(otherAudioBefore)), "
            + "after the mic stopped \(Self.yesNo(AVAudioSession.sharedInstance().isOtherAudioPlaying))"
        if keepMusic {
            releaseAudioFocusAfterWebKit { [weak self] in
                self?.recheckOtherAudio(at: [1, 2.5], since: Date(), label: "after the keyboard let go")
            }
        } else {
            let session = AVAudioSession.sharedInstance()
            do {
                // .ambient mixes with other audio by itself (Apple allows .mixWithOthers only on other categories).
                try session.setCategory(.ambient, mode: .default)
                try session.setActive(true)
                try session.setActive(false, options: .notifyOthersOnDeactivation)
                step("Asked iOS to let paused audio resume (notifyOthersOnDeactivation)")
            } catch {
                step("Could not hand audio back: \(FourCC.describe(error))")
            }
            recheckOtherAudio(at: [1], since: Date(), label: "after handing audio back")
        }
    }

    /// Checks again at each delay (seconds since `start`), then saves the line in the notes and delivers.
    private func recheckOtherAudio(at delays: ArraySlice<Double>, since start: Date, label: String) {
        guard pendingDelivery != nil else { return }
        guard let next = delays.first else {
            if let otherAudioLine { result.notes.append(otherAudioLine) }
            return deliverPending()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, next - Date().timeIntervalSince(start))) { [weak self] in
            guard let self, self.pendingDelivery != nil else { return }
            let playing = Self.yesNo(AVAudioSession.sharedInstance().isOtherAudioPlaying)
            self.otherAudioLine = (self.otherAudioLine ?? "") + String(format: ", %g s %@ %@", next, label, playing)
            self.recheckOtherAudio(at: delays.dropFirst(), since: start, label: label)
        }
    }

    // MARK: Test 1b (keep the music)

    /// WebKit's capture session pauses a music app, then lets go without telling it to resume (iOS sends
    /// that app a "non-resumable" end). Here the keyboard pauses the music first, with its own
    /// playback-only, non-mixable session, so the music app waits on the keyboard; the keyboard then lets
    /// go with notifyOthersOnDeactivation, which should tell it to resume.
    private func takeAudioFocusFirst() {
        let session = AVAudioSession.sharedInstance()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] notification in
            self?.keyboardAudioInterrupted(notification)
        }
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            audioFocusHeld = true
            step("Music test: the keyboard took the audio focus first (playback, not mixable); "
                 + "other audio playing now: \(Self.yesNo(session.isOtherAudioPlaying))")
        } catch {
            step("Music test: the keyboard could not take the audio focus: \(FourCC.describe(error))")
        }
    }

    private func keyboardAudioInterrupted(_ notification: Notification) {
        let info = notification.userInfo ?? [:]
        let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
        let when = String(format: "%.0f ms after the tap", Date().timeIntervalSince(tapTime) * 1000)
        switch type {
        case .began:
            interruptedAt = Date()
            let reason = (info[AVAudioSessionInterruptionReasonKey] as? UInt).map { "reason code \($0)" } ?? "no reason given"
            step("Music test: the keyboard's audio was interrupted \(when) (\(reason))")
        case .ended:
            interruptionEndedAt = Date()
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            step("Music test: that interruption ended \(when) (iOS says resume: \(Self.yesNo(options.contains(.shouldResume))))")
            onInterruptionEnded?()
        default:
            step("Music test: an audio interruption of unknown type \(when)")
        }
    }

    /// Lets go once WebKit has ended its interruption of the keyboard's session (so WebKit let go
    /// first), or after 1.5 s at most.
    private func releaseAudioFocusAfterWebKit(then done: @escaping () -> Void) {
        guard audioFocusHeld else { return done() }
        guard interruptedAt != nil, interruptionEndedAt == nil else {
            releaseAudioFocus(because: interruptedAt == nil ? "WebKit never interrupted the keyboard's audio"
                                                            : "WebKit had already ended its interruption")
            return done()
        }
        let release = Once<String> { [weak self] why in
            guard let self, self.pendingDelivery != nil else { return }
            self.releaseAudioFocus(because: why)
            done()
        }
        onInterruptionEnded = { release("WebKit ended its interruption") }
        step("Music test: waiting for WebKit to end its interruption of the keyboard's audio (1.5 s at most)…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            release("1.5 s passed without WebKit ending its interruption")
        }
    }

    /// Gives the audio focus back with notifyOthersOnDeactivation. If WebKit interrupted the
    /// keyboard's session, iOS already made it inactive, so the keyboard first takes it back.
    private func releaseAudioFocus(because why: String) {
        guard audioFocusHeld else { return }
        audioFocusHeld = false
        onInterruptionEnded = nil
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        let session = AVAudioSession.sharedInstance()
        var line = String(format: "Music test: letting go %.0f ms after the tap (%@; interrupted: %@, interruption ended: %@)",
                          Date().timeIntervalSince(tapTime) * 1000, why,
                          Self.yesNo(interruptedAt != nil), Self.yesNo(interruptionEndedAt != nil))
        if interruptedAt != nil {
            do {
                try session.setActive(true)
                line += " → took the focus back: OK"
            } catch {
                line += " → taking the focus back failed: \(FourCC.describe(error))"
            }
        }
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            line += " → let go with notifyOthersOnDeactivation: OK"
        } catch {
            line += " → letting go failed: \(FourCC.describe(error))"
        }
        step(line)
    }

    private func deliverPending() {
        guard let done = pendingDelivery else { return }
        pendingDelivery = nil
        done()
    }

    private func deliver(_ final: ProbeResult, _ wav: Data?) {
        var final = final
        final.steps = result.steps
        final.notes += result.notes.filter { !final.notes.contains($0) }
        completion?(final, wav)
        completion = nil
    }

    private func step(_ text: String) {
        result.steps.append(text)
        onStep(text)
    }

    // MARK: WKUIDelegate / WKNavigationDelegate

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Skips WebKit's own prompt only; the app's iOS microphone permission still applies.
        let grant = type == .microphone && frame.isMainFrame && origin.host == Self.baseURL?.host
        let decision = grant ? "granted" : "DENIED"
        permissionDecision = decision
        step("WebKit asked for \(type == .microphone ? "the microphone" : "the camera") for "
             + "\(origin.protocol)://\(origin.host) (main frame: \(frame.isMainFrame ? "yes" : "no")) → \(decision)")
        decisionHandler(grant ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only our inline page may load; nothing else can navigate this web view.
        let url = navigationAction.request.url
        let isOurPage = url?.absoluteString == "about:blank" || url?.host == Self.baseURL?.host
        decisionHandler(isOurPage ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail("Page failed to load: \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail("WebKit's content process ended")
    }

    // MARK: The page

    /// The capture page, shared with dictation (`WebMicRecorder`).
    static let page = #"""
    <!doctype html><html><body><script>
    const targetRate = 16000;
    \#(MicResampler.script)
    const post = (message) => { try { window.webkit.messageHandlers.capture.postMessage(message); } catch (_) {} };
    const encode = (samples) => {
      const bytes = new Uint8Array(samples.buffer, samples.byteOffset, samples.length * 2);
      let binary = '';
      for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
      return btoa(binary);
    };
    let lastHeartbeat = performance.now();
    window.captureHeartbeat = () => { lastHeartbeat = performance.now(); };
    let stopCapture = () => {};
    window.stopCapture = () => stopCapture();
    // raw (2026-12-11, a test switch in the app): ask for the microphone without iOS's voice processing.
    window.startCapture = async (raw) => {
      let stopping = false, stream, context, source, processor, sink, watchdog;
      const audioSession = navigator.audioSession;
      const previousType = audioSession ? audioSession.type : 'auto';
      const cleanup = () => {
        if (stopping) return;
        stopping = true;
        clearInterval(watchdog);
        if (processor) { processor.onaudioprocess = null; processor.disconnect(); }
        if (source) source.disconnect();
        if (sink) sink.disconnect();
        if (stream) stream.getTracks().forEach((track) => track.stop());
        if (context) context.close().catch(() => {});
        try { if (audioSession) audioSession.type = previousType; } catch (_) {}
        post({ type: 'stopped', tracks: stream ? stream.getTracks().map((track) => track.readyState).join(',') : 'none' });
      };
      const interrupted = (reason) => { if (!stopping) { cleanup(); post({ type: 'interrupted', reason }); } };
      stopCapture = cleanup;
      try {
        try { if (audioSession) audioSession.type = 'play-and-record'; } catch (_) {}
        // voiceIsolation (build 11): a browser that doesn't know it ignores it; the
        // 'started' message says which of these WebKit actually turned on.
        stream = await navigator.mediaDevices.getUserMedia({
          audio: raw
            ? { echoCancellation: false, noiseSuppression: false, autoGainControl: false, voiceIsolation: false }
            : { echoCancellation: true, noiseSuppression: true, autoGainControl: true, voiceIsolation: true },
        });
        if (stopping) { stream.getTracks().forEach((track) => track.stop()); return; }
        // Arm the dead-man's switch as soon as the mic is open.
        lastHeartbeat = performance.now();
        watchdog = setInterval(() => { if (performance.now() - lastHeartbeat > 3000) interrupted('native-heartbeat-expired'); }, 500);
        const track = stream.getAudioTracks()[0];
        track.onended = () => interrupted('track-ended');
        // Created only now: an AudioContext can take audio focus or move Bluetooth audio.
        context = new AudioContext({ latencyHint: 'interactive' });
        await context.resume();
        if (stopping) return;
        processor = context.createScriptProcessor(1024, 1, 1);
        sink = context.createGain();
        sink.gain.value = 0;
        processor.connect(sink);
        sink.connect(context.destination);
        source = context.createMediaStreamSource(stream);
        source.connect(processor);
        context.onstatechange = () => { if (context.state !== 'running') interrupted('context-' + context.state); };
        if (audioSession) audioSession.onstatechange = () => { if (audioSession.state === 'interrupted') interrupted('audio-session-interrupted'); };
        // Build 27: a real low-pass on the way down to 16 kHz (`MicResampler`), not an average of
        // neighbours, so "s", "f" and "sh" don't fold back into the speech band.
        const resampler = makeResampler(context.sampleRate, targetRate);
        processor.onaudioprocess = (event) => {
          const samples = resampler.push(event.inputBuffer.getChannelData(0));
          if (samples.length === 0) return;
          const output = new Int16Array(samples.length);
          for (let i = 0; i < samples.length; i++) output[i] = Math.max(-1, Math.min(1, samples[i])) * 32767;
          post({ type: 'audio', data: encode(output) });
        };
        // Only for the log: a failure here must never stop a mic that works.
        let processing = 'unknown';
        try {
          const supported = navigator.mediaDevices.getSupportedConstraints ? navigator.mediaDevices.getSupportedConstraints() : {};
          const settings = track.getSettings ? track.getSettings() : {};
          processing = ['echoCancellation', 'noiseSuppression', 'autoGainControl', 'voiceIsolation']
            .map((name) => name + ' ' + (!supported[name] ? 'n/a' : settings[name] === true ? 'on' : settings[name] === false ? 'off' : '?'))
            .join(', ');
        } catch (error) {}
        post({ type: 'started', sampleRate: context.sampleRate, track: track.label + (track.muted ? ' (muted)' : ''), processing });
      } catch (error) {
        if (stopping) return;
        cleanup();
        post({ type: 'failed', reason: ((error && error.name) || 'Error') + ': ' + ((error && error.message) || String(error)) });
      }
    };
    window.addEventListener('pagehide', () => stopCapture());
    post({ type: 'ready', secure: window.isSecureContext, mediaDevices: !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia) });
    </script></body></html>
    """#
}

/// Whatever reads the capture page's messages: the probe, or dictation's recorder.
protocol ScriptMessageTarget: AnyObject {
    func handle(_ body: Any)
}

/// Breaks the retain cycle between WKUserContentController and whoever reads the page.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: ScriptMessageTarget?

    init(_ target: ScriptMessageTarget) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message.body)
    }
}
