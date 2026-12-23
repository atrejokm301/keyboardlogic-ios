import AVFoundation
import SpikeKit

/// Route 3 (Direct): the keyboard tries to record by itself with AVAudioEngine.
/// Apple says keyboards have no microphone, and this can get the keyboard killed — which is
/// why it runs last and why the keyboard leaves a "pending" marker before starting it.
final class DirectMicProbe {
    private let seconds: Double
    private var result: ProbeResult
    private let onStep: (String) -> Void
    private let onLevel: (Double) -> Void
    private var completion: ((ProbeResult, Data?) -> Void)?

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var accumulator = LevelAccumulator()
    private var samples: [Float] = []
    private var target = 0
    private var sampleRate: Double = 0
    private var done = false
    private var tapInstalled = false
    private var cancelledReason: String?
    private var tapTime = Date()
    private var firstAudioMilliseconds: Double?

    init(seconds: Double, result: ProbeResult,
         onStep: @escaping (String) -> Void, onLevel: @escaping (Double) -> Void) {
        self.seconds = seconds
        self.result = result
        self.onStep = onStep
        self.onLevel = onLevel
    }

    /// The keyboard closed mid-test: release the microphone now.
    deinit {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func run(completion: @escaping (ProbeResult, Data?) -> Void) {
        self.completion = completion
        tapTime = Date()
        step("iOS mic permission seen by the keyboard: \(Self.permissionText())")
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothA2DP])
            step("setCategory(playAndRecord) OK")
        } catch {
            return fail("setCategory failed: \(FourCC.describe(error))")
        }
        do {
            try session.setActive(true)
            step("setActive(true) OK")
        } catch {
            return fail("setActive failed: \(FourCC.describe(error))")
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        step("Input format: \(Int(format.sampleRate)) Hz, \(format.channelCount) ch")
        guard format.sampleRate > 0, format.channelCount > 0 else {
            deactivate()
            return fail("No input format (0 Hz): iOS gives the keyboard no microphone")
        }
        sampleRate = format.sampleRate
        target = Int(format.sampleRate * seconds)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.consume(buffer)
        }
        tapInstalled = true
        do {
            try engine.start()
            step("engine.start() OK — speak now")
        } catch {
            input.removeTap(onBus: 0)
            tapInstalled = false
            deactivate()
            return fail("engine.start failed: \(FourCC.describe(error))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 2) { [weak self] in
            self?.finish(reason: "time limit")
        }
    }

    /// Stops now (for example, the keyboard is closing). The result says CANCELLED, not FAIL.
    func cancel(reason: String) {
        lock.lock()
        let alreadyDone = done
        lock.unlock()
        guard !alreadyDone else { return }
        cancelledReason = reason
        finish(reason: "cancelled: \(reason)")
    }

    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let all = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        var reachedTarget = false
        var isFirst = false
        lock.lock()
        if !done, samples.count < target {
            isFirst = samples.isEmpty
            let part = UnsafeBufferPointer(rebasing: all[0..<min(all.count, target - samples.count)])
            accumulator.add(part)
            samples.append(contentsOf: part)
            reachedTarget = samples.count >= target
        }
        lock.unlock()

        var chunkLevel = LevelAccumulator()
        chunkLevel.add(all)
        let decibels = LevelSummary.dbfs(chunkLevel.rms)
        let arrived = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if isFirst { self.firstAudioMilliseconds = arrived.timeIntervalSince(self.tapTime) * 1000 }
            self.onLevel(decibels)
            if reachedTarget { self.finish(reason: "got \(Int(self.seconds)) s") }
        }
    }

    private func finish(reason: String) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        let captured = samples
        let summary = accumulator.summary
        lock.unlock()

        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            tapInstalled = false
        }
        deactivate()
        step("Stopped (\(reason)) after \(captured.count) samples")

        var final = result
        final.level = summary
        final.sampleRate = sampleRate
        final.capturedSeconds = sampleRate > 0 ? Double(captured.count) / sampleRate : 0
        final.firstAudioMilliseconds = firstAudioMilliseconds
        final.cancelledReason = cancelledReason
        final.capturedAudio = summary.hasSignal
        if !summary.hasSignal {
            final.error = captured.isEmpty ? "No audio frames arrived" : "Only digital silence (all zeros)"
        }
        let wav = captured.isEmpty ? nil : WAVEncoder.mono16(samples: captured, sampleRate: Int(sampleRate.rounded()))
        completion?(final, wav)
        completion = nil
    }

    private func fail(_ message: String) {
        lock.lock()
        done = true
        lock.unlock()
        step("✗ " + message)
        var final = result
        final.error = message
        final.capturedAudio = false
        completion?(final, nil)
        completion = nil
    }

    private func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            step("Audio session released (setActive false)")
        } catch {
            step("✗ Releasing the audio session failed: \(FourCC.describe(error))")
        }
    }

    private func step(_ text: String) {
        result.steps.append(text)
        onStep(text)
    }

    private static func permissionText() -> String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return "granted"
        case .denied: return "denied"
        case .undetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }
}
