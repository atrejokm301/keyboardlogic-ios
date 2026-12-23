import Foundation

/// The ways the test tries to reach the microphone, in the order they're run.
public enum ProbeRoute: String, Codable, CaseIterable, Sendable {
    case webView = "1-web"        // hidden web view inside the keyboard (the Nov-2026 trick)
    /// Route 1 again, plus an experiment: the keyboard pauses the music itself before WebKit does,
    /// then lets go with notifyOthersOnDeactivation, so the music app is told it may resume.
    case webKeepMusic = "1b-web-music"
    case appSession = "2-app"     // the Mic Test app records in the background (the old way)
    case direct = "3-direct"      // the keyboard records by itself (Apple says no; may kill it)

    public var label: String {
        switch self {
        case .webView: return "Web"
        case .webKeepMusic: return "Web+music"
        case .appSession: return "App"
        case .direct: return "Direct"
        }
    }
}

/// One test run of one microphone route. Saved as JSON next to an optional WAV.
public struct ProbeResult: Codable, Equatable, Sendable {
    public var route: ProbeRoute
    public var startedAt: Date
    public var finishedAt: Date?
    /// True only when non-silent samples actually arrived.
    public var capturedAudio: Bool = false
    public var error: String?
    public var steps: [String] = []
    public var notes: [String] = []
    public var level: LevelSummary?
    public var sampleRate: Double?
    public var capturedSeconds: Double?
    /// Time from the tap to the first audio arriving.
    public var firstAudioMilliseconds: Double?
    public var memoryPeakMB: Double?
    public var memoryLimitEstimateMB: Double?
    public var cpuDuringPercent: Double?
    public var cpuIdleAfterPercent: Double?
    public var audioFile: String?
    public var system: String
    public var hasFullAccess: Bool?
    /// The keyboard process that started the test (tells a crash apart from an abandoned run).
    public var processID: Int32?
    /// Links an app-session result to the keyboard request that asked for it.
    public var requestID: String?
    /// Build number of the app or keyboard that made this result (CFBundleVersion).
    public var build: String?
    /// Set when the run was stopped on purpose (for example, the keyboard closed). Not a mic failure.
    public var cancelledReason: String?
    /// Base name of the saved files. Saving again with it set overwrites the same JSON.
    public var fileName: String?

    public init(route: ProbeRoute, system: String, hasFullAccess: Bool?, startedAt: Date = Date()) {
        self.route = route
        self.system = system
        self.hasFullAccess = hasFullAccess
        self.startedAt = startedAt
    }

    /// Short line for the on-screen log and the "Insert report" text.
    public var oneLine: String {
        if let cancelledReason {
            return "\(route.label): CANCELLED — \(cancelledReason)"
        }
        guard capturedAudio, let level else {
            return "\(route.label): FAIL — \(error ?? "no audio")"
        }
        var parts = ["\(route.label): OK",
                     String(format: "%.0f dB", level.rmsDBFS),
                     String(format: "%.1f s", capturedSeconds ?? 0)]
        if let first = firstAudioMilliseconds {
            parts.append(String(format: "starts in %.0f ms", first))
        }
        // Route 2 measures the app (one reading, CPU while it waits); routes 1 and 3 measure the keyboard.
        let isApp = route == .appSession
        if let peak = memoryPeakMB {
            var memory = (isApp ? "app mem " : "mem ") + String(format: "%.0f MB", peak)
            if let limit = memoryLimitEstimateMB {
                memory += String(format: " of ~%.0f", limit)
            }
            parts.append(memory)
        }
        if let idle = cpuIdleAfterPercent {
            parts.append((isApp ? "app CPU while waiting " : "idle CPU ") + String(format: "%.1f%%", idle))
        }
        if !level.soundsLikeVoice {
            parts.append("quiet: did you speak?")
        }
        return parts.joined(separator: " · ")
    }
}

