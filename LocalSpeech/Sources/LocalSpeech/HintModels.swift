import Accelerate
import CoreML
import FluidAudio
import Foundation
import SpikeKit

// Beta 31: the two offline models as the hint search (SpikeKit's `HintSearch`) asks them, one window of audio at a
// time. FluidAudio writes the dictation as before; these read the same audio again on the models it already loaded,
// and only listed words are taken from that second reading (`HintSplice`). FluidAudio has no way in for this, and its own
// word booster needs a second, English-only model (~130 MB with Parakeet), too much for a keyboard.

/// What the decoder remembers: its two states, and what it says about the next piece. Plain numbers, never Core ML's own
/// arrays: each of those holds a piece of shared memory iOS only has so many of, and running out ends the process.
struct DecoderMemory {
    let hidden: [Float]
    let cell: [Float]
    let said: [Float]
}

/// Offers Core ML arrays to write its answers into, made once and used at every step: it then makes none of its own, which
/// takes about a quarter off the second reading. Every output gets one (some of them backed is slower than none). Core ML may
/// still use its own, so the answers are always read from what it returns.
private func reusedAnswers(_ model: MLModel) throws -> MLPredictionOptions {
    let options = MLPredictionOptions()
    options.outputBackings = try model.modelDescription.outputDescriptionsByName.mapValues { output in
        guard let constraint = output.multiArrayConstraint else { throw HintModelError.shape }
        return try MLMultiArray(shape: constraint.shape, dataType: constraint.dataType)
    }
    return options
}

/// The decoder both models share in shape: one piece in, 640 numbers out. Its arrays are made once and filled again;
/// a window is read by one thread.
private final class PieceDecoder {
    static let width = 640
    private let model: MLModel
    private let states: Int
    private let options: MLPredictionOptions
    private let piece: MLMultiArray
    private let hidden: MLMultiArray
    private let cell: MLMultiArray
    private let input: MLDictionaryFeatureProvider

    init(_ model: MLModel, layers: Int) throws {
        self.model = model
        states = layers * Self.width
        let shape: [NSNumber] = [NSNumber(value: layers), 1, NSNumber(value: Self.width)]
        piece = try MLMultiArray(shape: [1, 1], dataType: .int32)
        hidden = try MLMultiArray(shape: shape, dataType: .float32)
        cell = try MLMultiArray(shape: shape, dataType: .float32)
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = 1
        input = try MLDictionaryFeatureProvider(dictionary: ["targets": piece, "target_length": length, "h_in": hidden, "c_in": cell])
        options = try reusedAnswers(model)
    }

    var blankStates: [Float] { [Float](repeating: 0, count: states) }

    func step(_ id: Int, hidden before: [Float], cell cellBefore: [Float]) throws -> DecoderMemory {
        try autoreleasepool {
            piece[0] = NSNumber(value: id)
            try fill(hidden, before)
            try fill(cell, cellBefore)
            let output = try model.prediction(from: input, options: options)
            let said = try numbers(output, "decoder")
            let memory = DecoderMemory(hidden: try numbers(output, "h_out"), cell: try numbers(output, "c_out"), said: said)
            guard said.count == Self.width, memory.hidden.count == states, memory.cell.count == states else { throw HintModelError.shape }
            return memory
        }
    }
}

private func fill(_ array: MLMultiArray, _ numbers: [Float]) throws {
    guard array.count == numbers.count else { throw HintModelError.shape }
    array.withUnsafeMutableBufferPointer(ofType: Float.self) { pointer, _ in _ = pointer.update(from: numbers) }
}

enum HintModelError: Error {
    case missing
    case shape
}

private func array(_ output: MLFeatureProvider, _ name: String) throws -> MLMultiArray {
    guard let value = output.featureValue(for: name)?.multiArrayValue else { throw HintModelError.missing }
    return value
}

/// An output's numbers in order, whatever the gaps Core ML left between its rows.
private func numbers(_ output: MLFeatureProvider, _ name: String) throws -> [Float] {
    let array = try array(output, name)
    guard array.dataType == .float32, isPacked(array) else { return MLShapedArray<Float>(converting: array).scalars }
    return array.withUnsafeBufferPointer(ofType: Float.self) { Array($0) }
}

private func whole(_ output: MLFeatureProvider, _ name: String) throws -> [Int32] {
    let array = try array(output, name)
    guard array.dataType == .int32, isPacked(array) else { return MLShapedArray<Int32>(converting: array).scalars }
    return array.withUnsafeBufferPointer(ofType: Int32.self) { Array($0) }
}

