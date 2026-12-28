import Foundation

/// Beta 45: the sound the keys make, thirteen to pick from. They're short and soft, so that nobody nearby notices. The sounds
/// themselves are in `Keyboard/key-sounds.bin` (`KeySoundPack`), all made from scratch.
public enum KeySound: String, CaseIterable, Sendable {
    case off, tap, thock, clicky, laptop, typewriter, glass, paper, pebble, rain, watch, hop, quest, cyber

    /// Quiet until the user picks one.
    public static let standard: KeySound = .off

    public var title: String { rawValue.capitalized }
    /// For VoiceOver.
    public var spoken: String { self == .off ? "Key sounds off" : "Key sound: " + title }
}

/// How loud. Every sound is made as loud as the next, and as Apple's own key click (measured as heard through a phone's
/// speaker): that is Loud. Normal and Quiet are half as strong each time.
public enum KeySoundLevel: String, CaseIterable, Sendable {
    case quiet, normal, loud

    public static let standard: KeySoundLevel = .normal

    public var title: String { rawValue.capitalized }
    /// For VoiceOver.
    public var spoken: String { "How loud: " + title }

    public var gain: Float {
        switch self {
        case .quiet: return 0.25
        case .normal: return 0.5
        case .loud: return 1
        }
    }
}

/// The two ways iOS lets a keyboard play a short sound, and so the volume it follows. Both stay (beta 45): what follows the media
/// volume can be turned down on the spot.
public enum KeySoundWay: String, CaseIterable, Sendable {
    /// iOS plays it for us (System Sound Services), as loud as the ringer is. "Way 1" in the log.
    case system = "1"
    /// The keyboard plays it itself (an audio unit), as loud as music is. "Way 2" in the log.
    case unit = "2"

    public static let standard: KeySoundWay = .system

    public var title: String { self == .system ? "Ringer" : "Media" }
    /// For VoiceOver.
    public var spoken: String { "Key sounds follow the " + (self == .system ? "ringer’s volume" : "media volume") }
}

/// What the keyboard plays, as it's saved.
public struct KeySoundSetup: Equatable, Sendable {
    public var sound: KeySound
    public var level: KeySoundLevel
    public var way: KeySoundWay

    public init(sound: KeySound = .standard, level: KeySoundLevel = .standard, way: KeySoundWay = .standard) {
        self.sound = sound
        self.level = level
        self.way = way
    }

    /// An unset or unknown value is the usual one (a sound a later build has and this one doesn't: off).
    public static func load(from defaults: UserDefaults) -> KeySoundSetup {
        func read<T: RawRepresentable>(_ key: String) -> T? where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:))
        }
        return KeySoundSetup(sound: read(SettingsStore.Key.keySound) ?? .standard,
                             level: read(SettingsStore.Key.keySoundLevel) ?? .standard,
                             way: read(SettingsStore.Key.keySoundWay) ?? .standard)
    }

    /// Only what differs from `old`, so a sound picked in the keyboard never puts back a loudness the app changed meanwhile.
    public func save(to defaults: UserDefaults, changedFrom old: KeySoundSetup) {
        if sound != old.sound { defaults.set(sound.rawValue, forKey: SettingsStore.Key.keySound) }
        if level != old.level { defaults.set(level.rawValue, forKey: SettingsStore.Key.keySoundLevel) }
        if way != old.way { defaults.set(way.rawValue, forKey: SettingsStore.Key.keySoundWay) }
    }
}

/// Which of a theme's sounds a key makes.
public enum KeySoundRole: String, CaseIterable, Codable, Sendable {
    /// Every letter, number, sign and emoji.
    case letter
    /// The space bar, and return: both are wide keys.
    case space
    /// Delete, as it goes down.
    case back
    /// 123, ABC, #+=, shift and the hide key: they change the keys and type nothing.
    case num
    /// Delete held down: a tick for each letter that goes, softer than the rest.
    case again
    /// Beta 46: a finger starts to slide from its letter to swipe a word. The letter has sounded already, as the finger
    /// landed: this swells in under it, once a swipe.
    case swipe

    public init(_ key: KeyKind) {
        switch key {
        case .character: self = .letter
        case .space, .returnKey: self = .space
        case .delete: self = .back
        case .shift, .page, .globe, .hide: self = .num
        }
    }
}

/// One theme's sounds, ready to play: a few takes for each kind of key, one after another.
public struct KeySoundTakes: Equatable, Sendable {
    public let rate: Int
    public let takes: [[Int16]]
    public let roles: [KeySoundRole: Range<Int>]
}

/// All the sounds in one file (`Keyboard/key-sounds.bin`): "KSN1", the length of a small
/// JSON index (4 bytes, little-endian), the index, and then every sound as 16-bit samples, one channel. The index says where each
/// take is, in samples: `{"rate": 48000, "sounds": {"thock": {"letter": [[start, count], …], "space": …}, …}}`.
public struct KeySoundPack {
    static let magic = Data("KSN1".utf8)

    struct Index: Codable {
        var rate: Int
        var sounds: [String: [String: [[Int]]]]
    }

    public let rate: Int
    private let index: Index
    private let samples: Data

    /// Nil unless the whole file makes sense: every take inside it, for every kind of key.
    public init?(data: Data) {
        guard data.count > 8, data.prefix(4) == Self.magic else { return nil }
        let length = data.dropFirst(4).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= data.count - 8,
              let index = try? JSONDecoder().decode(Index.self, from: data.dropFirst(8).prefix(length)),
              index.rate > 0 else { return nil }
        let samples = data.dropFirst(8 + length + (length & 1))
        let count = samples.count / 2
        for sound in index.sounds.values {
            for role in KeySoundRole.allCases {
                guard let takes = sound[role.rawValue], !takes.isEmpty,
                      takes.allSatisfy({ $0.count == 2 && $0[0] >= 0 && $0[1] > 0 && $0[0] <= count - $0[1] }) else { return nil }
            }
        }
        rate = index.rate
        self.index = index
        self.samples = samples
    }

