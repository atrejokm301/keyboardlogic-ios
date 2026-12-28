import AVFoundation
import AudioToolbox
import SpikeKit
import UIKit

/// Beta 45: the sounds the keys make. One player for the whole keyboard process: iOS keeps closed keyboards in memory and opens
/// the next one beside them, and a dictation can outlive the keyboard it began in.
///
/// Everything happens on the player's own queue: the main thread only says what was touched, so a sound never holds up a key.
/// While the microphone is open nothing sounds, and none of iOS's audio is held (`HushedRecorder`).
final class KeySoundPlayer {
    static let shared = KeySoundPlayer()

    /// What makes the sound. Nothing does on the simulator: it would come out of the Mac. (The checks put their own here.)
    static var makeOutput: (KeySoundWay) -> KeySoundOutput = { way in
        #if targetEnvironment(simulator)
        return NoSoundOutput()
        #else
        switch way {
        case .system: return SystemSoundOutput()
        case .unit: return UnitSoundOutput()
        }
        #endif
    }

    /// The file with the sounds: the keyboard's, also for the app, which has the keyboard inside it.
    static let file = Bundle.main.url(forResource: "key-sounds", withExtension: "bin")
        ?? Bundle.main.builtInPlugInsURL?.appendingPathComponent("MicTestKeyboard.appex/key-sounds.bin")

    /// Nobody typed for this long: iOS gets its audio back (the way where the keyboard plays by itself).
    static var idle: TimeInterval = 20
    /// The longest the main thread waits for the queue: iOS's audio can take most of a second to stop, and a keyboard that
    /// doesn't answer is closed.
    static let patience: TimeInterval = 0.05

    // MARK: On the main thread

    /// A line for the log: times, counts and iOS's codes, never what was typed.
    var note: ((String) -> Void)?
    private(set) var setup = KeySoundSetup()
    private var previews = 0
    /// The keyboard on screen. iOS may show the next one before it closes the last.
    private weak var shown: AnyObject?
    /// Way 2 has been in use: iOS's audio can be ours, and the microphone waits till it isn't.
    private var mayHold = false

    /// What to play from now on.
    func use(_ setup: KeySoundSetup) {
        self.setup = setup
        if setup.sound != .off, setup.way == .unit { mayHold = true }
        queue.async { self.load(setup) }
    }

    /// This keyboard is on screen: ready before its first key.
    func show(_ keyboard: AnyObject) {
        shown = keyboard
        guard setup.sound != .off else { return }
        queue.async {
            guard self.wake() else { return }
            self.used()
        }
    }

    /// This keyboard closed. The lines for the log, at once: iOS may put the keyboard to sleep next. (If iOS's audio keeps the
    /// queue busy they come through `note` instead, whenever it's done.)
    func hide(_ keyboard: AnyObject) -> [String] {
        guard shown == nil || shown === keyboard else { return [] }   // the next one is open already, and the sounds are its own
        shown = nil
        previews += 1
        let answer = Answer<[String]>()
        queue.async {
            let lines = [self.counts.line.map { "Key sounds (counts only): " + $0 }, self.output?.closingNote()].compactMap { $0 }
            self.counts = KeySoundCounts()
            if !answer.give(lines) { lines.forEach(self.say) }
            self.output?.rest()
        }
        return answer.wait(Self.patience) ?? []
    }

    /// A key went down, or a finger began to swipe.
    func play(_ role: KeySoundRole) {
        guard setup.sound != .off else { return }
        let touched = CACurrentMediaTime()
        queue.async { self.play(role, touched: touched) }
    }