/// No gaps between its rows, so its memory is its numbers in order.
private func isPacked(_ array: MLMultiArray) -> Bool {
    var expected = 1
    for (size, stride) in zip(array.shape, array.strides).reversed() {
        guard size.intValue == 1 || stride.intValue == expected else { return false }
        expected *= size.intValue
    }
    return true
}

/// The window's samples, filled with silence to the 15 s the models take.
private func audioInput(_ samples: ArraySlice<Float>) throws -> MLDictionaryFeatureProvider {
    let size = HintWindows.longest
    let audio = try MLMultiArray(shape: [1, NSNumber(value: size)], dataType: .float32)
    audio.withUnsafeMutableBufferPointer(ofType: Float.self) { pointer, _ in
        pointer.update(repeating: 0)
        for (index, sample) in samples.prefix(size).enumerated() { pointer[index] = sample }
    }
    let length = try MLMultiArray(shape: [1], dataType: .int32)
    // Rounded up to a whole step, as FluidAudio does, so both readings hear the same.
    let step = ASRConstants.samplesPerEncoderFrame
    length[0] = NSNumber(value: min((samples.count + step - 1) / step * step, size))
    return try MLDictionaryFeatureProvider(dictionary: ["audio_signal": audio, "audio_length": length])
}

/// What was heard, one row of numbers per step (the models give one row per number).
private struct HeardFrames {
    let width: Int
    let count: Int
    private let rows: [Float]

    init(_ output: MLFeatureProvider, width: Int) throws {
        let shape = try array(output, "encoder").shape.map(\.intValue)
        guard shape.count == 3, shape[0] == 1, shape[1] == width else { throw HintModelError.shape }
        let steps = shape[2]
        let columns = try numbers(output, "encoder")
        var rows = [Float](repeating: 0, count: columns.count)
        vDSP_mtrans(columns, 1, &rows, 1, vDSP_Length(steps), vDSP_Length(width))
        self.width = width
        self.rows = rows
        count = max(0, min(steps, Int(try whole(output, "encoder_length").first ?? 0)))
    }

    func withRow<T>(_ step: Int, _ body: (UnsafeBufferPointer<Float>) throws -> T) rethrows -> T {
        try rows.withUnsafeBufferPointer { try body(UnsafeBufferPointer(rebasing: $0[(step * width)..<((step + 1) * width)])) }
    }

    var all: [Float] { rows }
}

// MARK: - Parakeet

/// Parakeet Ultra: its last step already gives the 64 best guesses.
struct ParakeetHintModel: HintModel {
    let blank = 8192
    var frames: Int { heard.count }

    private static let heardWidth = 1024
    private let heard: HeardFrames
    private let decoder: PieceDecoder
    private let joint: MLModel
    private let vocabulary: [Int: String]
    private let heardStep: MLMultiArray
    private let saidStep: MLMultiArray
    private let input: MLDictionaryFeatureProvider
    private let options: MLPredictionOptions

    init(_ models: AsrModels, _ samples: ArraySlice<Float>) throws {
        guard let encoder = models.encoder else { throw HintModelError.missing }
        heard = try autoreleasepool {
            let sound = try models.preprocessor.prediction(from: audioInput(samples))
            let output = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                "mel": try array(sound, "mel"), "mel_length": try array(sound, "mel_length"),
            ]))
            return try HeardFrames(output, width: Self.heardWidth)
        }
        decoder = try PieceDecoder(models.decoder, layers: 2)
        joint = models.joint
        vocabulary = models.vocabulary
        heardStep = try MLMultiArray(shape: [1, NSNumber(value: Self.heardWidth), 1], dataType: .float32)
        saidStep = try MLMultiArray(shape: [1, NSNumber(value: PieceDecoder.width), 1], dataType: .float32)
        input = try MLDictionaryFeatureProvider(dictionary: ["encoder_step": heardStep, "decoder_step": saidStep])
        options = try reusedAnswers(models.joint)
    }

    func text(of piece: Int) -> String { (vocabulary[piece] ?? "").replacingOccurrences(of: "▁", with: " ") }

    func start() throws -> DecoderMemory {
        try decoder.step(blank, hidden: decoder.blankStates, cell: decoder.blankStates)
    }

    func remember(_ piece: Int, after memory: DecoderMemory) throws -> DecoderMemory {
        try decoder.step(piece, hidden: memory.hidden, cell: memory.cell)
    }

    func guesses(at frame: Int, _ memory: DecoderMemory) throws -> HintGuesses {
        try autoreleasepool {
            heard.withRow(frame) { row in
                heardStep.withUnsafeMutableBufferPointer(ofType: Float.self) { pointer, _ in _ = pointer.update(from: row) }
            }
            try fill(saidStep, memory.said)
            let output = try joint.prediction(from: input, options: options)
            guard let chance = try numbers(output, "token_prob").first, let advance = try whole(output, "duration").first else {
                throw HintModelError.shape
            }
            return HintGuesses(pieces: try whole(output, "top_k_ids"), scores: try numbers(output, "top_k_logits"),
                               bestProbability: chance, advance: Int(advance))
        }
    }
}

