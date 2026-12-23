import Foundation

/// Collects exactly `frames` samples after `arm(...)`, then calls the completion once.
/// Thread-safe: `consume` runs on the audio thread, everything else anywhere.
public final class CaptureBuffer {
    private let lock = NSLock()
    private var remaining = 0
    private var samples: [Float] = []
    private var accumulator = LevelAccumulator()
    private var completion: (([Float], LevelSummary) -> Void)?

    public init() {}

    public var isArmed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return remaining > 0
    }

    /// Starts collecting. `frames <= 0` arms nothing and never completes.
    public func arm(frames: Int, completion: @escaping ([Float], LevelSummary) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        remaining = max(0, frames)
        samples = []
        samples.reserveCapacity(remaining)
        accumulator = LevelAccumulator()
        self.completion = remaining > 0 ? completion : nil
    }

    public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        remaining = 0
        samples = []
        completion = nil
    }

    public func consume(_ chunk: UnsafeBufferPointer<Float>) {
        var finished: (([Float], LevelSummary) -> Void, [Float], LevelSummary)?
        lock.lock()
        if remaining > 0, let completion {
            let take = min(remaining, chunk.count)
            let part = UnsafeBufferPointer(rebasing: chunk[0..<take])
            samples.append(contentsOf: part)
            accumulator.add(part)
            remaining -= take
            if remaining == 0 {
                finished = (completion, samples, accumulator.summary)
                self.completion = nil
                samples = []
            }
        }
        lock.unlock()
        // Call outside the lock so the completion may re-arm.
        if let finished {
            finished.0(finished.1, finished.2)
        }
    }

    public func consume(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { consume($0) }
    }
}
