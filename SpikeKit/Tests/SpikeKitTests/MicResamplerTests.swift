import JavaScriptCore
import XCTest
@testable import SpikeKit

/// The mic page's sample-rate converter (build 27), run with JavaScriptCore: the same script the phone's
/// web view runs.
final class MicResamplerTests: XCTestCase {
    /// Signals and measurements, in JavaScript so the audio never crosses into Swift.
    private static let helpers = #"""
    function tone(rate, freq, seconds, amp) {
      const n = Math.round(rate * seconds), a = new Float32Array(n);
      for (let i = 0; i < n; i++) a[i] = amp * Math.sin(2 * Math.PI * freq * i / rate);
      return a;
    }
    // The hiss of "s" that a 16 kHz copy can't hold: tones at 9 to 20 kHz together (deterministic, unlike noise).
    function hiss(rate, seconds, amp) {
      const n = Math.round(rate * seconds), freqs = [9000, 10000, 11000, 12000, 14000, 16000, 18000, 20000].filter((f) => f < rate / 2);
      const a = new Float32Array(n);
      for (const f of freqs) for (let i = 0; i < n; i++) a[i] += amp / freqs.length * Math.sin(2 * Math.PI * f * i / rate + f);
      return a;
    }
    function run(inRate, outRate, input, chunk) {
      const r = makeResampler(inRate, outRate), parts = [];
      let total = 0;
      for (let i = 0; i < input.length; i += chunk) {
        const o = r.push(input.subarray(i, Math.min(input.length, i + chunk)));
        parts.push(o); total += o.length;
      }
      const out = new Float32Array(total);
      let p = 0;
      for (const o of parts) { out.set(o, p); p += o.length; }
      return out;
    }
    // Cut into uneven pieces: 1, 7, 333, 1024, 4096 samples, round and round.
    function runUneven(inRate, outRate, input) {
      const r = makeResampler(inRate, outRate), sizes = [1, 7, 333, 1024, 4096], parts = [];
      let total = 0, i = 0, k = 0;
      while (i < input.length) {
        const n = sizes[k++ % sizes.length];
        const o = r.push(input.subarray(i, Math.min(input.length, i + n)));
        parts.push(o); total += o.length; i += n;
      }
      const out = new Float32Array(total);
      let p = 0;
      for (const o of parts) { out.set(o, p); p += o.length; }
      return out;
    }
    function rms(a, skip) {
      let s = 0, n = 0;
      for (let i = skip; i < a.length - skip; i++) { s += a[i] * a[i]; n++; }
      return Math.sqrt(s / n);
    }
    function db(x, ref) { return 20 * Math.log10(x / ref); }
    function maxDiff(a, b) {
      if (a.length !== b.length) return Infinity;
      let m = 0;
      for (let i = 0; i < a.length; i++) m = Math.max(m, Math.abs(a[i] - b[i]));
      return m;
    }
    // What builds up to 26 did (the page's own loop, kept here to show the tests can tell the two apart).
    function oldAverage(inRate, outRate, input) {
      const step = inRate / outRate, out = [];
      let position = 0, sum = 0, count = 0;
      for (let i = 0; i < input.length; i++) {
        sum += input[i]; count += 1; position += 1;
        if (position >= step) { position -= step; out.push(sum / count); sum = 0; count = 0; }
      }
      return Float32Array.from(out);
    }
    """#

    private var context: JSContext!

    override func setUp() {
        super.setUp()
        context = JSContext()
        context.exceptionHandler = { _, exception in
            XCTFail("JavaScript threw: \(exception?.toString() ?? "?")")
        }
        context.evaluateScript(MicResampler.script)
        context.evaluateScript(Self.helpers)
    }

    private func number(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> Double {
        guard let value = context.evaluateScript(script), value.isNumber else {
            XCTFail("not a number: \(script)", file: file, line: line)
            return .nan
        }
        return value.toDouble()
    }

    // MARK: What gets through

    func test_48kTo16k_speechBandTone_passesAtFullLoudness() {
        // 1, 3 and 6 kHz: from the middle to the top of what matters for speech.
        for freq in [1000, 3000, 6000] {
            let change = number("db(rms(run(48000, 16000, tone(48000, \(freq), 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)")
            XCTAssertEqual(change, 0, accuracy: 0.1, "\(freq) Hz changed by \(change) dB")
        }
    }

    func test_48kTo16k_toneAbove8k_comesBackAtLeast65dBQuieter() {
        // 12 kHz would fold to 4 kHz, 9 kHz to 7 kHz, 10 kHz to 6 kHz: right in the speech band.
        for freq in [9000, 10000, 12000, 15000, 20000] {
            let leak = number("db(rms(run(48000, 16000, tone(48000, \(freq), 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)")
            XCTAssertLessThan(leak, -65, "\(freq) Hz came back at \(leak) dB")
        }
    }

    func test_48kTo16k_hissAbove9k_comesBackAtLeast65dBQuieter_whereTheOldAverageLetItThrough() {
        let leak = number("const h = hiss(48000, 1, 0.5); db(rms(run(48000, 16000, h, 1024), 200), rms(h, 0))")
        XCTAssertLessThan(leak, -65)
        // Builds up to 26: the same hiss came back only a few dB quieter. If this ever passes the line above,
        // the measurement can't tell a filter from no filter.
        let old = number("db(rms(oldAverage(48000, 16000, h), 200), rms(h, 0))")
        XCTAssertGreaterThan(old, -20, "the old averaging measured \(old) dB")
    }

    // MARK: Other rates

    func test_44100To16k_fractionalRatio_passesSpeechAndStopsHiss() {
        XCTAssertEqual(number("db(rms(run(44100, 16000, tone(44100, 1000, 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"), 0, accuracy: 0.1)
        XCTAssertEqual(number("db(rms(run(44100, 16000, tone(44100, 6000, 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"), 0, accuracy: 0.1)
        for freq in [9000, 12000, 18000] {
            let leak = number("db(rms(run(44100, 16000, tone(44100, \(freq), 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)")
            XCTAssertLessThan(leak, -65, "\(freq) Hz at 44.1 kHz came back at \(leak) dB")
        }
    }

    func test_oddRates_pastA1024PhaseTable_passSpeech_stopHiss_andKeepTheirPlace() {
        // 44,101, 47,999 and 48,001 Hz need 16,000 filter phases: each output takes the nearest of 1,025.
        for rate in [44101, 47999, 48001] {
            for freq in [1000, 6000] {
                XCTAssertEqual(number("db(rms(run(\(rate), 16000, tone(\(rate), \(freq), 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"),
                               0, accuracy: 0.1, "\(freq) Hz at \(rate)")
            }
            XCTAssertLessThan(number("db(rms(run(\(rate), 16000, tone(\(rate), 9000, 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"),
                              -65, "9 kHz at \(rate)")
            XCTAssertEqual(number("const o\(rate) = hiss(\(rate), 0.5, 0.4); maxDiff(run(\(rate), 16000, o\(rate), 1024), runUneven(\(rate), 16000, o\(rate)))"),
                           0, "cut differently at \(rate)")
            let made = number("run(\(rate), 16000, new Float32Array(\(rate) * 10), 1024).length")
            XCTAssertLessThanOrEqual(made, 160_000, "\(rate)")
            XCTAssertGreaterThan(made, 160_000 - 40, "\(rate)")
        }
    }

    func test_24kTo16k_passesSpeechAndStopsWhatCantFit() {
        XCTAssertEqual(number("db(rms(run(24000, 16000, tone(24000, 2000, 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"), 0, accuracy: 0.1)
        XCTAssertLessThan(number("db(rms(run(24000, 16000, tone(24000, 10000, 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"), -65)
    }

    func test_8kTo16k_upsampling_keepsTheToneAndMakesNoMirror() {
        XCTAssertEqual(number("db(rms(run(8000, 16000, tone(8000, 1000, 1, 0.5), 1024), 200), 0.5 / Math.SQRT2)"), 0, accuracy: 0.1)
        // A 1 kHz tone at 8 kHz has an image at 7 kHz once doubled: what's left of it, against the tone.
        let image = number("""
        const up = run(8000, 16000, tone(8000, 1000, 1, 0.5), 1024);
        // Remove the 1 kHz tone by subtracting a fitted sine: what remains is the image and the filter's ripple.
        let c = 0, s = 0;
        for (let i = 200; i < up.length - 200; i++) { c += up[i] * Math.cos(2 * Math.PI * 1000 * i / 16000); s += up[i] * Math.sin(2 * Math.PI * 1000 * i / 16000); }
        const n = up.length - 400; c *= 2 / n; s *= 2 / n;
        const rest = new Float32Array(up.length);
        for (let i = 0; i < up.length; i++) rest[i] = up[i] - c * Math.cos(2 * Math.PI * 1000 * i / 16000) - s * Math.sin(2 * Math.PI * 1000 * i / 16000);
        db(rms(rest, 200), 0.5 / Math.SQRT2)
        """)
        XCTAssertLessThan(image, -60)
    }

    func test_16kTo16k_isUnchanged() {
        XCTAssertEqual(number("const t16 = tone(16000, 440, 0.5, 0.3); maxDiff(run(16000, 16000, t16, 1024), t16)"), 0)
    }

    // MARK: Keeping its place

    func test_outputDoesNotDependOnHowTheInputIsCut() {
        for rate in [48000, 44100, 8000] {
            let difference = number("const x\(rate) = hiss(\(rate), 0.7, 0.4); for (let i = 0; i < x\(rate).length; i += 97) x\(rate)[i] += 0.3; maxDiff(run(\(rate), 16000, x\(rate), 1024), runUneven(\(rate), 16000, x\(rate)))")
            XCTAssertEqual(difference, 0, "at \(rate) Hz")
        }
    }

    func test_sampleCount_matchesTheRatio_withNoDriftOver30Seconds() {
        // 30 s at 44.1 kHz is 1,323,000 samples; at 16 kHz, 480,000 less the ~1 ms held back for look-ahead.
        let made = number("run(44100, 16000, new Float32Array(44100 * 30), 1024).length")
        XCTAssertLessThanOrEqual(made, 480_000)
        XCTAssertGreaterThan(made, 480_000 - 40)
        let made48 = number("run(48000, 16000, new Float32Array(48000 * 30), 1024).length")
        XCTAssertLessThanOrEqual(made48, 480_000)
        XCTAssertGreaterThan(made48, 480_000 - 40)
    }

    func test_timing_aClickLandsWhereItWasSaid() {
        // A click at 48 kHz sample 3,000 (62.5 ms) must peak at 16 kHz sample 1,000: no delay added.
        let peak = number("""
        const click = new Float32Array(48000); click[3000] = 1;
        const out = run(48000, 16000, click, 1024);
        let at = 0; for (let i = 1; i < out.length; i++) if (Math.abs(out[i]) > Math.abs(out[at])) at = i;
        at
        """)
        XCTAssertEqual(peak, 1000)
    }

    func test_silence_staysSilence() {
        XCTAssertEqual(number("maxDiff(run(48000, 16000, new Float32Array(48000), 1024), new Float32Array(run(48000, 16000, new Float32Array(48000), 1024).length))"), 0)
    }

    func test_badRate_throwsInsteadOfMakingNoise() {
        var thrown: String?
        context.exceptionHandler = { _, exception in thrown = exception?.toString() }
        context.evaluateScript("makeResampler(0, 16000)")
        XCTAssertTrue(thrown?.contains("bad rate") == true, String(describing: thrown))
        thrown = nil
        context.evaluateScript("makeResampler(NaN, 16000)")
        XCTAssertTrue(thrown?.contains("bad rate") == true, String(describing: thrown))
    }

    // MARK: The page itself

    /// The capture page as the phone runs it (read from the keyboard's source), with pretend WebKit parts:
    /// what it sends Swift must be the resampler's output, as 16-bit samples.
    func test_capturePage_sendsTheResampledAudio() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Keyboard/WebMicProbe.swift")
        guard let swift = try? String(contentsOf: source, encoding: .utf8) else {
            throw XCTSkip("Keyboard/WebMicProbe.swift isn't next to SpikeKit")
        }
        guard let start = swift.range(of: "static let page = #\"\"\"\n"),
              let end = swift.range(of: "\n    \"\"\"#", range: start.upperBound..<swift.endIndex) else {
            return XCTFail("the page's text wasn't found")
        }
        let page = swift[start.upperBound..<end.lowerBound]
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix("    ") ? String($0.dropFirst(4)) : String($0) }
            .joined(separator: "\n")
            .replacingOccurrences(of: "\\#(MicResampler.script)", with: MicResampler.script)
        XCTAssertFalse(page.contains("\\#("), "an interpolation the test doesn't know about")
        guard let open = page.range(of: "<script>"), let close = page.range(of: "</script>") else {
            return XCTFail("no script in the page")
        }
        let script = String(page[open.upperBound..<close.lowerBound])

        let fresh = JSContext()!
        var thrown: String?
        fresh.exceptionHandler = { _, exception in thrown = exception?.toString() }
        fresh.evaluateScript(Self.helpers)
        fresh.evaluateScript(#"""
        var posted = [];
        var window = { webkit: { messageHandlers: { capture: { postMessage: (m) => posted.push(m) } } }, addEventListener: () => {} };
        var performance = { now: () => 0 };
        var setInterval = () => 1, clearInterval = () => {};
        var btoa = (binary) => {
          const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
          let out = '';
          for (let i = 0; i < binary.length; i += 3) {
            const a = binary.charCodeAt(i), b = i + 1 < binary.length ? binary.charCodeAt(i + 1) : NaN, c = i + 2 < binary.length ? binary.charCodeAt(i + 2) : NaN;
            const n = (a << 16) | ((b || 0) << 8) | (c || 0);
            out += abc[(n >> 18) & 63] + abc[(n >> 12) & 63] + (isNaN(b) ? '=' : abc[(n >> 6) & 63]) + (isNaN(c) ? '=' : abc[n & 63]);
          }
          return out;
        };
        var track = { label: 'iPhone Microphone', muted: false, readyState: 'live', getSettings: () => ({ echoCancellation: true }), stop() {} };
        var stream = { getAudioTracks: () => [track], getTracks: () => [track] };
        var processorNode = { onaudioprocess: null, connect() {}, disconnect() {} };
        var navigator = { mediaDevices: { getUserMedia: () => Promise.resolve(stream), getSupportedConstraints: () => ({ echoCancellation: true }) } };
        class AudioContext {
          constructor() { this.sampleRate = 48000; this.destination = {}; this.state = 'running'; }
          resume() { return Promise.resolve(); }
          createScriptProcessor() { return processorNode; }
          createGain() { return { gain: { value: 1 }, connect() {}, disconnect() {} }; }
          createMediaStreamSource() { return { connect() {}, disconnect() {} }; }
          close() { return Promise.resolve(); }
        }
        """#)
        fresh.evaluateScript(script)
        XCTAssertNil(thrown, "the page's script threw: \(thrown ?? "")")
        fresh.evaluateScript("window.startCapture()")
        // The awaits inside startCapture run once the script above has finished.
        fresh.evaluateScript("0")
        XCTAssertNil(thrown, "startCapture threw: \(thrown ?? "")")
        XCTAssertEqual(fresh.evaluateScript("posted.map((m) => m.type).join(',')").toString(), "ready,started")
        XCTAssertEqual(fresh.evaluateScript("posted[1].sampleRate").toInt32(), 48000)

        // Half a second of speech-band tone and hiss, in the page's 1,024-sample pieces.
        fresh.evaluateScript("""
        var input = tone(48000, 1000, 0.5, 0.4); const h = hiss(48000, 0.5, 0.3);
        for (let i = 0; i < input.length; i++) input[i] += h[i];
        for (let i = 0; i < input.length; i += 1024) processorNode.onaudioprocess({ inputBuffer: { getChannelData: () => input.subarray(i, Math.min(input.length, i + 1024)) } });
        var expected = run(48000, 16000, input, 1024);
        """)
        XCTAssertNil(thrown, "onaudioprocess threw: \(thrown ?? "")")
        let messages = fresh.evaluateScript("posted.filter((m) => m.type === 'audio').map((m) => m.data)").toArray() as? [String] ?? []
        XCTAssertFalse(messages.isEmpty)
        let received = messages.flatMap { PCM16.decodeBase64LE($0) ?? [] }
        let expected = (fresh.evaluateScript("Array.from(expected)").toArray() as? [NSNumber] ?? []).map {
            Int16(truncatingIfNeeded: Int(max(-1, min(1, $0.doubleValue)) * 32767))
        }
        XCTAssertEqual(received.count, expected.count)
        XCTAssertEqual(received, expected, "the page didn't send the resampler's output")
    }
}