// MARK: - Kirinki

/// Kirinki's last layer, from its trainable version. The one in its iPhone files answers with a single guess and no second
/// ones, which leaves the hints nothing to choose from. `kirinki-joint.bin` holds the same layer at full precision
/// (Tools/kirinki-joint.py; on the Mac it agreed with the iPhone one on 99.6% of steps). Read from the file as needed, so it
/// isn't counted as the keyboard's memory.
public final class KirinkiLastLayer: @unchecked Sendable {
    static let heardWidth = 512, saidWidth = 640, middle = 640
    /// 1,024 pieces of text, the blank, and five ways to move on (0–4 steps).
    static let pieces = 1025, moves = 5
    static let magic = Array("KJ01".utf8)

    private let data: Data
    /// In the file's order: heard weights and offsets, said weights and offsets, last weights and offsets.
    private static let sizes = [middle * heardWidth, middle, middle * saidWidth, middle, (pieces + moves) * middle, pieces + moves]

    public init(_ url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count == Self.magic.count + 4 * Self.sizes.reduce(0, +), Array(data.prefix(4)) == Self.magic else {
            throw HintModelError.shape
        }
    }

    private func part<T>(_ index: Int, _ body: (UnsafePointer<Float>) -> T) -> T {
        let offset = Self.magic.count + 4 * Self.sizes[..<index].reduce(0, +)
        return data.withUnsafeBytes { raw in
            body(raw.baseAddress!.advanced(by: offset).assumingMemoryBound(to: Float.self))
        }
    }

    /// What was heard, ready to be added to what was said: one row of 640 per step.
    func heard(_ rows: [Float], steps: Int) -> [Float] {
        var result = [Float](repeating: 0, count: steps * Self.middle)
        part(0) { weights in
            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(steps), Int32(Self.middle), Int32(Self.heardWidth), 1,
                        rows, Int32(Self.heardWidth), weights, Int32(Self.heardWidth), 0, &result, Int32(Self.middle))
        }
        part(1) { offsets in
            result.withUnsafeMutableBufferPointer { all in
                for step in 0..<steps {
                    let row = all.baseAddress!.advanced(by: step * Self.middle)
                    vDSP_vadd(row, 1, offsets, 1, row, 1, vDSP_Length(Self.middle))
                }
            }
        }
        return result
    }

    func said(_ numbers: [Float]) -> [Float] {
        var result = part(3) { Array(UnsafeBufferPointer(start: $0, count: Self.middle)) }
        part(2) { weights in
            cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(Self.middle), Int32(Self.saidWidth), 1, weights, Int32(Self.saidWidth),
                        numbers, 1, 1, &result, 1)
        }
        return result
    }

    /// Every piece's score, then the five moves'.
    func scores(heard: UnsafeBufferPointer<Float>, said: [Float]) -> [Float] {
        var sum = [Float](repeating: 0, count: Self.middle)
        vDSP_vadd(heard.baseAddress!, 1, said, 1, &sum, 1, vDSP_Length(Self.middle))
        var zero: Float = 0
        vDSP_vthres(sum, 1, &zero, &sum, 1, vDSP_Length(Self.middle))
        var result = part(5) { Array(UnsafeBufferPointer(start: $0, count: Self.pieces + Self.moves)) }
        part(4) { weights in
            cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(Self.pieces + Self.moves), Int32(Self.middle), 1, weights, Int32(Self.middle),
                        sum, 1, 1, &result, 1)
        }
        return result
    }
}

struct KirinkiHintModel: HintModel {
    struct Memory {
        let decoder: DecoderMemory
        let said: [Float]
    }

    let blank = 1024
    let frames: Int
    /// Guesses this far behind the best are never looked at (`HintSearch.gap`).
    private let gap: Float = 12
    private let heard: [Float]
    private let decoder: PieceDecoder
    private let last: KirinkiLastLayer
    private let vocabulary: [Int: String]