    /// What typing sounds like, for the settings: three letters and a space, then a swipe where swiping is on (beta 46).
    func preview(swiping: Bool) {
        previews += 1
        let preview = previews
        guard setup.sound != .off else { return }
        queue.async {
            _ = self.wake()
            DispatchQueue.main.async {
                let typed: [(KeySoundRole, TimeInterval)] = [(.letter, 0), (.letter, 0.14), (.letter, 0.26), (.space, 0.42)]
                for (role, wait) in typed + (swiping ? [(.letter, 0.74), (.swipe, 0.82)] : []) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                        if preview == self.previews { self.play(role) }
                    }
                }
            }
        }
    }

    /// The settings close: what's left of a preview isn't played, the user may be typing already
    /// (beta 46).
    func stopPreview() { previews += 1 }

    /// iOS's audio goes back now, without waiting for it: the mic was tapped, or memory is short. The next key takes it again.
    func rest() {
        queue.async { self.output?.rest() }
    }

    /// While there is one of these nothing sounds, and none of iOS's audio is held. Kept by whatever has the microphone open, which
    /// opens it `whenQuiet`.
    final class Hush {
        private let player: KeySoundPlayer

        init(_ player: KeySoundPlayer) {
            self.player = player
            player.queue.async {
                player.hushes += 1
                player.output?.rest()
            }
        }

        deinit {
            let player = self.player
            player.queue.async { player.hushes -= 1 }
        }
    }

    /// `then`, on the main thread, once all that was asked for before is done (the audio let go of for a `Hush`, say). At once if
    /// the keyboard never held any.
    func whenQuiet(_ then: @escaping () -> Void) {
        guard mayHold else { return then() }
        queue.async { DispatchQueue.main.async(execute: then) }
    }

    // MARK: On the queue

    private let queue = DispatchQueue(label: "KeySoundPlayer", qos: .userInteractive)
    /// Nil until something was asked for: whatever comes first is loaded.
    private var loaded: KeySoundSetup?
    private var output: KeySoundOutput?
    private var picker: KeySoundPicker?
    private var hushes = 0
    private var counts = KeySoundCounts()
    private var lastUsed: TimeInterval = 0
    private var restPlanned = false
    private var background: NSObjectProtocol?

    private func load(_ setup: KeySoundSetup) {
        guard setup != loaded else { return }
        let sameWay = setup.way == loaded?.way
        loaded = setup
        picker = nil
        guard setup.sound != .off else {
            output?.rest()
            output = nil
            return
        }
        guard let data = Self.file.flatMap({ try? Data(contentsOf: $0, options: .alwaysMapped) }),
              let takes = KeySoundPack(data: data)?.takes(setup.sound) else {
            output = nil
            return say("Key sounds: \(setup.sound.title) isn't in this build")
        }
        if !sameWay || output == nil {
            output?.rest()
            output = Self.makeOutput(setup.way)
        }
        guard let line = output?.load(takes, gain: setup.level.gain) else { return }
        picker = KeySoundPicker(takes)
        say("Key sounds: \(setup.sound.title), \(setup.level.title.lowercased()), way \(setup.way.rawValue): \(line)")
        if background == nil {
            background = NotificationCenter.default.addObserver(forName: .NSExtensionHostDidEnterBackground, object: nil, queue: nil) {
                [weak self] _ in self?.rest()
            }
        }
    }

    /// False while the microphone has the audio, or with nothing to play.
    private func wake() -> Bool {
        guard hushes == 0, picker != nil, let output, let loaded else { return false }
        if let line = output.wake() { say("Key sounds, way \(loaded.way.rawValue): \(line)") }
        return true
    }

    private func play(_ role: KeySoundRole, touched: TimeInterval) {
        guard hushes == 0 else { return counts.skipped(.mic) }
        guard wake(), let take = picker?.next(role) else { return counts.skipped(.broken) }
        guard CACurrentMediaTime() - touched <= KeySoundCounts.latest else {
            used()
            return counts.skipped(.late)
        }
        guard output?.play(take, touched: touched) == true else { return counts.skipped(.broken) }
        counts.played(role, touchedAt: touched, handedOverAt: CACurrentMediaTime())
        used()
    }

    /// It's in use: iOS gets its audio back `idle` from now, unless it's used again.
    private func used() {
        lastUsed = CACurrentMediaTime()
        guard !restPlanned else { return }
        planRest(in: Self.idle)
    }

    private func planRest(in wait: TimeInterval) {
        restPlanned = true
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.restPlanned = false
            let left = self.lastUsed + Self.idle - CACurrentMediaTime()
            if left > 0.05 { self.planRest(in: left) } else { self.output?.rest() }
        }
    }

    private func say(_ line: String) {
        DispatchQueue.main.async { self.note?(line) }
    }
}