/// Saves results (JSON + WAV) in one folder, normally inside the App Group container.
public struct ResultStore {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The results live in `Library/<folder>` of the App Group container: Xcode's devicectl can copy
    /// from `Library/` but not from the container root, where build 1 saved them. Those are moved here.
    public static func appGroup(_ identifier: String, folder: String = "MicTest") -> ResultStore? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            return nil
        }
        let store = ResultStore(directory: base.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true))
        store.adoptFiles(from: base.appendingPathComponent(folder, isDirectory: true))
        return store
    }

    /// Moves files from an older folder into this one. Never overwrites; removes the old folder once empty.
    public func adoptFiles(from legacy: URL) {
        let manager = FileManager.default
        guard legacy.standardizedFileURL != directory.standardizedFileURL,
              let names = try? manager.contentsOfDirectory(atPath: legacy.path) else { return }
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? excludeFromBackup()   // before the recordings arrive, not at the next save
        for name in names where !manager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            try? manager.moveItem(at: legacy.appendingPathComponent(name), to: directory.appendingPathComponent(name))
        }
        _ = rmdir(legacy.path)   // removes the old folder only if it is empty
    }

    /// Writes the WAV (if any) and then the JSON. Returns the result with `audioFile` and
    /// `fileName` filled in; saving that returned result again overwrites the same JSON.
    @discardableResult
    public func save(_ result: ProbeResult, audio: Data?) throws -> ProbeResult {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var saved = result
        do {
            try excludeFromBackup()
        } catch {
            // Never lose a result over this; leave a trace instead.
            saved.notes.append("Could not exclude the folder from backup: \(error.localizedDescription)")
        }
        let base = result.fileName ?? Self.baseName(for: result)
        saved.fileName = base
        if let audio {
            let name = base + ".wav"
            try audio.write(to: directory.appendingPathComponent(name), options: .atomic)
            saved.audioFile = name
        }
        try Self.encoder().encode(saved).write(to: directory.appendingPathComponent(base + ".json"), options: .atomic)
        return saved
    }

    /// All saved results, newest first. Unreadable files are skipped.
    public func loadAll() throws -> [ProbeResult] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let decoder = Self.decoder()
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("pending-") }
            .compactMap { try? decoder.decode(ProbeResult.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    /// The saved result that answers one keyboard request (route 2), if the app saved one.
    public func result(forRequest requestID: String) throws -> ProbeResult? {
        try loadAll().first { $0.requestID == requestID }
    }

    /// Recordings must not leave the iPhone, not even in an iCloud backup.
    func excludeFromBackup() throws {
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    // MARK: Pending markers — detect a route that killed the keyboard before it could save.

    public func markPending(_ result: ProbeResult) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder().encode(result).write(to: pendingURL(result.route), options: .atomic)
    }

    public func clearPending(_ route: ProbeRoute) {
        try? FileManager.default.removeItem(at: pendingURL(route))
    }

    /// Markers left behind by runs that never finished (the process died mid-test).
    public func orphanedPending() -> [ProbeResult] {
        let decoder = Self.decoder()
        return ProbeRoute.allCases.compactMap { route in
            guard let data = try? Data(contentsOf: pendingURL(route)) else { return nil }
            return try? decoder.decode(ProbeResult.self, from: data)
        }
    }

    private func pendingURL(_ route: ProbeRoute) -> URL {
        directory.appendingPathComponent("pending-\(route.rawValue).json")
    }

    // MARK: Encoding

    static func baseName(for result: ProbeResult) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return "\(formatter.string(from: result.startedAt))-\(result.route.rawValue)-\(UUID().uuidString.prefix(6))"
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, container in
            var single = container.singleValueContainer()
            try single.encode(isoFormatter().string(from: date))
        }
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { container in
            let text = try container.singleValueContainer().decode(String.self)
            guard let date = isoFormatter().date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath,
                                                       debugDescription: "Bad date: \(text)"))
            }
            return date
        }
        return decoder
    }

    private static func isoFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}