    init(_ models: AsrModels, _ last: KirinkiLastLayer, _ samples: ArraySlice<Float>) throws {
        let rows = try autoreleasepool {
            try HeardFrames(models.preprocessor.prediction(from: audioInput(samples)), width: KirinkiLastLayer.heardWidth)
        }
        frames = rows.count
        heard = last.heard(rows.all, steps: rows.count)
        decoder = try PieceDecoder(models.decoder, layers: 1)
        self.last = last
        vocabulary = models.vocabulary
    }

    func text(of piece: Int) -> String { (vocabulary[piece] ?? "").replacingOccurrences(of: "▁", with: " ") }

    func start() throws -> Memory {
        // As FluidAudio starts it. Its makers' own script keeps the memory empty until the first piece, which reads as well but
        // differs from the engine's text more often (256 of 347 clips the same, against 308).
        let first = try decoder.step(blank, hidden: decoder.blankStates, cell: decoder.blankStates)
        return Memory(decoder: first, said: last.said(first.said))
    }

    func remember(_ piece: Int, after memory: Memory) throws -> Memory {
        let next = try decoder.step(piece, hidden: memory.decoder.hidden, cell: memory.decoder.cell)
        return Memory(decoder: next, said: last.said(next.said))
    }

    func guesses(at frame: Int, _ memory: Memory) throws -> HintGuesses {
        let width = KirinkiLastLayer.middle, pieces = KirinkiLastLayer.pieces
        let scores = heard.withUnsafeBufferPointer {
            last.scores(heard: UnsafeBufferPointer(rebasing: $0[(frame * width)..<((frame + 1) * width)]), said: memory.said)
        }
        let best = scores[..<pieces].max() ?? 0
        var total: Float = 0
        var near: [(Int32, Float)] = []
        for (piece, score) in scores[..<pieces].enumerated() {
            total += exp(score - best)
            if score >= best - gap { near.append((Int32(piece), score)) }
        }
        near.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        let moves = scores[pieces...]
        return HintGuesses(pieces: near.map(\.0), scores: near.map(\.1), bestProbability: 1 / max(total, 1),
                           advance: (moves.indices.max { moves[$0] < moves[$1] } ?? pieces) - pieces)
    }
}

// MARK: - The pass

/// One dictation's second reading, window by window, and the listed words it brings to the engine's text.
enum HintPass {
    struct Outcome: Sendable {
        let text: String
        /// For the log: counts and times only.
        let note: String
    }

    /// No new window starts after this long, so hints never hold the text up; what's left goes without.
    static let patience: TimeInterval = 1.5

    /// - Parameter spanish: the engine writes Spanish, so "los cipotes" may have lost its "c" (`SwallowedS`).
    static func run<Model: HintModel>(_ text: String, samples: [Float], words: HintWords, isReal: (String) -> Bool, spanish: Bool = false,
                                      patience: TimeInterval = patience, model: (ArraySlice<Float>) throws -> Model) -> Outcome {
        guard !words.isEmpty, text.contains(where: \.isLetter) else { return Outcome(text: text, note: "") }
        let began = Date()
        var readings: [HintReading] = []
        let windows = HintWindows.cut(samples)
        let light = words.lighter(DictationHints.lightPush)
        do {
            for window in windows {
                guard readings.isEmpty || Date().timeIntervalSince(began) < patience else { break }
                // Core ML's own arrays go at the end of each window, not at the end of the dictation.
                readings.append(try autoreleasepool { try read(model(samples[window]), words: words, light: light) })
            }
        } catch {
            // A hint is never worth a dictation: the engine's own text stands.
            return Outcome(text: text, note: "hints failed (\(String(describing: type(of: error))) \((error as NSError).code))")
        }
        let spliced = HintSplice.apply(readings, isWhole: readings.count == windows.count, to: text, words: words, isReal: isReal)
        var written = spliced.text, changes = spliced.changes
        if spanish {
            let restored = SwallowedS.restore(written, words: words, isReal: isReal)
            written = restored.text
            changes += restored.changes
        }
        return Outcome(text: written, note: String(format: "hints: %d words, %d changed, %d of %d windows, %.0f ms", words.count,
                                                   changes, readings.count, windows.count,
                                                   Date().timeIntervalSince(began) * 1000))
    }

    /// One window: with the full push, and again with the light one only when a listed word came up (the audio isn't heard
    /// again, so that costs little).
    static func read<Model: HintModel>(_ model: Model, words: HintWords, light: HintWords) throws -> HintReading {
        let text = try HintSearch(model, words: words).read()
        guard text.split(whereSeparator: \.isWhitespace).contains(where: { words.contains($0.trimmingCharacters(in: .punctuationCharacters)) }) else {
            return HintReading(text)
        }
        return HintReading(text, light: try HintSearch(model, words: light).read())
    }
}
