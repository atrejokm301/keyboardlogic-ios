import AVFoundation
import SwiftUI
import UIKit
import SpikeKit

/// Route 2 (App), app side: keeps the microphone running in the background (orange dot on) until
/// the keyboard asks for one 3-s recording, then saves it, tells the keyboard, and turns the mic
/// off. One recording per session. It also stops when the keyboard says "stop" (before tests 1
/// and 3) and, no matter what, 5 minutes after it started. Everything it does goes into
/// Library/MicTestLogs/log-app.txt, which the keyboard and devicectl can read.
final class AppMicSession: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var status = "Not running"
    @Published private(set) var idleCPU: Double?
    @Published private(set) var lastCapture: String?

    private let engine = AVAudioEngine()
    private let buffer = CaptureBuffer()
    private let state = SharedState.appGroup(MicTestIDs.appGroup)
    private let store = ResultStore.appGroup(MicTestIDs.appGroup)
    private let systemText = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion) \(DeviceInfo.modelIdentifier())"
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    private var requestObserver: DarwinObserver?
    private var stopObserver: DarwinObserver?
    private var foregroundObserver: NSObjectProtocol?
    private var heartbeat: Timer?
    private var cpuTimer: Timer?
    private var cpuWindow = CPUWindow()
    private var windowIsCleanBackground = false
    private var sessionStarted = Date()
    private var sampleRate: Double = 0
    private var capturing = false
    private var lastHandledRequest: String?
    private var captureFallback: DispatchWorkItem?
    private let events = EventLog.appGroup(LogFiles.app, maxBytes: LogFiles.smallCap)
    private var systemObservers: [NSObjectProtocol] = []
    /// Any app can post the public request signal: ignored ones are logged at most once a second.
    private var lastSignalNote = Date.distantPast
    private var unloggedSignals = 0
    private var beatCount = 0
    private var heartbeatFailed = false

    private static let maxSessionLength: TimeInterval = 300
    private static let cpuWindowLength: TimeInterval = 5
    private static let seconds = 3.0

    init() {
        record("App launched: build \(build ?? "?"), process \(getpid())")
        if let container = MicTestFolders.container() {
            RootStateSnapshot.takeOnce(container: container, into: MicTestFolders.logs(inContainer: container),
                                       by: "app build \(build ?? "?")")
        }
        observeSystemEvents()
    }

    /// One line in the app's log. Never fails the session.
    func record(_ line: String) {
        events?.append(line)
    }

    func start(reason: String) {
        record("Session start asked (\(reason)); mic permission: \(Self.describe(AVAudioApplication.shared.recordPermission))")
        guard !running else {
            record("Session was already running")
            status = "Session already running. Go back to your app and tap 2."
            return
        }
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            startEngine(reason: reason)
        case .denied:
            status = "The microphone is off for \(Theme.appName). Turn it on in Settings › \(Theme.appName)."
        default:
            AVAudioApplication.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    if granted { self.startEngine(reason: reason) } else { self.status = "Microphone permission was denied." }
                }
            }
        }
    }

    func stop(reason: String) {
        guard running else {
            record("Stop asked (\(reason)), but no session was running")
            return
        }
        captureFallback?.cancel()
        captureFallback = nil
        buffer.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        var released = "mic off"
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            released = "mic stopped, but releasing the audio session failed: \(FourCC.describe(error))"
        }
        heartbeat?.invalidate()
        heartbeat = nil
        cpuTimer?.invalidate()
        cpuTimer = nil
        requestObserver = nil
        stopObserver = nil
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
        foregroundObserver = nil
        state?.clearHeartbeat()
        running = false
        capturing = false
        status = "\(reason) (\(released))"
        record("Session stopped: \(status)")
    }

    private func startEngine(reason: String) {
        let session = AVAudioSession.sharedInstance()
        do {
            // Built-in mic in, music keeps playing (mixWithOthers), AirPods stay in high quality (A2DP).
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker])
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                status = "No microphone input is available."
                record("✗ " + status)
                try? session.setActive(false)
                return
            }
            sampleRate = format.sampleRate
            let buffer = self.buffer
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { pcm, _ in
                guard let channel = pcm.floatChannelData?[0] else { return }
                buffer.consume(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))
            }
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            try? session.setActive(false)
            status = "Could not start the microphone: \(FourCC.describe(error))"
            record("✗ " + status)
            return
        }

        running = true
        sessionStarted = Date()
        beatCount = 0
        heartbeatFailed = false
        idleCPU = nil   // never report an earlier session's number as this one's
        record("Session running: \(Int(sampleRate)) Hz input, playAndRecord + mixWithOthers; other audio playing: "
               + "\(AVAudioSession.sharedInstance().isOtherAudioPlaying ? "yes" : "no"); app \(Self.describe(UIApplication.shared.applicationState))")
        if state == nil { record("✗ No shared folder: the keyboard cannot see this session") }
        // Only requests written after this moment count; an old ID left in the folder is ignored.
        lastHandledRequest = state?.requestID()
        status = "Session running (\(reason)). Go back to your app and tap 2."
        requestObserver = DarwinObserver(name: MicTestIDs.captureRequest) { [weak self] in
            DispatchQueue.main.async { self?.handleCaptureRequest() }
        }
        stopObserver = DarwinObserver(name: MicTestIDs.captureStop) { [weak self] in
            DispatchQueue.main.async { self?.stop(reason: "Stopped because the keyboard asked") }
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.windowIsCleanBackground = false
        }
        heartbeat = Self.commonTimer(every: 1) { [weak self] in self?.beat() }
        beat()
        startCPUWindow()
        cpuTimer = Self.commonTimer(every: Self.cpuWindowLength) { [weak self] in self?.sampleCPU() }
    }

    private func beat() {
        do {
            try state?.writeHeartbeat(Date().timeIntervalSince1970)
        } catch {
            if !heartbeatFailed { record("✗ Could not write the heartbeat: \(error.localizedDescription)") }
            heartbeatFailed = true
        }
        beatCount += 1
        if beatCount % 10 == 0 {
            // Shows until when the app really ran in the background: the last pulse before silence.
            record("Pulse: app \(Self.describe(UIApplication.shared.applicationState)), engine "
                   + "\(engine.isRunning ? "running" : "STOPPED"), other audio playing: "
                   + "\(AVAudioSession.sharedInstance().isOtherAudioPlaying ? "yes" : "no"), \(backgroundTimeText())")
        }
        if Date().timeIntervalSince(sessionStarted) > Self.maxSessionLength {
            stop(reason: "Stopped by itself 5 minutes after it started")
        }
    }

    // MARK: CPU while waiting

    private func startCPUWindow() {
        cpuWindow = CPUWindow()
        windowIsCleanBackground = UIApplication.shared.applicationState == .background && !capturing
    }

    /// Records this app's CPU only for windows spent entirely in the background with no recording.
    private func sampleCPU() {
        let percent = cpuWindow.percent()
        let clean = windowIsCleanBackground && !capturing
        startCPUWindow()
        if clean { idleCPU = percent }
    }

    deinit {
        systemObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: One recording

    private func handleCaptureRequest() {
        guard running, !capturing else {
            return noteIgnoredSignal("Got a request signal and ignored it (session \(running ? "on" : "off"), "
                                     + "already recording: \(capturing ? "yes" : "no"))")
        }
        let requestID = state?.requestID()
        guard CaptureRequestGate.shouldAccept(requestID: requestID, lastHandled: lastHandledRequest),
              let requestID else {
            return noteIgnoredSignal("Got a request signal; request \(Self.short(requestID)) ignored "
                                     + "(last handled: \(Self.short(lastHandledRequest)))")
        }
        record("Got the keyboard's request signal; request \(Self.short(requestID)) accepted → recording 3 s "
               + "(app \(Self.describe(UIApplication.shared.applicationState)), "
               + "other audio playing: \(AVAudioSession.sharedInstance().isOtherAudioPlaying ? "yes" : "no"))")
        lastHandledRequest = requestID
        capturing = true
        windowIsCleanBackground = false
        let started = Date()
        var result = ProbeResult(route: .appSession, system: systemText, hasFullAccess: nil, startedAt: started)
        result.requestID = requestID
        result.build = build
        result.steps.append("The app got the request while \(Self.describe(UIApplication.shared.applicationState))")
        buffer.arm(frames: Int(sampleRate * Self.seconds)) { [weak self] samples, level in
            DispatchQueue.main.async {
                self?.finishCapture(result, samples: samples, level: level, started: started)
            }
        }
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.capturing, self.lastHandledRequest == requestID else { return }
            self.buffer.cancel()
            var failed = result
            failed.error = "No audio reached the app within \(Int(Self.seconds + 3)) s"
            self.record("✗ " + (failed.error ?? ""))
            self.saveAndStop(failed, audio: nil)
        }
        captureFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds + 3, execute: fallback)
    }

    private func finishCapture(_ result: ProbeResult, samples: [Float], level: LevelSummary, started: Date) {
        guard capturing, lastHandledRequest == result.requestID else { return }
        var final = result
        final.level = level
        final.sampleRate = sampleRate
        final.capturedSeconds = sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        final.capturedAudio = level.hasSignal
        if !level.hasSignal { final.error = "Only digital silence (all zeros)" }
        final.steps.append(String(format: "Recorded %.1f s of audio in %.1f s", final.capturedSeconds ?? 0,
                                  Date().timeIntervalSince(started)))
        final.cpuIdleAfterPercent = idleCPU
        final.memoryPeakMB = ProcessMetrics.footprintBytes().map(ProcessMetrics.megabytes)
        final.notes.append("app mem = one reading of this app's memory at the end of the recording")
        final.notes.append(idleCPU == nil
            ? "app CPU while waiting: not measured (no full \(Int(Self.cpuWindowLength))-s window in the background before the request)"
            : "app CPU while waiting = this app's CPU in the last full \(Int(Self.cpuWindowLength))-s window it spent in the background, mic on, not recording")
        final.notes.append("No start delay is measured here: the app's mic is already running before the request")
        let wav = samples.isEmpty ? nil : WAVEncoder.mono16(samples: samples, sampleRate: Int(sampleRate.rounded()))
        saveAndStop(final, audio: wav)
    }

    /// Save → tell the keyboard → mic off, in that order.
    private func saveAndStop(_ result: ProbeResult, audio: Data?) {
        captureFallback?.cancel()
        captureFallback = nil
        var final = result
        final.finishedAt = Date()
        if let store {
            do {
                final = try store.save(final, audio: audio)
                record("Saved \(final.fileName ?? "?")")
            } catch {
                final.notes.append("Save failed: \(error)")
                record("✗ Save failed: \(error.localizedDescription)")
            }
        } else {
            record("✗ No results folder: nothing saved")
        }
        capturing = false
        lastCapture = final.oneLine
        record("Result: \(final.oneLine)")
        DarwinSignal.post(MicTestIDs.captureDone)
        record("Sent the done signal to the keyboard")
        stop(reason: "Recorded once and stopped")
    }

    // MARK: Log helpers

    private func noteIgnoredSignal(_ text: String) {
        let now = Date()
        guard now.timeIntervalSince(lastSignalNote) >= 1 else {
            unloggedSignals += 1
            return
        }
        lastSignalNote = now
        record(text + (unloggedSignals > 0 ? " (+\(unloggedSignals) more ignored signals not logged)" : ""))
        unloggedSignals = 0
    }

    /// Lifecycle and audio events, for the whole life of the app (this object lives as long as the app).
    private func observeSystemEvents() {
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, object: Any? = nil,
                   _ describe: @escaping (AppMicSession, Notification) -> String) {
            systemObservers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                guard let self else { return }
                self.record(describe(self, note))
            })
        }
        watch(UIApplication.didEnterBackgroundNotification) { session, _ in
            "App went to the background (session \(session.running ? "on" : "off"), \(session.backgroundTimeText()))"
        }
        watch(UIApplication.willEnterForegroundNotification) { session, _ in
            "App coming back to the foreground (session \(session.running ? "on" : "off"))"
        }
        watch(UIApplication.willTerminateNotification) { _, _ in "App is being closed" }
        watch(AVAudioSession.interruptionNotification) { _, note in Self.describeInterruption(note) }
        watch(AVAudioSession.routeChangeNotification) { _, note in Self.describeRouteChange(note) }
        watch(AVAudioSession.mediaServicesWereResetNotification) { _, _ in "iOS reset its media services (the mic session is gone)" }
        watch(.AVAudioEngineConfigurationChange, object: engine) { session, _ in
            "Audio engine configuration changed; engine running: \(session.engine.isRunning ? "yes" : "NO")"
        }
    }

    private func backgroundTimeText() -> String {
        let remaining = UIApplication.shared.backgroundTimeRemaining
        return remaining > 1_000_000 ? "no background time limit" : String(format: "%.0f s of background time left", remaining)
    }

    private static func describeInterruption(_ note: Notification) -> String {
        let info = note.userInfo ?? [:]
        let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
        switch type {
        case .began?:
            let reason = (info[AVAudioSessionInterruptionReasonKey] as? UInt).map { String($0) } ?? "none"
            return "Audio interruption BEGAN (reason \(reason))"
        case .ended?:
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            return "Audio interruption ended (should resume: \(options.contains(.shouldResume) ? "yes" : "no"))"
        default:
            return "Audio interruption of an unknown type"
        }
    }

    private static func describeRouteChange(_ note: Notification) -> String {
        let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).map { String($0) } ?? "?"
        let route = AVAudioSession.sharedInstance().currentRoute
        let inputs = route.inputs.map(\.portName).joined(separator: ", ")
        let outputs = route.outputs.map(\.portName).joined(separator: ", ")
        return "Audio route changed (reason \(reason)): in \(inputs.isEmpty ? "none" : inputs) · out \(outputs.isEmpty ? "none" : outputs)"
    }

    private static func describe(_ permission: AVAudioApplication.recordPermission) -> String {
        switch permission {
        case .granted: return "granted"
        case .denied: return "DENIED"
        case .undetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }

    private static func short(_ id: String?) -> String {
        id.map { String($0.prefix(8)) } ?? "none"
    }

    private static func commonTimer(every interval: TimeInterval, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in action() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private static func describe(_ state: UIApplication.State) -> String {
        switch state {
        case .active: return "on screen"
        case .inactive: return "inactive"
        case .background: return "in the BACKGROUND"
        @unknown default: return "in an unknown state"
        }
    }
}
