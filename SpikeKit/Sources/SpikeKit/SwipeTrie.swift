import Foundation

// Beta 21: the paths of a word list as a tree of keys, for the neural swipe decoder (`NeuralSwipeDecoder`).
//
// Each path of a `SwipeLexicon` (the keys a word is swiped over, a doubled letter once) is a walk from the
// root, one key per step; the node where a path ends points back at that path's group of words. The decoder
// walks the tree while it reads the network's output, so it only ever considers key sequences that spell
// some word.
//
// It is one block of bytes, like the lexicon: built on the Mac when the app is built (`serialize`) and
// mapped from its file in the keyboard, or built in memory for the personal words. Nodes are numbered level
// by level, so a node's children are numbered one after another, in key order.

public final class SwipeTrie: @unchecked Sendable {
    static let magic: UInt32 = 0x5457_5753   // "SWTT"
    /// 2: the header's last word holds `pathChecksum` (version 1 left it 0).
    static let version: UInt32 = 2
    static let headerBytes = 32
    /// The root's key (it has none).
    public static let noKey: UInt8 = 255

    public let nodeCount: Int
    public let keyCount: Int
    /// The lexicon this was made from: its group and word counts and its size in bytes.
    public let groupCount: Int, wordCount: Int, lexiconBytes: Int
    /// And its paths' checksum (`pathChecksum(of:)`).
    public let pathChecksum: UInt32
    let data: Data
    // Byte offsets of each part.
    let firstChildAt: Int, groupAt: Int, childCountAt: Int, keyAt: Int, depthAt: Int

