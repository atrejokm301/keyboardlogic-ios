import Foundation

public enum PCM16 {
    /// Clips to [-1, 1] and converts to Int16 (-1 → -32768, 1 → 32767). NaN/infinity become 0.
    public static func int16(from sample: Float) -> Int16 {
        guard sample.isFinite else { return 0 }
        let clipped = min(1, max(-1, sample))
        return clipped < 0 ? Int16((clipped * 32768).rounded()) : Int16((clipped * 32767).rounded())
    }

    public static func float(from value: Int16) -> Float {
        Float(value) / 32768
    }

    /// Decodes base64 little-endian Int16 PCM (what the web page sends).
    /// Returns nil for invalid base64. A trailing odd byte is ignored.
    public static func decodeBase64LE(_ base64: String) -> [Int16]? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        let count = data.count / 2
        var out = [Int16](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for index in 0..<count {
                let low = UInt16(raw[2 * index])
                let high = UInt16(raw[2 * index + 1])
                out[index] = Int16(bitPattern: low | (high << 8))
            }
        }
        return out
    }

    public static func floats(from values: [Int16]) -> [Float] {
        values.map(float(from:))
    }
}

public enum WAVEncoder {
    /// 16-bit PCM, mono, little-endian WAV file bytes.
    public static func mono16(samples: [Float], sampleRate: Int) -> Data {
        let dataBytes = samples.count * 2
        var out = Data(capacity: 44 + dataBytes)
        out.append(contentsOf: Array("RIFF".utf8))
        out.appendLittleEndian(UInt32(36 + dataBytes))
        out.append(contentsOf: Array("WAVE".utf8))
        out.append(contentsOf: Array("fmt ".utf8))
        out.appendLittleEndian(UInt32(16))              // fmt chunk size
        out.appendLittleEndian(UInt16(1))               // PCM
        out.appendLittleEndian(UInt16(1))               // mono
        out.appendLittleEndian(UInt32(sampleRate))
        out.appendLittleEndian(UInt32(sampleRate * 2))  // byte rate
        out.appendLittleEndian(UInt16(2))               // block align
        out.appendLittleEndian(UInt16(16))              // bits per sample
        out.append(contentsOf: Array("data".utf8))
        out.appendLittleEndian(UInt32(dataBytes))
        for sample in samples {
            out.appendLittleEndian(UInt16(bitPattern: PCM16.int16(from: sample)))
        }
        return out
    }
}

extension Data {
    mutating func appendLittleEndian(_ value: UInt16) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt32) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

public enum FourCC {
    /// "!rec" for 561145187 (AVAudioSession "cannot start recording"); nil unless all four bytes are printable ASCII.
    public static func string(from code: Int) -> String? {
        guard code > 0, code <= Int(UInt32.max) else { return nil }
        let value = UInt32(code)
        let bytes: [UInt8] = [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
                              UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        guard bytes.allSatisfy({ (32...126).contains($0) }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// "NSOSStatusErrorDomain 561145187 '!rec': …" — domain, code, four-char code when there is one, message.
    public static func describe(_ error: Error) -> String {
        let ns = error as NSError
        let fourCC = string(from: ns.code).map { " '\($0)'" } ?? ""
        return "\(ns.domain) \(ns.code)\(fourCC): \(ns.localizedDescription)"
    }
}
