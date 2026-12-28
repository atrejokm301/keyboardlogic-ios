import Foundation
import Synchronization

/// Beta 45, the way where the keyboard plays its sounds itself: every sound still ringing, added together into the piece of audio
/// iOS asks for next. One thread asks for sounds (`ask`), iOS's audio thread makes them (`render`). Neither ever waits for the
/// other, and the audio thread allocates and locks nothing: a late piece of audio is a crackle in whatever else is playing.
@available(iOS 18.0, macOS 15.0, *)
public final class KeySoundMixer: @unchecked Sendable {
    private struct Take { var start = 0, end = 0 }
    private struct Ask { var take = 0; var at: UInt64 = 0 }
    /// A sound that's ringing: where it is in the samples, and where it ends (the same: nothing).
    private struct Voice { var at = 0, end = 0 }

    static let voices = 8
    static let asks = 64

    /// Set once, before any sound: only read from then on.
    private let samples: UnsafeMutableBufferPointer<Float>
    private let takes: UnsafeMutableBufferPointer<Take>
    private let longestWait: UInt64

    /// Written by `ask`, read by `render` up to `asked`.
    private let queue = UnsafeMutableBufferPointer<Ask>.allocate(capacity: KeySoundMixer.asks)
    private let asked = Atomic<Int>(0)

    /// The audio thread's own (and `begin`'s, while there is none).
    private let ringing = UnsafeMutableBufferPointer<Voice>.allocate(capacity: KeySoundMixer.voices)
    private let answered = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    /// For the log.
    private let started = Atomic<Int>(0)
    private let tooLate = Atomic<Int>(0)
    private let waited = Atomic<UInt64>(0)
    private let waitedMost = Atomic<UInt64>(0)

    /// `longestWait`: a sound still waiting after this many ticks of the clock is left out (`KeySoundCounts.latest`).
    public init(_ sounds: KeySoundTakes, gain: Float, longestWait: UInt64) {
        self.longestWait = longestWait
        samples = .allocate(capacity: max(1, sounds.takes.reduce(0) { $0 + $1.count }))
        takes = .allocate(capacity: max(1, sounds.takes.count))
        samples.initialize(repeating: 0)
        takes.initialize(repeating: Take())
        var place = 0
        for (index, take) in sounds.takes.enumerated() {
            takes[index] = Take(start: place, end: place + take.count)
            for sample in take {
                samples[place] = Float(sample) / 32768 * gain
                place += 1
            }
        }
        queue.initialize(repeating: Ask())
        ringing.initialize(repeating: Voice())
        answered.initialize(to: 0)
    }

    deinit {
        samples.deallocate()
        takes.deallocate()
        queue.deallocate()
        ringing.deallocate()
        answered.deallocate()
    }

    /// Before the audio starts, with no audio thread running: what was asked for and never played is forgotten.
    public func begin() {
        answered.pointee = asked.load(ordering: .acquiring)
        for voice in ringing.indices { ringing[voice] = Voice() }
    }

    /// Play this take in the very next piece of audio. `touch`: when the finger landed, on the clock `render` gets its times from.
    public func ask(_ take: Int, touch: UInt64) {
        guard takes.indices.contains(take) else { return }
        let next = asked.load(ordering: .relaxed)
        queue[next % Self.asks] = Ask(take: take, at: touch)
        asked.store(next + 1, ordering: .releasing)
    }

    /// The audio thread: the next piece, starting to sound at `time`. False when it's silent.
    public func render(into out: UnsafeMutableBufferPointer<Float>, at time: UInt64) -> Bool {
        out.update(repeating: 0)
        let asked = asked.load(ordering: .acquiring)
        // More than the queue holds were asked for with nothing playing: only the last ones are still there.
        var next = max(answered.pointee, asked - Self.asks)
        while next < asked {
            start(queue[next % Self.asks], at: time)
            next += 1
        }
        answered.pointee = next
        var sounding = false
        for index in ringing.indices {
            var voice = ringing[index]
            guard voice.at < voice.end else { continue }
            sounding = true
            let count = min(out.count, voice.end - voice.at)
            for frame in 0..<count { out[frame] += samples[voice.at + frame] }
            voice.at += count
            ringing[index] = voice
        }
        if sounding { for frame in out.indices { out[frame] = min(1, max(-1, out[frame])) } }
        return sounding
    }

    private func start(_ ask: Ask, at time: UInt64) {
        let wait = time > ask.at ? time - ask.at : 0
        guard wait <= longestWait else {
            tooLate.add(1, ordering: .relaxed)
            return
        }
        // A free place, else the one with the least left to play.
        var place = 0, least = Int.max
        for index in ringing.indices where ringing[index].end - ringing[index].at < least {
            place = index
            least = ringing[index].end - ringing[index].at
        }
        ringing[place] = Voice(at: takes[ask.take].start, end: takes[ask.take].end)
        started.add(1, ordering: .relaxed)
        waited.add(wait, ordering: .relaxed)
        if wait > waitedMost.load(ordering: .relaxed) { waitedMost.store(wait, ordering: .relaxed) }
    }

    /// How many sounds began, how many came too late, and how long they waited from the touch (in ticks): since the last time asked.
    public func takeCounts() -> (started: Int, tooLate: Int, waited: UInt64, waitedMost: UInt64) {
        (started.exchange(0, ordering: .relaxed), tooLate.exchange(0, ordering: .relaxed),
         waited.exchange(0, ordering: .relaxed), waitedMost.exchange(0, ordering: .relaxed))
    }
}
