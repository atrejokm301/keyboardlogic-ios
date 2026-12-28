import XCTest
@testable import SpikeKit

/// Beta 45: which sound a key makes, the file the sounds come in, how they're picked and mixed, and the file the keyboard ships.
@available(macOS 15.0, *)
final class KeySoundsTests: XCTestCase {
    // MARK: What's picked

    func test_theThirteen_inOrder_andOffUntilOneIsPicked() {
        XCTAssertEqual(KeySound.allCases.map(\.title), ["Off", "Tap", "Thock", "Clicky", "Laptop", "Typewriter", "Glass", "Paper", "Pebble",
                                                        "Rain", "Watch", "Hop", "Quest", "Cyber"])
        XCTAssertEqual(KeySoundSetup(), KeySoundSetup(sound: .off, level: .normal, way: .system))
    }

    func test_everyKeyHasItsSound() {
        for letter in ["a", "ñ", "7", "?", ","] { XCTAssertEqual(KeySoundRole(.character(letter)), .letter) }
        XCTAssertEqual(KeySoundRole(.space), .space)
        XCTAssertEqual(KeySoundRole(.returnKey), .space)
        XCTAssertEqual(KeySoundRole(.delete), .back)
        for key: KeyKind in [.shift, .page(.letters), .page(.numbers), .page(.symbols), .hide, .globe] { XCTAssertEqual(KeySoundRole(key), .num) }
    }

    func test_louderIsLouder_andNothingGoesOverTheTop() {
        let gains = KeySoundLevel.allCases.map(\.gain)
        XCTAssertEqual(gains, gains.sorted())
        XCTAssertEqual(gains.last, 1)
    }

    /// Beta 46: the volumes have names now, and what beta 45 saved ("1", "2") still means the same.
    func test_theVolumeTheyFollow_hasAName_andKeepsWhatWasPicked() {
        XCTAssertEqual(KeySoundWay.allCases.map(\.title), ["Ringer", "Media"])
        XCTAssertEqual(KeySoundWay.allCases, [KeySoundWay(rawValue: "1"), KeySoundWay(rawValue: "2")])
        let defaults = defaults()
        defaults.set("2", forKey: "keySoundWayTest")
        XCTAssertEqual(KeySoundSetup.load(from: defaults).way, .unit)
    }

    /// Everything VoiceOver says on the Sound page is said of one choice only.
    func test_spokenNames_areAllDifferent() {
        let spoken = KeySound.allCases.map(\.spoken) + KeySoundLevel.allCases.map(\.spoken) + KeySoundWay.allCases.map(\.spoken)
        XCTAssertEqual(Set(spoken).count, spoken.count)
    }

