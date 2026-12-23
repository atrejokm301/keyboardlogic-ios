import ETShim
import ExecuTorch
import Foundation
import SpikeKit

/// Beta 21: FUTO Swipe's network on a swipe (see Package.swift): for each of 32 moments along the swipe,
/// how likely each key is to be the letter being swiped then, or none. `NeuralSwipeDecoder` (SpikeKit)
/// turns that into words. Not safe to use from two threads at once.
public final class SwipeNetwork {
    /// The network's output has this many moments.
    public static let frames = 32

    private let module: Module
    private let keyCount: Int
    private let keyTensor: Tensor<Float>
    private let maskTensor: Tensor<Bool>

    /// Loads the network at `path` for these keys (at most 64). Throws when it can't be read or run.
    public init(modelAt path: String, keys: SwipeKeys) throws {
        _ = Self.oneThread
        let layout = SwipeNetworkInput.keyCentres(keys)
        keyCount = min(keys.letters.count, SwipeNetworkInput.maxKeys)
        keyTensor = Tensor<Float>(layout.centres, shape: [1, SwipeNetworkInput.maxKeys, 2])
        maskTensor = Tensor<Bool>(layout.mask, shape: [1, SwipeNetworkInput.maxKeys])
        module = Module(filePath: path)
        try module.load("forward")
    }

    /// The thread pool XNNPACK runs on gets one thread: for a network this small, handing work between
    /// threads costs more than it saves (on the Mac 0.3 ms a swipe on one, 1.1 ms on the default pool).
    private static let oneThread: Bool = et_set_threads(1) == 1

    /// The network's output for this swipe: `frames` rows of the keys' log-probabilities, in the keys'
    /// order, then the blank's (what `NeuralSwipeDecoder.decode` takes). Nil if the network failed.
    public func emissions(_ track: [TimedKeyPoint]) -> [Float]? {
        let input = Tensor<Float>(SwipeNetworkInput.features(track), shape: [1, 2, SwipeNetworkInput.points])
        guard let outputs = try? module.forward(input, keyTensor, maskTensor),
              let output: Tensor<Float> = outputs.first?.tensor() else { return nil }
        let all = output.scalars()
        let width = SwipeNetworkInput.maxKeys + 1, kept = keyCount + 1
        guard all.count == Self.frames * width else { return nil }
        var result = [Float](repeating: 0, count: Self.frames * kept)
        for frame in 0..<Self.frames {
            for key in 0..<keyCount { result[frame * kept + key] = all[frame * width + key] }
            result[frame * kept + keyCount] = all[frame * width + width - 1]
        }
        return result
    }
}
