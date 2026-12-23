import Foundation
import SpikeKit

/// The offline model the keyboard can dictate with (build 12), picked as the most accurate one for Salvadoran
/// Spanish and US English that can run inside a keyboard:
/// - Parakeet Ultra: FluidAudio's most accurate Parakeet (25 languages, hears Spanish and English in one
///   sentence). On the Mac it wrote all five test clips right, voseo and Spanglish included, in ~40 ms, using
///   ~45 MB.
/// Whisper small (WhisperKit) was the second one until it was taken out; `LocalModelStore.removeRetired()`
/// deletes its files from the iPhone.
public enum LocalModel: String, CaseIterable, Codable, Sendable {
    case parakeetUltra = "parakeet-ultra"

    public var displayName: String {
        switch self {
        case .parakeetUltra: return "Parakeet"
        }
    }

    /// For the app's download list.
    public var longName: String {
        switch self {
        case .parakeetUltra: return "Parakeet Ultra (NVIDIA, via FluidAudio)"
        }
    }

    /// About how much it downloads, for the app's button.
    public var downloadMB: Int {
        switch self {
        case .parakeetUltra: return 612
        }
    }
}

/// Where the models live: `<App Group>/Models`, outside `Library` (copying `Library` for its logs must
/// never copy hundreds of MB of models) and excluded from backups. The app downloads into it; the keyboard
/// only reads. `installed.json` says where each model's files ended up; the app writes it only after a
/// download finished.
public struct LocalModelStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The store in the App Group, or nil without access to it (a keyboard without Full Access).
    public static func shared() -> LocalModelStore? {
        MicTestFolders.container().map { LocalModelStore(root: $0.appendingPathComponent("Models", isDirectory: true)) }
    }

    struct Manifest: Codable, Equatable {
        /// Paths relative to `root`.
        var parakeetFolder: String?
        /// When the download finished: names that install for the keyboard's readiness record.
        var parakeetInstalled: String?
        // Whisper's lines (whisperFolder, whisperTokenizerBase, whisperInstalled) in a manifest written before
        // 2026-12-15 are skipped when read and dropped at the next save.
    }

    var manifestURL: URL { root.appendingPathComponent("installed.json") }
    public var parakeetBase: URL { root.appendingPathComponent("parakeet", isDirectory: true) }
    /// Where Whisper small and its tokenizer were downloaded (builds 12–37, betas 1–11).
    var retiredWhisperBase: URL { root.appendingPathComponent("whisper", isDirectory: true) }

    /// What `removeRetired()` did with the old files: all gone, or some still there (tried again at the next open).
    public enum RetiredRemoval: Equatable, Sendable {
        case removed(megabytes: Int)
        case notRemoved(megabytes: Int)
    }

    /// Deletes the files of models taken out of the keyboard (Whisper, 2026-12-15), which have no button left
    /// to remove them. Only for the app, which is the store's writer. Only ever `<root>/whisper`: never a path
    /// read from installed.json. nil when there was nothing to delete (so the app's log gets one line, once).
    public func removeRetired() -> RetiredRemoval? {
        let folder = retiredWhisperBase
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        let megabytes = Self.megabytes(in: folder)
        try? FileManager.default.removeItem(at: folder)
        return FileManager.default.fileExists(atPath: folder.path) ? .notRemoved(megabytes: megabytes)
                                                                   : .removed(megabytes: megabytes)
    }

    func manifest() -> Manifest {
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return Manifest() }
        return manifest
    }

    func save(_ manifest: Manifest) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var root = self.root
        try? root.setResourceValues(values)
    }

    /// A path from the manifest, only if it stays inside the store.
    func resolve(_ relative: String?) -> URL? {
        guard let relative, !relative.isEmpty, !relative.contains("..") else { return nil }
        return root.appendingPathComponent(relative, isDirectory: true)
    }

    func relative(_ url: URL) -> String? {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : nil
    }

    public var parakeetFolder: URL? { resolve(manifest().parakeetFolder) }

    /// Names this install of the model ("-" when the manifest predates the stamp).
    public func installStamp(_ model: LocalModel) -> String {
        switch model {
        case .parakeetUltra: return manifest().parakeetInstalled ?? "-"
        }
    }

    /// Every file the model needs is there (a look at the disk, no loading).
    public func isInstalled(_ model: LocalModel) -> Bool {
        switch model {
        case .parakeetUltra:
            guard let folder = parakeetFolder else { return false }
            return ParakeetTranscriber.filesPresent(in: folder)
        }
    }

    /// MB the model takes on the iPhone, or nil when it isn't there.
    public func sizeMB(_ model: LocalModel) -> Int? {
        let folder: URL?
        switch model {
        case .parakeetUltra: folder = parakeetFolder
        }
        guard let folder, isInstalled(model) else { return nil }
        return Self.megabytes(in: folder)
    }

    static func megabytes(in folder: URL) -> Int {
        var bytes: Int64 = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) {
            for case let url as URL in walker {
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isRegularFile == true { bytes += Int64(values?.totalFileAllocatedSize ?? 0) }
            }
        }
        return Int(bytes / 1_048_576)
    }
}