    /// The tree of `lexicon`'s paths.
    public static func serialize(_ lexicon: SwipeLexicon) -> Data {
        // The paths, each with its group, in key order: a path comes before the longer ones it begins.
        var paths: [(keys: [UInt8], group: Int32)] = []
        paths.reserveCapacity(lexicon.groupCount)
        lexicon.data.withUnsafeBytes { raw in
            func word32(_ at: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
            for group in 0..<lexicon.groupCount {
                let from = word32(lexicon.groupKeyOffset + group * 4), to = word32(lexicon.groupKeyOffset + group * 4 + 4)
                paths.append((Array(raw[(lexicon.keyBlob + from)..<(lexicon.keyBlob + to)]), Int32(group)))
            }
        }
        paths.sort { $0.keys.lexicographicallyPrecedes($1.keys) }

        // Level by level: each node holds the run of paths that begin with its keys.
        var firstChild: [UInt32] = [0], childCount: [UInt8] = [0], key: [UInt8] = [noKey], depth: [UInt8] = [0]
        var group: [Int32] = [-1]
        var runs: [(from: Int, to: Int)] = [(0, paths.count)]
        var node = 0
        while node < runs.count {
            let level = Int(depth[node])
            var index = runs[node].from
            let end = runs[node].to
            // The path that ends here (there is at most one: each group has its own path).
            while index < end, paths[index].keys.count == level {
                group[node] = paths[index].group
                index += 1
            }
            firstChild[node] = UInt32(runs.count)
            var children = 0
            while index < end {
                let next = paths[index].keys[level]
                var stop = index + 1
                while stop < end, paths[stop].keys[level] == next { stop += 1 }
                runs.append((index, stop))
                firstChild.append(0)
                childCount.append(0)
                key.append(next)
                depth.append(UInt8(level + 1))
                group.append(-1)
                children += 1
                index = stop
            }
            childCount[node] = UInt8(children)
            node += 1
        }

        func padded(_ count: Int) -> Int { (count + 3) / 4 * 4 }
        let n = runs.count
        var out = Data(capacity: headerBytes + n * 8 + padded(n) * 3)
        func put(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        put(magic)
        put(version)
        put(UInt32(n))
        put(UInt32(lexicon.keyCount))
        put(UInt32(lexicon.groupCount))
        put(UInt32(lexicon.wordCount))
        put(UInt32(lexicon.data.count))
        put(pathChecksum(of: lexicon))
        for value in firstChild { put(value) }
        for value in group { put(UInt32(bitPattern: value)) }
        for bytes in [childCount, key, depth] {
            out.append(contentsOf: bytes)
            out.append(contentsOf: [UInt8](repeating: 0, count: padded(n) - n))
        }
        return out
    }

    /// Built in memory (the personal words, tests).
    public convenience init(lexicon: SwipeLexicon) {
        self.init(data: Self.serialize(lexicon))!
    }

    /// From a block made by `serialize`. Nil if it isn't one or any part of it points outside the block,
    /// so the decoder can read it without checking again.
    public init?(data: Data) {
        func padded(_ count: Int) -> Int { (count + 3) / 4 * 4 }
        guard data.count >= Self.headerBytes else { return nil }
        let header: [UInt32] = data.withUnsafeBytes { raw in
            (0..<8).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
        }
        guard header[0] == Self.magic, header[1] == Self.version else { return nil }
        let n = Int(header[2]), k = Int(header[3])
        guard n >= 1, n <= 16_000_000, k >= 2, k <= 64 else { return nil }
        firstChildAt = Self.headerBytes
        groupAt = firstChildAt + n * 4
        childCountAt = groupAt + n * 4
        keyAt = childCountAt + padded(n)
        depthAt = keyAt + padded(n)
        guard data.count == depthAt + padded(n) else { return nil }
        nodeCount = n
        keyCount = k
        groupCount = Int(header[4])
        wordCount = Int(header[5])
        lexiconBytes = Int(header[6])
        pathChecksum = header[7]
        self.data = data
        let sound: Bool = data.withUnsafeBytes { raw in
            for node in 0..<n {
                let first = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: firstChildAt + node * 4, as: UInt32.self)))
                let count = Int(raw[childCountAt + node])
                let group = Int32(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: groupAt + node * 4, as: UInt32.self)))
                guard group >= -1, Int(group) < groupCount else { return false }
                guard count == 0 || (first > node && first + count <= n) else { return false }
                let key = raw[keyAt + node]
                guard node == 0 ? key == Self.noKey : Int(key) < k else { return false }
                // One level down, each child on its own key, in key order: so never more children than keys
                // (the search sizes its arrays by that).
                var previous = -1
                for child in first..<(first + count) {
                    guard Int(raw[depthAt + child]) == Int(raw[depthAt + node]) + 1, Int(raw[keyAt + child]) > previous else {
                        return false
                    }
                    previous = Int(raw[keyAt + child])
                }
            }
            return true
        }
        guard sound else { return nil }
    }

    /// Whether this tree could have been made from `lexicon` (the same counts and size). Quick, but blind to
    /// a list remade with only other frequencies: that keeps every count and the size, yet can number the
    /// groups differently (they're sorted by frequency within a bucket), and then each word's path would
    /// end at another group. A tree read from a file is checked with `matches` once.
    public func fits(_ lexicon: SwipeLexicon) -> Bool {
        lexicon.groupCount == groupCount && lexicon.wordCount == wordCount && lexicon.data.count == lexiconBytes
            && lexicon.keyCount == keyCount
    }

    /// Whether this tree was made from exactly `lexicon`'s paths, in its group order: `fits` and the same
    /// `pathChecksum`. Reads all of the list's paths (3.0 MB for the keyboard's list): once per load.
    public func matches(_ lexicon: SwipeLexicon) -> Bool {
        fits(lexicon) && pathChecksum == Self.pathChecksum(of: lexicon)
    }

    /// FNV-1a (64-bit, folded to 32) over everything a tree depends on: the list's group key offsets and
    /// its key bytes, in group order.
    public static func pathChecksum(of lexicon: SwipeLexicon) -> UInt32 {
        lexicon.data.withUnsafeBytes { raw in
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            func add(_ from: Int, _ count: Int) {
                for index in from..<(from + count) { hash = (hash ^ UInt64(raw[index])) &* 0x0000_0100_0000_01B3 }
            }
            let keyBytes = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: lexicon.groupKeyOffset + lexicon.groupCount * 4,
                                                                      as: UInt32.self)))
            add(lexicon.groupKeyOffset, (lexicon.groupCount + 1) * 4)
            add(lexicon.keyBlob, keyBytes)
            return UInt32(truncatingIfNeeded: hash ^ (hash >> 32))
        }
    }
}
