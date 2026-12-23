import Foundation

/// The mic's sample-rate converter (build 27), as JavaScript for the capture page (`WebMicProbe.page`,
/// which dictation's `WebMicRecorder` uses too). WebKit hands the page audio at the iPhone's own rate
/// (48 kHz on the iPhones measured); every engine takes 16 kHz.
///
/// Builds up to 26 averaged each group of three samples. That is a weak filter: sound above 8 kHz (the
/// hiss of "s", "f", "sh") folded back into the speech band, a 12 kHz hiss coming back at 4 kHz only
/// ~9.5 dB quieter. This one works out each 16 kHz sample from a Kaiser-windowed sinc low-pass centred
/// on its exact time: flat to ~6.6 kHz, and sound from ~8.6 kHz up comes back at least ~70 dB quieter.
/// It takes any input rate (44.1 kHz, 24 kHz, 8 kHz…), keeps its place between the page's 1,024-sample
/// pieces (the output doesn't depend on how the input is cut), and holds back ~1 ms of input for the
/// filter's look-ahead. Nothing flushes that at the end: a dictation's last ~1 ms is never sent, far
/// shorter than any sound of a word.
///
/// It lives here, not in the page, so `swift test` can run it on the Mac with JavaScriptCore.
public enum MicResampler {
    public static let script = #"""
    function makeResampler(inRate, outRate) {
      inRate = Math.round(inRate);
      outRate = Math.round(outRate);
      if (!(inRate > 0 && outRate > 0)) throw new Error('makeResampler: bad rate ' + inRate + ' to ' + outRate);
      if (inRate === outRate) return { taps: 0, push: (input) => Float32Array.from(input) };
      const gcd = (a, b) => { while (b) { const rest = a % b; a = b; b = rest; } return a; };
      const g = gcd(inRate, outRate);
      // Output sample k sits at input sample k * M / L.
      const L = outRate / g, M = inRate / g;
      // Filter phases: exact up to 1,024 of them; past that, the nearest 1/1,024 of an input sample.
      const P = Math.min(L, 1024);
      const lower = Math.min(inRate, outRate);
      const cutoff = 0.475 * lower / inRate;      // cycles per input sample: 7.6 kHz for 16 kHz out
      const transition = 0.12 * lower / inRate;   // 1.92 kHz wide for 16 kHz out
      const attenuation = 70;                     // dB, in the stop band
      const beta = 0.1102 * (attenuation - 8.7);
      const H = Math.max(2, Math.ceil((attenuation - 8) / (2.285 * 2 * Math.PI * transition) / 2));
      const taps = 2 * H;
      const i0 = (x) => {
        let sum = 1, term = 1;
        for (let k = 1; k < 200; k++) {
          term *= (x / (2 * k)) * (x / (2 * k));
          sum += term;
          if (term < sum * 1e-15) break;
        }
        return sum;
      };
      const i0beta = i0(beta);
      const table = new Float64Array((P + 1) * taps);
      for (let q = 0; q <= P; q++) {
        const frac = q / P;
        let total = 0;
        for (let t = 0; t < taps; t++) {
          const x = (t - H + 1) - frac;           // from the output's time, in input samples
          const u = x / H;
          const kaiser = Math.abs(u) > 1 ? 0 : i0(beta * Math.sqrt(1 - u * u)) / i0beta;
          const arg = 2 * cutoff * x;
          const sinc = arg === 0 ? 1 : Math.sin(Math.PI * arg) / (Math.PI * arg);
          const weight = 2 * cutoff * sinc * kaiser;
          table[q * taps + t] = weight;
          total += weight;
        }
        // Exactly the same loudness at every phase.
        for (let t = 0; t < taps; t++) table[q * taps + t] /= total;
      }
      // The first input sample goes at index H, after H samples of silence, so the first output is centred on it.
      let buffer = new Float32Array(taps + 4096);
      let length = H;
      let centre = H;   // index of the input sample at or just before the next output
      let phase = 0;    // how far past it the next output sits, in Lths of a sample
      return {
        taps,
        push(input) {
          if (length + input.length > buffer.length) {
            const bigger = new Float32Array(Math.max(buffer.length * 2, length + input.length));
            bigger.set(buffer.subarray(0, length));
            buffer = bigger;
          }
          buffer.set(input, length);
          length += input.length;
          const out = [];
          while (centre + H < length) {
            const row = Math.round(phase * P / L) * taps;
            const first = centre - H + 1;
            let sum = 0;
            for (let t = 0; t < taps; t++) sum += buffer[first + t] * table[row + t];
            out.push(sum);
            phase += M;
            centre += Math.floor(phase / L);
            phase %= L;
          }
          const drop = centre - H + 1;
          if (drop > 0) {
            buffer.copyWithin(0, drop, length);
            length -= drop;
            centre -= drop;
          }
          return Float32Array.from(out);
        },
      };
    }
    """#
}