    public var sounds: [KeySound] { KeySound.allCases.filter { index.sounds[$0.rawValue] != nil } }

    /// Read out of the file here (the rest of it stays on the disk). Nil for Off, or a sound this file doesn't have.
    public func takes(_ sound: KeySound) -> KeySoundTakes? {
        guard let places = index.sounds[sound.rawValue] else { return nil }
        var takes: [[Int16]] = [], roles: [KeySoundRole: Range<Int>] = [:]
        for role in KeySoundRole.allCases {
            let first = takes.count
            for place in places[role.rawValue] ?? [] {
                let from = samples.startIndex + place[0] * 2
                let bytes = samples[from..<(from + place[1] * 2)]
                takes.append([Int16](unsafeUninitializedCapacity: place[1]) { buffer, count in
                    bytes.copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
                    count = place[1]
                })
            }
            roles[role] = first..<takes.count
        }
        return KeySoundTakes(rate: rate, takes: takes, roles: roles)
    }
}

/// Which take a key plays: any of its own but the one it played last, so "ll" or a held delete never sounds like a machine.
public struct KeySoundPicker {
    private let roles: [KeySoundRole: Range<Int>]
    private var last: [KeySoundRole: Int] = [:]

    public init(_ takes: KeySoundTakes) { roles = takes.roles }

    public mutating func next(_ role: KeySoundRole) -> Int? {
        var generator = SystemRandomNumberGenerator()
        return next(role, using: &generator)
    }

    mutating func next(_ role: KeySoundRole, using generator: inout some RandomNumberGenerator) -> Int? {
        guard let own = roles[role], !own.isEmpty else { return nil }
        var take = own.lowerBound
        if own.count > 1 {
            if let last = last[role] {
                take = Int.random(in: own.lowerBound..<(own.upperBound - 1), using: &generator)
                if take >= last { take += 1 }
            } else {
                take = Int.random(in: own, using: &generator)
            }
        }
        last[role] = take
        return take
    }
}

/// A sound as a small file (WAV: 16-bit, one channel), for the way iOS plays it for us: that one has no volume of its own, so the
/// loudness goes into the samples.
public enum KeySoundFile {
    public static func wav(_ samples: [Int16], rate: Int, gain: Float) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func put(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8)
        put(36 + bytes)
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16))               // the size of what follows, up to "data"
        put(UInt16(1))                // plain samples
        put(UInt16(1))                // one channel
        put(UInt32(rate))
        put(UInt32(rate * 2))         // bytes a second
        put(UInt16(2))                // bytes a sample
        put(UInt16(16))               // bits a sample
        data.append(contentsOf: "data".utf8)
        put(bytes)
        for sample in samples { put(UInt16(bitPattern: Int16(clamping: Int((Float(sample) * gain).rounded())))) }
        return data
    }
}

/// What one showing of the keyboard played, for the log: counts and times only, never which letters.
public struct KeySoundCounts: Equatable, Sendable {
    public enum Skip: String, CaseIterable, Sendable {
        /// The player wasn't ready within `KeySoundCounts.latest` of the touch: a click after the finger has gone is worse than none.
        case late
        /// The microphone was on, or about to be.
        case mic
        /// It couldn't be played (the lines above say why).
        case broken
    }

    /// The longest a sound may wait after the touch.
    public static let latest: TimeInterval = 0.15

    public var played: [KeySoundRole: Int] = [:]
    public var skipped: [Skip: Int] = [:]
    /// From the touch to the moment the sound was handed over: what the keyboard itself adds.
    public private(set) var longestWait: TimeInterval = 0
    /// Longest wait of a key after a pause (nothing played for `pause`), when iOS may have put the speaker to sleep.
    public private(set) var longestAfterPause: TimeInterval = 0
    public static let pause: TimeInterval = 5
    private var lastPlayed: TimeInterval?

    public init() {}

    public var isEmpty: Bool { played.isEmpty && skipped.isEmpty }

    public mutating func played(_ role: KeySoundRole, touchedAt: TimeInterval, handedOverAt now: TimeInterval) {
        played[role, default: 0] += 1
        let wait = max(0, now - touchedAt)
        if let lastPlayed, touchedAt - lastPlayed < Self.pause {
            longestWait = max(longestWait, wait)
        } else {
            longestAfterPause = max(longestAfterPause, wait)
        }
        lastPlayed = now
    }

    public mutating func skipped(_ why: Skip) { skipped[why, default: 0] += 1 }

    /// Nil when there was nothing to play.
    public var line: String? {
        guard !isEmpty else { return nil }
        let names: [KeySoundRole: String] = [.letter: "letters", .space: "space and return", .back: "delete", .num: "123 and shift",
                                             .again: "held delete", .swipe: "swipes begun"]
        let each = KeySoundRole.allCases.compactMap { role in played[role].map { "\($0) \(names[role] ?? role.rawValue)" } }
        var parts = ["\(played.values.reduce(0, +)) played" + (each.isEmpty ? "" : " (" + each.joined(separator: ", ") + ")")]
        let left = Skip.allCases.compactMap { why in skipped[why].map { "\($0) \(why.rawValue)" } }
        if !left.isEmpty { parts.append("skipped: " + left.joined(separator: ", ")) }
        func milliseconds(_ time: TimeInterval) -> String { String(format: "%.1f ms", time * 1000) }
        parts.append("longest from touch to player \(milliseconds(longestWait)), after a pause \(milliseconds(longestAfterPause))")
        return parts.joined(separator: " · ")
    }
}