    private func defaults() -> UserDefaults {
        let name = "KeySoundsTests." + UUID().uuidString
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func test_setup_isSavedAndRead_unknownValuesAreTheUsualOnes() {
        let defaults = defaults()
        XCTAssertEqual(KeySoundSetup.load(from: defaults), KeySoundSetup())
        let picked = KeySoundSetup(sound: .rain, level: .loud, way: .unit)
        picked.save(to: defaults, changedFrom: KeySoundSetup())
        XCTAssertEqual(KeySoundSetup.load(from: defaults), picked)
        defaults.set("harp", forKey: SettingsStore.Key.keySound)
        XCTAssertEqual(KeySoundSetup.load(from: defaults), KeySoundSetup(sound: .off, level: .loud, way: .unit))
    }

    func test_aSoundPickedInTheKeyboard_leavesTheLoudnessTheAppSetMeanwhile() {
        let defaults = defaults()
        let shown = KeySoundSetup.load(from: defaults)
        defaults.set(KeySoundLevel.quiet.rawValue, forKey: SettingsStore.Key.keySoundLevel)   // the app, with this keyboard open
        var picked = shown
        picked.sound = .thock
        picked.save(to: defaults, changedFrom: shown)
        let read = KeySoundSetup.load(from: defaults)
        XCTAssertEqual(read, KeySoundSetup(sound: .thock, level: .quiet))
        // The next pick starts from what was read again.
        picked = read
        picked.sound = .rain
        picked.save(to: defaults, changedFrom: read)
        XCTAssertEqual(KeySoundSetup.load(from: defaults), KeySoundSetup(sound: .rain, level: .quiet))
    }

    // MARK: The file

    /// One theme whose takes are 1, 2, 3… samples of their own number.
    private func packed(_ sounds: [String] = ["thock"], change: (inout [String: [String: [[Int]]]]) -> Void = { _ in }) -> Data {
        var index: [String: [String: [[Int]]]] = [:], samples: [Int16] = []
        for sound in sounds {
            index[sound] = [:]
            for role in KeySoundRole.allCases {
                index[sound]?[role.rawValue] = (0..<3).map { _ in
                    let length = samples.count / 40 + 4, start = samples.count
                    samples += Array(repeating: Int16(start), count: length)
                    return [start, length]
                }
            }
        }
        change(&index)
        let head = try! JSONEncoder().encode(KeySoundPack.Index(rate: 48000, sounds: index))
        var data = KeySoundPack.magic
        withUnsafeBytes(of: UInt32(head.count).littleEndian) { data.append(contentsOf: $0) }
        data += head + Data(repeating: 0, count: head.count & 1)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    func test_pack_givesBackWhatWentIn() throws {
        let pack = try XCTUnwrap(KeySoundPack(data: packed(["thock", "rain"])))
        XCTAssertEqual(pack.sounds, [.thock, .rain])
        let takes = try XCTUnwrap(pack.takes(.rain))
        XCTAssertEqual(takes.rate, 48000)
        XCTAssertEqual(takes.takes.count, 18)
        XCTAssertEqual(takes.roles[.letter], 0..<3)
        XCTAssertEqual(takes.roles[.again], 12..<15)
        XCTAssertEqual(takes.roles[.swipe], 15..<18)
        for take in takes.takes { XCTAssertEqual(Set(take).count, 1, "only its own samples") }
        XCTAssertEqual(Set(takes.takes.map { $0[0] }).count, 18)
        XCTAssertNil(pack.takes(.off))
        XCTAssertNil(pack.takes(.glass))
    }

    func test_pack_worksOnASliceOfAnotherFile() throws {
        let slice = (Data([9, 9, 9]) + packed()).dropFirst(3)
        XCTAssertEqual(try XCTUnwrap(KeySoundPack(data: slice)).takes(.thock), try XCTUnwrap(KeySoundPack(data: packed())).takes(.thock))
    }

    func test_pack_brokenFiles_areRefusedWhole() {
        XCTAssertNil(KeySoundPack(data: Data()))
        XCTAssertNil(KeySoundPack(data: Data("KSN1".utf8)))
        XCTAssertNil(KeySoundPack(data: Data("KSN2".utf8) + packed().dropFirst(4)))
        XCTAssertNil(KeySoundPack(data: packed().dropLast(2)), "the last take runs past the end")
        XCTAssertNil(KeySoundPack(data: packed().prefix(30)))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = nil }))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["swipe"] = nil }), "beta 45's file, without the swipes")
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = [] }))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = [[-1, 4]] }))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = [[0, 0]] }))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = [[Int.max, 4]] }))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = [[0, Int.max]] }))
        XCTAssertNil(KeySoundPack(data: packed { $0["thock"]?["back"] = [[4]] }))
    }

    // MARK: Picking a take

    func test_picker_neverTheSameTwice_andEveryOneInTime() throws {
        let takes = try XCTUnwrap(try XCTUnwrap(KeySoundPack(data: packed())).takes(.thock))
        var picker = KeySoundPicker(takes)
        for role in KeySoundRole.allCases {
            var last = -1, seen: Set<Int> = []
            for _ in 0..<200 {
                let take = try XCTUnwrap(picker.next(role))
                XCTAssertNotEqual(take, last)
                XCTAssertTrue(takes.roles[role]!.contains(take))
                seen.insert(take)
                last = take
            }
            XCTAssertEqual(seen, Set(takes.roles[role]!))
        }
    }

    func test_picker_withOneTake_playsIt() {
        var picker = KeySoundPicker(KeySoundTakes(rate: 48000, takes: [[1]], roles: [.letter: 0..<1]))
        XCTAssertEqual((0..<3).map { _ in picker.next(.letter) }, [0, 0, 0])
        XCTAssertNil(picker.next(.space))
    }

    // MARK: The files iOS plays

    func test_wav_isAPlainSoundFile_withTheLoudnessInIt() {
        let data = KeySoundFile.wav([0, 1000, -1000, .max, .min], rate: 48000, gain: 0.5)
        XCTAssertEqual(data.count, 44 + 10)
        func number(_ at: Int, _ bytes: Int) -> Int { data[at..<(at + bytes)].reversed().reduce(0) { $0 << 8 | Int($1) } }
        XCTAssertEqual(String(decoding: data[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(number(4, 4), data.count - 8)
        XCTAssertEqual(String(decoding: data[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual([number(16, 4), number(20, 2), number(22, 2), number(24, 4), number(28, 4), number(32, 2), number(34, 2)],
                       [16, 1, 1, 48000, 96000, 2, 16])
        XCTAssertEqual(String(decoding: data[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(number(40, 4), 10)
        XCTAssertEqual((0..<5).map { Int16(bitPattern: UInt16(number(44 + $0 * 2, 2))) }, [0, 500, -500, 16384, -16384])
        let loud = KeySoundFile.wav([.max, .min], rate: 48000, gain: 4)
        XCTAssertEqual(Array(loud.suffix(4)), [0xff, 0x7f, 0x00, 0x80], "too loud stops at the top instead of wrapping round")
    }

    // MARK: The mixer

    private let two = KeySoundTakes(rate: 48000, takes: [Array(repeating: 8192, count: 10), Array(repeating: 16384, count: 25)],
                                    roles: [.letter: 0..<2])

    private func piece(_ mixer: KeySoundMixer, _ frames: Int = 10, at time: UInt64 = 0) -> (sounding: Bool, out: [Float]) {
        var out = [Float](repeating: 9, count: frames)
        let sounding = out.withUnsafeMutableBufferPointer { mixer.render(into: $0, at: time) }
        return (sounding, out)
    }

    func test_mixer_silentUntilAsked_thenAddsThemUp() {
        let mixer = KeySoundMixer(two, gain: 1, longestWait: 100)
        XCTAssertFalse(piece(mixer).sounding)
        XCTAssertEqual(piece(mixer).out, Array(repeating: 0, count: 10))
        mixer.ask(1, touch: 0)
        XCTAssertEqual(piece(mixer).out, Array(repeating: 0.5, count: 10))
        mixer.ask(0, touch: 0)
        XCTAssertEqual(piece(mixer).out, Array(repeating: 0.75, count: 10), "the second joins the first")
        let last = piece(mixer)
        XCTAssertEqual(last.out, Array(repeating: 0.5, count: 5) + Array(repeating: 0, count: 5), "…and each ends where it ends")
        XCTAssertTrue(last.sounding)
        XCTAssertFalse(piece(mixer).sounding)
    }

    func test_mixer_gain_andNeverOverTheTop() {
        let quiet = KeySoundMixer(two, gain: 0.25, longestWait: 100)
        quiet.ask(1, touch: 0)
        XCTAssertEqual(piece(quiet, 4).out, Array(repeating: 0.125, count: 4))
        let loud = KeySoundMixer(two, gain: 1, longestWait: 100)
        for _ in 0..<5 { loud.ask(1, touch: 0) }
        XCTAssertEqual(piece(loud, 4).out, Array(repeating: 1, count: 4))
    }

    func test_mixer_leavesOutWhatComesTooLate() {
        let mixer = KeySoundMixer(two, gain: 1, longestWait: 100)
        mixer.ask(0, touch: 50)
        mixer.ask(1, touch: 151)
        XCTAssertEqual(piece(mixer, 4, at: 200).out, Array(repeating: 0.5, count: 4), "150 after the touch is too late, 49 isn't")
        let counts = mixer.takeCounts()
        XCTAssertEqual([counts.started, counts.tooLate], [1, 1])
        XCTAssertEqual([counts.waited, counts.waitedMost], [49, 49])
        XCTAssertEqual(mixer.takeCounts().started, 0, "counted once")
        mixer.ask(0, touch: 500)   // the touch's clock ahead of the audio's: not a wait of ages
        XCTAssertTrue(piece(mixer, 4, at: 499).sounding)
        XCTAssertEqual(mixer.takeCounts().waited, 0)
    }

    func test_mixer_begin_forgetsWhatWasAskedForWithNothingPlaying() {
        let mixer = KeySoundMixer(two, gain: 1, longestWait: .max)
        mixer.ask(1, touch: 0)
        mixer.begin()
        XCTAssertFalse(piece(mixer).sounding)
        mixer.ask(1, touch: 0)
        XCTAssertTrue(piece(mixer).sounding)
        mixer.begin()
        XCTAssertFalse(piece(mixer).sounding, "…and what was ringing")
    }

    func test_mixer_moreThanItHolds_neitherCrashesNorLeavesThePlaces() {
        let mixer = KeySoundMixer(two, gain: 0.01, longestWait: .max)
        for ask in 0..<1000 { mixer.ask(ask % 2, touch: 0) }
        XCTAssertTrue(piece(mixer, 5).sounding)
        XCTAssertEqual(mixer.takeCounts().started, KeySoundMixer.asks, "only the last ones were still there")
        mixer.ask(7, touch: 0)
        mixer.ask(-1, touch: 0)
        XCTAssertEqual(mixer.takeCounts().started, 0, "takes it doesn't have")
    }

    /// Both threads at once, as on the phone: nothing lost, nothing doubled. Never more waiting than it has room for, however long
    /// one of the threads is held up.
    func test_mixer_askedFromAnotherThread_losesNone() {
        let mixer = KeySoundMixer(two, gain: 0.1, longestWait: .max)
        let room = DispatchSemaphore(value: KeySoundMixer.asks), total = 20_000
        DispatchQueue.global(qos: .userInteractive).async {
            for ask in 0..<total {
                room.wait()
                mixer.ask(ask % 2, touch: 0)
            }
        }
        var started = 0
        let limit = Date().addingTimeInterval(20)
        while started < total, Date() < limit {
            _ = piece(mixer, 8)
            let new = mixer.takeCounts().started
            started += new
            for _ in 0..<new { room.signal() }
        }
        _ = piece(mixer, 8)
        XCTAssertEqual(started + mixer.takeCounts().started, total)
    }

    // MARK: The log's line

    func test_counts_sayHowManyAndWhy_neverWhich() {
        var counts = KeySoundCounts()
        XCTAssertNil(counts.line)
        counts.played(.letter, touchedAt: 10, handedOverAt: 10.040)
        counts.played(.letter, touchedAt: 10.2, handedOverAt: 10.203)
        counts.played(.space, touchedAt: 10.4, handedOverAt: 10.401)
        counts.played(.letter, touchedAt: 30, handedOverAt: 30.020)
        counts.skipped(.late)
        counts.skipped(.late)
        counts.skipped(.mic)
        counts.played(.swipe, touchedAt: 30.080, handedOverAt: 30.081)
        XCTAssertEqual(counts.line, "5 played (3 letters, 1 space and return, 1 swipes begun) · skipped: 2 late, 1 mic · "
                       + "longest from touch to player 3.0 ms, after a pause 40.0 ms")
    }

    // MARK: The file the keyboard ships

    private func shipped() throws -> KeySoundPack {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Keyboard/key-sounds.bin"), options: .alwaysMapped)
        return try XCTUnwrap(KeySoundPack(data: data))
    }

    /// Beta 46: a letter sounds as the finger lands, and its swipe's sound comes right behind it. With a hit of its own, or as
    /// strong, it would be heard as a second key.
    func test_shippedSwipes_swellIn_softerThanTheirLetter() throws {
        let pack = try shipped()
        for sound in pack.sounds {
            let takes = try XCTUnwrap(pack.takes(sound))
            /// How strong each 3 ms are, one after another.
            func strengths(_ take: [Int16]) -> [Double] {
                stride(from: 0, to: take.count - 143, by: 48).map { from in
                    (take[from..<(from + 144)].reduce(0) { $0 + Double($1) * Double($1) } / 144).squareRoot()
                }
            }
            func loudest(_ role: KeySoundRole) -> [Double] { takes.roles[role]!.map { strengths(takes.takes[$0]).max()! } }
            let letter = loudest(.letter).reduce(0, +) / Double(loudest(.letter).count)
            for take in takes.roles[.swipe]!.map({ takes.takes[$0] }) {
                let each = strengths(take), top = each.max()!
                XCTAssertTrue((0.1...0.2).contains(Double(take.count) / Double(pack.rate)), "\(sound.title): \(take.count) samples")
                XCTAssertLessThan(each[0], 0.1 * top, "\(sound.title) begins with a hit")
                XCTAssertLessThan(top, 0.85 * letter, "\(sound.title): as strong as its letter")
                XCTAssertGreaterThan(top, 0.1 * letter, "\(sound.title): nobody would hear it")
            }
        }
    }

    func test_shippedSounds_allThirteen_shortSoftAndClean() throws {
        let pack = try shipped()
        XCTAssertEqual(pack.sounds, KeySound.allCases.filter { $0 != .off })
        XCTAssertEqual(pack.rate, 48000)
        for sound in pack.sounds {
            let takes = try XCTUnwrap(pack.takes(sound))
            XCTAssertGreaterThanOrEqual(takes.roles[.letter]!.count, 3, sound.title)
            for role in KeySoundRole.allCases {
                XCTAssertGreaterThanOrEqual(takes.roles[role]!.count, 2, "\(sound.title) \(role)")
                for take in takes.roles[role]!.map({ takes.takes[$0] }) {
                    let seconds = Double(take.count) / Double(pack.rate), peak = take.map { abs(Int($0)) }.max()!
                    XCTAssertTrue((0.008...0.4).contains(seconds), "\(sound.title) \(role): \(seconds) s")
                    XCTAssertTrue((300...30000).contains(peak), "\(sound.title) \(role): peak \(peak)")
                    // It begins and ends at rest: cut in the middle of a wave it would tick.
                    XCTAssertLessThan(abs(Int(take.first!)), max(200, peak / 6), "\(sound.title) \(role) starts with a jump")
                    XCTAssertLessThan(abs(Int(take.last!)), max(100, peak / 20), "\(sound.title) \(role) ends with a jump")
                }
            }
        }
    }
}