/// The microphone, with the keys silent from before it opens until it's off: a key would be heard in the dictation, and audio of
/// ours could get in the microphone's way.
final class HushedRecorder: DictationRecorder {
    private let recorder: DictationRecorder
    private let player: KeySoundPlayer
    private var hush: KeySoundPlayer.Hush?

    init(_ recorder: DictationRecorder, player: KeySoundPlayer) {
        self.recorder = recorder
        self.player = player
    }

    deinit { stop() }

    var startNote: String? { recorder.startNote }

    func start(audio: @escaping ([Float]) -> Void, failed: @escaping (DictationFailure) -> Void) {
        guard hush == nil else { return }
        let hush = KeySoundPlayer.Hush(player)
        self.hush = hush
        player.whenQuiet { [weak self] in
            guard let self, self.hush === hush else { return }   // stopped while iOS took its audio back
            self.recorder.start(audio: audio, failed: failed)
        }
    }

    func stop() {
        guard let hush else { return recorder.stop() }
        self.hush = nil
        recorder.stop { withExtendedLifetime(hush) {} }   // the keys sound again once the microphone is really closed
    }
}

/// Something another queue is asked for and that is waited for a moment only.
private final class Answer<T>: @unchecked Sendable {
    private let lock = NSLock(), came = DispatchSemaphore(value: 0)
    private var value: T?
    private var isTooLate = false

    /// False when nobody waits for it any more.
    func give(_ value: T) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isTooLate else { return false }
        self.value = value
        came.signal()
        return true
    }

    func wait(_ limit: TimeInterval) -> T? {
        _ = came.wait(timeout: .now() + limit)
        lock.lock()
        defer { lock.unlock() }
        isTooLate = true
        return value
    }
}

// MARK: The two ways to play

/// What makes a key sound heard. Always on the player's queue, never on the main thread.
protocol KeySoundOutput: AnyObject {
    /// These sounds from now on, this loud. A line for the log.
    func load(_ takes: KeySoundTakes, gain: Float) -> String
    /// Ready to sound at once. A line for the log when it wasn't.
    func wake() -> String?
    /// False when it can't.
    func play(_ take: Int, touched: TimeInterval) -> Bool
    /// Gives iOS its audio back while nobody types. Again and again does no harm.
    func rest()
    /// What it alone knows about this showing, for the log.
    func closingNote() -> String?
}

/// Nothing is heard.
final class NoSoundOutput: KeySoundOutput {
    func load(_ takes: KeySoundTakes, gain: Float) -> String { "\(takes.takes.count) sounds, none heard on the simulator" }
    func wake() -> String? { nil }
    func play(_ take: Int, touched: TimeInterval) -> Bool { true }
    func rest() {}
    func closingNote() -> String? { nil }
}

/// Way 1: iOS plays the sounds for us, as it plays its own keyboard's (System Sound Services). Nothing is held between keys and
/// silent mode is iOS's own. They're as loud as the ringer, and that can't be changed here: the loudness goes into the sounds,
/// which must be files, written when a sound is picked.
final class SystemSoundOutput: KeySoundOutput {
    private var sounds: [SystemSoundID] = []
    private var folder: URL?
    private static let home = FileManager.default.temporaryDirectory.appendingPathComponent("key-sounds", isDirectory: true)
    private static var tidied = false

    deinit { drop() }

    func load(_ takes: KeySoundTakes, gain: Float) -> String {
        drop()
        Self.tidy()
        let began = CACurrentMediaTime()
        let folder = Self.home.appendingPathComponent("\(getpid())-\(UUID().uuidString.prefix(8))", isDirectory: true)
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (index, take) in takes.takes.enumerated() {
                try KeySoundFile.wav(take, rate: takes.rate, gain: gain).write(to: folder.appendingPathComponent("\(index).wav"))
            }
        } catch {
            return "its files couldn't be written (\((error as NSError).domain) \((error as NSError).code))"
        }
        let written = CACurrentMediaTime()
        var refused: [OSStatus: Int] = [:]
        for index in takes.takes.indices {
            var sound: SystemSoundID = 0
            let status = AudioServicesCreateSystemSoundID(folder.appendingPathComponent("\(index).wav") as CFURL, &sound)
            if status != kAudioServicesNoError { refused[status, default: 0] += 1 }
            sounds.append(status == kAudioServicesNoError ? sound : 0)
        }
        let codes = refused.isEmpty ? "all taken by iOS" : "REFUSED by iOS: " + refused.map { "\($0.value) with code \($0.key)" }.joined(separator: ", ")
        return String(format: "%d sounds, files in %.0f ms, handed over in %.0f ms, ", takes.takes.count, (written - began) * 1000,
                      (CACurrentMediaTime() - written) * 1000) + codes
    }

    func wake() -> String? { nil }

    func play(_ take: Int, touched: TimeInterval) -> Bool {
        guard sounds.indices.contains(take), sounds[take] != 0 else { return false }
        AudioServicesPlaySystemSound(sounds[take])
        return true
    }

    func rest() {}
    func closingNote() -> String? { nil }

    private func drop() {
        for sound in sounds where sound != 0 { AudioServicesDisposeSystemSoundID(sound) }
        sounds = []
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    /// Once per process: files a keyboard left behind when iOS ended it. One of today's may be another keyboard's still running.
    private static func tidy() {
        guard !tidied else { return }
        tidied = true
        let old = Date(timeIntervalSinceNow: -86400), files = FileManager.default
        for left in (try? files.contentsOfDirectory(at: home, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let made = try? left.resourceValues(forKeys: [.creationDateKey]).creationDate, made < old { try? files.removeItem(at: left) }
        }
    }
}

/// Way 2: the keyboard plays the sounds itself (`KeySoundMixer`, through iOS's own audio unit). It mixes with music, is quiet in
/// silent mode and as loud as the media volume. It holds iOS's audio while typing, so it has to let go of it: after a pause, as
/// the keyboard closes, and before the microphone opens.
final class UnitSoundOutput: KeySoundOutput {
    /// Audio is asked for in pieces this long; a sound waits for the next one. iOS may make them longer.
    private static let piece: TimeInterval = 0.005
    private let session = AVAudioSession.sharedInstance()
    private var mixer: KeySoundMixer?
    private var rate = 0.0
    private var unit: AudioUnit?
    private var isHeld = false
    /// iOS said no: not asked again at every key.
    private var retryAt: TimeInterval = 0
    /// iOS didn't take its audio back: the code, for the log.
    private var notLetGo: Int?

    deinit {
        rest()
        dropUnit()
    }

    func load(_ takes: KeySoundTakes, gain: Float) -> String {
        rest()
        dropUnit()   // it plays from the old sounds
        rate = Double(takes.rate)
        retryAt = 0
        mixer = KeySoundMixer(takes, gain: gain, longestWait: AVAudioTime.hostTime(forSeconds: KeySoundCounts.latest))
        return "\(takes.takes.count) sounds"
    }

    /// iOS stops it by itself too (a call, say): asked each time, never remembered.
    private var isRunning: Bool {
        guard let unit else { return false }
        var running: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size) == noErr && running != 0
    }

    func wake() -> String? {
        let began = CACurrentMediaTime()
        guard let mixer, !isRunning, began >= retryAt else { return nil }
        let others = session.isOtherAudioPlaying
        do {
            try session.setCategory(.ambient, mode: .default)
            try session.setPreferredIOBufferDuration(Self.piece)
            isHeld = true
            try session.setActive(true)
        } catch {
            retryAt = CACurrentMediaTime() + 3
            return "iOS didn't give it the audio (code \((error as NSError).code))"
        }
        let active = CACurrentMediaTime()
        mixer.begin()
        var status = unit.map(AudioOutputUnitStart) ?? makeUnit(mixer)
        if status != noErr {   // iOS's audio may have started over since it was made
            dropUnit()
            status = makeUnit(mixer)
        }
        guard status == noErr else {
            rest()
            dropUnit()
            retryAt = CACurrentMediaTime() + 3
            return "it didn't start (code \(status))"
        }
        let to = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
        return String(format: "on in %.0f ms (%.0f for iOS's audio), %.0f Hz, pieces of %.1f ms, %.1f ms to ", (CACurrentMediaTime() - began) * 1000,
                      (active - began) * 1000, session.sampleRate, session.ioBufferDuration * 1000, session.outputLatency * 1000)
            + "\(to.isEmpty ? "nowhere" : to), other audio playing: \(others ? "yes" : "no")"
    }

    func play(_ take: Int, touched: TimeInterval) -> Bool {
        guard let mixer, isRunning else { return false }
        mixer.ask(take, touch: AVAudioTime.hostTime(forSeconds: touched))
        return true
    }

    func rest() {
        if let unit { AudioOutputUnitStop(unit) }
        guard isHeld else { return }
        isHeld = false
        do { try session.setActive(false) } catch { notLetGo = (error as NSError).code }
    }

    func closingNote() -> String? {
        guard let counts = mixer?.takeCounts(), counts.started + counts.tooLate > 0 || notLetGo != nil else { return nil }
        func milliseconds(_ ticks: UInt64) -> Double { AVAudioTime.seconds(forHostTime: ticks) * 1000 }
        defer { notLetGo = nil }
        return String(format: "Key sounds, way 2: from the touch to the piece it began in %.1f ms, at most %.1f ms; %d came too late",
                      milliseconds(counts.waited) / Double(max(1, counts.started)), milliseconds(counts.waitedMost), counts.tooLate)
            + (notLetGo.map { "; iOS's audio NOT let go (code \($0))" } ?? "")
    }

    /// Made, set up and started. No error is thrown by any of these calls, and none can stop the keyboard: they give codes.
    private func makeUnit(_ mixer: KeySoundMixer) -> OSStatus {
        var wanted = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_RemoteIO,
                                               componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &wanted) else { return kAudioUnitErr_FailedInitialization }
        var made: AudioUnit?
        let status = AudioComponentInstanceNew(component, &made)
        guard status == noErr, let made else { return status }
        unit = made
        func set<T>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: T) -> OSStatus {
            withUnsafePointer(to: value) { AudioUnitSetProperty(made, property, scope, 0, $0, UInt32(MemoryLayout<T>.size)) }
        }
        let format = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        // The mixer outlives the unit: `dropUnit` always goes first.
        let callback = AURenderCallbackStruct(inputProc: renderKeySounds, inputProcRefCon: Unmanaged.passUnretained(mixer).toOpaque())
        for step in [{ set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, format) },
                     { set(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, callback) },
                     { set(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, UInt32(4096)) },
                     { AudioUnitInitialize(made) },
                     { AudioOutputUnitStart(made) }] as [() -> OSStatus] {
            let status = step()
            guard status == noErr else { return status }
        }
        return noErr
    }

    private func dropUnit() {
        guard let unit else { return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
    }
}

/// iOS's audio thread asking for the next piece: the same sound on both sides.
private let renderKeySounds: AURenderCallback = { mixer, flags, time, _, frames, data in
    guard let data else { return noErr }
    let sides = UnsafeMutableAudioBufferListPointer(data)
    guard sides.count > 0, let first = sides[0].mData else { return noErr }
    let mixer = Unmanaged<KeySoundMixer>.fromOpaque(mixer).takeUnretainedValue()
    let out = UnsafeMutableBufferPointer(start: first.assumingMemoryBound(to: Float.self), count: Int(frames))
    let sounding = mixer.render(into: out, at: time.pointee.mHostTime)
    for side in 1..<max(1, sides.count) {
        if let other = sides[side].mData { memcpy(other, first, Int(frames) * MemoryLayout<Float>.size) }
    }
    if !sounding { flags.pointee.insert(.unitRenderAction_OutputIsSilence) }
    return noErr
}
